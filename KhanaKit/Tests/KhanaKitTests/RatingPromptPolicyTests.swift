import XCTest
@testable import KhanaKit

/// Port-parity tests for the store-rating ask. Same table, same values, as
/// Android's `RatingPromptPolicyTest` — the two apps must not drift apart.
/// Spec: weekly-food-planner/docs/superpowers/specs/2026-12-01-app-rating-prompt-design.md
final class RatingPromptPolicyTests: XCTestCase {

    private let now: Int64 = 1_000_000_000_000
    private let day: Int64 = 86_400_000
    private let eligible = RatingPromptState(activeDayCount: 3)

    private var fresh: RatingSession {
        RatingSession(pending: PendingWin(trigger: .listSent, atMillis: now - 1_000))
    }

    private func pendingAt(_ atMillis: Int64) -> RatingSession {
        RatingSession(pending: PendingWin(trigger: .listSent, atMillis: atMillis))
    }

    // MARK: - shouldAsk

    func testAnEstablishedUserWithAFreshWinIsAsked() {
        XCTAssertTrue(RatingPromptPolicy.shouldAsk(eligible, session: fresh, nowMillis: now))
    }

    func testTwoActiveDaysIsTooEarly() {
        let state = RatingPromptState(activeDayCount: 2)
        XCTAssertFalse(RatingPromptPolicy.shouldAsk(state, session: fresh, nowMillis: now))
    }

    func testNoPendingWinNoAsk() {
        XCTAssertFalse(RatingPromptPolicy.shouldAsk(eligible, session: RatingSession(), nowMillis: now))
    }

    func testAWinJustInsideTenMinutesStillCounts() {
        XCTAssertTrue(RatingPromptPolicy.shouldAsk(eligible, session: pendingAt(now - 599_999), nowMillis: now))
    }

    func testAWinJustPastTenMinutesHasExpired() {
        XCTAssertFalse(RatingPromptPolicy.shouldAsk(eligible, session: pendingAt(now - 600_001), nowMillis: now))
    }

    func testAFailureThisSessionBlocks() {
        var session = fresh
        session.hadFailure = true
        XCTAssertFalse(RatingPromptPolicy.shouldAsk(eligible, session: session, nowMillis: now))
    }

    func testOnlyOneAskPerSession() {
        var session = fresh
        session.askedThisSession = true
        XCTAssertFalse(RatingPromptPolicy.shouldAsk(eligible, session: session, nowMillis: now))
    }

    func testCooldownHoldsAt119Days() {
        let state = RatingPromptState(activeDayCount: 3, lastAskedAtMillis: now - 119 * day)
        XCTAssertFalse(RatingPromptPolicy.shouldAsk(state, session: fresh, nowMillis: now))
    }

    func testCooldownEndsAt120Days() {
        let state = RatingPromptState(activeDayCount: 3, lastAskedAtMillis: now - 120 * day)
        XCTAssertTrue(RatingPromptPolicy.shouldAsk(state, session: fresh, nowMillis: now))
    }

    func testManualRateSuppressesFor364Days() {
        let state = RatingPromptState(activeDayCount: 3, manualRateAtMillis: now - 364 * day)
        XCTAssertFalse(RatingPromptPolicy.shouldAsk(state, session: fresh, nowMillis: now))
    }

    func testManualRateSuppressionEndsAt365Days() {
        let state = RatingPromptState(activeDayCount: 3, manualRateAtMillis: now - 365 * day)
        XCTAssertTrue(RatingPromptPolicy.shouldAsk(state, session: fresh, nowMillis: now))
    }

    // MARK: - Active days

    func testTheSameDayCountsOnce() {
        let once = RatingPromptPolicy.recordActiveDay(RatingPromptState(), today: "2026-12-01")
        let twice = RatingPromptPolicy.recordActiveDay(once, today: "2026-12-01")
        XCTAssertEqual(twice.activeDayCount, 1)
    }

    func testANewDayCounts() {
        let first = RatingPromptPolicy.recordActiveDay(RatingPromptState(), today: "2026-12-01")
        let second = RatingPromptPolicy.recordActiveDay(first, today: "2026-12-02")
        XCTAssertEqual(second.activeDayCount, 2)
        XCTAssertEqual(second.lastActiveDay, "2026-12-02")
    }

    func testLocalDayFollowsTheZoneAcrossMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        let formatter = ISO8601DateFormatter()
        let before = try XCTUnwrap(formatter.date(from: "2026-12-01T18:29:00Z"))
        let after = try XCTUnwrap(formatter.date(from: "2026-12-01T18:31:00Z"))
        XCTAssertEqual(RatingPromptPolicy.localDay(before, timeZone: zone), "2026-12-01")
        XCTAssertEqual(RatingPromptPolicy.localDay(after, timeZone: zone), "2026-12-02")
    }

    // MARK: - Planned weeks

    func testTheFirstGeneratedWeekIsNotAWin() {
        let result = RatingPromptPolicy.recordWeekGenerated(RatingPromptState(), weekStart: "2026-11-30")
        XCTAssertFalse(result.isWin)
        XCTAssertEqual(result.state.plannedWeeks, ["2026-11-30"])
    }

    func testASecondNewWeekIsAWin() {
        let first = RatingPromptPolicy.recordWeekGenerated(RatingPromptState(), weekStart: "2026-11-30")
        let second = RatingPromptPolicy.recordWeekGenerated(first.state, weekStart: "2026-12-07")
        XCTAssertTrue(second.isWin)
    }

    func testRegeneratingAKnownWeekChangesNothing() {
        let first = RatingPromptPolicy.recordWeekGenerated(RatingPromptState(), weekStart: "2026-11-30")
        let again = RatingPromptPolicy.recordWeekGenerated(first.state, weekStart: "2026-11-30")
        XCTAssertFalse(again.isWin)
        XCTAssertEqual(again.state, first.state)
    }

    func testPlannedWeeksKeepsTheTenMostRecent() {
        var state = RatingPromptState()
        let weeks = (1...12).map { String(format: "2026-01-%02d", $0) }
        for week in weeks {
            state = RatingPromptPolicy.recordWeekGenerated(state, weekStart: week).state
        }
        XCTAssertEqual(state.plannedWeeks.count, 10)
        XCTAssertEqual(state.plannedWeeks.first, weeks[2])
    }

    // MARK: - Recording

    func testRecordingAnAskStampsAndCounts() {
        let asked = RatingPromptPolicy.recordAsked(eligible, nowMillis: now)
        XCTAssertEqual(asked.lastAskedAtMillis, now)
        XCTAssertEqual(asked.askCount, 1)
    }

    func testRecordingAManualRateStamps() {
        let rated = RatingPromptPolicy.recordManualRate(eligible, nowMillis: now)
        XCTAssertEqual(rated.manualRateAtMillis, now)
    }
}
