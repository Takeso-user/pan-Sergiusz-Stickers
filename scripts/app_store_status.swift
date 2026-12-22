#!/usr/bin/env swift
import Foundation
import CryptoKit

// MARK: - Helpers

func base64url(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .trimmingCharacters(in: CharacterSet(charactersIn: "="))
}

func generateJWT(keyId: String, issuerId: String, pem: String) throws -> String {
    let privateKey = try P256.Signing.PrivateKey(pemRepresentation: pem)
    let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyId, "typ": "JWT"])
    let now = Int(Date().timeIntervalSince1970)
    let payload = try JSONSerialization.data(withJSONObject: [
        "iss": issuerId,
        "iat": now,
        "exp": now + 1200,
        "aud": "appstoreconnect-v1"
    ])
    let signingInput = "\(base64url(header)).\(base64url(payload))"
    let signature = try privateKey.signature(for: Data(signingInput.utf8))
    return "\(signingInput).\(base64url(signature.rawRepresentation))"
}

func ascRequest(path: String, method: String = "GET", body: [String: Any]? = nil, token: String) -> (Int, [String: Any]?) {
    guard let url = URL(string: "https://api.appstoreconnect.apple.com\(path)") else {
        return (0, nil)
    }
    var req = URLRequest(url: url)
    req.httpMethod = method
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let body = body {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    }
    let sem = DispatchSemaphore(value: 0)
    var status = 0
    var parsed: [String: Any]?
    URLSession.shared.dataTask(with: req) { data, resp, _ in
        if let http = resp as? HTTPURLResponse { status = http.statusCode }
        if let data = data {
            parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        sem.signal()
    }.resume()
    sem.wait()
    return (status, parsed)
}

// MARK: - Config

let env = ProcessInfo.processInfo.environment
let keyId = env["APPLE_KEY_ID"] ?? "XFFL8G5R5T"
let issuerId = env["APPLE_ISSUER_ID"] ?? "da827854-990e-48b1-b23c-e0afb4693929"
let bundleId = env["APPLE_BUNDLE_ID"] ?? "pl.sergiuszmalcew.pansergiusz"
let extBundleId = "\(bundleId).StickersExtension"
let registerBundleIds = CommandLine.arguments.contains("--register-bundle-ids")

var pem: String? = env["APPLE_PRIVATE_KEY"]
if pem == nil || pem?.isEmpty == true {
    let candidates = [
        env["APPLE_PRIVATE_KEY_PATH"],
        "./AuthKey_\(keyId).p8",
        "./scripts/AuthKey_\(keyId).p8",
        NSString(string: "~/.appstoreconnect/private_keys/AuthKey_\(keyId).p8").expandingTildeInPath
    ].compactMap { $0 }
    for path in candidates {
        if let content = try? String(contentsOfFile: path, encoding: .utf8), content.contains("BEGIN PRIVATE KEY") {
            pem = content
            break
        }
    }
}

guard let pemString = pem, !pemString.isEmpty else {
    print("❌ App Store Connect API private key (AuthKey_\(keyId).p8) not found.")
    print("   Expected at ~/.appstoreconnect/private_keys/AuthKey_\(keyId).p8")
    exit(1)
}

let token = try generateJWT(keyId: keyId, issuerId: issuerId, pem: pemString)

print("===================================================")
print("📱 pan Sergiusz — App Store Connect Live Status")
print("===================================================")
print("Bundle ID:   \(bundleId)")
print("Extension:   \(extBundleId)")
print("API Key ID:  \(keyId)")
print("")

// 1. Bundle IDs
print("▸ Registered Bundle IDs")
for (label, bid, defaultName) in [
    ("App", bundleId, "pan Sergiusz"),
    ("Extension", extBundleId, "pan Sergiusz Stickers Extension")
] {
    let (status, json) = ascRequest(path: "/v1/bundleIds?filter[identifier]=\(bid)", token: token)
    let items = (json?["data"] as? [[String: Any]]) ?? []
    if status == 200,
       let exact = items.first(where: { (($0["attributes"] as? [String: Any])?["identifier"] as? String) == bid }),
       let attrs = exact["attributes"] as? [String: Any] {
        let id = exact["id"] as? String ?? "?"
        let name = attrs["name"] as? String ?? ""
        print("  ✓ \(label): \(bid) (id: \(id), name: \"\(name)\")")
    } else if registerBundleIds {
        let payload: [String: Any] = [
            "data": [
                "type": "bundleIds",
                "attributes": [
                    "identifier": bid,
                    "name": defaultName,
                    "platform": "IOS"
                ]
            ]
        ]
        let (cStatus, cJson) = ascRequest(path: "/v1/bundleIds", method: "POST", body: payload, token: token)
        if cStatus == 201, let data = cJson?["data"] as? [String: Any], let id = data["id"] as? String {
            print("  ✅ Created \(label): \(bid) (id: \(id))")
        } else {
            let errs = (cJson?["errors"] as? [[String: Any]])?.compactMap { $0["detail"] as? String }.joined(separator: "; ") ?? "HTTP \(cStatus)"
            print("  ✗ Failed to register \(label): \(bid) — \(errs)")
        }
    } else {
        print("  ⚠ \(label): \(bid) — not registered yet (run with --register-bundle-ids or archive with -allowProvisioningUpdates)")
    }
}

print("")

// 2. App Record
print("▸ App Store Connect App Record")
let (appStatus, appJson) = ascRequest(path: "/v1/apps?filter[bundleId]=\(bundleId)", token: token)
guard appStatus == 200 else {
    let errs = (appJson?["errors"] as? [[String: Any]])?.compactMap { $0["detail"] as? String }.joined(separator: "; ") ?? "HTTP \(appStatus)"
    print("  ✗ Failed to query apps: \(errs)")
    exit(1)
}

let apps = (appJson?["data"] as? [[String: Any]]) ?? []
guard let app = apps.first, let appId = app["id"] as? String, let appAttrs = app["attributes"] as? [String: Any] else {
    print("  ⚠ App record NOT created yet in App Store Connect.")
    print("  → Apple API cannot create new apps directly; create it once in the browser:")
    print("    1. Open https://appstoreconnect.apple.com/apps")
    print("    2. Click '+' → New App")
    print("    3. Platform: iOS | Name: pan Sergiusz | Primary Language: English (U.S.)")
    print("    4. Bundle ID: \(bundleId) | SKU: pan-sergiusz")
    print("  Then run '🚀 Publish: TestFlight (Upload Current Build)' from Run & Debug!")
    exit(0)
}

print("  ✓ Name:      \(appAttrs["name"] as? String ?? "?")")
print("  ✓ App ID:    \(appId)")
print("  ✓ SKU:       \(appAttrs["sku"] as? String ?? "?")")
print("  ✓ Locale:    \(appAttrs["primaryLocale"] as? String ?? "?")")
print("")

// 3. App Store Versions
print("▸ App Store Versions")
let (verStatus, verJson) = ascRequest(path: "/v1/apps/\(appId)/appStoreVersions?limit=5", token: token)
let versions = (verJson?["data"] as? [[String: Any]]) ?? []
if verStatus == 200 && !versions.isEmpty {
    for v in versions {
        let a = v["attributes"] as? [String: Any] ?? [:]
        let vs = a["versionString"] as? String ?? "?"
        let state = a["appStoreState"] as? String ?? "?"
        let releaseType = a["releaseType"] as? String ?? "?"
        print("  • v\(vs) — state: \(state) (releaseType: \(releaseType))")
    }
} else {
    print("  (no App Store versions yet)")
}
print("")

// 4. Recent TestFlight Builds
print("▸ Latest TestFlight Builds")
let (bStatus, bJson) = ascRequest(path: "/v1/builds?filter[app]=\(appId)&sort=-uploadedDate&limit=5", token: token)
let builds = (bJson?["data"] as? [[String: Any]]) ?? []
if bStatus == 200 && !builds.isEmpty {
    for b in builds {
        let a = b["attributes"] as? [String: Any] ?? [:]
        let ver = a["version"] as? String ?? "?"
        let state = a["processingState"] as? String ?? "?"
        let uploaded = a["uploadedDate"] as? String ?? "?"
        let expired = (a["expired"] as? Bool == true) ? " [EXPIRED]" : ""
        print("  • Build \(ver) — \(state)\(expired) (uploaded: \(uploaded))")
    }
} else {
    print("  (no builds uploaded yet)")
}
