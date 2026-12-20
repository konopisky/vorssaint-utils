// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

enum FanControlHardwareError: Error {
    case noFans
    case unsupported
    case alreadyControlled
    case operationFailed
    case unsafeControlState
}

/// The only SMC write policy used by Fan Control. It discovers the keys the
/// hardware actually exposes, accepts only sane reported bounds, and writes
/// only a validated cooling level or automatic mode. There is no arbitrary key
/// or RPM entry point.
///
/// On Intel the same writes (F<n>Md = 1 with F<n>Tg, back to F<n>Md = 0) are
/// offered only on a model in `FanControlPolicy.intelProfiles` whose live
/// keys, types and limits still match it, and only at the fans' maximum: one
/// write per fan at the start, then nothing but the way back to automatic.
/// Every other Intel Mac is telemetry-only. The Apple Silicon unlock fallback (`Ftst`, a protective
/// maximum target) is never used on Intel: if manual mode does not stick the
/// fans go straight back to the system.
final class FanControlHardware {
    private struct TelemetryFan {
        let index: Int
        let actual: SMCClient.Key
    }

    private struct Fan {
        let index: Int
        let actual: SMCClient.Key
        let minimum: SMCClient.Key
        let maximum: SMCClient.Key
        let target: SMCClient.Key
        let mode: SMCClient.Key
        let minimumRPM: Double
        let maximumRPM: Double
    }

    private struct TemperatureKeys {
        let cpu: [SMCClient.Key]
        let gpu: [SMCClient.Key]
    }

    private let client: SMCClient
    private var controlledFans: [Fan]?
    private var telemetryFans: [TelemetryFan]?
    private var cachedForceTestKey: SMCClient.Key?
    private var didDiscoverForceTestKey = false
    private var activeTargets: [Double] = []
    private var temperatureKeys: TemperatureKeys?
    private let temperaturePlatform = TemperatureSensorSelector.currentPlatform()
    let platform: FanControlPlatform
    private let intelProfiles: [IntelFanControlProfile]
    private var intelProfile: IntelFanControlProfile?
    private var targetsSetAt: TimeInterval = 0

    init?(platform: FanControlPlatform = .current,
          intelProfiles: [IntelFanControlProfile] = FanControlPolicy.intelProfiles) {
        guard let client = SMCClient() else { return nil }
        self.client = client
        self.platform = platform
        self.intelProfiles = intelProfiles
    }

    func readOnlySnapshot() throws -> FanControlSnapshot {
        let result = try snapshot(isCooling: false, endsAt: nil, stopReason: nil)
        if let forceTest = forceTestKey(), try byteValue(forceTest) != 0 {
            throw FanControlHardwareError.alreadyControlled
        }
        return result
    }

    func telemetrySnapshot() throws -> FanControlSnapshot {
        let fans = try discoverTelemetryFans()
        guard let speeds = FanControlPolicy.telemetryReadings(
            expectedCount: fans.count,
            readings: fans.map { client.readValue($0.actual) }
        ) else {
            throw FanControlHardwareError.operationFailed
        }
        let readings = zip(fans, speeds).map { fan, actual in
            FanControlFanReading(index: fan.index,
                                    actualRPM: actual,
                                    minimumRPM: 0,
                                    maximumRPM: 0,
                                    targetRPM: 0,
                                    isManuallyControlled: false)
        }
        return FanControlSnapshot(fans: readings, isCooling: false,
                                  endsAt: nil, stopReason: nil,
                                  coolingLevel: nil,
                                  configuration: nil,
                                  temperatures: nil)
    }

