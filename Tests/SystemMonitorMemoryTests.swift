// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation

/// Runs the production memory stabilization against scripted kernel reads:
/// the usage reading may be held over a few failed samples, the pressure
/// percentage never outlives a failed sysctl.
enum SystemMonitorMemoryTests {
    typealias Usage = (used: UInt64, appUsed: UInt64, total: UInt64, compressed: UInt64, cached: UInt64, swapUsed: UInt64?)

    enum Script {
        static var usage: Usage?
        static var level: Int32 = 1
        static var fraction: Double?
    }

    enum SystemInfo {
        static func memoryUsage() -> Usage? { Script.usage }
    }

    class Fixture {
        var memoryCache: Monitor.CachedMemoryReading?
        class func readMemoryPressure() -> MemoryPressure { MemoryPressure(kernelLevel: Script.level) }
        class func readMemoryPressureFraction() -> Double? { Script.fraction }
    }

    static func run(_ suite: TestSuite) {
        defer { Script.usage = nil; Script.level = 1; Script.fraction = nil }
        let monitor = Monitor()
        let usage: Usage = (30, 10, 40, 2, 5, 1)

        Script.usage = usage
        Script.level = 1
        Script.fraction = 0.42
        let fresh = monitor.stabilizedMemoryReading(now: 0)
        suite.expect(fresh?.isFresh == true && fresh?.0.pressureFraction == 0.42 && fresh?.0.pressure == .normal,
                     "a fresh memory read carries the kernel's pressure percentage")

        Script.fraction = nil
        let freshWithoutPressure = monitor.stabilizedMemoryReading(now: 2)
        suite.expect(freshWithoutPressure?.isFresh == true && freshWithoutPressure?.0.pressureFraction == nil,
                     "a failed pressure sysctl next to a fresh usage read is no pressure reading")

        Script.fraction = 0.5
        _ = monitor.stabilizedMemoryReading(now: 4)
        Script.usage = nil
        Script.fraction = 0.55
        let heldUpdated = monitor.stabilizedMemoryReading(now: 6)
        suite.expect(heldUpdated?.isFresh == false && heldUpdated?.0.used == 30 && heldUpdated?.0.pressureFraction == 0.55,
                     "a held usage reading takes the fresh pressure percentage")

        Script.fraction = nil
        let heldLost = monitor.stabilizedMemoryReading(now: 8)
        suite.expect(heldLost?.isFresh == false && heldLost?.0.used == 30 && heldLost?.0.pressureFraction == nil,
                     "when usage and the pressure sysctl fail together, the old percentage is dropped, not held")

        Script.usage = usage
        Script.level = 0
        Script.fraction = 0.6
        let unknownLevel = monitor.stabilizedMemoryReading(now: 10)
        suite.expect(unknownLevel?.0.pressure == .normal && unknownLevel?.0.pressureFraction == 0.6,
                     "an unreadable level keeps the last kernel verdict while the percentage stays fresh")
    }
}
