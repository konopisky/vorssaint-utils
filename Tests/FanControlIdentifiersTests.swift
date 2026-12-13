// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The production identifiers are generated inside this namespace, built
/// without VORSSAINT_DEVELOPMENT, so the release requirements are checked.
enum FanControlIdentifiersContract {
    static func run(_ suite: TestSuite) {
        let team = FanControlIdentifiers.Signer(teamID: FanControlIdentifiers.teamID,
                                                leafSHA1: "1111111111111111111111111111111111111111")
        suite.expect(FanControlIdentifiers.peerRequirement(identifier: "com.vorssaint.utils", signer: team)
                        == #"anchor apple generic and certificate leaf[subject.OU] = "3D485NHW29" and identifier "com.vorssaint.utils""#,
                     "a release signed by the Vorssaint team keeps the Apple-anchored team requirement")

        let local = FanControlIdentifiers.Signer(teamID: nil,
                                                 leafSHA1: "480f6a89dc5644c40ddbb4f6ade8760bd4f45ac5")
        suite.expect(FanControlIdentifiers.peerRequirement(identifier: "com.vorssaint.utils.fan-control", signer: local)
                        == #"identifier "com.vorssaint.utils.fan-control" and certificate leaf = H"480f6a89dc5644c40ddbb4f6ade8760bd4f45ac5""#,
                     "a locally signed release requires the peer to carry its own leaf certificate")

        let otherTeam = FanControlIdentifiers.Signer(teamID: "QCTKU9PY2T",
                                                     leafSHA1: "2222222222222222222222222222222222222222")
        suite.expect(FanControlIdentifiers.peerRequirement(identifier: "com.vorssaint.utils", signer: otherTeam)
                        .hasSuffix(#"certificate leaf = H"2222222222222222222222222222222222222222""#),
                     "another team's signature is pinned to its leaf, never trusted as the Vorssaint team")

        let zeros = #"identifier "com.vorssaint.utils" and certificate leaf = H"0000000000000000000000000000000000000000""#
        suite.expect(FanControlIdentifiers.peerRequirement(identifier: "com.vorssaint.utils", signer: nil) == zeros
                        && FanControlIdentifiers.peerRequirement(
                            identifier: "com.vorssaint.utils",
                            signer: .init(teamID: nil, leafSHA1: nil)) == zeros,
                     "an ad-hoc or unreadable signature yields a requirement no peer can satisfy")
        suite.expect(FanControlIdentifiers.helperID == FanControlIdentifiers.appBundleID + ".fan-control"
                        && FanControlIdentifiers.plistName == FanControlIdentifiers.helperID + ".plist",
                     "the helper's launchd label and plist follow the app's bundle identifier")
    }
}