    func startCooling(level: Int) throws -> [FanControlFanReading] {
        let fans = try discoverControlledFans()
        try requireIntelWrites()
        try requireIntelMaximum(level)
        guard try fans.allSatisfy({ try FanControlPolicy.isAutomaticMode(modeValue($0.mode), platform: platform) }) else {
            throw FanControlHardwareError.alreadyControlled
        }
        if let forceTest = forceTestKey(), try byteValue(forceTest) != 0 {
            throw FanControlHardwareError.alreadyControlled
        }

        if platform == .intel { return try startIntelFullSpeed(fans) }

        let targets = try coolingTargets(for: fans, level: level)

        // Keep the target write adjacent to manual mode. The thermal controller
        // can reclaim automatic mode between a separate verification and target.
        var directSucceeded = true
        for (fan, target) in zip(fans, targets) {
            if !writeManualPair(for: fan, target: target) { directSucceeded = false }
        }

        if directSucceeded {
            Thread.sleep(forTimeInterval: 0.25)
            directSucceeded = fans.allSatisfy { (try? modeValue($0.mode)) == 1 }
        }

        if !directSucceeded {
            let forceTest = forceTestKey()
            let forced = forceTest.map { setByte(1, for: $0, attempts: 20) } ?? false
            guard FanControlPolicy.forceTestSatisfied(keyExists: forceTest != nil,
                                                      writeSucceeded: forced) else {
                _ = restoreAutomatic()
                throw FanControlHardwareError.operationFailed
            }
            // A stopped Apple Silicon fan can reject manual mode until the
            // automatic controller has accepted a protective maximum target.
            // Apply the requested level only after manual mode sticks.
            for fan in fans {
                guard setValue(fan.maximumRPM, for: fan.target, attempts: 10) else {
                    _ = restoreAutomatic()
                    throw FanControlHardwareError.operationFailed
                }
            }
            Thread.sleep(forTimeInterval: 3)
            for fan in fans {
                let deadline = ProcessInfo.processInfo.systemUptime + 10
                guard setMode(1, for: fan, untilUptime: deadline) else {
                    _ = restoreAutomatic()
                    throw FanControlHardwareError.operationFailed
                }
            }
        }

        if !directSucceeded {
            for (fan, target) in zip(fans, targets) {
                guard setTargetRPM(target, for: fan, attempts: 10) else {
                    _ = restoreAutomatic()
                    throw FanControlHardwareError.operationFailed
                }
            }
        }
        do {
            guard verifyCooling(fans, targets: targets, attempts: 10) else {
                throw FanControlHardwareError.operationFailed
            }
            activeTargets = targets
            targetsSetAt = ProcessInfo.processInfo.systemUptime
            return try readings(for: fans)
        } catch {
            _ = restoreAutomatic()
            throw error
        }
    }

    /// One write per key. The first refused write stops the takeover before
    /// another fan is touched, and every fan goes back to the system: there is
    /// no documented way to coax an Intel SMC into manual mode.
    private func startIntelFullSpeed(_ fans: [Fan]) throws -> [FanControlFanReading] {
        // The limits as they are now, not as discovery cached them.
        let targets = try fans.map { fan -> Double in
            guard let profile = intelProfile,
                  let minimum = client.readValue(fan.minimum),
                  let maximum = client.readValue(fan.maximum),
                  FanControlPolicy.intelBoundsMatch(minimum: minimum, maximum: maximum,
                                                    profile: profile) else {
                throw FanControlHardwareError.unsupported
            }
            return maximum
        }
        do {
            for (fan, target) in zip(fans, targets) {
                try client.writeBytes([1], to: fan.mode)
                try client.writeValue(target, to: fan.target)
            }
            Thread.sleep(forTimeInterval: 0.25)
            guard verifyCooling(fans, targets: targets, attempts: 10) else {
                throw FanControlHardwareError.operationFailed
            }
            activeTargets = targets
            targetsSetAt = ProcessInfo.processInfo.systemUptime
            return try readings(for: fans)
        } catch {
            _ = restoreAutomatic()
            throw FanControlHardwareError.operationFailed
        }
    }

    /// The watchdog can retry a refused write only while every fan still
    /// holds its previously verified manual target.
    func holdCooling(level: Int) throws {
        guard let fans = try? discoverControlledFans() else {
            throw FanControlHardwareError.unsafeControlState
        }
        // An Intel session has one level, written once at the start. Holding it
        // only checks: a fan the firmware took back, or one that does not reach
        // its target, is released with the rest and never forced manual again.
        if platform == .intel {
            try requireIntelMaximum(level)
            guard intelControlIntact(fans) else { throw FanControlHardwareError.unsafeControlState }
            return
        }
        let targets = (try? coolingTargets(for: fans, level: level)) ?? []
        guard targets.count == fans.count,
              zip(fans, targets).allSatisfy({ fan, target in
                  setTargetRPM(target, for: fan, attempts: 10)
              }),
              verifyCooling(fans, targets: targets, attempts: 10) else {
            guard verifyCooling(fans, targets: activeTargets) else {
                throw FanControlHardwareError.unsafeControlState
            }
            throw FanControlHardwareError.operationFailed
        }
        if targets != activeTargets { targetsSetAt = ProcessInfo.processInfo.systemUptime }
        activeTargets = targets
    }

