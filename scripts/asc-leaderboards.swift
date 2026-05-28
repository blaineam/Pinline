#!/usr/bin/env swift

// Idempotent App Store Connect Game Center setup for Pinline.
//
// What it does:
//   1. Mints an ES256 JWT signed with the local .p8 key.
//   2. Looks up the Pinline app by bundle ID.
//   3. Ensures a GameCenterDetail row exists on the app.
//   4. Creates the "Global Wins" leaderboard if it isn't already there.
//   5. Adds the English (U.S.) localization.
//
// Safe to re-run — each step is GET-first, POST-only-if-missing.
//
// Reads credentials from env vars (already in zshrc):
//   ASC_API_KEY_ID    — 10-char key ID
//   ASC_API_ISSUER_ID — issuer UUID
// and finds the private key at ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8

import Foundation
import CryptoKit

// MARK: - Config

let bundleId = "com.blainemiller.pinline"

let leaderboardRef = "Global Wins"
let leaderboardVendorId = "pinline.global.wins"
let locale = "en-US"
let localizedName = "Most Wins"
let formatterSuffix = "wins"
let formatterSuffixSingular = "win"

// MARK: - Env + key

guard
    let keyId = ProcessInfo.processInfo.environment["ASC_API_KEY_ID"],
    !keyId.isEmpty
else {
    print("✗ ASC_API_KEY_ID not set in environment.")
    exit(1)
}
guard
    let issuerId = ProcessInfo.processInfo.environment["ASC_API_ISSUER_ID"],
    !issuerId.isEmpty
else {
    print("✗ ASC_API_ISSUER_ID not set in environment.")
    exit(1)
}

let home = FileManager.default.homeDirectoryForCurrentUser.path
let p8Path = "\(home)/.appstoreconnect/private_keys/AuthKey_\(keyId).p8"
guard FileManager.default.fileExists(atPath: p8Path) else {
    print("✗ Private key not found at \(p8Path)")
    exit(1)
}

// MARK: - JWT

func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "=", with: "")
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
}

func mintJWT() throws -> String {
    let pem = try String(contentsOfFile: p8Path, encoding: .utf8)
    let key = try P256.Signing.PrivateKey(pemRepresentation: pem)

    let header: [String: Any] = ["alg": "ES256", "kid": keyId, "typ": "JWT"]
    let now = Date().timeIntervalSince1970
    let payload: [String: Any] = [
        "iss": issuerId,
        "iat": Int(now),
        "exp": Int(now + 18 * 60),     // App Store Connect caps at 20m; pad a bit under
        "aud": "appstoreconnect-v1"
    ]

    let headerData = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
    let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    let signingInput = "\(base64URL(headerData)).\(base64URL(payloadData))"
    let signature = try key.signature(for: Data(signingInput.utf8))
    // ES256 JWT requires raw r||s (64 bytes), which is exactly rawRepresentation.
    return "\(signingInput).\(base64URL(signature.rawRepresentation))"
}

let token: String
do {
    token = try mintJWT()
} catch {
    print("✗ Failed to mint JWT: \(error)")
    exit(1)
}

// MARK: - HTTP

struct APIError: Error, CustomStringConvertible {
    let status: Int
    let body: String
    var description: String { "HTTP \(status): \(body)" }
}

func apiRequest(method: String, path: String, body: Any? = nil) throws -> Any? {
    // The path already includes any query string (with percent-encoded brackets
    // for JSON:API filters). URLComponents leaves valid encoded chars alone.
    guard
        let components = URLComponents(string: "https://api.appstoreconnect.apple.com\(path)"),
        let url = components.url
    else {
        throw APIError(status: 0, body: "bad URL: \(path)")
    }
    var req = URLRequest(url: url)
    req.httpMethod = method
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let body = body {
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
    }

    let semaphore = DispatchSemaphore(value: 0)
    var outData: Data?
    var outStatus = 0
    var outError: Error?
    URLSession.shared.dataTask(with: req) { data, response, err in
        outData = data
        if let http = response as? HTTPURLResponse { outStatus = http.statusCode }
        outError = err
        semaphore.signal()
    }.resume()
    semaphore.wait()

    if let outError = outError { throw outError }
    let data = outData ?? Data()
    if outStatus >= 400 {
        let body = String(data: data, encoding: .utf8) ?? "<binary>"
        throw APIError(status: outStatus, body: body)
    }
    if data.isEmpty { return nil }
    return try JSONSerialization.jsonObject(with: data, options: [])
}

// MARK: - Helpers to walk the JSON:API responses

func dataArray(_ resp: Any?) -> [[String: Any]] {
    ((resp as? [String: Any])?["data"] as? [[String: Any]]) ?? []
}
func dataObject(_ resp: Any?) -> [String: Any]? {
    (resp as? [String: Any])?["data"] as? [String: Any]
}
func id(_ obj: [String: Any]?) -> String? { obj?["id"] as? String }

// MARK: - 1. Find the app

print("→ Looking up app for bundle ID \(bundleId)…")
let appsResp: Any?
do {
    // Brackets in query keys are valid JSON:API filter syntax; URLComponents
    // leaves them alone, App Store Connect expects them un-encoded.
    appsResp = try apiRequest(method: "GET", path: "/v1/apps?filter%5BbundleId%5D=\(bundleId)")
} catch {
    print("✗ Lookup failed: \(error)")
    exit(2)
}
let apps = dataArray(appsResp)
guard let app = apps.first, let appId = id(app) else {
    print("✗ No app found in App Store Connect with bundle ID \(bundleId).")
    print("  Create the app at https://appstoreconnect.apple.com/apps first.")
    exit(2)
}
print("   app ID: \(appId)")

