import KhanaKit
import XCTest
@testable import KhanaKyaBanau

/// The rating coordinator, against an isolated `UserDefaults` suite and a
/// hand-driven clock. Case for case with Android's
/// `RatingPromptCoordinatorTest`, minus `releaseAsk` (`requestReview` cannot
/// fail visibly, so iOS has nothing to release), plus the launch arguments.
@MainActor
final class RatingPromptCoordinatorTests: XCTestCase {
    private var defaults: UserDefaults!
    private var clock = Date(timeIntervalSince1970: 1_000_000_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: UUID().uuidString)!
        clock = Date(timeIntervalSince1970: 1_000_000_000)
    }

    private func subject(arguments: [String] = []) -> RatingPromptCoordinator {
        RatingPromptCoordinator(defaults: defaults, now: { [unowned self] in clock }, arguments: arguments)
    }

    private func seed(_ state: RatingPromptState) throws {
        defaults.set(try JSONEncoder().encode(state), forKey: RatingPromptCoordinator.storageKey)
    }

    private func stored() throws -> RatingPromptState {
        let data = try XCTUnwrap(defaults.data(forKey: RatingPromptCoordinator.storageKey))
        return try JSONDecoder().decode(RatingPromptState.self, from: data)
    }

    private var nowMillis: Int64 { Int64(clock.timeIntervalSince1970 * 1000) }

    func testAWinBecomesPending() {
        let rating = subject()
        rating.reportWin(.listSent)
        XCTAssertEqual(rating.pending?.trigger, .listSent)
    }

    func testAnEligibleClaimReturnsTheTriggerOnce() throws {
        try seed(RatingPromptState(activeDayCount: 3))
        let rating = subject()
        rating.reportWin(.listSent)
        XCTAssertEqual(rating.claimAsk(), .listSent)
        XCTAssertNil(rating.pending)

        rating.reportWin(.planSent)
        XCTAssertNil(rating.claimAsk())
    }

    func testAFailureBlocksTheSession() throws {
        try seed(RatingPromptState(activeDayCount: 3))
        let rating = subject()
        rating.reportFailure()
        rating.reportWin(.orderPlaced)
        XCTAssertNil(rating.claimAsk())
    }

    func testAnIneligibleClaimDropsThePendingWin() throws {
        try seed(RatingPromptState(activeDayCount: 1))
        let rating = subject()
        rating.reportWin(.listSent)
        XCTAssertNil(rating.claimAsk())
        XCTAssertNil(rating.pending)
    }

    func testANewerWinReplacesThePendingOne() {
        let rating = subject()
        rating.reportWin(.listSent)
        clock = clock.addingTimeInterval(5)
        rating.reportWin(.orderPlaced)
        XCTAssertEqual(rating.pending, PendingWin(trigger: .orderPlaced, atMillis: nowMillis))
    }

    func testOnlyASecondNewWeekIsAWin() {
        let rating = subject()
        rating.reportWeekGenerated("2026-11-30")
        XCTAssertNil(rating.pending)
        rating.reportWeekGenerated("2026-12-07")
        XCTAssertEqual(rating.pending?.trigger, .weekPlanned)
    }

    func testBypassIgnoresDaysButNotExpiry() throws {
        try seed(RatingPromptState(activeDayCount: 0))
        let rating = subject(arguments: ["-KKBForceRatingPrompt"])
        rating.reportWin(.listSent)
        XCTAssertEqual(rating.claimAsk(), .listSent)

        rating.reportWin(.planSent)
        clock = clock.addingTimeInterval(601)
        XCTAssertNil(rating.claimAsk())
    }

    func testForegroundCountsADayOnce() throws {
        let rating = subject()
        rating.onForeground()
        rating.onForeground()
        XCTAssertEqual(try stored().activeDayCount, 1)
    }

    func testRecordAskedStampsTheStore() throws {
        let rating = subject()
        XCTAssertEqual(rating.recordAsked().askCount, 1)
        XCTAssertEqual(try stored().lastAskedAtMillis, nowMillis)
    }

    func testNoReviewPromptArgumentDisablesClaims() throws {
        try seed(RatingPromptState(activeDayCount: 3))
        let rating = subject(arguments: ["-KKBNoReviewPrompt"])
        rating.reportWin(.listSent)
        XCTAssertNil(rating.claimAsk())
    }

    func testResetStateArgumentClearsStoredState() throws {
        try seed(RatingPromptState(activeDayCount: 5))
        let rating = subject(arguments: ["-KKBResetState"])
        rating.onForeground()
        XCTAssertEqual(try stored().activeDayCount, 1)
    }
}