    /// A user's change to an active session. Unlike the watchdog's hold, any
    /// failure here returns the fans to the system at once.
    func updateCooling(level: Int) throws -> [FanControlFanReading] {
        let fans = try discoverControlledFans()
        guard FanControlPolicy.validCoolingLevel(level) else {
            throw FanControlHardwareError.operationFailed
        }
        do {
            try holdCooling(level: level)
            return try readings(for: fans)
        } catch {
            _ = restoreAutomatic()
            throw FanControlHardwareError.operationFailed
        }
    }

    func validateAutomaticControl() throws {
        let fans = try discoverControlledFans()
        try requireIntelWrites()
        guard try fans.allSatisfy({ try FanControlPolicy.isAutomaticMode(modeValue($0.mode), platform: platform) }) else {
            throw FanControlHardwareError.alreadyControlled
        }
        if let forceTest = forceTestKey() {
            guard try byteValue(forceTest) == 0 else {
                throw FanControlHardwareError.alreadyControlled
            }
        }
    }

    /// Best effort across every discovered fan. Returning false keeps the
    /// helper's recovery marker in place so its watchdog continues retrying.
    func restoreAutomatic() -> Bool {
        guard let fans = try? discoverControlledFans() else { return false }
        for fan in fans {
            // Preserve the last safe target if firmware rejects the mode change.
            _ = setMode(0, for: fan, attempts: 20)
        }
        if let forceTest = forceTestKey() {
            _ = setByte(0, for: forceTest, attempts: 20)
        }
        let automatic = fans.allSatisfy { fan in
            (try? modeValue(fan.mode)).map {
                FanControlPolicy.isAutomaticMode($0, platform: platform)
            } == true
        }
        let forceTestOff = forceTestKey().map { (try? byteValue($0)) == 0 } ?? true
        if automatic && forceTestOff { activeTargets.removeAll() }
        return automatic && forceTestOff
    }

    func snapshot(isCooling: Bool, endsAt: Date?,
                  stopReason: FanControlStopReason?,
                  coolingLevel: Int? = nil,
                  configuration: FanControlConfiguration? = nil) throws -> FanControlSnapshot {
        let fans = try discoverControlledFans()
        let fanReadings = try readings(for: fans)
        let temperatures = readTemperatures()
        return FanControlSnapshot(fans: fanReadings,
                                  isCooling: isCooling,
                                  endsAt: endsAt,
                                  stopReason: stopReason,
                                  coolingLevel: coolingLevel,
                                  configuration: configuration,
                                  temperatures: temperatures.readings,
                                  gpuPoweredDown: temperatures.gpuPoweredDown)
    }

    func coolingIsIntact() -> Bool {
        guard let fans = try? discoverControlledFans() else { return false }
        if platform == .intel { return intelControlIntact(fans) }
        return verifyCooling(fans, targets: activeTargets)
    }

    private func requireIntelWrites() throws {
        guard platform == .intel else { return }
        guard intelProfile?.writesAccepted == true else {
            throw FanControlHardwareError.unsupported
        }
    }

    private func requireIntelMaximum(_ level: Int) throws {
        guard platform != .intel || level == FanControlPolicy.maximumCoolingLevel else {
            throw FanControlHardwareError.unsupported
        }
    }

    private func coolingTargets(for fans: [Fan], level: Int) throws -> [Double] {
        try fans.map { fan -> Double in
            guard let target = FanControlPolicy.coolingTargetRPM(
                    minimum: fan.minimumRPM,
                    maximum: fan.maximumRPM,
                    level: level
                  ) else {
                throw FanControlHardwareError.operationFailed
            }
            return target
        }
    }

