import XCTest
import MillerSuite
import PinlineCore
@testable import Pinline

private final class MemoryClaim: FreeClaimStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    init(_ value: String? = nil) { self.value = value }
    func read() -> String? { lock.lock(); defer { lock.unlock() }; return value }
    func write(_ slug: String) { lock.lock(); value = slug; lock.unlock() }
}

private struct FakeSource: PackStoreSource {
    var original: String?
    var owned: Set<String> = []
    var buyResult = true
    func originalAppVersion() async -> String? { original }
    func ownedProductIDs() async -> Set<String> { owned }
    func offers(for ids: [String]) async -> [PackOffer] {
        ids.map { PackOffer(id: $0, displayName: $0, displayPrice: "$1.99") }
    }
    func purchase(_ productID: String) async throws -> Bool { buyResult }
    func sync() async {}
}

private struct ActiveBundle: PackEntitlementSource { var isActive: Bool { true } }

@MainActor
final class PackStoreTests: XCTestCase {
    private var scratch: ScratchDefaults!
    private var claim: MemoryClaim!

    override func setUp() async throws {
        scratch = ScratchDefaults()
        claim = MemoryClaim()
    }

    override func tearDown() async throws { scratch.tearDown() }

    private func make(_ source: FakeSource, bundles: [any PackEntitlementSource] = [NoBundleEntitlement()],
                      claim override: MemoryClaim? = nil) -> PackStore {
        PackStore(source: source,
                  ledger: FreeClaimLedger(stores: [override ?? claim]),
                  cache: PackUnlockCache(defaults: scratch.defaults),
                  bundles: bundles)
    }

    /// Who is never offered the plans. A bought pack is read from the App Store itself when the offer is due.
    func testBuyersAreNeverOfferedThePlans() async {
        let fresh = make(FakeSource(original: String(PackAccess.firstPaidBuild)))
        await fresh.refresh()
        XCTAssertFalse(fresh.hasPaid)
        let earlier = make(FakeSource(original: "5"))
        await earlier.refresh()
        XCTAssertTrue(earlier.hasPaid, "bought the game while it had a price")
        XCTAssertTrue(make(FakeSource(), bundles: [ActiveBundle()]).hasPaid)
    }

    func testNewInstallStartsLockedEvenForAnOldBuyer() async {
        let fresh = make(FakeSource(original: String(PackAccess.firstPaidBuild)))
        await fresh.refresh()
        XCTAssertEqual(fresh.unlocked, [])
        XCTAssertFalse(fresh.isLegacyBuyer)
        // A grandfathered payer keeps what is live (all free) but is NOT gifted new packs.
        let payer = make(FakeSource(original: "5"))
        await payer.refresh()
        XCTAssertTrue(payer.isLegacyBuyer)
        XCTAssertEqual(payer.unlocked, [], "every new pack costs money for everyone")
    }

    func testPurchasedPackUnlocksOnlyThatPack() async {
        let store = make(FakeSource(original: "99", owned: [PackID.ladder.productID, "com.other.thing"]))
        await store.refresh()
        XCTAssertEqual(store.unlocked, [.ladder])
        XCTAssertTrue(store.isUnlocked(.ladder))
        XCTAssertFalse(store.isUnlocked(.trail))
    }

    func testBuyUnlocksAndCachesForOffline() async {
        let store = make(FakeSource(original: "99", owned: [PackID.vanes.productID]))
        await store.buy(.vanes)
        XCTAssertTrue(store.isUnlocked(.vanes))
        let offline = make(FakeSource(original: nil))
        XCTAssertTrue(offline.isUnlocked(.vanes), "a fresh store starts from the cached answer")
        XCTAssertEqual(PackUnlockCache(defaults: scratch.defaults).unlocked, [.vanes])
    }

    func testFailedBuyStaysLocked() async {
        let store = make(FakeSource(original: "99", buyResult: false))
        await store.buy(.ladder)
        XCTAssertEqual(store.unlocked, [])
    }

    func testRefundRelocks() async {
        let bought = make(FakeSource(original: "99", owned: [PackID.ladder.productID]))
        await bought.refresh()
        XCTAssertTrue(bought.isUnlocked(.ladder))
        let refunded = make(FakeSource(original: "99"))
        await refunded.refresh()
        XCTAssertEqual(refunded.unlocked, [])
    }

    func testRestoreWithNothingShowsMessage() async {
        let store = make(FakeSource(original: "99"))
        await store.restore()
        XCTAssertNotNil(store.message)
    }

