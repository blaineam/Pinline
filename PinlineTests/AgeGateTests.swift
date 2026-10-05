import XCTest
import PinlineCore
@testable import Pinline

/// Mock system age-range requester.
@MainActor
final class MockAgeRangeRequester: AgeRangeRequesting, @unchecked Sendable {
    nonisolated let isAvailable: Bool
    var outcome: AgeVerificationOutcome
    private(set) var calls = 0

    init(isAvailable: Bool = true, outcome: AgeVerificationOutcome = .verifiedAdult) {
        self.isAvailable = isAvailable
        self.outcome = outcome
    }

    func requestOutcome() async -> AgeVerificationOutcome {
        calls += 1
        return outcome
    }
}

/// Points AgeGateStore at throwaway suites for the cached verdict AND for
/// the launch-argument overrides, so neither real App Group state nor the
/// test host's own launch arguments leak into a test.
@MainActor
class AgeGateIsolatedTestCase: XCTestCase {
    var store: ScratchDefaults!
    var launchArgs: ScratchDefaults!
    private var originalStore: (() -> UserDefaults)!
    private var originalLaunch: (() -> UserDefaults)!

    override func setUp() async throws {
        store = ScratchDefaults("store")
        launchArgs = ScratchDefaults("launch")
        originalStore = AgeGateStore.storeDefaultsProvider
        originalLaunch = AgeGateStore.launchArgumentDefaults
        let s = store.defaults, l = launchArgs.defaults
        AgeGateStore.storeDefaultsProvider = { s }
        AgeGateStore.launchArgumentDefaults = { l }
    }

    override func tearDown() async throws {
        AgeGateStore.storeDefaultsProvider = originalStore
        AgeGateStore.launchArgumentDefaults = originalLaunch
        store.tearDown()
        launchArgs.tearDown()
    }
}

@MainActor
final class AgeGateStoreTests: AgeGateIsolatedTestCase {

    func testUndeterminedUntilSavedThenPersisted() {
        XCTAssertEqual(AgeGateStore.loadStatus(), .undetermined)
        XCTAssertFalse(AgeGateStore.isAdultVerified)
        AgeGateStore.saveStatus(.adultVerified)
        XCTAssertEqual(AgeGateStore.loadStatus(), .adultVerified)
        XCTAssertTrue(AgeGateStore.isAdultVerified)
        AgeGateStore.saveStatus(.notAdult)
        XCTAssertFalse(AgeGateStore.isAdultVerified)
        store.defaults.set("garbage", forKey: "pinline.ageGate.status")
        XCTAssertEqual(AgeGateStore.loadStatus(), .undetermined)
    }

    func testOverridePrecedence() {
        AgeGateStore.saveStatus(.notAdult)
        XCTAssertNil(AgeGateStore.overrideStatus)
        // A screenshot route defaults to adult over the stored value…
        launchArgs.defaults.set("results", forKey: "pinlineScreenshotRoute")
        XCTAssertEqual(AgeGateStore.overrideStatus, .adultVerified)
        XCTAssertTrue(AgeGateStore.isAdultVerified)
        // …an explicit override beats the screenshot route…
        launchArgs.defaults.set("minor", forKey: "pinlineAgeGateOverride")
        XCTAssertEqual(AgeGateStore.loadStatus(), .notAdult)
        launchArgs.defaults.set("adult", forKey: "pinlineAgeGateOverride")
        XCTAssertEqual(AgeGateStore.loadStatus(), .adultVerified)
        // …an unknown override value is ignored (falls to the route rule).
        launchArgs.defaults.set("teen", forKey: "pinlineAgeGateOverride")
        XCTAssertEqual(AgeGateStore.overrideStatus, .adultVerified)
        // The iMessage screenshot mode counts as a screenshot route too.
        launchArgs.defaults.removeObject(forKey: "pinlineAgeGateOverride")
        launchArgs.defaults.removeObject(forKey: "pinlineScreenshotRoute")
        XCTAssertNil(AgeGateStore.overrideStatus)
        launchArgs.defaults.set("landing", forKey: "pinlineIMessageScreenshotMode")
        XCTAssertEqual(AgeGateStore.overrideStatus, .adultVerified)
        // Overrides never write through to the stored verdict.
        XCTAssertEqual(store.defaults.string(forKey: "pinline.ageGate.status"), "notAdult")
    }
}