    /// Whether every Intel fan is measurably at the speed it was asked for.
    /// Until then the session has not proven it cools better than the system.
    func fullSpeedConfirmed() -> Bool {
        guard platform == .intel, let fans = try? discoverControlledFans(),
              fans.count == activeTargets.count else { return false }
        return zip(fans, activeTargets).allSatisfy { fan, target in
            FanControlPolicy.intelActualSpeedHolds(actual: client.readValue(fan.actual), target: target,
                                                   sinceTargetSet: FanControlPolicy.intelSpinUpGrace)
        }
    }

    /// Manual mode, the verified target still equal to the fan's reported
    /// maximum, and an actual speed that keeps up.
    private func intelControlIntact(_ fans: [Fan]) -> Bool {
        guard verifyCooling(fans, targets: activeTargets) else { return false }
        let elapsed = ProcessInfo.processInfo.systemUptime - targetsSetAt
        return zip(fans, activeTargets).allSatisfy { fan, target in
            guard let maximum = client.readValue(fan.maximum),
                  FanControlPolicy.targetRPMMatches(target: target, expected: maximum) else { return false }
            return FanControlPolicy.intelActualSpeedHolds(actual: client.readValue(fan.actual),
                                                          target: target, sinceTargetSet: elapsed)
        }
    }

    func readTemperatures() -> FanControlTemperatureSample {
        let keys = discoverTemperatureKeys()
        let cpuReadings = temperatureReadings(keys.cpu)
        let gpuReadings = keys.gpu.map { (key: $0.name, value: client.readValue($0)) }
        let readings = FanControlPolicy.aggregatedTemperatures(
            cpuReadings: cpuReadings,
            gpuReadings: gpuReadings.compactMap(\.value),
            platform: temperaturePlatform
        )
        let gpuPoweredDown = FanControlPolicy.gpuIsPoweredDown(
            modelIdentifier: TemperatureSensorSelector.modelIdentifier, readings: gpuReadings
        )
        return FanControlTemperatureSample(readings: readings, gpuPoweredDown: gpuPoweredDown)
    }

    // MARK: - Discovery

    private func fanCount() throws -> Int {
        guard let key = client.key(named: "FNum"),
              let value = client.readValue(key) else {
            throw FanControlHardwareError.noFans
        }
        guard let count = FanControlPolicy.fanCount(from: value) else {
            throw value == 0 ? FanControlHardwareError.noFans
                             : FanControlHardwareError.unsupported
        }
        return count
    }

    private func discoverControlledFans() throws -> [Fan] {
        if let controlledFans { return controlledFans }
        if platform == .intel { return try discoverIntelControlledFans() }
        let count = try fanCount()
        var fans: [Fan] = []
        for index in 0..<count {
            guard let actual = client.key(named: "F\(index)Ac"),
                  let minimum = client.key(named: "F\(index)Mn"),
                  let maximum = client.key(named: "F\(index)Mx"),
                  let target = client.key(named: "F\(index)Tg"),
                  let mode = modeKey(for: index),
                  mode.dataSize == 1,
                  let minimumRPM = client.readValue(minimum),
                  let maximumRPM = client.readValue(maximum),
                  FanControlPolicy.validBounds(minimum: minimumRPM, maximum: maximumRPM),
                  SMCValueCodec.encode(maximumRPM, type: target.dataType,
                                       size: Int(target.dataSize)) != nil else {
                throw FanControlHardwareError.unsupported
            }
            fans.append(Fan(index: index, actual: actual, minimum: minimum,
                            maximum: maximum, target: target, mode: mode,
                            minimumRPM: minimumRPM, maximumRPM: maximumRPM))
        }
        controlledFans = fans
        return fans
    }

