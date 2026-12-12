// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// CPU and GPU power from the supply rails (SMC PC0R / PG0R): which raw
/// readings count, how their graphs scale, and how the new rows and menu bar
/// metrics join settings a user already has.
enum PowerRailTests {
    static func run(_ suite: TestSuite) {
        // MARK: Readings

        // The values from the read-only SMC dump the mapping was checked on.
        suite.expect(MetricFormat.railPowerWatts(29.251) == 29.251, "a CPU rail reading passes through unchanged")
        suite.expect(MetricFormat.railPowerWatts(18.824) == 18.824, "a GPU rail reading passes through unchanged")
        suite.expect(MetricFormat.railPowerWatts(0) == 0,
                     "0 W is a real reading: a switched-off discrete GPU draws nothing")
        suite.expect(MetricFormat.railPowerWatts(nil) == nil, "an unread rail stays nil, never 0 W")
        suite.expect(MetricFormat.railPowerWatts(-0.5) == nil, "a negative rail reading is no reading")
        suite.expect(MetricFormat.railPowerWatts(.nan) == nil, "a NaN rail reading is no reading")
        suite.expect(MetricFormat.railPowerWatts(.infinity) == nil, "an infinite rail reading is no reading")
        suite.expect(MetricFormat.railPowerWatts(MetricFormat.maximumRailPowerWatts) == nil
                     && MetricFormat.railPowerWatts(12_000) == nil,
                     "an implausibly large rail reading is no reading")
        suite.expect(MetricFormat.railPowerWatts(499.9) == 499.9, "a large but plausible rail reading stays")

        // MARK: Eligibility

        suite.expect(MetricFormat.railPowerMappingVerified(model: "MacBookPro16,1", isIntel: true),
                     "the verified Intel MacBook Pro reads its CPU and GPU rails")
        suite.expect(!MetricFormat.railPowerMappingVerified(model: "MacBookPro16,2", isIntel: true)
                     && !MetricFormat.railPowerMappingVerified(model: "MacBookPro15,1", isIntel: true),
                     "another Intel Mac does not guess the rail mapping")
        suite.expect(!MetricFormat.railPowerMappingVerified(model: "MacBookPro16,1", isIntel: false),
                     "an arm64 build never reads the Intel rail mapping")
        suite.expect(!MetricFormat.railPowerMappingVerified(model: "Mac15,11", isIntel: true),
                     "an Intel build under Rosetta on Apple silicon stays without rails")
        suite.expect(!MetricFormat.railPowerMappingVerified(model: nil, isIntel: true),
                     "an unknown model reads no rails")

        // MARK: History

        // Only valid readings reach the history, exactly as SystemMonitor
        // pushes them: a missed read leaves no 0 W in the graph.
        var history = MetricHistory(capacity: 4)
        for raw in [12.0, nil, 0, -1, .nan, 30] as [Double?] {
            if let watts = MetricFormat.railPowerWatts(raw) { history.push(watts) }
        }
        suite.expect(history.values == [12, 0, 30],
                     "rail history keeps real readings including 0 W and skips missing or invalid ones")
        suite.expect(history.publishedValues(whileVisible: false).isEmpty
                     && history.publishedValues(whileVisible: true) == [12, 0, 30],
                     "rail history publishes like the other graphs, only while a graph is visible")

        suite.expect(MetricFormat.railPowerGraphCeiling([]) == 5
                     && MetricFormat.railPowerGraphCeiling([0, 0.3]) == 5,
                     "an idle rail graph keeps a 5 W floor so noise does not fill it")
        suite.expect(MetricFormat.railPowerGraphCeiling([18.824]) == 20
                     && MetricFormat.railPowerGraphCeiling([29.251]) == 50
                     && MetricFormat.railPowerGraphCeiling([61]) == 100,
                     "a rail graph scales to a round number of watts above its peak")

        // MARK: Settings

        let registered = Defaults.registeredDefaults
        suite.expect(registered[DefaultsKey.menuBarCPUPower] as? Bool == false
                     && registered[DefaultsKey.menuBarGPUPower] as? Bool == false,
                     "CPU and GPU power are not pinned to the menu bar by default")
        suite.expect(registered[DefaultsKey.monitorPwrCPU] as? Bool == true
                     && registered[DefaultsKey.monitorPwrGPU] as? Bool == true
                     && registered[DefaultsKey.monitorGraphCPUPower] as? Bool == true
                     && registered[DefaultsKey.monitorGraphGPUPower] as? Bool == true,
                     "CPU and GPU power rows and their graphs show by default where the rail exists")
        let defaultOrder = Defaults.defaultMenuBarMetricOrder
        if let power = defaultOrder.firstIndex(of: "power") {
            suite.expect(Array(defaultOrder.dropFirst(power).prefix(3)) == ["power", "cpuPower", "gpuPower"],
                         "CPU and GPU power follow total power in the default menu bar order")
        } else {
            suite.expect(false, "the default menu bar order lists power")
        }
        suite.expect(Defaults.sanitizedMenuBarMetricOrder("gpuPower,cpu,cpuPower").prefix(3)
                     == ["gpuPower", "cpu", "cpuPower"],
                     "a saved order keeps where the user put CPU and GPU power")

        suite.expect(Defaults.orderWithRailPower("charge,system,adapter,battery", after: "system")
                     == ["charge", "system", "cpuPower", "gpuPower", "adapter", "battery"],
                     "an arranged Power card gets CPU and GPU right under System")
        suite.expect(Defaults.orderWithRailPower("system,gpuPower,adapter,cpuPower", after: "system")
                     == ["system", "gpuPower", "adapter", "cpuPower"],
                     "rows the user already placed are not moved again")
        suite.expect(Defaults.orderWithRailPower("system,gpuPower,adapter", after: "system")
                     == ["system", "cpuPower", "gpuPower", "adapter"],
                     "only the missing rail joins under the anchor")
        suite.expect(Defaults.orderWithRailPower("adapter,battery", after: "system")
                     == ["adapter", "battery", "cpuPower", "gpuPower"],
                     "without its anchor the new rows go to the end")

        let domain = "com.vorssaint.tests.power-rails"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        Defaults.migrateRailPowerOrders(in: defaults)
        suite.expect(defaults.object(forKey: DefaultsKey.panelPowerOrder) == nil
                     && defaults.object(forKey: DefaultsKey.menuBarMetricOrder) == nil,
                     "a fresh install gets no stored order from the migration")
        defaults.set("system,adapter", forKey: DefaultsKey.panelPowerOrder)
        defaults.set("cpu,power,fanSpeed", forKey: DefaultsKey.menuBarMetricOrder)
        Defaults.migrateRailPowerOrders(in: defaults)
        Defaults.migrateRailPowerOrders(in: defaults)
        suite.expect(defaults.string(forKey: DefaultsKey.panelPowerOrder) == "system,cpuPower,gpuPower,adapter",
                     "the Power card migration places the rails once, under System")
        suite.expect(defaults.string(forKey: DefaultsKey.menuBarMetricOrder) == "cpu,power,cpuPower,gpuPower,fanSpeed",
                     "the menu bar migration places the rails once, after total power")

        // MARK: Wording

        for language in AppLanguage.allCases {
            let strings = FeatureStrings.powerRails(language)
            let values = [strings.cpuPower, strings.gpuPower, strings.railCaption, strings.railNote]
            suite.expect(values.allSatisfy { !$0.isEmpty && !$0.contains("\u{2014}") }
                         && strings.cpuPower != strings.gpuPower,
                         "CPU and GPU power are labeled apart and without em-dashes (\(language.rawValue))")
            suite.expect(strings.railNote.count > strings.railCaption.count,
                         "the rail note explains more than the caption (\(language.rawValue))")
        }
        suite.expect(FeatureStrings.powerRails(.enUS).railNote.contains("not the chip"),
                     "the explanation says a rail is not the chip's exact draw")
    }
}
