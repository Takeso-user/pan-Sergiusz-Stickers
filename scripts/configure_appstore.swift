#!/usr/bin/env swift
import Foundation
import CryptoKit

func base64url(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .trimmingCharacters(in: CharacterSet(charactersIn: "="))
}

func md5Hex(_ data: Data) -> String {
    Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func asc(_ method: String, _ path: String, body: [String: Any]? = nil, token: String) -> (Int, [String: Any]?, String) {
    let urlString = path.hasPrefix("http") ? path : "https://api.appstoreconnect.apple.com\(path)"
    var req = URLRequest(url: URL(string: urlString)!)
    req.httpMethod = method
    req.timeoutInterval = 45
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let body = body {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    }
    var st = 0
    var json: [String: Any]?
    var raw = ""
    let sem = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { d, r, e in
        defer { sem.signal() }
        if let e = e { raw = e.localizedDescription; return }
        st = (r as? HTTPURLResponse)?.statusCode ?? 0
        if let d = d {
            raw = String(data: d, encoding: .utf8) ?? ""
            json = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        }
    }.resume()
    sem.wait()
    return (st, json, raw)
}

func uploadBinary(method: String, url: String, data: Data, headers: [[String: String]]) -> Int {
    var req = URLRequest(url: URL(string: url)!)
    req.httpMethod = method
    req.timeoutInterval = 60
    for h in headers {
        if let k = h["name"], let v = h["value"] { req.setValue(v, forHTTPHeaderField: k) }
    }
    req.httpBody = data
    var st = 0
    let sem = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { _, r, _ in
        defer { sem.signal() }
        st = (r as? HTTPURLResponse)?.statusCode ?? 0
    }.resume()
    sem.wait()
    return st
}

let keyId = ProcessInfo.processInfo.environment["APPLE_KEY_ID"] ?? "XFFL8G5R5T"
let issuerId = ProcessInfo.processInfo.environment["APPLE_ISSUER_ID"] ?? "da827854-990e-48b1-b23c-e0afb4693929"
let bundleId = "pl.sergiuszmalcew.pansergiusz"
let pem = try String(contentsOfFile: NSString(string: "~/.appstoreconnect/private_keys/AuthKey_\(keyId).p8").expandingTildeInPath, encoding: .utf8)
let pk = try P256.Signing.PrivateKey(pemRepresentation: pem)
let now = Int(Date().timeIntervalSince1970)
let h = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyId, "typ": "JWT"])
let p = try JSONSerialization.data(withJSONObject: ["iss": issuerId, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"])
let si = "\(base64url(h)).\(base64url(p))"
let sig = try pk.signature(for: Data(si.utf8))
let token = "\(si).\(base64url(sig.rawRepresentation))"

// 1. Find App
let (_, appJson, _) = asc("GET", "/v1/apps?filter[bundleId]=\(bundleId)", token: token)
guard let app = (appJson?["data"] as? [[String: Any]])?.first, let appId = app["id"] as? String else {
    print("❌ App not found for \(bundleId)")
    exit(1)
}
print("✓ Found pan Sergiusz (App ID: \(appId))")

// 2. AppInfo: set primaryCategory = ENTERTAINMENT & en-US subtitle & privacyPolicyUrl
let (_, infoJson, _) = asc("GET", "/v1/apps/\(appId)/appInfos?include=appInfoLocalizations", token: token)
if let appInfo = (infoJson?["data"] as? [[String: Any]])?.first, let appInfoId = appInfo["id"] as? String {
    let catBody: [String: Any] = [
        "data": [
            "type": "appInfos",
            "id": appInfoId,
            "relationships": [
                "primaryCategory": [
                    "data": ["type": "appCategories", "id": "ENTERTAINMENT"]
                ]
            ]
        ]
    ]
    let (cst, _, craw) = asc("PATCH", "/v1/appInfos/\(appInfoId)", body: catBody, token: token)
    print((200...299).contains(cst) ? "✓ Set primaryCategory = ENTERTAINMENT" : "⚠️ Category PATCH HTTP \(cst): \(craw)")

    for inc in (infoJson?["included"] as? [[String: Any]]) ?? [] {
        if inc["type"] as? String == "appInfoLocalizations",
           let locId = inc["id"] as? String,
           let attrs = inc["attributes"] as? [String: Any],
           attrs["locale"] as? String == "en-US" {
            let subBody: [String: Any] = [
                "data": [
                    "type": "appInfoLocalizations",
                    "id": locId,
                    "attributes": [
                        "name": "pan Sergiusz",
                        "subtitle": "16 Fun iMessage Stickers",
                        "privacyPolicyUrl": "https://github.com/Takeso-user/pan-Sergiusz-Stickers/blob/main/PRIVACY.md"
                    ]
                ]
            ]
            let (sst, _, sraw) = asc("PATCH", "/v1/appInfoLocalizations/\(locId)", body: subBody, token: token)
            print((200...299).contains(sst) ? "✓ Updated en-US name, subtitle & privacyPolicyUrl" : "⚠️ Subtitle PATCH HTTP \(sst): \(sraw)")
        }
    }
}

// 3. AppStoreVersion: set copyright & releaseType
let (_, verJson, _) = asc("GET", "/v1/apps/\(appId)/appStoreVersions?filter[platform]=IOS&limit=1", token: token)
guard let ver = (verJson?["data"] as? [[String: Any]])?.first, let verId = ver["id"] as? String else {
    print("❌ No iOS version found")
    exit(1)
}
let verBody: [String: Any] = [
    "data": [
        "type": "appStoreVersions",
        "id": verId,
        "attributes": [
            "copyright": "2026 Sergiusz Malcew",
            "releaseType": "AFTER_APPROVAL"
        ]
    ]
]
let (vst, _, vraw) = asc("PATCH", "/v1/appStoreVersions/\(verId)", body: verBody, token: token)
print((200...299).contains(vst) ? "✓ Updated version copyright & releaseType" : "⚠️ Version PATCH HTTP \(vst): \(vraw)")

// 4. Version localization en-US: description, keywords, promotionalText, supportUrl
let (_, locJson, _) = asc("GET", "/v1/appStoreVersions/\(verId)/appStoreVersionLocalizations", token: token)
guard let vLoc = (locJson?["data"] as? [[String: Any]])?.first(where: { ($0["attributes"] as? [String: Any])?["locale"] as? String == "en-US" }),
      let vLocId = vLoc["id"] as? String else {
    print("❌ No en-US version localization found")
    exit(1)
}

let desc = """
Bring personality, humor, and charm to every chat with pan Sergiusz — a pack of 16 high-resolution iMessage stickers with crisp die-cut borders and transparent backgrounds.

Includes:
• Hello, Heart, Thumbs Up, Wow, Coffee, Laugh
• Kiss, Goodnight (Sleepy), Sad, Thanks, Grumpy, Thinking
• OK, Hugs, Hooray (Party), Shrug

How to use:
1. Open Messages and enter any conversation.
2. Tap the "+" button and choose "pan Sergiusz".
3. Tap or drag any sticker onto a message!

You can also tap any sticker in the companion gallery app to copy, share, or save to Photos for iCloud custom stickers on iPhone, iPad, and Mac.

No ads, no tracking, no data collected. Works completely offline.
"""
let locBody: [String: Any] = [
    "data": [
        "type": "appStoreVersionLocalizations",
        "id": vLocId,
        "attributes": [
            "description": desc,
            "keywords": "stickers,imessage,funny,emoji,pack,emotions,reactions,chat,portrait,coffee,laugh,hug,sergiusz",
            "promotionalText": "16 expressive pan Sergiusz stickers ready for iMessage! Crisp die-cut borders, zero ads, works offline.",
            "supportUrl": "https://github.com/Takeso-user/pan-Sergiusz-Stickers"
        ]
    ]
]
let (lst, _, lraw) = asc("PATCH", "/v1/appStoreVersionLocalizations/\(vLocId)", body: locBody, token: token)
print((200...299).contains(lst) ? "✓ Updated en-US description, keywords, promo text & supportUrl" : "⚠️ Loc PATCH HTTP \(lst): \(lraw)")

// 5. Upload screenshots
func uploadSet(dirPath: String, displayType: String) {
    let fm = FileManager.default
    let dirURL = URL(fileURLWithPath: dirPath)
    let files = (try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil))?
        .filter { $0.pathExtension.lowercased() == "png" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
    guard !files.isEmpty else {
        print("⚠️ No PNGs in \(dirPath)")
        return
    }

    let (_, setsJson, _) = asc("GET", "/v1/appStoreVersionLocalizations/\(vLocId)/appScreenshotSets", token: token)
    let sets = (setsJson?["data"] as? [[String: Any]]) ?? []
    var setId = sets.first(where: { ($0["attributes"] as? [String: Any])?["screenshotDisplayType"] as? String == displayType })?["id"] as? String

    if let sid = setId {
        let (_, oldJson, _) = asc("GET", "/v1/appScreenshotSets/\(sid)/appScreenshots", token: token)
        for old in (oldJson?["data"] as? [[String: Any]]) ?? [] {
            if let oid = old["id"] as? String {
                _ = asc("DELETE", "/v1/appScreenshots/\(oid)", token: token)
            }
        }
    } else {
        let createBody: [String: Any] = [
            "data": [
                "type": "appScreenshotSets",
                "attributes": ["screenshotDisplayType": displayType],
                "relationships": [
                    "appStoreVersionLocalization": [
                        "data": ["type": "appStoreVersionLocalizations", "id": vLocId]
                    ]
                ]
            ]
        ]
        let (cs, cj, craw) = asc("POST", "/v1/appScreenshotSets", body: createBody, token: token)
        guard (200...299).contains(cs), let nid = (cj?["data"] as? [String: Any])?["id"] as? String else {
            print("⚠️ Failed creating set \(displayType): HTTP \(cs) \(craw)")
            return
        }
        setId = nid
    }

    guard let sid = setId else { return }
    for fileURL in files {
        let fileName = fileURL.lastPathComponent
        guard let data = try? Data(contentsOf: fileURL) else { continue }
        let reserveBody: [String: Any] = [
            "data": [
                "type": "appScreenshots",
                "attributes": [
                    "fileName": fileName,
                    "fileSize": data.count
                ],
                "relationships": [
                    "appScreenshotSet": [
                        "data": ["type": "appScreenshotSets", "id": sid]
                    ]
                ]
            ]
        ]
        let (rs, rj, rraw) = asc("POST", "/v1/appScreenshots", body: reserveBody, token: token)
        guard (200...299).contains(rs),
              let sdata = rj?["data"] as? [String: Any],
              let shotId = sdata["id"] as? String,
              let ops = (sdata["attributes"] as? [String: Any])?["uploadOperations"] as? [[String: Any]] else {
            print("⚠️ Reserve failed for \(fileName): HTTP \(rs) \(rraw)")
            continue
        }

        var ok = true
        for op in ops {
            guard let url = op["url"] as? String,
                  let method = op["method"] as? String,
                  let offset = op["offset"] as? Int,
                  let length = op["length"] as? Int else { ok = false; break }
            let headers = (op["requestHeaders"] as? [[String: String]]) ?? []
            let chunk = data.subdata(in: offset..<(offset + length))
            let upSt = uploadBinary(method: method, url: url, data: chunk, headers: headers)
            if !(200...299).contains(upSt) { ok = false; print("⚠️ Upload chunk \(fileName) HTTP \(upSt)"); break }
        }
        guard ok else { continue }

        let commitBody: [String: Any] = [
            "data": [
                "type": "appScreenshots",
                "id": shotId,
                "attributes": [
                    "uploaded": true,
                    "sourceFileChecksum": md5Hex(data)
                ]
            ]
        ]
        let (cms, _, cmraw) = asc("PATCH", "/v1/appScreenshots/\(shotId)", body: commitBody, token: token)
        print((200...299).contains(cms) ? "  ✓ Uploaded \(displayType): \(fileName) (\(data.count) B)" : "  ⚠️ Commit \(fileName) HTTP \(cms): \(cmraw)")
    }
}

let base = "/Users/sergiuszmalcew/projects/pan-Sergiusz-Stickers/build/appstore_screenshots"
print("\n▸ Uploading iPhone 6.7\" screenshots...")
uploadSet(dirPath: "\(base)/iphone", displayType: "APP_IPHONE_67")
print("\n▸ Uploading iPad Pro 13\" screenshots...")
uploadSet(dirPath: "\(base)/ipad", displayType: "APP_IPAD_PRO_3GEN_129")
print("\n🎉 Done configuring pan Sergiusz App Store metadata & screenshots!")