    /// Intel control needs a profiled model and the exact key layout read on
    /// it. Anything else, including an extra or missing fan, a different
    /// type or the presence of another protocol's keys, stays telemetry-only.
    private func discoverIntelControlledFans() throws -> [Fan] {
        let count = try fanCount()
        let model = TemperatureSensorSelector.modelIdentifier
        guard let profile = intelProfiles.first(where: { $0.modelIdentifier == model }),
              let fanCountKey = client.key(named: "FNum"),
              fanCountKey.dataType == "ui8 ", fanCountKey.dataSize == 1,
              count == profile.fanCount,
              client.key(named: "Ftst") == nil,
              client.key(named: "FS! ") == nil else {
            throw FanControlHardwareError.unsupported
        }
        var fans: [Fan] = []
        for index in 0..<count {
            guard let actual = intelFloatKey("F\(index)Ac"),
                  let minimum = intelFloatKey("F\(index)Mn"),
                  let maximum = intelFloatKey("F\(index)Mx"),
                  let target = intelFloatKey("F\(index)Tg"),
                  let mode = modeKey(for: index),
                  let minimumRPM = client.readValue(minimum),
                  let maximumRPM = client.readValue(maximum),
                  FanControlPolicy.intelBoundsMatch(minimum: minimumRPM, maximum: maximumRPM,
                                                    profile: profile) else {
                throw FanControlHardwareError.unsupported
            }
            fans.append(Fan(index: index, actual: actual, minimum: minimum,
                            maximum: maximum, target: target, mode: mode,
                            minimumRPM: minimumRPM, maximumRPM: maximumRPM))
        }
        intelProfile = profile
        controlledFans = fans
        return fans
    }

    private func intelFloatKey(_ name: String) -> SMCClient.Key? {
        guard let key = client.key(named: name),
              key.dataType == "flt ", key.dataSize == 4 else { return nil }
        return key
    }

    private func discoverTelemetryFans() throws -> [TelemetryFan] {
        if let telemetryFans { return telemetryFans }
        let count = try fanCount()
        let fans = try (0..<count).map { index -> TelemetryFan in
            guard let actual = client.key(named: "F\(index)Ac") else {
                throw FanControlHardwareError.unsupported
            }
            return TelemetryFan(index: index, actual: actual)
        }
        telemetryFans = fans
        return fans
    }

    private func modeKey(for index: Int) -> SMCClient.Key? {
        if platform == .intel {
            guard let key = client.key(named: "F\(index)Md"),
                  key.dataType == "ui8 ", key.dataSize == 1,
                  client.readBytes(key)?.count == 1 else { return nil }
            return key
        }
        for name in ["F\(index)md", "F\(index)Md"] {
            if let key = client.key(named: name), client.readBytes(key) != nil { return key }
        }
        return nil
    }

    private func forceTestKey() -> SMCClient.Key? {
        if didDiscoverForceTestKey { return cachedForceTestKey }
        didDiscoverForceTestKey = true
        // Intel control is refused outright where Ftst exists.
        if platform == .intel { return nil }
        guard let key = client.key(named: "Ftst"), key.dataSize == 1 else { return nil }
        cachedForceTestKey = key
        return key
    }

    private func discoverTemperatureKeys() -> TemperatureKeys {
        if let temperatureKeys { return temperatureKeys }
        if platform == .intel {
            // Curves follow the per-core sensors the monitor shows, never the
            // package summaries or the proximity sensor. GPU keys stay apart.
            let keys = client.keys { name in
                IntelSMCSensors.isCPUCoreKey(name) || IntelSMCSensors.gpuKeys.contains(name)
            }
            let result = TemperatureKeys(
                cpu: keys.filter { IntelSMCSensors.isCPUCoreKey($0.name) },
                gpu: keys.filter { IntelSMCSensors.gpuKeys.contains($0.name) }
            )
            temperatureKeys = result
            return result
        }
        let keys = client.keys { name in
            TemperatureSensorSelector.isCPUTemperatureKey(name, platform: temperaturePlatform)
                || name.hasPrefix("Tg")
        }
        let result = TemperatureKeys(
            cpu: keys.filter {
                TemperatureSensorSelector.isCPUTemperatureKey($0.name,
                                                              platform: temperaturePlatform)
            },
            gpu: keys.filter { $0.name.hasPrefix("Tg") }
        )
        temperatureKeys = result
        return result
    }

    private func temperatureReadings(_ keys: [SMCClient.Key]) -> [(key: String, value: Double)] {
        keys.compactMap { key in
            guard let value = client.readValue(key),
                  value >= TemperatureSensorSelector.minimumChipTemperature,
                  FanControlPolicy.validTemperature(value) else { return nil }
            return (key.name, value)
        }
    }

    // MARK: - Reads and writes