@MainActor
final class AgeGateServiceTests: AgeGateIsolatedTestCase {

    func testVerifiedDeterminationIsPersistedAndPublished() async {
        let mock = MockAgeRangeRequester(outcome: .verifiedAdult)
        let service = AgeGateService(requester: mock)
        XCTAssertFalse(service.isAdultVerified)
        XCTAssertTrue(service.canRequestVerification)
        let result = await service.requestAdultVerification()
        XCTAssertTrue(result)
        XCTAssertTrue(service.isAdultVerified)
        XCTAssertEqual(AgeGateStore.loadStatus(), .adultVerified)
        XCTAssertEqual(mock.calls, 1)
        XCTAssertNil(service.feedbackMessage, "success needs no alert — content simply appears")
        XCTAssertFalse(service.canRequestVerification, "the Settings row disappears once verified")
        // A fresh service (next launch) reads the cached verdict.
        XCTAssertTrue(AgeGateService(requester: mock).isAdultVerified)
    }

    func testNotAdultAndDeclinedArePersistedAsNotAdultWithFeedback() async {
        for outcome in [AgeVerificationOutcome.notAdult, .declined] {
            AgeGateStore.saveStatus(.undetermined)
            let service = AgeGateService(requester: MockAgeRangeRequester(outcome: outcome))
            let result = await service.requestAdultVerification()
            XCTAssertFalse(result)
            XCTAssertEqual(AgeGateStore.loadStatus(), .notAdult, "\(outcome)")
            XCTAssertEqual(service.lastOutcome, outcome)
            XCTAssertEqual(service.feedbackMessage, AgeGatePolicy.feedbackMessage(for: outcome))
            XCTAssertNotNil(service.feedbackMessage)
            service.clearLastOutcome()
            XCTAssertNil(service.lastOutcome)
            XCTAssertNil(service.feedbackMessage)
        }
    }

    func testFailureDoesNotOverwriteThePriorStatus() async {
        AgeGateStore.saveStatus(.notAdult)
        let failure = AgeVerificationOutcome.failed(.ageRangeNotAvailable(detail: "no range"))
        let service = AgeGateService(requester: MockAgeRangeRequester(outcome: failure))
        let result = await service.requestAdultVerification()
        XCTAssertFalse(result)
        XCTAssertEqual(store.defaults.string(forKey: "pinline.ageGate.status"), "notAdult",
                       "a failed request determines nothing and must not touch the cache")
        XCTAssertEqual(service.lastOutcome, failure)
        XCTAssertNotNil(service.feedbackMessage, "failures are never silent")
    }

    func testAlreadyVerifiedShortCircuitsWithoutCallingTheSystem() async {
        AgeGateStore.saveStatus(.adultVerified)
        let mock = MockAgeRangeRequester(outcome: .notAdult)
        let service = AgeGateService(requester: mock)
        let result = await service.requestAdultVerification()
        XCTAssertTrue(result)
        XCTAssertEqual(mock.calls, 0)
        XCTAssertEqual(AgeGateStore.loadStatus(), .adultVerified)
    }

    func testUnavailableRequesterOffersNothingAndNeverCalls() async {
        let mock = MockAgeRangeRequester(isAvailable: false, outcome: .verifiedAdult)
        let service = AgeGateService(requester: mock)
        XCTAssertFalse(service.canRequestVerification)
        let result = await service.requestAdultVerification()
        XCTAssertFalse(result)
        XCTAssertEqual(mock.calls, 0)
        XCTAssertNil(service.lastOutcome)
    }

    func testOverrideHidesTheVerificationRow() {
        launchArgs.defaults.set("minor", forKey: "pinlineAgeGateOverride")
        let service = AgeGateService(requester: MockAgeRangeRequester())
        XCTAssertFalse(service.isAdultVerified)
        XCTAssertFalse(service.canRequestVerification, "a pinned demo answer must not offer verification")
    }
}
