// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import Security
import CryptoKit

enum FanControlIdentifiers {
    static let teamID = "3D485NHW29"

    #if VORSSAINT_DEVELOPMENT
    static let appBundleID = "com.vorssaint.utils.dev"
    #else
    static let appBundleID = "com.vorssaint.utils"
    #endif

    static let helperID = "\(appBundleID).fan-control"
    static let plistName = "\(helperID).plist"
    /// Present while the helper holds the fans or still owes them back.
    static let sessionMarkerPath = "/var/run/vorssaint-fan-control.active"

    /// Only a build without Developer ID may replace a helper it cannot
    /// reserve. Official releases always need the helper's own reservation.
    static var allowsUnreservedRepair: Bool {
        #if VORSSAINT_DEVELOPMENT || VORSSAINT_LOCAL_SIGNING
        return true
        #else
        return false
        #endif
    }

    static var appCodeRequirement: String { peerRequirement(identifier: appBundleID) }
    static var helperCodeRequirement: String { peerRequirement(identifier: helperID) }

    /// The requirement each side of the XPC connection places on the other.
    ///
    /// The policy is fixed at compile time. A Developer ID build (the official
    /// release) uses only the Apple-anchored Vorssaint team requirement,
    /// exactly as before. The Developer build and any build signed with a
    /// local identity (build.sh passes VORSSAINT_LOCAL_SIGNING when no
    /// Developer ID is installed) require the peer to carry the very leaf
    /// certificate this process is signed with. App and helper are signed
    /// together, so they match; another certificate or an ad-hoc signature
    /// does not. Without a leaf (ad-hoc) the hash is impossible and every
    /// connection is refused.
    static func peerRequirement(identifier: String) -> String {
        #if VORSSAINT_DEVELOPMENT || VORSSAINT_LOCAL_SIGNING
        return localRequirement(identifier: identifier, leafSHA1: currentSigner?.leafSHA1)
        #else
        return officialRequirement(identifier: identifier)
        #endif
    }

    static func officialRequirement(identifier: String) -> String {
        "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\" and identifier \"\(identifier)\""
    }

    static func localRequirement(identifier: String, leafSHA1: String?) -> String {
        let valid = leafSHA1.map { $0.count == 40 && $0.allSatisfy(\.isHexDigit) } == true
        let hash = valid ? leafSHA1! : String(repeating: "0", count: 40)
        return "identifier \"\(identifier)\" and certificate leaf = H\"\(hash)\""
    }

    struct Signer: Equatable {
        let leafSHA1: String?
    }

    static let currentSigner: Signer? = {
        var dynamicCode: SecCode?
        guard SecCodeCopySelf([], &dynamicCode) == errSecSuccess,
              let selfCode = dynamicCode else {
            return nil
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess,
              let staticSelfCode = staticCode else {
            return nil
        }

        var signingInfo: CFDictionary?
        guard SecCodeCopySigningInformation(staticSelfCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInfo) == errSecSuccess,
              let info = signingInfo as? [String: Any] else {
            return nil
        }

        guard let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else {
            return Signer(leafSHA1: nil)
        }

        let data = SecCertificateCopyData(leaf) as Data
        let digest = Insecure.SHA1.hash(data: data)
        return Signer(leafSHA1: digest.map { String(format: "%02x", $0) }.joined())
    }()
}

@objc protocol FanControlXPCProtocol {
    func status(withReply reply: @escaping (Data) -> Void)
    func startMaximumCooling(withReply reply: @escaping (Data) -> Void)
    func applyConfiguration(_ configuration: Data, withReply reply: @escaping (Data) -> Void)
    func heartbeat(withReply reply: @escaping (Data) -> Void)
    func restoreAutomatic(withReply reply: @escaping (Data) -> Void)
    func restoreOwnedControl(withReply reply: @escaping (Data) -> Void)
    func prepareForUnregister(withReply reply: @escaping (Data) -> Void)
}

enum FanControlIPC {
    static func encode(_ response: FanControlResponse) -> Data {
        // Every value in this closed response model is JSON encodable. Keeping
        // one deterministic fallback avoids ever violating the XPC reply shape.
        (try? JSONEncoder().encode(response))
            ?? Data(#"{"succeeded":false,"snapshot":{"fans":[],"isCooling":false},"error":"controlFailed"}"#.utf8)
    }

    static func decode(_ data: Data) -> FanControlResponse? {
        try? JSONDecoder().decode(FanControlResponse.self, from: data)
    }

    static func encode(_ configuration: FanControlConfiguration) -> Data? {
        try? JSONEncoder().encode(configuration)
    }

    static func decodeConfiguration(_ data: Data) -> FanControlConfiguration? {
        guard let configuration = try? JSONDecoder().decode(FanControlConfiguration.self,
                                                              from: data),
              FanControlPolicy.validConfiguration(configuration) else { return nil }
        return configuration
    }
}
