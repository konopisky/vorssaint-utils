// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The complete production hardware class is generated inside this namespace.
/// Only SMC transport, sensor discovery and elapsed time are replaced; no test
/// opens AppleSMC or changes the machine's fan modes.
enum FanControlHardwareContract {
    enum ProcessInfo {
        static let processInfo = Clock()
        final class Clock { var systemUptime: TimeInterval = 100 }
    }

    enum Thread {
        static var waits: [TimeInterval] = []
        static func sleep(forTimeInterval interval: TimeInterval) {
            waits.append(interval)
            ProcessInfo.processInfo.systemUptime += interval
        }
    }

    enum TemperatureSensorSelector {
        static let minimumChipTemperature = 10.0
        static var modelIdentifier: String? { SMCClient.current.modelIdentifier }
        static func currentPlatform() -> CPUTemperaturePlatform { .generic }
        static func isCPUTemperatureKey(_ name: String, platform: CPUTemperaturePlatform) -> Bool {
            name.hasPrefix("TC")
        }
    }

    struct Write {
        let key: String
        let value: Double
    }

    final class State {
        var modelIdentifier: String?
        var values: [String: Double] = ["FNum": 2]
        var bytes: [String: [UInt8]] = [:]
        var writes: [Write] = []
        var reads: [String: Int] = [:]
        var types: [String: (type: String, size: UInt32)] = [:]
        var rejectWrite: ((Write) -> Bool)?
        var readValue: ((String, Int, Double?) -> Double?)?

        init() {
            for index in 0..<2 {
                values["F\(index)Ac"] = 2_000
                values["F\(index)Mn"] = 1_200
                values["F\(index)Mx"] = 5_800
                values["F\(index)Tg"] = 0
                bytes["F\(index)md"] = [0]
            }
        }

        var automatic: Bool { (0..<2).allSatisfy { bytes["F\($0)md"] == [0] } }
        var intelAutomatic: Bool { (0..<2).allSatisfy { bytes["F\($0)Md"] == [0] } }
    }

    final class SMCClient {
        enum Failure: Error { case write }
        struct Key {
            let name: String
            let dataSize: UInt32
            let dataType: String
        }
        static var current = State()
        let state: State
        init?() { state = Self.current }

        func key(named name: String) -> Key? {
            if let override = state.types[name] {
                return Key(name: name, dataSize: override.size, dataType: override.type)
            }
            if state.bytes[name] != nil { return Key(name: name, dataSize: 1, dataType: "ui8 ") }
            if state.values[name] != nil { return Key(name: name, dataSize: 4, dataType: "flt ") }
            return nil
        }
        func keys(where filter: (String) -> Bool) -> [Key] {
            state.values.keys.filter(filter).sorted().compactMap { key(named: $0) }
        }
        func readValue(_ key: Key) -> Double? {
            state.reads[key.name, default: 0] += 1
            if let readValue = state.readValue {
                return readValue(key.name, state.reads[key.name]!, state.values[key.name])
            }
            return state.values[key.name]
        }
        func readBytes(_ key: Key) -> [UInt8]? { state.bytes[key.name] }
        func writeValue(_ value: Double, to key: Key) throws {
            try record(Write(key: key.name, value: value))
            state.values[key.name] = value
        }
        func writeBytes(_ bytes: [UInt8], to key: Key) throws {
            try record(Write(key: key.name, value: Double(bytes[0])))
            state.bytes[key.name] = bytes
        }
        private func record(_ write: Write) throws {
            state.writes.append(write)
            if state.rejectWrite?(write) == true { throw Failure.write }
        }
    }

    private static func fresh(platform: FanControlPlatform = .appleSilicon) -> (FanControlHardware, State) {
        SMCClient.current = State()
        Thread.waits = []
        ProcessInfo.processInfo.systemUptime = 100
        return (FanControlHardware(platform: platform)!, SMCClient.current)
    }

    /// The key layout read on Ares (MacBookPro16,1), with per-core and
    /// package temperatures set apart so a wrong pick is visible. Actual
    /// speeds follow a manual target, as a working fan would.
    private static func intelFresh(model: String? = "MacBookPro16,1",
                                   writesAccepted: Bool = true,
                                   configure: (State) -> Void = { _ in }) -> (FanControlHardware, State) {
        let state = State()
        state.modelIdentifier = model
        for index in 0..<2 {
            state.bytes["F\(index)md"] = nil
            state.bytes["F\(index)Md"] = [0]
        }
        state.values["F0Ac"] = 2_400
        state.values["F1Ac"] = 2_200
        state.values["F0Mn"] = 1_836
        state.values["F0Mx"] = 5_616
        state.values["F1Mn"] = 1_700
        state.values["F1Mx"] = 5_200
        state.values["F0Tg"] = 2_400
        state.values["F1Tg"] = 2_200
        state.types["FNum"] = ("ui8 ", 1)
        for (core, celsius) in zip(1...8, [61.0, 62, 63, 64, 65, 66, 67, 68]) {
            state.values["TC\(core)C"] = celsius
        }
        state.values["TCMX"] = 95       // package maximum, not a core
        state.values["TCXC"] = 94
        state.values["TC0P"] = 90       // proximity
        state.values["TCGC"] = 58       // integrated GPU
        state.values["TGDD"] = 71       // discrete GPU die
        state.values["TG0P"] = 99       // GPU proximity, not a die sensor
        state.readValue = following(state)
        configure(state)
        SMCClient.current = state
        Thread.waits = []
        ProcessInfo.processInfo.systemUptime = 100
        let profiles = FanControlPolicy.intelProfiles.map {
            IntelFanControlProfile(modelIdentifier: $0.modelIdentifier, fanCount: $0.fanCount,
                                   minimumRPM: $0.minimumRPM, maximumRPM: $0.maximumRPM,
                                   writesAccepted: writesAccepted)
        }
        return (FanControlHardware(platform: .intel, intelProfiles: profiles)!, state)
    }

