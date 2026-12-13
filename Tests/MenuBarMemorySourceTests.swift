// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// The menu bar RAM reading measures usage by default and the kernel's memory
/// pressure on request. Runs the production memory branch with isolated
/// preferences; no status item or sysctl is touched.
enum MenuBarMemorySourceTests {
    enum ReviewDefaults { static var current: UserDefaults! }
    enum MenuBarMetric { case memory }
    struct SystemSnapshot {
        var memoryUsed: UInt64?
        var memoryAppUsed: UInt64?
        var memoryTotal: UInt64?
        var memoryPressure: MemoryPressure = .unknown
        var memoryPressureFraction: Double?
        var memoryHistory: [Double] = []
        var memoryAppHistory: [Double] = []
    }
    enum Renderer {
        typealias MenuBarSegment = MenuBarMemorySourceTests.MenuBarSegment
        typealias MenuBarBlockStyle = MenuBarMemorySourceTests.MenuBarBlockStyle
        typealias SystemSnapshot = MenuBarMemorySourceTests.SystemSnapshot
        typealias MenuBarMetric = MenuBarMemorySourceTests.MenuBarMetric
        typealias MemoryPressure = MenuBarMemorySourceTests.MemoryPressure
        typealias ReviewDefaults = MenuBarMemorySourceTests.ReviewDefaults
        typealias MenuBarMetricAppearance = MenuBarMemorySourceTests.MenuBarMetricAppearance
        typealias MemoryMenuBarStyle = MenuBarMemorySourceTests.MemoryMenuBarStyle
        typealias MonitorMemoryMetric = MenuBarMemorySourceTests.MonitorMemoryMetric
        static func blockJoined(_ groups: [[MenuBarSegment]], style: MenuBarBlockStyle) -> [MenuBarSegment] {
            groups.flatMap { $0 }
        }
    }

    /// What one RAM block shows, flattened for comparison.
    struct Shown: Equatable {
        var label: String
        var value: String?
        var fraction: Double??
        var dot: MemoryPressure?
        var level: MenuBarUsageBarSupport.Level?
    }

    static func run(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.menu-bar-memory-source"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        ReviewDefaults.current = defaults
        defer {
            defaults.removePersistentDomain(forName: domain)
            ReviewDefaults.current = nil
        }
        kernelReadings(suite)
        settings(suite, defaults: defaults)
        segments(suite, defaults: defaults)
    }

    private static func shown(_ snapshot: SystemSnapshot) -> Shown? {
        let segments = Renderer.blockSegments(for: snapshot, metrics: [.memory], style: .dense)
        guard segments.count == 1 else { return nil }
        switch segments[0] {
        case let .metricBlock(label, value, _, _, pressure, _):
            return Shown(label: label, value: value, fraction: nil, dot: pressure, level: nil)
        case let .usageBarBlock(label, fraction, _, pressure, level):
            return Shown(label: label, value: nil, fraction: .some(fraction), dot: pressure, level: level)
        default:
            return nil
        }
    }

    private static func snapshot(pressure: MemoryPressure = .normal,
                                 fraction: Double? = 0.42) -> SystemSnapshot {
        SystemSnapshot(memoryUsed: 30, memoryAppUsed: 10, memoryTotal: 40,
                       memoryPressure: pressure, memoryPressureFraction: fraction)
    }

    // MARK: Kernel reading

    private static func kernelReadings(_ suite: TestSuite) {
        // Ares, 12. 12. 2026: 58 at rest, 24 under memory_pressure load.
        suite.expect(MetricFormat.memoryPressureFraction(availablePercent: 58) == 0.42,
                     "58 % available before pressure reads as 42 % pressure")
        suite.expect(MetricFormat.memoryPressureFraction(availablePercent: 24) == 0.76,
                     "the loaded reading from Ares maps to 76 % pressure")
        suite.expect(MetricFormat.memoryPressureFraction(availablePercent: 100) == 0
                     && MetricFormat.memoryPressureFraction(availablePercent: 0) == 1,
                     "the bounds are real readings")
        suite.expect(MetricFormat.memoryPressureFraction(availablePercent: -1) == nil
                     && MetricFormat.memoryPressureFraction(availablePercent: 101) == nil,
                     "a value outside 0...100 is no reading, never a clamped 0 or 100")
        suite.expect(MetricFormat.menuBarMemoryPressurePercent(0.42) == "42%",
                     "the pressure value is a rounded percentage")
        suite.expect(MetricFormat.menuBarMemoryPressurePercent(nil) == "--%"
                     && MetricFormat.menuBarMemoryPressurePercent(.nan) == "--%",
                     "a missing pressure keeps its slot as --%, not 0%")

        suite.expect(MemoryPressure(kernelLevel: 1).usageBarLevel == .normal
                     && MemoryPressure(kernelLevel: 2).usageBarLevel == .elevated
                     && MemoryPressure(kernelLevel: 4).usageBarLevel == .critical,
                     "the kernel's normal, warning and critical pick the gauge's three colors")
        suite.expect(MemoryPressure(kernelLevel: 0).usageBarLevel == .neutral,
                     "an unknown kernel level is neutral, never a threshold verdict")
        let defaults = UserDefaults.standard
        suite.expect(MenuBarUsageBarSupport.currentColorHex(for: .neutral, defaults: defaults)
                     == MenuBarUsageBarSupport.neutralColor,
                     "the neutral gauge color is fixed gray, not a user threshold color")
        suite.expect(MenuBarUsageBarSupport.level(for: 1) != .neutral && MenuBarUsageBarSupport.level(for: 0) != .neutral,
                     "the usage thresholds never pick the neutral color")
    }

