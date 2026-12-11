//
//  PackTests.swift
//  PinlineCoreTests
//
//  Optional one-time packs: catalog, access rules, the free pick, curated
//  ranges, gear fallbacks and the content / leaderboard rules that keep a
//  paid range from becoming an edge. Pure logic, no StoreKit.
//

import XCTest
@testable import PinlineCore

final class PackCatalogTests: XCTestCase {
    func testProductIDsRoundTripAndAreUnique() {
        let ids = PackID.allCases.map(\.productID)
        XCTAssertEqual(Set(ids).count, PackID.allCases.count)
        for pack in PackID.allCases {
            XCTAssertEqual(PackID(productID: pack.productID), pack)
            XCTAssertTrue(pack.productID.hasPrefix("com.blainemiller.pinline.pack."))
        }
        XCTAssertNil(PackID(productID: "com.blainemiller.pinline.pack.nope"))
        XCTAssertNil(PackID(productID: "com.blainemiller.pinline.suite.playerwon.monthly"))
    }

    func testKindsAndCounts() {
        XCTAssertEqual(Set(PackID.gearPacks), [.finishes, .vanes])
        XCTAssertEqual(Set(PackID.rangePacks), [.ladder, .crosswind, .nightfall, .trail])
        XCTAssertEqual(PackID.gearPacks.count + PackID.rangePacks.count, PackID.allCases.count)
    }
}

final class PackAccessTests: XCTestCase {
    func testGrandfathering() {
        let first = PackAccess.firstPaidBuild
        XCTAssertTrue(PackAccess.isGrandfathered(originalAppVersion: "1"))
        XCTAssertTrue(PackAccess.isGrandfathered(originalAppVersion: String(first - 1)))
        XCTAssertFalse(PackAccess.isGrandfathered(originalAppVersion: String(first)))
        XCTAssertFalse(PackAccess.isGrandfathered(originalAppVersion: nil))
        XCTAssertFalse(PackAccess.isGrandfathered(originalAppVersion: "1.0"), "an unparsable version must never count")
        XCTAssertFalse(PackAccess.isGrandfathered(originalAppVersion: ""))
        XCTAssertTrue(PackAccess.isGrandfathered(originalAppVersion: " 12 "))
    }

    func testNewPacksCostMoneyForEveryone() {
        // Grandfathering never unlocks a pack: nothing here takes it as input.
        XCTAssertEqual(PackAccess.unlocked(owned: [], freeClaim: nil, bundleActive: false), [])
    }

    func testOwnedClaimAndBundleUnlock() {
        XCTAssertTrue(PackAccess.isUnlocked(.ladder, owned: [.ladder], freeClaim: nil, bundleActive: false))
        XCTAssertFalse(PackAccess.isUnlocked(.trail, owned: [.ladder], freeClaim: nil, bundleActive: false))
        XCTAssertTrue(PackAccess.isUnlocked(.vanes, owned: [], freeClaim: .vanes, bundleActive: false))
        XCTAssertFalse(PackAccess.isUnlocked(.finishes, owned: [], freeClaim: .vanes, bundleActive: false))
        XCTAssertEqual(PackAccess.unlocked(owned: [], freeClaim: nil, bundleActive: true), Set(PackID.allCases),
                       "Player Won unlocks every pack, including ones added later")
    }

    func testFreeClaimRules() {
        XCTAssertTrue(PackAccess.canClaimFree(.ladder, existingClaim: nil, owned: []))
        XCTAssertFalse(PackAccess.canClaimFree(.ladder, existingClaim: .vanes, owned: []), "one pick, never changed")
        XCTAssertFalse(PackAccess.canClaimFree(.ladder, existingClaim: nil, owned: [.ladder]), "do not waste it on an owned pack")
    }

    func testOnlyTheStarterNeedsTheRange() {
        XCTAssertTrue(PackAccess.canStartMatch(onRange: nil, unlocked: []))
        XCTAssertFalse(PackAccess.canStartMatch(onRange: .ladder, unlocked: []))
        XCTAssertTrue(PackAccess.canStartMatch(onRange: .ladder, unlocked: [.ladder]))
    }
}

private final class MemoryClaim: FreeClaimStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    init(_ value: String? = nil) { self.value = value }
    func read() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    func write(_ slug: String) { lock.lock(); value = slug; lock.unlock() }
}