    /// A fan in manual mode spins at least at its target; `then` can still
    /// replace any answer.
    private static func following(_ state: State,
                                  then: @escaping (String, Double?) -> Double? = { $1 })
        -> (String, Int, Double?) -> Double? {
        { [unowned state] key, _, value in
            var answer = value
            if key.count == 4, key.hasPrefix("F"), key.hasSuffix("Ac"),
               let index = Int(String(key.dropFirst().prefix(1))),
               state.bytes["F\(index)Md"] == [1], let target = state.values["F\(index)Tg"] {
                answer = max(value ?? 0, target)
            }
            return then(key, answer)
        }
    }

    private static func failure(_ operation: () throws -> Void) -> FanControlHardwareError? {
        do {
            try operation()
            return nil
        } catch {
            return error as? FanControlHardwareError
        }
    }

    private static func intel(_ suite: TestSuite) {
        let (hardware, state) = intelFresh()
        let snapshot = try? hardware.readOnlySnapshot()
        let temperature = { (source: FanControlTemperatureSource) in
            snapshot?.temperatures?.first { $0.source == source }?.celsius
        }
        suite.expect(snapshot?.fans.map(\.minimumRPM) == [1_836, 1_700]
                        && snapshot?.fans.map(\.maximumRPM) == [5_616, 5_200]
                        && snapshot?.fans.map(\.actualRPM) == [2_400, 2_200]
                        && snapshot?.fans.allSatisfy { !$0.isManuallyControlled } == true
                        && state.writes.isEmpty,
                     "Intel: both fans, their limits and automatic mode are read without a single write")
        suite.expect(temperature(.hottestCPU) == 68 && temperature(.averageCPU) == 64.5
                        && temperature(.hottestGPU) == 71,
                     "Intel: CPU follows the per-core sensors only, GPU stays on its die sensors")

        for level in [0, 50, 95] {
            suite.expect(failure { _ = try hardware.startCooling(level: level) } == .unsupported && state.writes.isEmpty,
                         "Intel: level \(level) is refused before any write, only full speed exists")
        }
        let started = try? hardware.startCooling(level: 100)
        suite.expect(started?.allSatisfy(\.isManuallyControlled) == true
                        && state.writes.map(\.key) == ["F0Md", "F0Tg", "F1Md", "F1Tg"]
                        && state.values["F0Tg"] == 5_616 && state.values["F1Tg"] == 5_200,
                     "Intel: full speed writes each fan's mode and its own maximum exactly once")
        state.writes.removeAll()
        suite.expect((try? hardware.holdCooling(level: 100)) != nil && (try? hardware.updateCooling(level: 100)) != nil
                        && hardware.coolingIsIntact() && state.writes.isEmpty,
                     "Intel: holding or renewing a running session only reads")
        suite.expect(hardware.restoreAutomatic() && state.intelAutomatic,
                     "Intel: restoring writes automatic mode back to both fans and verifies it")

        // A profile that no supervised test accepted reads in full but writes nothing.
        let (gated, gatedState) = intelFresh(writesAccepted: false)
        suite.expect((try? gated.readOnlySnapshot())?.fans.count == 2
                        && failure { try gated.validateAutomaticControl() } == .unsupported
                        && failure { _ = try gated.startCooling(level: 100) } == .unsupported
                        && gatedState.writes.isEmpty,
                     "Intel: until a supervised test accepts a profile, the helper reads but never writes")
        let (_, shippedState) = intelFresh()
        let shipped = FanControlHardware(platform: .intel)!
        suite.expect(FanControlPolicy.intelProfiles.filter(\.writesAccepted).map(\.modelIdentifier) == ["MacBookPro16,1"]
                        && (try? shipped.startCooling(level: 100)) != nil
                        && shippedState.values["F0Tg"] == shippedState.values["F0Mx"]
                        && shippedState.values["F1Tg"] == shippedState.values["F1Mx"]
                        && shipped.restoreAutomatic() && shippedState.intelAutomatic,
                     "Intel: only the MacBookPro16,1 profile ships open, and its session ends back in automatic mode")

        let (stubborn, stubbornState) = intelFresh()
        stubbornState.rejectWrite = { $0.key == "F1Md" && $0.value == 1 }
        suite.expect(operationFails { try stubborn.startCooling(level: 100) }
                        && stubbornState.intelAutomatic
                        && !stubbornState.writes.contains { $0.key == "Ftst" }
                        && stubbornState.writes.filter { $0.key.hasSuffix("Md") && $0.value == 1 }.count == 2
                        && !stubbornState.writes.contains { $0.key == "F1Tg" }
                        && !Thread.waits.contains(3),
                     "Intel: a fan refusing manual mode rolls both back without the Apple Silicon unlock fallback")

        for key in ["F0Md", "F0Tg"] {
            let (first, firstState) = intelFresh()
            firstState.rejectWrite = { $0.key == key && $0.value > 0 }
            let takeover = key == "F0Md" ? ["F0Md"] : ["F0Md", "F0Tg"]
            suite.expect(operationFails { try first.startCooling(level: 100) } && firstState.intelAutomatic
                            && firstState.writes.filter { $0.value > 0 }.map(\.key) == takeover,
                         "Intel: a refused \(key) stops the takeover before the second fan and restores both")
        }

        let (moved, movedState) = intelFresh()
        _ = try? moved.readOnlySnapshot()
        movedState.values["F0Mx"] = 5_900
        suite.expect((try? moved.startCooling(level: 100)) != nil && movedState.values["F0Tg"] == 5_900,
                     "Intel: full speed uses the limit reported now, not the one cached at discovery")
        movedState.values["F0Mx"] = 6_200
        movedState.writes.removeAll()
        suite.expect(!moved.coolingIsIntact() && failure { try moved.holdCooling(level: 100) } == .unsafeControlState
                        && movedState.writes.isEmpty,
                     "Intel: a maximum that rises above the target ends control instead of holding a lower speed")
        let (shrunk, shrunkState) = intelFresh()
        _ = try? shrunk.readOnlySnapshot()
        shrunkState.values["F1Mx"] = 900
        suite.expect(failure { _ = try shrunk.startCooling(level: 100) } == .unsupported && shrunkState.writes.isEmpty,
                     "Intel: a live limit outside the profile is refused before any write")

        let (rollback, rollbackState) = intelFresh()
        rollbackState.rejectWrite = { $0.key == "F1Tg" }
        suite.expect(operationFails { try rollback.startCooling(level: 100) } && rollbackState.intelAutomatic,
                     "Intel: a failed target write on the second fan returns both fans to the system")

        let (sticky, stickyState) = intelFresh()
        suite.expect((try? sticky.startCooling(level: 100)) != nil, "Intel: the restore-failure fixture starts")
        stickyState.rejectWrite = { $0.key == "F0Md" && $0.value == 0 }
        suite.expect(!sticky.restoreAutomatic() && stickyState.bytes["F1Md"] == [0],
                     "Intel: an unconfirmed restore reports failure so the helper keeps retrying")
        stickyState.rejectWrite = nil
        suite.expect(sticky.restoreAutomatic() && stickyState.intelAutomatic,
                     "Intel: the retried restore completes once the SMC accepts it")

        // Firmware reclaim: nothing may force the fan back into manual mode.
        let (reclaimed, reclaimedState) = intelFresh()
        suite.expect((try? reclaimed.startCooling(level: 100)) != nil, "Intel: the reclaim fixture starts")
        reclaimedState.bytes["F1Md"] = [0]
        reclaimedState.writes.removeAll()
        suite.expect(!reclaimed.coolingIsIntact()
                        && failure { try reclaimed.holdCooling(level: 100) } == .unsafeControlState
                        && reclaimedState.writes.isEmpty,
                     "Intel: a fan the firmware took back is never reasserted by the watchdog's hold")
        suite.expect(operationFails { try reclaimed.updateCooling(level: 100) }
                        && reclaimedState.intelAutomatic
                        && reclaimedState.writes.allSatisfy { $0.key.hasSuffix("Md") && $0.value == 0 },
                     "Intel: a user's change after a reclaim only hands both fans back to the system")

        // Actual speed: a spin-up grace, then a slow or silent fan ends control.
        let (slow, slowState) = intelFresh { state in
            state.readValue = following(state) { key, value in key == "F1Ac" ? 1_000 : value }
        }
        suite.expect((try? slow.startCooling(level: 100)) != nil && slow.coolingIsIntact(),
                     "Intel: a fan still spinning up keeps control during the grace period")
        ProcessInfo.processInfo.systemUptime += FanControlPolicy.intelSpinUpGrace + 1
        slowState.writes.removeAll()
        suite.expect(!slow.coolingIsIntact()
                        && failure { try slow.holdCooling(level: 100) } == .unsafeControlState
                        && slowState.writes.isEmpty,
                     "Intel: a fan that never reaches its target counts as lost control without another write")
        let (silent, silentState) = intelFresh()
        suite.expect((try? silent.startCooling(level: 100)) != nil, "Intel: the unreadable-speed fixture starts")
        silentState.readValue = following(silentState) { key, value in key == "F0Ac" ? nil : value }
        suite.expect(!silent.coolingIsIntact(),
                     "Intel: an unreadable actual speed counts as lost control at once")
        let (fast, _) = intelFresh { state in
            state.readValue = following(state) { key, value in key.hasSuffix("Ac") ? 5_600 : value }
        }
        _ = try? fast.startCooling(level: 100)
        ProcessInfo.processInfo.systemUptime += FanControlPolicy.intelSpinUpGrace + 1
        suite.expect(fast.coolingIsIntact(), "Intel: a fan faster than its target is still cooling")

        let (foreign, foreignState) = intelFresh { $0.bytes["F0Md"] = [3] }
        suite.expect(failure { try foreign.validateAutomaticControl() } == .alreadyControlled
                        && (try? foreign.readOnlySnapshot())?.fans.first?.isManuallyControlled == true
                        && foreignState.writes.isEmpty,
                     "Intel: an undocumented mode value is never taken for system control")
        suite.expect(!FanControlPolicy.isAutomaticMode(3, platform: .intel)
                        && FanControlPolicy.isAutomaticMode(3, platform: .appleSilicon)
                        && FanControlPolicy.isAutomaticMode(0, platform: .intel),
                     "only Apple Silicon treats mode 3 as automatic")

        let unsupported: [(String, (State) -> Void, String?)] = [
            ("another Intel model", { _ in }, "MacBookPro15,1"),
            ("an unknown model", { _ in }, nil),
            ("an Apple Silicon unlock key", { $0.bytes["Ftst"] = [0] }, "MacBookPro16,1"),
            ("the legacy force key", { $0.values["FS! "] = 0 }, "MacBookPro16,1"),
            ("a third fan", { $0.values["FNum"] = 3 }, "MacBookPro16,1"),
            ("a fan count of another type", { $0.types["FNum"] = ("flt ", 4) }, "MacBookPro16,1"),
            ("a wider mode key", { $0.types["F1Md"] = ("ui16", 2) }, "MacBookPro16,1"),
            ("a fixed-point target", { $0.types["F0Tg"] = ("fpe2", 2) }, "MacBookPro16,1"),
            ("a maximum outside the profile", { $0.values["F0Mx"] = 9_000 }, "MacBookPro16,1"),
            ("a zero minimum", { $0.values["F1Mn"] = 0 }, "MacBookPro16,1"),
            ("a missing mode key", { $0.bytes["F1Md"] = nil }, "MacBookPro16,1"),
        ]
        for (label, configure, model) in unsupported {
            let (refused, refusedState) = intelFresh(model: model, configure: configure)
            suite.expect(failure { try refused.validateAutomaticControl() } == .unsupported
                            && failure { _ = try refused.startCooling(level: 100) } == .unsupported
                            && refusedState.writes.isEmpty,
                         "Intel: \(label) keeps the Mac telemetry-only without any SMC write")
        }
        let (telemetry, telemetryState) = intelFresh(model: "MacBookPro15,1")
        suite.expect((try? telemetry.telemetrySnapshot())?.fans.map(\.actualRPM) == [2_400, 2_200]
                        && telemetryState.writes.isEmpty,
                     "Intel: an unsupported model still reports both fan speeds")

        intelWatchdog(suite)
    }

