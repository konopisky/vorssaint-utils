// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The production identifiers are generated inside this namespace. The test
/// runner defines neither VORSSAINT_DEVELOPMENT nor VORSSAINT_LOCAL_SIGNING,
/// so it compiles the official release policy.
enum FanControlIdentifiersContract {
    static func run(_ suite: TestSuite) {
        let official = #"anchor apple generic and certificate leaf[subject.OU] = "3D485NHW29" and identifier "com.vorssaint.utils""#
        suite.expect(FanControlIdentifiers.officialRequirement(identifier: "com.vorssaint.utils") == official
                        && FanControlIdentifiers.peerRequirement(identifier: "com.vorssaint.utils") == official,
                     "the official release keeps only the Apple-anchored team requirement, with no leaf fallback")

        suite.expect(FanControlIdentifiers.localRequirement(identifier: "com.vorssaint.utils.fan-control",
                                                            leafSHA1: "480f6a89dc5644c40ddbb4f6ade8760bd4f45ac5")
                        == #"identifier "com.vorssaint.utils.fan-control" and certificate leaf = H"480f6a89dc5644c40ddbb4f6ade8760bd4f45ac5""#,
                     "a locally signed build pins the peer to its own leaf certificate")

        let zeros = #"identifier "com.vorssaint.utils" and certificate leaf = H"0000000000000000000000000000000000000000""#
        suite.expect(["", "xyz", "480f6a89", String(repeating: "g", count: 40), "480f6a89dc5644c40ddbb4f6ade8760bd4f45ac5\" or anchor apple"]
                        .allSatisfy { FanControlIdentifiers.localRequirement(identifier: "com.vorssaint.utils", leafSHA1: $0) == zeros }
                        && FanControlIdentifiers.localRequirement(identifier: "com.vorssaint.utils", leafSHA1: nil) == zeros,
                     "an ad-hoc, unreadable or malformed leaf yields a requirement no peer can satisfy")
        suite.expect(FanControlIdentifiers.helperID == FanControlIdentifiers.appBundleID + ".fan-control"
                        && FanControlIdentifiers.plistName == FanControlIdentifiers.helperID + ".plist",
                     "the helper's launchd label and plist follow the app's bundle identifier")
    }
}