final class FreeClaimLedgerTests: XCTestCase {
    func testClaimWritesEverywhereOnceAndNeverChanges() {
        let a = MemoryClaim(), b = MemoryClaim()
        let ledger = FreeClaimLedger(stores: [a, b])
        XCTAssertNil(ledger.current())
        XCTAssertTrue(ledger.claim(.nightfall))
        XCTAssertEqual(a.read(), "nightfall"); XCTAssertEqual(b.read(), "nightfall")
        XCTAssertFalse(ledger.claim(.ladder))
        XCTAssertEqual(ledger.current(), .nightfall)
    }

    func testReinstallRecoversFromEitherStoreAndHeals() {
        let keychain = MemoryClaim(), cloud = MemoryClaim("trail")
        let ledger = FreeClaimLedger(stores: [keychain, cloud])
        XCTAssertEqual(ledger.current(), .trail)
        XCTAssertEqual(keychain.read(), "trail", "the missing store is repaired")
    }

    func testFirstStoreWinsAndGarbageIsIgnored() {
        let keychain = MemoryClaim("vanes"), cloud = MemoryClaim("ladder")
        XCTAssertEqual(FreeClaimLedger(stores: [keychain, cloud]).current(), .vanes)
        XCTAssertEqual(cloud.read(), "vanes")
        let junk = MemoryClaim("not-a-pack"), good = MemoryClaim("finishes")
        XCTAssertEqual(FreeClaimLedger(stores: [junk, good]).current(), .finishes)
    }
}

final class PackUnlockCacheTests: XCTestCase {
    func testRoundTrip() {
        let suite = "PackUnlockCacheTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var cache = PackUnlockCache(defaults: defaults)
        XCTAssertEqual(cache.unlocked, [])
        cache.unlocked = [.vanes, .ladder]
        cache.owned = [.vanes]
        XCTAssertEqual(PackUnlockCache(defaults: defaults).unlocked, [.vanes, .ladder])
        XCTAssertEqual(PackUnlockCache(defaults: defaults).owned, [.vanes], "bought and effective are kept apart")
    }
}

final class RangeCatalogTests: XCTestCase {
    func testEveryRangePackHasAValidDefinition() {
        for pack in PackID.rangePacks {
            let def = try! XCTUnwrap(RangeCatalog.definition(for: pack), "\(pack) needs a range")
            XCTAssertEqual(def.pack, pack)
            XCTAssertFalse(def.steps.isEmpty)
            for step in def.steps {
                XCTAssertTrue(RangeCatalog.distanceBounds.contains(step.distanceMeters), "\(pack) \(step.distanceMeters)")
                XCTAssertLessThanOrEqual(abs(step.crossWindMetersPerSecond), 5.0, "wind stays within the free range's maximum")
            }
        }
        for pack in PackID.gearPacks { XCTAssertNil(RangeCatalog.definition(for: pack)) }
    }

    func testOnlyTheTrailHasAnimals() {
        XCTAssertEqual(PackID.allCases.filter(\.containsAnimalTargets), [.trail])
        XCTAssertFalse(PackID.ladder.containsAnimalTargets)
    }

    private func match(_ pack: PackID?, _ format: MatchFormat = .classic, seed: UInt64 = 7) -> Match {
        Match(format: format, player1: .localGuest, player2: .localChallenger, rangeSeed: seed, rangePack: pack?.rawValue)
    }

    func testStationsAreIdenticalForBothClientsRegardlessOfSeed() {
        for pack in PackID.rangePacks {
            let a = RangeBuilder.stations(for: match(pack, seed: 1))
            let b = RangeBuilder.stations(for: match(pack, seed: 999))
            XCTAssertEqual(a, b)
            XCTAssertEqual(a.count, MatchFormat.classic.endsCount * MatchFormat.classic.arrowsPerEnd)
        }
    }

    func testLadderClimbsAndCrosswindSwingsBothWays() {
        let ladder = RangeBuilder.stations(for: match(.ladder, .quickfire)).map(\.distanceMeters)
        XCTAssertEqual(ladder, [18, 22, 26, 30, 34, 38, 42, 46, 50])
        let wind = RangeBuilder.stations(for: match(.crosswind, .quickfire)).map(\.wind)
        XCTAssertTrue(wind.contains { $0.headingRadians > 0 } && wind.contains { $0.headingRadians < 0 })
    }

    func testScenesAreFixedPerRange() {
        let night = RangeBuilder.stations(for: match(.nightfall))
        XCTAssertTrue(night.allSatisfy { $0.timeOfDay == .night && $0.sceneTheme == .forestClearing })
    }