    /// The production helper controller over the production Intel write policy.
    private static func intelController(_ hardware: FanControlHardware) -> FanControlRecoveryContract.Controller {
        let controller = FanControlRecoveryContract.Controller()
        controller.hardware = WatchdogHardware(hardware)
        controller.isCooling = false
        controller.owner = nil
        controller.coolingLevel = nil
        controller.activeConfiguration = nil
        controller.timer = nil
        controller.ownership.marker = false
        controller.ownership.isHeld = false
        return controller
    }

    private static func intelWatchdog(_ suite: TestSuite) {
        let session = UUID()
        let boost = FanControlConfiguration.manual(level: FanControlPolicy.maximumCoolingLevel)
        let curve = FanControlConfiguration.curve([
            .init(sensor: .hottestCPU, points: [FanControlCurvePoint(temperature: 20, coolingLevel: 100),
                                                FanControlCurvePoint(temperature: 90, coolingLevel: 100)]),
        ])
        for (label, configuration) in [("a lower speed", FanControlConfiguration.manual(level: 95)), ("a curve", curve)] {
            let (refused, refusedState) = intelFresh()
            let controller = intelController(refused)
            let response = controller.applyConfiguration(session: session, configuration: configuration, duration: nil)
            suite.expect(response.error == .unsupportedHardware && !controller.isCooling && !controller.ownership.marker
                            && !controller.ownership.isHeld && refusedState.writes.isEmpty,
                         "Intel: the helper refuses \(label) without a write or a marker")
        }

        // The case the session exists for: a Mac that is already hot.
        let (hot, hotState) = intelFresh { $0.values["TC3C"] = 99; $0.values["TGDD"] = 95 }
        let controller = intelController(hot)
        let before = Date()
        let started = controller.applyConfiguration(session: session, configuration: boost, duration: nil)
        let remaining = started.snapshot.endsAt.map { $0.timeIntervalSince(before) } ?? 0
        suite.expect(started.succeeded && controller.isCooling && hotState.values["F0Tg"] == 5_616
                        && abs(remaining - FanControlPolicy.coolingDuration) < 5
                        && controller.endsAtUptime != nil,
                     "Intel: a hot Mac gets full speed, with a deadline the app did not have to ask for")
        hotState.writes.removeAll()
        hotState.readValue = following(hotState) { key, value in key.hasPrefix("T") ? nil : value }
        FanControlRecoveryContract.ProcessInfo.processInfo.thermalState = .critical
        controller.watchdogTick()
        FanControlRecoveryContract.ProcessInfo.processInfo.thermalState = .nominal
        suite.expect(controller.isCooling && hotState.writes.isEmpty,
                     "Intel: neither heat nor a missing sensor slows the fans down early")
        let lower = controller.applyConfiguration(session: session, configuration: .manual(level: 20), duration: nil)
        suite.expect(!lower.succeeded && controller.isCooling && hotState.writes.isEmpty,
                     "Intel: a running session cannot be turned into a lower speed")
        let deadline = controller.endsAt
        let deadlineUptime = FanControlRecoveryContract.ProcessInfo.processInfo.systemUptime + 1
        controller.endsAtUptime = deadlineUptime
        for _ in 0..<3 {
            let again = controller.applyConfiguration(session: session, configuration: boost, duration: 3_600)
            controller.heartbeat(session: session) { _ in }
            suite.expect(again.succeeded && again.snapshot.endsAt == deadline && controller.endsAt == deadline
                            && controller.endsAtUptime == deadlineUptime && hotState.writes.isEmpty,
                         "Intel: asking again just before the end neither moves the deadline nor writes")
        }
        controller.endsAtUptime = FanControlRecoveryContract.ProcessInfo.processInfo.systemUptime
        let late = controller.applyConfiguration(session: session, configuration: boost, duration: nil)
        suite.expect(!late.succeeded && late.localStopReason == .timeLimit,
                     "Intel: asking again after the deadline ends the session instead of renewing it")
        suite.expect(!controller.isCooling && controller.lastStopReason == .timeLimit && hotState.intelAutomatic
                        && !controller.ownership.marker
                        && hotState.writes.allSatisfy { $0.key.hasSuffix("Md") && $0.value == 0 },
                     "Intel: when the time is up both fans return to the system")

        for (state, stops) in [(Foundation.ProcessInfo.ThermalState.serious, false), (.critical, true)] {
            let (rising, risingState) = intelFresh { state in
                state.readValue = following(state) { key, value in key.hasSuffix("Ac") ? 2_500 : value }
            }
            let risingController = intelController(rising)
            _ = risingController.applyConfiguration(session: session, configuration: boost, duration: nil)
            FanControlRecoveryContract.ProcessInfo.processInfo.thermalState = state
            risingController.watchdogTick()
            FanControlRecoveryContract.ProcessInfo.processInfo.thermalState = .nominal
            suite.expect(risingController.isCooling == !stops && risingState.intelAutomatic == stops,
                         "Intel: before the fans prove full speed only a critical thermal state ends the session")
        }

        let (quit, quitState) = intelFresh()
        let quitController = intelController(quit)
        _ = quitController.applyConfiguration(session: session, configuration: boost, duration: nil)
        quitController.connectionClosed(session)
        suite.expect(!quitController.isCooling && quitState.intelAutomatic && !quitController.ownership.marker,
                     "Intel: losing the app ends the session and returns both fans to the system")

        let (taken, takenState) = intelFresh()
        let takenController = intelController(taken)
        _ = takenController.applyConfiguration(session: session, configuration: boost, duration: nil)
        takenState.bytes["F0Md"] = [0]
        takenState.writes.removeAll()
        takenController.watchdogTick()
        suite.expect(!takenController.isCooling && takenState.intelAutomatic
                        && !takenState.writes.isEmpty
                        && takenState.writes.allSatisfy { $0.key.hasSuffix("Md") && $0.value == 0 },
                     "Intel: after a firmware reclaim the first tick only writes automatic mode back")
    }