    func testFreePickIsOneTimeAndSurvivesReinstall() async {
        let store = make(FakeSource(original: "99"))
        XCTAssertTrue(store.canClaimFree)
        XCTAssertTrue(store.claimFree(.nightfall))
        XCTAssertTrue(store.isUnlocked(.nightfall))
        XCTAssertFalse(store.claimFree(.ladder), "never changed after")
        XCTAssertFalse(store.isUnlocked(.ladder))
        // Reinstall: new defaults, same keychain/iCloud claim.
        let reinstalled = PackStore(source: FakeSource(original: "99"), ledger: FreeClaimLedger(stores: [claim]),
                                    cache: PackUnlockCache(defaults: ScratchDefaults().defaults))
        XCTAssertTrue(reinstalled.isUnlocked(.nightfall))
        XCTAssertFalse(reinstalled.canClaimFree)
    }

    func testFreePickCannotBeWastedOnAnOwnedPack() async {
        let store = make(FakeSource(original: "99", owned: [PackID.ladder.productID]))
        await store.refresh()
        XCTAssertFalse(store.claimFree(.ladder))
        XCTAssertTrue(store.canClaimFree)
    }

    func testPlayerWonUnlocksEverythingWhileActiveAndRelocksAfter() async {
        let bundleStore = make(FakeSource(original: "99"), bundles: [NoBundleEntitlement(), ActiveBundle()])
        await bundleStore.refresh()
        XCTAssertEqual(bundleStore.unlocked, Set(PackID.allCases))
        XCTAssertTrue(bundleStore.bundleActive)
        // Subscription lapsed: only what was bought stays.
        let lapsed = make(FakeSource(original: "99", owned: [PackID.vanes.productID]))
        await lapsed.refresh()
        XCTAssertEqual(lapsed.unlocked, [.vanes])
    }

    func testPlayerWonLapseDoesNotLeaveCachedPacksUnlocked() async {
        let sub = make(FakeSource(original: "99", owned: [PackID.vanes.productID]), bundles: [ActiveBundle()])
        await sub.refresh()
        XCTAssertEqual(sub.unlocked, Set(PackID.allCases))
        // Next launch, offline, no bundle answer yet: owned cache is only what was bought.
        XCTAssertEqual(PackUnlockCache(defaults: scratch.defaults).owned, [.vanes])
        let relaunch = make(FakeSource(original: nil))
        XCTAssertEqual(relaunch.unlocked, [.vanes], "a relaunch with no bundle answer keeps only what was bought")
        await relaunch.refresh()
        XCTAssertEqual(relaunch.unlocked, [], "the refresh drops what only the lapsed bundle unlocked (nothing is owned in the source)")
    }

    func testSellsTheGameTiers() {
        let ids = PlayerWonEntitlement.sellableProductIDs
        XCTAssertEqual(ids.count, 5, "two tiers times two periods, plus the Ultimate lifetime")
        XCTAssertTrue(ids.allSatisfy { $0.hasPrefix("com.blainemiller.pinline.suite.") })
        XCTAssertTrue(ids.contains("com.blainemiller.pinline.suite.playerwon.monthly"))
        XCTAssertFalse(ids.contains { $0.contains(".suite.suite.") }, "a game never sells the utility tier")
    }

    func testPlayerWonWithoutVerifierNeverUnlocks() async {
        let bridge = PlayerWonEntitlement(coverage: nil, defaults: scratch.defaults)
        XCTAssertFalse(bridge.isActive)
        let refreshed = await bridge.refresh()
        XCTAssertFalse(refreshed)
    }

    /// A Release bridge whose only purchase was made in `purchase`, installed from `install`.
    private func bridge(purchase: SuiteEnvironment?, install: SuiteEnvironment?) -> PlayerWonEntitlement {
        PlayerWonEntitlement(coverage: { accepted in purchase.map { accepted.contains($0) } ?? false },
                             install: { install }, isDebug: false, defaults: scratch.defaults)
    }

    func testAnAppStoreInstallCountsStorePurchasesOnly() async {
        let paid = await bridge(purchase: .production, install: .production).refresh()
        XCTAssertTrue(paid)
        let sandbox = bridge(purchase: .sandbox, install: .production)
        XCTAssertTrue(sandbox.isActive, "starts from the last answer")
        let covered = await sandbox.refresh()
        XCTAssertFalse(covered)
        XCTAssertFalse(sandbox.isActive)
    }

    func testBetaAndReviewInstallsUnlockWithTheirOwnPurchases() async {
        for purchase in [SuiteEnvironment.sandbox, .production] {
            let covered = await bridge(purchase: purchase, install: .sandbox).refresh()
            XCTAssertTrue(covered, "\(purchase)")
        }
    }