// MARK: - 2. Ensure Game Center detail exists

print("→ Checking Game Center detail…")
var detailId: String?
do {
    let resp = try apiRequest(method: "GET", path: "/v1/apps/\(appId)/gameCenterDetail")
    if let obj = dataObject(resp), let did = id(obj) {
        detailId = did
        print("   detail ID: \(did) (existing)")
    }
} catch let e as APIError where e.status == 404 {
    // No detail yet — fall through to POST.
} catch {
    print("✗ Game Center detail GET failed: \(error)")
    exit(3)
}

if detailId == nil {
    print("   none yet — creating…")
    do {
        let resp = try apiRequest(method: "POST", path: "/v1/gameCenterDetails", body: [
            "data": [
                "type": "gameCenterDetails",
                "relationships": [
                    "app": ["data": ["type": "apps", "id": appId]]
                ]
            ]
        ])
        if let obj = dataObject(resp), let did = id(obj) {
            detailId = did
            print("   detail ID: \(did) (created)")
        }
    } catch {
        print("✗ Could not create Game Center detail: \(error)")
        print("  Tip: in App Store Connect, open the app → Services → Game Center")
        print("       and toggle it on manually, then re-run this script.")
        exit(3)
    }
}

guard let detailId = detailId else {
    print("✗ Could not resolve game center detail.")
    exit(3)
}

// MARK: - 3. Create leaderboard (or skip if it exists)

print("→ Checking for leaderboard '\(leaderboardVendorId)'…")
var leaderboardId: String?
do {
    // The API doesn't allow filter[vendorIdentifier], so we list all leaderboards
    // on this gameCenterDetail and match the vendorIdentifier attribute locally.
    let resp = try apiRequest(
        method: "GET",
        path: "/v1/gameCenterDetails/\(detailId)/gameCenterLeaderboards?limit=200"
    )
    for obj in dataArray(resp) {
        let attrs = obj["attributes"] as? [String: Any]
        if let vid = attrs?["vendorIdentifier"] as? String, vid == leaderboardVendorId,
           let lid = id(obj) {
            leaderboardId = lid
            print("   leaderboard exists (\(lid))")
            break
        }
    }
    if leaderboardId == nil {
        print("   not found — will create")
    }
} catch {
    print("✗ Could not list existing leaderboards: \(error)")
    exit(4)
}

if leaderboardId == nil {
    print("→ Creating leaderboard…")
    do {
        // App Store Connect enums for leaderboards:
        //   defaultFormatter: INTEGER, FIXED_POINT, ELAPSED_TIME, etc.
        //   submissionType:   BEST_SCORE, MOST_RECENT_SCORE
        //   scoreSortType:    ASC  (lower is better, e.g. time trials)
        //                   | DESC (higher is better — wins, points, etc.)
        let resp = try apiRequest(method: "POST", path: "/v1/gameCenterLeaderboards", body: [
            "data": [
                "type": "gameCenterLeaderboards",
                "attributes": [
                    "referenceName": leaderboardRef,
                    "vendorIdentifier": leaderboardVendorId,
                    "defaultFormatter": "INTEGER",
                    "submissionType": "BEST_SCORE",
                    "scoreSortType": "DESC",
                    "scoreRangeStart": "0",
                    "scoreRangeEnd": "999999999"
                ],
                "relationships": [
                    "gameCenterDetail": [
                        "data": ["type": "gameCenterDetails", "id": detailId]
                    ]
                ]
            ]
        ])
        if let obj = dataObject(resp), let lid = id(obj) {
            leaderboardId = lid
            print("   created (\(lid))")
        }
    } catch {
        print("✗ Could not create leaderboard: \(error)")
        exit(4)
    }
}

guard let leaderboardId = leaderboardId else {
    print("✗ Could not resolve leaderboard ID.")
    exit(4)
}

// MARK: - 4. English localization

print("→ Ensuring \(locale) localization…")
do {
    let existing = try apiRequest(
        method: "GET",
        path: "/v1/gameCenterLeaderboards/\(leaderboardId)/localizations"
    )
    let hasEnglish = dataArray(existing).contains { obj in
        ((obj["attributes"] as? [String: Any])?["locale"] as? String) == locale
    }
    if hasEnglish {
        print("   already has \(locale) — skipping")
    } else {
        _ = try apiRequest(method: "POST", path: "/v1/gameCenterLeaderboardLocalizations", body: [
            "data": [
                "type": "gameCenterLeaderboardLocalizations",
                "attributes": [
                    "locale": locale,
                    "name": localizedName,
                    "formatterSuffix": formatterSuffix,
                    "formatterSuffixSingular": formatterSuffixSingular
                ],
                "relationships": [
                    "gameCenterLeaderboard": [
                        "data": ["type": "gameCenterLeaderboards", "id": leaderboardId]
                    ]
                ]
            ]
        ])
        print("   created \(locale)")
    }
} catch {
    print("⚠ Localization step failed (continuing): \(error)")
}

print("")
print("✓ Done.")
print("   app: \(appId)")
print("   gameCenterDetail: \(detailId)")
print("   leaderboard: \(leaderboardId) (\(leaderboardVendorId))")