    private static func operationFails(_ operation: () throws -> [FanControlFanReading]) -> Bool {
        do {
            _ = try operation()
            return false
        } catch FanControlHardwareError.operationFailed {
            return true
        } catch {
            return false
        }
    }

    private static func holdFailure(_ hardware: FanControlHardware, level: Int) -> FanControlHardwareError? {
        do {
            try hardware.holdCooling(level: level)
            return nil
        } catch {
            return error as? FanControlHardwareError
        }
    }

    /// Runs the production watchdog against the production SMC write policy.
    private final class WatchdogHardware: FanControlRecoveryContract.FanControlHardware {
        let hardware: FanControlHardware
        init(_ hardware: FanControlHardware) {
            self.hardware = hardware
            super.init()
            platform = hardware.platform
        }

        override func readTemperatures() -> FanControlTemperatureSample { hardware.readTemperatures() }
        override func coolingIsIntact() -> Bool { hardware.coolingIsIntact() }
        override func holdCooling(level: Int) throws { try hardware.holdCooling(level: level) }
        override func restoreAutomatic() -> Bool { hardware.restoreAutomatic() }
        override func fullSpeedConfirmed() -> Bool { hardware.fullSpeedConfirmed() }
        override func validateAutomaticControl() throws { try hardware.validateAutomaticControl() }
        override func startCooling(level: Int) throws -> [FanControlFanReading] {
            try hardware.startCooling(level: level)
        }
        override func updateCooling(level: Int) throws -> [FanControlFanReading] {
            try hardware.updateCooling(level: level)
        }
        override func snapshot(isCooling: Bool, endsAt: Date?, stopReason: FanControlStopReason?,
                               coolingLevel: Int?, configuration: FanControlConfiguration?) throws -> FanControlSnapshot {
            try hardware.snapshot(isCooling: isCooling, endsAt: endsAt, stopReason: stopReason,
                                  coolingLevel: coolingLevel, configuration: configuration)
        }
    }