    private func readings(for fans: [Fan]) throws -> [FanControlFanReading] {
        try fans.map { fan in
            guard let actual = client.readValue(fan.actual),
                  let minimum = client.readValue(fan.minimum),
                  let maximum = client.readValue(fan.maximum),
                  let target = client.readValue(fan.target),
                  FanControlPolicy.validReading(actual),
                  FanControlPolicy.validReading(target),
                  FanControlPolicy.validBounds(minimum: minimum, maximum: maximum) else {
                throw FanControlHardwareError.operationFailed
            }
            return FanControlFanReading(index: fan.index,
                                        actualRPM: max(0, actual),
                                        minimumRPM: minimum,
                                        maximumRPM: maximum,
                                        targetRPM: max(0, target),
                                        isManuallyControlled: try !FanControlPolicy.isAutomaticMode(
                                            modeValue(fan.mode), platform: platform
                                        ))
        }
    }

    private func verifyCooling(_ fans: [Fan], targets: [Double], attempts: Int = 1) -> Bool {
        guard fans.count == targets.count else { return false }
        for attempt in 0..<attempts {
            let matches = zip(fans, targets).allSatisfy { fan, expected in
                guard (try? modeValue(fan.mode)) == 1,
                      let target = client.readValue(fan.target) else { return false }
                return FanControlPolicy.targetRPMMatches(target: target, expected: expected)
            }
            if matches { return true }
            if attempt + 1 < attempts { Thread.sleep(forTimeInterval: 0.05) }
        }
        return false
    }

    private func modeValue(_ key: SMCClient.Key) throws -> UInt8 {
        try byteValue(key)
    }

    private func byteValue(_ key: SMCClient.Key) throws -> UInt8 {
        guard let bytes = client.readBytes(key), bytes.count == 1 else {
            throw FanControlHardwareError.operationFailed
        }
        return bytes[0]
    }

    private func setMode(_ value: UInt8, for fan: Fan, attempts: Int) -> Bool {
        guard setByte(value, for: fan.mode, attempts: attempts) else { return false }
        return (try? modeValue(fan.mode)) == value
    }

    private func setTargetRPM(_ target: Double, for fan: Fan, attempts: Int) -> Bool {
        guard target.isFinite else { return false }
        for attempt in 0..<attempts {
            _ = writeManualPair(for: fan, target: target)
            if let currentTarget = client.readValue(fan.target),
               FanControlPolicy.targetRPMMatches(target: currentTarget, expected: target),
               (try? modeValue(fan.mode)) == 1 {
                return true
            }
            if attempt + 1 < attempts { Thread.sleep(forTimeInterval: 0.05) }
        }
        return false
    }

    private func writeManualPair(for fan: Fan, target: Double) -> Bool {
        guard target.isFinite else { return false }
        _ = try? client.writeBytes([1], to: fan.mode)
        do {
            try client.writeValue(target, to: fan.target)
            return true
        } catch {
            return false
        }
    }

    private func setMode(_ value: UInt8, for fan: Fan, untilUptime deadline: TimeInterval) -> Bool {
        repeat {
            if setMode(value, for: fan, attempts: 1) { return true }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { return false }
            Thread.sleep(forTimeInterval: min(0.1, remaining))
        } while ProcessInfo.processInfo.systemUptime < deadline
        return false
    }

    private func setByte(_ value: UInt8, for key: SMCClient.Key, attempts: Int) -> Bool {
        for attempt in 0..<attempts {
            do {
                try client.writeBytes([value], to: key)
                if (try? byteValue(key)) == value { return true }
            } catch {}
            if attempt + 1 < attempts { Thread.sleep(forTimeInterval: 0.05) }
        }
        return false
    }

    private func setValue(_ value: Double, for key: SMCClient.Key, attempts: Int) -> Bool {
        guard value.isFinite else { return false }
        for attempt in 0..<attempts {
            do {
                try client.writeValue(value, to: key)
                return true
            } catch {}
            if attempt + 1 < attempts { Thread.sleep(forTimeInterval: 0.05) }
        }
        return false
    }

    /// Whether this Mac exposes a fan the app can actually drive. It asks the
    /// same discovery the control path uses, so "controllable" means the very
    /// keys a cooling write needs, not merely a reported fan count. Hardware
    /// does not change under a running process, so the answer is computed once.
    static let hasControllableFan: Bool = {
        guard let hardware = FanControlHardware() else { return false }
        return (try? hardware.discoverControlledFans())?.isEmpty == false
    }()
}