    func testAnUnreadableInstallKeepsWhatIsUnlockedAndAddsOnlyStorePurchases() async {
        let new = await bridge(purchase: .sandbox, install: nil).refresh()
        XCTAssertFalse(new, "nothing new unlocks from the sandbox")
        let paid = await bridge(purchase: .production, install: nil).refresh()
        XCTAssertTrue(paid)
        let kept = await bridge(purchase: .sandbox, install: nil).refresh()
        XCTAssertTrue(kept, "already unlocked, and its purchase still counts")
        let lapsed = await bridge(purchase: nil, install: nil).refresh()
        XCTAssertFalse(lapsed, "a purchase that ended ends here too")
    }
}

@MainActor
final class RangeSelectionTests: AgeGateIsolatedTestCase {
    private var snapshot: StandardDefaultsSnapshot!
    private var packDefaults: ScratchDefaults!

    override func setUp() async throws {
        try await super.setUp()
        snapshot = StandardDefaultsSnapshot(keys: ["pinline.preferredRange", "pinline.fletchingColor", "pinline.bowFinish",
                                                    PackUnlockCache.key, PackUnlockCache.ownedKey])
        packDefaults = ScratchDefaults()
    }
    override func tearDown() async throws {
        snapshot.restore()
        packDefaults.tearDown()
        try await super.tearDown()
    }

    private func session(adult: Bool, unlocked: Set<PackID>) -> GameSession {
        AgeGateStore.saveStatus(adult ? .adultVerified : .notAdult)
        let s = GameSession(ageGate: AgeGateService(requester: MockAgeRangeRequester()))
        let cache = PackUnlockCache(defaults: packDefaults.defaults)
        cache.owned = unlocked
        cache.unlocked = unlocked
        s.packStore = PackStore(source: FakeSource(original: "99"), ledger: FreeClaimLedger(stores: [MemoryClaim()]), cache: cache)
        return s
    }

    func testLockedRangeIsNeverUsedButTheChoiceIsKept() {
        let s = session(adult: true, unlocked: [])
        s.preferredRange = .ladder
        XCTAssertNil(s.effectiveRange)
        XCTAssertEqual(s.preferredRange, .ladder)
        s.startSoloMatch(format: .quickfire)
        if case .game(let m) = s.route { XCTAssertNil(m.rangePack) } else { XCTFail("expected a game") }
    }

    func testUnlockedRangeSeedsTheMatch() {
        let s = session(adult: true, unlocked: [.ladder])
        s.preferredRange = .ladder
        s.startSoloMatch(format: .quickfire)
        guard case .game(let m) = s.route else { return XCTFail("expected a game") }
        XCTAssertEqual(m.rangePack, "ladder")
        s.startLocalMatch(format: .quickfire)
        guard case .game(let m2) = s.route else { return XCTFail("expected a game") }
        XCTAssertEqual(m2.rangePack, "ladder")
    }

    func testAnimalRangeNeedsAdultVerificationEvenWhenOwned() {
        let minor = session(adult: false, unlocked: [.trail])
        minor.preferredRange = .trail
        XCTAssertNil(minor.effectiveRange)
        let adult = session(adult: true, unlocked: [.trail])
        adult.preferredRange = .trail
        XCTAssertEqual(adult.effectiveRange, .trail)
    }

    func testIncomingRangeMatchPlaysWithoutOwningThePack() {
        let s = session(adult: true, unlocked: [])
        let m = Match(format: .quickfire, player1: .localGuest, player2: .localChallenger, rangePack: "crosswind")
        s.enterIMessageMatch(m)
        guard case .game(let entered) = s.route else { return XCTFail("a joiner must never be gated") }
        XCTAssertEqual(entered.rangePack, "crosswind")
    }

    func testRematchKeepsTheRangeOnlyForAnOwner() {
        let m = Match(format: .quickfire, player1: .localGuest, player2: .localChallenger, rangePack: "ladder")
        XCTAssertEqual(session(adult: true, unlocked: [.ladder]).rangeForNewMatch(from: m), "ladder")
        XCTAssertNil(session(adult: true, unlocked: []).rangeForNewMatch(from: m))
    }

    func testRangeSoloRoundKeepsALocalBestAndSkipsTheBoards() {
        let s = session(adult: true, unlocked: [.ladder])
        var m = Match(format: .quickfire, player1: .localGuest, player2: .soloGhost, rangePack: "ladder")
        m.outcome = .player1Won
        let bests = GameSession.rangeBests(for: "ladder")
        let key = "pinline.rangeBest.ladder.quickfire.olympic"
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        s.finishMatch(m)
        XCTAssertNotNil(s.lastSoloResult)
        XCTAssertNotNil(bests.best(format: .quickfire, targetMode: .olympic))
    }
}