    private static func sensorLossDuringReclaim(_ suite: TestSuite) {
        let (hardware, state) = fresh()
        state.values["TC0P"] = 55
        state.values["Tg04"] = 60
        let driver = WatchdogHardware(hardware)
        let controller = FanControlRecoveryContract.Controller()
        let points = [FanControlCurvePoint(temperature: 40, coolingLevel: 0),
                      FanControlCurvePoint(temperature: 80, coolingLevel: 100)]
        let configuration = FanControlConfiguration.curve([.init(sensor: .hottestCPU, points: points),
                                                           .init(sensor: .hottestGPU, points: points)])
        controller.hardware = driver
        controller.activeConfiguration = configuration
        let level = controller.requestedLevel(for: configuration, hardware: driver)
        let started = level.flatMap { try? hardware.startCooling(level: $0) }
        controller.coolingLevel = level
        suite.expect(level == 50 && started?.count == 2 && started?.allSatisfy(\.isManuallyControlled) == true,
                     "fresh CPU and GPU readings start the selected curve on both fans")

        state.readValue = { key, _, value in key == "Tg04" ? nil : value }
        state.bytes["F0md"] = [0]
        state.values["F0Tg"] = 0
        state.writes.removeAll()
        controller.watchdogTick()
        suite.expect(!controller.isCooling && !controller.isRecovering && !controller.ownership.marker
                        && controller.lastStopReason == .temperatureUnavailable
                        && state.automatic && state.writes.allSatisfy { $0.key.hasSuffix("md") && $0.value == 0 },
                     "a missing GPU reading and a reclaimed fan restore both fans on the first tick without any manual write")
    }