    // MARK: Settings

    private static func settings(_ suite: TestSuite, defaults: UserDefaults) {
        suite.expect(Defaults.registeredDefaults[DefaultsKey.menuBarMemorySource] as? String == "usage",
                     "the RAM reading measures usage by default")
        suite.expect(MemoryMenuBarSource.current(in: defaults) == .usage,
                     "with nothing saved the RAM reading measures usage")
        defaults.set("pressure", forKey: DefaultsKey.menuBarMemorySource)
        suite.expect(MemoryMenuBarSource.current(in: defaults) == .pressure, "the pressure choice is kept")
        defaults.set("swap", forKey: DefaultsKey.menuBarMemorySource)
        suite.expect(MemoryMenuBarSource.current(in: defaults) == .usage,
                     "an unknown saved source falls back to usage")
        suite.expect(MemoryMenuBarSource.usage.label != MemoryMenuBarSource.pressure.label,
                     "the two sources never share a label")
        defaults.removeObject(forKey: DefaultsKey.menuBarMemorySource)
    }

    // MARK: Menu bar segments

    private static func segments(_ suite: TestSuite, defaults: UserDefaults) {
        for appearance in ["values", "bars"] {
            defaults.set(appearance, forKey: DefaultsKey.menuBarMetricAppearance)
            defaults.removeObject(forKey: DefaultsKey.menuBarMemorySource)
            let usage = shown(snapshot())
            suite.expect(usage?.label == "RAM" && usage?.dot == nil,
                         "\(appearance): the default RAM block is unchanged, without a dot")
            if appearance == "values" {
                suite.expect(usage?.value == "75%", "values: usage shows the share of RAM in use")
            } else {
                suite.expect(usage?.fraction == .some(0.75) && usage?.level == nil,
                             "bars: usage fills by RAM in use and keeps the threshold colors")
            }

            defaults.set("pressure", forKey: DefaultsKey.menuBarMemorySource)
            for (pressure, level): (MemoryPressure, MenuBarUsageBarSupport.Level) in
                    [(.normal, .normal), (.warning, .elevated), (.critical, .critical)] {
                let reading = shown(snapshot(pressure: pressure))
                if appearance == "values" {
                    suite.expect(reading == Shown(label: "PRS", value: "42%", fraction: nil, dot: pressure, level: nil),
                                 "values: pressure shows its percentage with the kernel's \(pressure) dot")
                } else {
                    suite.expect(reading == Shown(label: "PRS", value: nil, fraction: .some(0.42), dot: nil, level: level),
                                 "bars: pressure fills by the kernel value and colors by its \(pressure) level")
                }
            }
            // The dot choice belongs to usage and does not leak into pressure.
            defaults.set("percent", forKey: DefaultsKey.menuBarMemoryStyle)
            let withoutDotChoice = shown(snapshot(pressure: .warning))
            suite.expect(withoutDotChoice?.label == "PRS"
                         && (appearance == "values" ? withoutDotChoice?.dot == .warning : withoutDotChoice?.dot == nil),
                         "\(appearance): pressure ignores the usage dot setting")
            defaults.removeObject(forKey: DefaultsKey.menuBarMemoryStyle)

            // 95 % pressure would cross the usage thresholds, but without a
            // kernel level the gauge must not turn yellow or red.
            let unknown = shown(snapshot(pressure: .unknown, fraction: 0.95))
            if appearance == "values" {
                suite.expect(unknown?.value == "95%" && unknown?.dot == .unknown,
                             "values: pressure without a kernel level shows a gray dot")
            } else {
                suite.expect(unknown?.fraction == .some(0.95) && unknown?.level == .neutral,
                             "bars: pressure without a kernel level fills neutral, not by usage thresholds")
            }

            let missing = shown(snapshot(pressure: .normal, fraction: nil))
            if appearance == "values" {
                suite.expect(missing?.label == "PRS" && missing?.value == "--%",
                             "values: a missing pressure keeps its slot as --%")
            } else {
                suite.expect(missing?.label == "PRS" && missing?.fraction == .some(nil),
                             "bars: a missing pressure draws an empty gauge, not 0 %")
            }
        }
        defaults.removeObject(forKey: DefaultsKey.menuBarMetricAppearance)
        defaults.removeObject(forKey: DefaultsKey.menuBarMemorySource)
    }
}