    func testFreeRangeIsUntouchedAndUnknownSlugFallsBack() {
        let plain = Match(format: .classic, player1: .localGuest, player2: .localChallenger, rangeSeed: 42)
        var unknown = plain; unknown.rangePack = "from-a-newer-build"
        XCTAssertEqual(RangeBuilder.stations(for: plain), RangeBuilder.stations(for: unknown))
        XCTAssertNil(plain.rangePack)
    }

    func testOldPayloadsDecodeWithoutARange() throws {
        let m = match(.trail)
        let data = try JSONEncoder().encode(m)
        XCTAssertEqual(try JSONDecoder().decode(Match.self, from: data).rangePack, "trail")
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        json.removeValue(forKey: "rangePack")
        let legacy = try JSONSerialization.data(withJSONObject: json)
        XCTAssertNil(try JSONDecoder().decode(Match.self, from: legacy).rangePack)
    }

    func testRangeMatchesNeverCountForGlobalBoards() {
        XCTAssertTrue(match(nil).countsForGlobalBoards)
        for pack in PackID.rangePacks { XCTAssertFalse(match(pack).countsForGlobalBoards) }
    }

    func testAnimalRangeFollowsTheAgeGate() {
        let trail = match(.trail)
        XCTAssertTrue(trail.containsAnimalTargets)
        XCTAssertFalse(ContentGate.isMatchPlayable(trail, isAdultVerified: false))
        XCTAssertTrue(ContentGate.isMatchPlayable(trail, isAdultVerified: true))
        XCTAssertTrue(ContentGate.isMatchPlayable(match(.ladder), isAdultVerified: false))
        XCTAssertNil(ContentGate.sanitizedRange(.trail, isAdultVerified: false))
        XCTAssertEqual(ContentGate.sanitizedRange(.trail, isAdultVerified: true), .trail)
        XCTAssertEqual(ContentGate.sanitizedRange(.ladder, isAdultVerified: false), .ladder)
        XCTAssertFalse(ContentGate.allowedRangePacks(isAdultVerified: false).contains(.trail))
        XCTAssertTrue(ContentGate.allowedRangePacks(isAdultVerified: true).contains(.trail))
    }

    func testRangeMatchPlaysToCompletion() {
        // The engine consumes range stations like any others.
        let m = match(.ladder, .quickfire)
        XCTAssertEqual(RangeBuilder.stations(for: m).count, 9)
    }
}

final class GearCatalogTests: XCTestCase {
    func testFreeAndPaidVanesAreDisjoint() {
        XCTAssertTrue(Set(GearCatalog.freeVanes).isDisjoint(with: GearCatalog.paidVanes))
        XCTAssertEqual(GearCatalog.freeVanes.count, 6, "every vane colour that shipped before packs stays free")
    }

    func testVaneFallsBackWithoutOverwriting() {
        XCTAssertEqual(GearCatalog.effectiveVane(saved: "teal", unlocked: []), "white")
        XCTAssertEqual(GearCatalog.effectiveVane(saved: "teal", unlocked: [.vanes]), "teal")
        XCTAssertEqual(GearCatalog.effectiveVane(saved: "red", unlocked: []), "red")
        XCTAssertEqual(GearCatalog.effectiveVane(saved: "teal", unlocked: [.ladder]), "white", "another pack does not unlock vanes")
    }

    func testBowFinishRules() {
        XCTAssertNil(GearCatalog.BowFinish.matchVanes.hex)
        for f in GearCatalog.BowFinish.allCases where f.isPaid {
            XCTAssertEqual(f.hex?.count, 6)
        }
        XCTAssertEqual(GearCatalog.effectiveFinish(saved: "gold", unlocked: []), .matchVanes)
        XCTAssertEqual(GearCatalog.effectiveFinish(saved: "gold", unlocked: [.finishes]), .gold)
        XCTAssertEqual(GearCatalog.effectiveFinish(saved: "garbage", unlocked: [.finishes]), .matchVanes)
        XCTAssertEqual(GearCatalog.bowHex(finishRaw: "gold", unlocked: [], vaneMatchedHex: "AABBCC"), "AABBCC")
        XCTAssertEqual(GearCatalog.bowHex(finishRaw: "gold", unlocked: [.finishes], vaneMatchedHex: "AABBCC"), "C9A227")
        XCTAssertEqual(GearCatalog.bowHex(finishRaw: "match", unlocked: [.finishes], vaneMatchedHex: "AABBCC"), "AABBCC")
    }
}