    static func run(_ suite: TestSuite) {
        intel(suite)
        sensorLossDuringReclaim(suite)
        let (healthy, healthyState) = fresh()
        let started = try? healthy.startCooling(level: 50)
        suite.expect(started?.count == 2 && started?.allSatisfy(\.isManuallyControlled) == true
                        && healthyState.values["F0Tg"] == 3_500
                        && healthyState.values["F1Tg"] == 3_500 && healthy.coolingIsIntact(),
                     "direct manual control writes and verifies the requested target on both fans")
        let updated = try? healthy.updateCooling(level: 80)
        suite.expect(updated?.count == 2 && healthyState.values["F0Tg"] == 4_880
                        && healthyState.values["F1Tg"] == 4_880 && healthy.coolingIsIntact(),
                     "an active cooling update preserves manual mode at the new targets")
        suite.expect(healthy.restoreAutomatic() && healthyState.automatic
                        && !healthy.coolingIsIntact(),
                     "successful restoration returns every fan to firmware and forgets active targets")

        for index in 0..<2 {
            let (starting, startingState) = fresh()
            startingState.rejectWrite = { $0.key == "F\(index)Tg" && $0.value > 0 }
            suite.expect(operationFails { try starting.startCooling(level: 50) }
                            && startingState.automatic,
                         "failed direct and fallback writes on fan \(index) restore all fans during start")

            let (hardware, state) = fresh()
            suite.expect((try? hardware.startCooling(level: 50)) != nil,
                         "the write-failure fixture starts a real manual session")
            state.rejectWrite = { $0.key == "F\(index)Tg" && $0.value > 0 }
            suite.expect(operationFails { try hardware.updateCooling(level: 75) }
                            && state.automatic
                            && state.writes.contains { $0.key == "F0md" && $0.value == 0 }
                            && state.writes.contains { $0.key == "F1md" && $0.value == 0 },
                         "a target failure on fan \(index) restores all fans, including an earlier successful write")
        }

        for updating in [false, true] {
            let (hardware, state) = fresh()
            if updating {
                suite.expect((try? hardware.startCooling(level: 50)) != nil,
                             "the verification-failure fixture starts manual control")
            }
            state.reads = [:]
            state.readValue = { key, count, value in
                // An update first verifies its individual pair, then the full set.
                key == "F0Tg" && count > (updating ? 1 : 0) ? nil : value
            }
            let failed = operationFails {
                if updating { return try hardware.updateCooling(level: 75) }
                return try hardware.startCooling(level: 75)
            }
            suite.expect(failed && state.automatic,
                         "failed final target verification restores firmware during \(updating ? "update" : "start")")

            let (readingHardware, readingState) = fresh()
            if updating {
                suite.expect((try? readingHardware.startCooling(level: 50)) != nil,
                             "the final-reading fixture starts manual control")
            }
            readingState.readValue = { key, _, value in key == "F1Ac" ? nil : value }
            let readingFailed = operationFails {
                if updating { return try readingHardware.updateCooling(level: 75) }
                return try readingHardware.startCooling(level: 75)
            }
            suite.expect(readingFailed && readingState.automatic,
                         "a missing RPM after successful writes and verification restores firmware during \(updating ? "update" : "start")")
        }

        let (recovering, recoveryState) = fresh()
        suite.expect((try? recovering.startCooling(level: 50)) != nil,
                     "the restoration-failure fixture starts manual control")
        recoveryState.rejectWrite = {
            ($0.key == "F1Tg" && $0.value > 0) || ($0.key == "F0md" && $0.value == 0)
        }
        suite.expect(operationFails { try recovering.updateCooling(level: 75) }
                        && recoveryState.bytes["F0md"] == [1] && recoveryState.bytes["F1md"] == [0]
                        && !recovering.restoreAutomatic(),
                     "a failed restore is reported and still attempts the other fan")
        suite.expect(recoveryState.values["F0Tg"] == 4_650
                        && !recoveryState.writes.contains { $0.key == "F0Tg" && $0.value == 0 },
                     "a fan that rejects automatic mode keeps its safe target instead of receiving zero RPM")
        recoveryState.rejectWrite = nil
        suite.expect(recovering.restoreAutomatic() && recoveryState.automatic,
                     "a later restoration attempt recovers the fan left in manual mode")

        let (resetRejected, resetState) = fresh()
        suite.expect((try? resetRejected.startCooling(level: 50)) != nil,
                     "the target-reset fixture starts manual control")
        resetState.rejectWrite = { $0.key.hasSuffix("Tg") && $0.value == 0 }
        suite.expect(resetRejected.restoreAutomatic() && resetState.automatic,
                     "returning to firmware does not depend on clearing the unused manual target")
        suite.expect(resetState.values["F0Tg"] == 3_500 && resetState.values["F1Tg"] == 3_500
                        && !resetState.writes.contains { $0.key.hasSuffix("Tg") && $0.value == 0 },
                     "automatic restoration never sends a zero target while mode or force-test state can be changing")

        let (firmware, firmwareState) = fresh()
        suite.expect((try? firmware.startCooling(level: 50)) != nil,
                     "the firmware-mode fixture starts manual control")
        firmwareState.bytes["F0md"] = [3]
        firmwareState.bytes["F1md"] = [3]
        firmwareState.rejectWrite = { $0.key.hasSuffix("md") && $0.value == 0 }
        suite.expect(firmware.restoreAutomatic() && firmwareState.bytes["F0md"] == [3]
                        && firmwareState.bytes["F1md"] == [3]
                        && firmwareState.values["F0Tg"] == 3_500 && firmwareState.values["F1Tg"] == 3_500,
                     "firmware mode three is accepted as automatic even when it rejects mode zero")

        let (unreadable, unreadableState) = fresh()
        suite.expect((try? unreadable.startCooling(level: 50)) != nil,
                     "the unreadable-mode fixture starts manual control")
        unreadableState.bytes.removeValue(forKey: "F0md")
        unreadableState.rejectWrite = { $0.key == "F0md" }
        suite.expect(!unreadable.restoreAutomatic() && unreadableState.bytes["F1md"] == [0]
                        && unreadableState.values["F0Tg"] == 3_500,
                     "an unreadable mode preserves the last target and does not block recovery of the other fan")

        let (stuckForceTest, stuckForceState) = fresh()
        stuckForceState.bytes["Ftst"] = [0]
        suite.expect((try? stuckForceTest.startCooling(level: 50)) != nil,
                     "the stuck force-test fixture starts manual control")
        stuckForceState.bytes["Ftst"] = [1]
        stuckForceState.rejectWrite = { $0.key == "Ftst" && $0.value == 0 }
        suite.expect(!stuckForceTest.restoreAutomatic() && stuckForceState.automatic
                        && stuckForceState.bytes["Ftst"] == [1]
                        && stuckForceState.values["F0Tg"] == 3_500 && stuckForceState.values["F1Tg"] == 3_500,
                     "a force-test flag that rejects automatic mode preserves targets and leaves recovery pending")
        stuckForceState.rejectWrite = nil
        suite.expect(stuckForceTest.restoreAutomatic() && stuckForceState.bytes["Ftst"] == [0],
                     "a later retry clears the force-test flag before reporting automatic recovery")

        for forceTest in [false, true] {
            let (owned, ownedState) = fresh()
            if forceTest { ownedState.bytes["Ftst"] = [1] }
            else { ownedState.bytes["F0md"] = [1] }
            var alreadyControlled = false
            do { _ = try owned.startCooling(level: 50) }
            catch FanControlHardwareError.alreadyControlled { alreadyControlled = true }
            catch {}
            suite.expect(alreadyControlled && ownedState.writes.isEmpty,
                         "preexisting control is rejected without writing or restoring another owner's fans")
        }

        for hasForceTest in [false, true] {
            let (fallback, fallbackState) = fresh()
            if hasForceTest { fallbackState.bytes["Ftst"] = [0] }
            var initialModes: Set<String> = ["F0md", "F1md"]
            fallbackState.rejectWrite = {
                $0.value == 1 && initialModes.remove($0.key) != nil
            }
            suite.expect((try? fallback.startCooling(level: 50))?.count == 2
                            && fallbackState.values["F0Tg"] == 3_500
                            && fallbackState.values["F1Tg"] == 3_500
                            && fallbackState.writes.contains { $0.key == "F0Tg" && $0.value == 5_800 }
                            && fallback.coolingIsIntact(),
                         "the stopped-fan fallback reaches the requested target \(hasForceTest ? "with" : "without") Ftst")
            suite.expect(fallback.restoreAutomatic() && fallbackState.automatic
                            && (!hasForceTest || fallbackState.bytes["Ftst"] == [0]),
                         "fallback restoration clears automatic mode and the optional force-test flag")
        }

        let (forcedFailure, forcedState) = fresh()
        forcedState.bytes["Ftst"] = [0]
        forcedState.rejectWrite = { $0.value == 1 }
        suite.expect(operationFails { try forcedFailure.startCooling(level: 50) }
                        && forcedState.automatic && forcedState.bytes["Ftst"] == [0],
                     "a present force-test key that rejects activation fails closed and restores")

        for value in [Double.nan, Double.infinity, -Double.infinity] {
            for key in ["F0Mn", "F1Mx"] {
                let (invalid, invalidState) = fresh()
                invalidState.values[key] = value
                let readings = try? invalid.startCooling(level: 50)
                suite.expect(readings == nil && invalidState.writes.isEmpty && invalidState.automatic,
                             "non-finite \(key) is rejected before any manual-mode or target write")
            }
        }
        let (invalidLevel, invalidLevelState) = fresh()
        suite.expect(operationFails { try invalidLevel.startCooling(level: 101) }
                        && invalidLevelState.writes.isEmpty,
                     "an invalid cooling level cannot begin a manual write")

        let (holding, holdingState) = fresh()
        suite.expect((try? holding.startCooling(level: 50)) != nil,
                     "the hold fixture starts manual control")
        holdingState.readValue = { key, _, value in key.hasSuffix("Ac") ? nil : value }
        suite.expect((try? holding.holdCooling(level: 80)) != nil
                        && holdingState.values["F0Tg"] == 4_880
                        && holdingState.values["F1Tg"] == 4_880 && holding.coolingIsIntact(),
                     "a held level is written and verified without depending on fan telemetry")

        holdingState.bytes["F0md"] = [0]
        holdingState.bytes["F1md"] = [0]
        suite.expect(!holding.coolingIsIntact() && (try? holding.holdCooling(level: 80)) != nil
                        && holdingState.bytes["F0md"] == [1] && holdingState.bytes["F1md"] == [1]
                        && holding.coolingIsIntact(),
                     "holding the same level puts back manual mode the firmware reclaimed")

        let (sensing, sensingState) = fresh()
        sensingState.modelIdentifier = "MacBookPro18,3"
        sensingState.values["TC0P"] = 45
        sensingState.values["Tg04"] = 0
        sensingState.values["Tg05"] = 9.2
        sensingState.values["Tg0C"] = 0
        sensingState.values["Tg0D"] = 9.2
        let sleeping = try? sensing.readOnlySnapshot()
        suite.expect(sleeping?.gpuPoweredDown == true
                        && sleeping?.temperatures?.contains { $0.source == .hottestGPU } == false
                        && sleeping?.temperatures?.first { $0.source == .hottestSoC }?.celsius == 45,
                     "a sleeping M1 Pro GPU remains distinct from measured GPU and SoC temperatures")
        sensingState.readValue = { key, _, value in key == "Tg05" ? nil : value }
        let failedReading = sensing.readTemperatures()
        suite.expect(!failedReading.gpuPoweredDown
                        && !failedReading.readings.contains { $0.source == .hottestGPU },
                     "a GPU sensor that fails to answer still leaves the GPU source unavailable")
        sensingState.readValue = nil
        sensingState.values["Tg05"] = 52
        let awake = try? sensing.snapshot(isCooling: true, endsAt: nil, stopReason: nil)
        suite.expect(awake?.gpuPoweredDown == false
                        && awake?.temperatures?.first { $0.source == .hottestGPU }?.celsius == 52,
                     "an active session reports the new GPU measurement as soon as the GPU wakes")

        let (alternateM1, alternateState) = fresh()
        alternateState.modelIdentifier = "MacBookPro17,1"
        alternateState.values["Tg1b"] = 0
        alternateState.values["Tg4b"] = 0
        let unavailable = alternateM1.readTemperatures()
        let gpuCurve = FanControlCurve(sensor: .hottestGPU, points: FanControlConfiguration.defaultCurve.points)
        suite.expect(!unavailable.gpuPoweredDown
                        && FanControlPolicy.curveCoolingLevel(curves: [gpuCurve], temperatures: unavailable.readings,
                                                             gpuPoweredDown: unavailable.gpuPoweredDown) == nil,
                     "zero readings on the alternate M1 layout cannot start or sustain a GPU-only curve")

        let (refused, refusedState) = fresh()
        suite.expect((try? refused.startCooling(level: 50)) != nil,
                     "the refused-hold fixture starts manual control")
        refusedState.rejectWrite = { $0.key == "F0Tg" }
        suite.expect(holdFailure(refused, level: 75) == .operationFailed && refused.coolingIsIntact(),
                     "a refused first write is retryable when both fans still hold their previous targets")
        refusedState.rejectWrite = { $0.key == "F1Tg" }
        suite.expect(holdFailure(refused, level: 75) == .unsafeControlState
                        && refusedState.values["F0Tg"] == 4_650 && refusedState.values["F1Tg"] == 3_500,
                     "updating only the first fan requires immediate automatic recovery")

        let (reclaimed, reclaimedState) = fresh()
        suite.expect((try? reclaimed.startCooling(level: 50)) != nil,
                     "the reclaimed-fan fixture starts manual control")
        reclaimedState.bytes["F0md"] = [0]
        reclaimedState.values["F0Tg"] = 0
        reclaimedState.rejectWrite = { $0.key == "F0Tg" }
        suite.expect(holdFailure(reclaimed, level: 50) == .unsafeControlState
                        && reclaimedState.bytes["F0md"] == [1] && reclaimedState.values["F0Tg"] == 0,
                     "a reclaimed fan left in manual mode at zero requires immediate automatic recovery")
        reclaimedState.bytes["F0md"] = [0]
        reclaimedState.rejectWrite = { $0.key == "F0md" }
        suite.expect(holdFailure(reclaimed, level: 50) == .unsafeControlState
                        && reclaimedState.bytes["F0md"] == [0] && reclaimedState.values["F0Tg"] == 3_500,
                     "a matching target in automatic mode cannot validate a refused hold")

        let (unverified, unverifiedState) = fresh()
        suite.expect((try? unverified.startCooling(level: 50)) != nil,
                     "the final-verification fixture starts manual control")
        unverifiedState.reads = [:]
        unverifiedState.readValue = { key, count, value in key == "F0Tg" && count > 1 ? nil : value }
        suite.expect(holdFailure(unverified, level: 75) == .unsafeControlState,
                     "an unreadable target after the writes requires immediate automatic recovery")
    }
}
