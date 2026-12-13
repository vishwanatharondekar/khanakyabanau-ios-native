import KhanaKit
import XCTest
@testable import KhanaKyaBanau

/// The ordering state machine, against a fake gateway. Case for case with
/// Android's `InstamartViewModelTest`, plus the sign-in hand-off that is
/// iOS-only (`pendingSignInURL` / `signInFinished`).
@MainActor
final class InstamartViewModelTests: XCTestCase {
    private typealias F = InstamartFixtures

    private var gateway: FakeInstamartGateway!
    private var events: [AnalyticsEvent] = []
    private var placed: [PlacedOrder] = []
    private var reloads = 0
    private var rating: RecordingRatingSignals!

    override func setUp() async throws {
        gateway = FakeInstamartGateway()
        events = []
        placed = []
        reloads = 0
        rating = RecordingRatingSignals()
    }

    private func subject(listening: Bool = true) -> InstamartViewModel {
        let model = InstamartViewModel(
            gateway: gateway,
            track: { [unowned self] in events.append($0) },
            now: { F.now },
            rating: rating
        )
        if listening {
            model.onOrderPlaced = { [unowned self] in placed.append($0) }
            model.onReloadShopping = { [unowned self] in reloads += 1 }
        }
        return model
    }

    /// Available + connected, then straight into a review of `firstBuild`.
    private func inReview() async -> InstamartViewModel {
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)
        guard case .review = model.phase else {
            XCTFail("Expected a review, got \(model.phase)")
            return model
        }
        return model
    }

    private func review(_ model: InstamartViewModel) -> InstamartReview? {
        if case let .review(review) = model.phase { return review }
        return nil
    }

    // MARK: - Availability

    func testHiddenWithoutFlagOrSignedOutAndAsksNothingItNeedNot() async {
        let model = subject()

        await model.refresh(user: User(id: "u1", name: "Asha"))
        XCTAssertEqual(model.offer, .hidden)
        await model.refresh(user: nil)
        XCTAssertEqual(model.offer, .hidden)
        // The cheap gates refused, so not even the geo lookup ran.
        XCTAssertEqual(gateway.countryCalls, 0)

        gateway.countryResult = .success(nil)
        await model.refresh(user: F.flaggedUser)
        XCTAssertEqual(model.offer, .hidden)
        XCTAssertEqual(gateway.statusCalls, 0)

        gateway.countryResult = .success("US")
        await model.refresh(user: F.flaggedUser, force: true)
        XCTAssertEqual(model.offer, .hidden)
        XCTAssertEqual(gateway.statusCalls, 0)
    }

    func testServer404OrFailedStatusHidesTheButton() async {
        let model = subject()
        gateway.statusResult = .success(.unavailable)
        await model.refresh(user: F.flaggedUser)
        XCTAssertEqual(model.offer, .hidden)

        gateway.statusResult = .failure(InstamartFailure.rejected(message: "boom"))
        await model.refresh(user: F.flaggedUser, force: true)
        XCTAssertEqual(model.offer, .hidden)
    }

    func testRefreshDoesNotRepeatForTheSameUserAndCachesTheCountry() async {
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.refresh(user: F.flaggedUser)
        XCTAssertEqual(gateway.statusCalls, 1)
        XCTAssertEqual(model.offer, .available(connected: true))

        await model.refresh(user: F.flaggedUser, force: true)
        XCTAssertEqual(gateway.statusCalls, 2)
        XCTAssertEqual(gateway.countryCalls, 1)
    }

    // MARK: - Explaining
    //
    // Production logs showed most people who tapped the button never came back
    // from Swiggy's login page. Being dropped onto it unannounced is the step
    // the explainer exists for, so a tap while signed out opens it and nothing
    // more.

    func testNotConnectedTheTapExplainsFirstAndAsksSwiggyNothing() async {
        gateway.statusResult = .success(.disconnected)
        let model = subject()
        await model.refresh(user: F.flaggedUser)

        await model.order(F.request)
        XCTAssertEqual(model.phase, .explaining(returning: false))
        XCTAssertEqual(gateway.connectCalls, 0)
        XCTAssertNil(model.pendingSignInURL)
    }

    func testALapsedSessionGetsTheLogInAgainExplainer() async {
        gateway.statusResult = .success(.lapsed)
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        XCTAssertEqual(model.offer, .available(connected: false, hadSession: true))

        await model.order(F.request)
        XCTAssertEqual(model.phase, .explaining(returning: true))
    }

    func testNotNowClosesTheExplainerAndStartsNothing() async {
        gateway.statusResult = .success(.disconnected)
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)

        model.dismiss()
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(gateway.connectCalls, 0)
        // A later sign-in ending has nothing to finish.
        await model.signInFinished()
        XCTAssertTrue(gateway.buildRequests.isEmpty)
    }

    /// The explainer is a sheet, and it stays up through the sign-in: Swiggy's
    /// page is presented over it, so nothing is mid-dismissal when the
    /// authentication session needs somewhere to present from.
    func testTheSheetStaysUpFromTheExplainerThroughTheSignIn() {
        XCTAssertTrue(InstamartPhase.explaining(returning: false).showsSheet)
        XCTAssertTrue(InstamartPhase.explaining(returning: true, opening: true).showsSheet)
        XCTAssertTrue(InstamartPhase.connecting.showsSheet)
        XCTAssertFalse(InstamartPhase.idle.showsSheet)
    }

    // MARK: - Connecting

    func testNotConnectedContinueHandsOutTheSignInURLThenBuildsOnceConnected() async {
        gateway.statusResult = .success(.disconnected)
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        XCTAssertEqual(model.offer, .available(connected: false))

        await model.order(F.request)
        await model.continueSignIn()
        XCTAssertEqual(model.phase, .connecting)
        XCTAssertEqual(model.pendingSignInURL, URL(string: "https://swiggy.example/consent"))
        XCTAssertTrue(gateway.buildRequests.isEmpty)

        let gate = Gate<CartBuild>()
        gateway.build = { try await gate.wait() }
        gateway.statusResult = .success(.connected)
        let finishing = Task { await model.signInFinished() }
        await waitUntil { model.phase == .building }
        XCTAssertNil(model.pendingSignInURL)
        XCTAssertEqual(model.offer, .available(connected: true))
        // The request captured at the tap, carried across the round trip.
        XCTAssertEqual(gateway.buildRequests, [F.request.haveAlready])

        gate.open(.success(F.firstBuild))
        await finishing.value
        XCTAssertEqual(model.phase, .review(InstamartReview(build: F.firstBuild)))
        let built = events.filter { $0.action == AnalyticsEvents.Shopping.swiggyCartBuilt }
        XCTAssertEqual(built.count, 1)
        XCTAssertEqual(built.first?.parameters[AnalyticsProperties.matchedCount] as? Int, 2)
        XCTAssertEqual(built.first?.parameters[AnalyticsProperties.missedCount] as? Int, 1)
    }

    func testSignInEndingWithoutAConnectionGoesIdleAndSaysSo() async {
        gateway.statusResult = .success(.disconnected)
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)
        await model.continueSignIn()

        await model.signInFinished()
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.pendingSignInURL)
        XCTAssertEqual(model.offer, .available(connected: false))
        XCTAssertEqual(model.message, "Swiggy is not connected yet.")
        XCTAssertTrue(gateway.buildRequests.isEmpty)
    }

    func testSignInFinishedOutsideConnectingDoesNothing() async {
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.signInFinished()
        XCTAssertEqual(gateway.statusCalls, 1)
        XCTAssertEqual(model.phase, .idle)
    }

    func testASignInThatCannotStartKeepsTheExplainerOpenToTryAgain() async {
        gateway.statusResult = .success(.disconnected)
        gateway.connectResult = .failure(URLError(.timedOut))
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)
        await model.continueSignIn()
        XCTAssertEqual(model.phase, .explaining(returning: false, opening: false))
        XCTAssertNil(model.pendingSignInURL)
        XCTAssertEqual(model.message, "Could not start Swiggy sign-in.")
    }

    // MARK: - Building

    /// Used to be a toast saying to reconnect, with nothing to tap. It is the
    /// log-in-again explainer now, holding the same request, so logging in
    /// carries straight on to the cart.
    func testALapsedGrantDuringBuildAsksToLogInAgainAndKeepsTheRequest() async {
        gateway.build = { throw InstamartFailure.reconnect(message: "Swiggy session expired") }
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)

        XCTAssertEqual(model.phase, .explaining(returning: true))
        XCTAssertEqual(model.offer, .available(connected: false, hadSession: true))
        XCTAssertNil(model.message)

        await model.continueSignIn()
        gateway.build = { F.firstBuild }
        gateway.statusResult = .success(.connected)
        await model.signInFinished()
        XCTAssertEqual(model.phase, .review(InstamartReview(build: F.firstBuild)))
        XCTAssertEqual(gateway.buildRequests, [F.request.haveAlready, F.request.haveAlready])
    }

    func testALapsedGrantAtCheckoutAsksToLogInAgain() async {
        gateway.checkoutReply = { throw InstamartFailure.reconnect(message: "Swiggy session expired") }
        let model = await inReview()

        await model.placeOrder(expectedTotal: 120)
        XCTAssertEqual(model.phase, .explaining(returning: true))
    }

    func testANetworkFailureDuringBuildClosesWithTheActionsOwnLine() async {
        gateway.build = { throw APIError.offline }
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)

        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.message, "Could not build a Swiggy cart.")
    }

    func testCancelBuildDropsAResponseThatLandsAfterwards() async {
        let gate = Gate<CartBuild>()
        gateway.build = { try await gate.wait() }
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        let ordering = Task { await model.order(F.request) }
        await waitUntil { model.phase == .building }

        model.cancelBuild()
        gate.open(.success(F.firstBuild))
        await ordering.value

        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.message)
        XCTAssertFalse(events.contains { $0.action == AnalyticsEvents.Shopping.swiggyCartBuilt })

        // And the flow is free for the next tap.
        gateway.build = { F.firstBuild }
        await model.order(F.request)
        XCTAssertEqual(model.phase, .review(InstamartReview(build: F.firstBuild)))
    }

    // MARK: - Review

    func testRebuildSendsTheKeptLinesAndRemembersTheRestAsRemoved() async {
        let model = await inReview()
        let onionOnly = CartBuild(
            plan: CartPlan(lines: [F.onion], misses: ["Saffron"]),
            cart: F.firstBuild.cart,
            priced: F.firstBuild.priced
        )
        gateway.rebuild = { onionOnly }

        await model.rebuild(keptSpinIds: ["s1"])
        XCTAssertEqual(gateway.rebuildRequests.last?.lines, [F.onion])
        XCTAssertEqual(gateway.rebuildRequests.last?.misses, ["Saffron"])
        XCTAssertEqual(model.phase, .review(InstamartReview(build: onionOnly, removed: [F.tomato])))

        // Putting tomato back draws it from `removed`.
        gateway.rebuild = { F.firstBuild }
        await model.rebuild(keptSpinIds: ["s1", "s2"])
        XCTAssertEqual(gateway.rebuildRequests.last?.lines, [F.onion, F.tomato])
        XCTAssertEqual(model.phase, .review(InstamartReview(build: F.firstBuild, removed: [])))
    }

    func testRebuildAndCheckoutCannotOverlap() async {
        let model = await inReview()
        let gate = Gate<CartBuild>()
        gateway.rebuild = { try await gate.wait() }

        let rebuilding = Task { await model.rebuild(keptSpinIds: ["s1"]) }
        await waitUntil { self.gateway.rebuildRequests.count == 1 }
        XCTAssertEqual(review(model)?.rebuilding, true)
        await model.placeOrder(expectedTotal: 120)
        await model.rebuild(keptSpinIds: ["s2"])
        XCTAssertTrue(gateway.checkoutRequests.isEmpty)
        XCTAssertEqual(gateway.rebuildRequests.count, 1)

        gate.open(.success(F.firstBuild))
        await rebuilding.value
        XCTAssertEqual(gateway.rebuildRequests.count, 1)
        XCTAssertEqual(review(model)?.busy, false)
    }

    func testARateLimitedRebuildKeepsTheReviewOpenForAManualRetry() async {
        let model = await inReview()
        gateway.rebuild = { throw InstamartFailure.rateLimited(message: "Slow down", retryAfterSeconds: 30) }

        await model.rebuild(keptSpinIds: ["s1"])
        XCTAssertEqual(model.phase, .review(InstamartReview(build: F.firstBuild)))
        XCTAssertEqual(model.message, "Slow down")
        XCTAssertEqual(gateway.rebuildRequests.count, 1, "never retried")
    }

    // MARK: - Checkout

    func testUnrecordedCheckoutBuildsTheOrderHereAndHandsItToTheList() async {
        let model = await inReview()
        gateway.checkoutReply = { CheckoutResponse(orderId: "o1", total: "", recorded: false) }

        await model.placeOrder(expectedTotal: 120)

        let items = [OrderedItem(name: "onion", display: "Onion")]
        XCTAssertEqual(gateway.checkoutRequests.count, 1)
        XCTAssertEqual(gateway.checkoutRequests.first?.total, 120)
        XCTAssertEqual(gateway.checkoutRequests.first?.week, F.week)
        XCTAssertEqual(gateway.checkoutRequests.first?.items, items)

        let iso = InstamartOrders.toISOString(epochMillis: F.nowMillis)
        let expected = StoredOrder(
            orderId: "o1", placedAt: iso, total: "₹120.00", status: "live", checkedAt: iso, items: items
        )
        XCTAssertEqual(placed, [PlacedOrder(order: expected, recorded: false, weekStartDate: F.week)])
        XCTAssertEqual(model.phase, .placed(order: expected, stillToBuy: ["Saffron", "Tomato"]))
        XCTAssertEqual(events.last?.action, AnalyticsEvents.Shopping.swiggyOrderPlaced)
        XCTAssertEqual(events.last?.parameters[AnalyticsProperties.total] as? Double, 120)

        model.dismissPlaced()
        XCTAssertEqual(model.phase, .idle)
    }

    // MARK: - Rating signals

    func testPlacingAnOrderReportsAWin() async {
        let model = await inReview()
        await model.placeOrder(expectedTotal: 120)
        XCTAssertEqual(rating.wins, [.orderPlaced])
    }

    func testAFailedCheckoutReportsAFailure() async {
        let model = await inReview()
        gateway.checkoutReply = { throw InstamartFailure.rejected(message: "Below the minimum order.") }

        await model.placeOrder(expectedTotal: 120)
        XCTAssertEqual(rating.failures, 1)
        XCTAssertTrue(rating.wins.isEmpty)
    }

    func testRecordedCheckoutUsesTheServersOrder() async {
        let model = await inReview()
        let serverOrder = StoredOrder(orderId: "o9", placedAt: "2026-10-08T10:00:00.000Z", total: "₹118.00")
        gateway.checkoutReply = {
            CheckoutResponse(orderId: "o9", total: "₹118.00", order: serverOrder, recorded: true)
        }

        await model.placeOrder(expectedTotal: 120)

        XCTAssertEqual(placed, [PlacedOrder(order: serverOrder, recorded: true, weekStartDate: F.week)])
        guard case let .placed(order, _) = model.phase else { return XCTFail("Expected placed") }
        XCTAssertEqual(order, serverOrder)
    }

    func testRecordedWithoutAnOrderIsTreatedAsUnrecorded() async {
        let model = await inReview()
        gateway.checkoutReply = { CheckoutResponse(orderId: "o2", total: "₹119.00", order: nil, recorded: true) }

        await model.placeOrder(expectedTotal: 120)

        XCTAssertEqual(placed.first?.recorded, false)
        XCTAssertEqual(placed.first?.order.orderId, "o2")
        XCTAssertEqual(placed.first?.order.total, "₹119.00")
    }

    func testStillToBuyIncludesLinesTheUserRemoved() async {
        let model = await inReview()
        let onionOnly = CartBuild(
            plan: CartPlan(lines: [F.onion], misses: ["Saffron"]),
            cart: F.firstBuild.cart,
            priced: [F.priced(F.onion, inCart: true)]
        )
        gateway.rebuild = { onionOnly }
        await model.rebuild(keptSpinIds: ["s1"])

        await model.placeOrder(expectedTotal: 80)
        guard case let .placed(_, stillToBuy) = model.phase else { return XCTFail("Expected placed") }
        XCTAssertEqual(stillToBuy, ["Saffron", "Tomato"])
    }

    func testRepricedClosesTheReviewWithTheServersWords() async {
        let model = await inReview()
        gateway.checkoutReply = { throw InstamartFailure.repriced(message: "The total changed to ₹130.") }

        await model.placeOrder(expectedTotal: 120)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.message, "The total changed to ₹130.")
        XCTAssertTrue(placed.isEmpty)
    }

    func testExpiredClosesTheReviewToo() async {
        let model = await inReview()
        gateway.rebuild = { throw InstamartFailure.expired(message: "Your cart expired.") }

        await model.rebuild(keptSpinIds: ["s1"])
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.message, "Your cart expired.")
    }

    func testARejectedCheckoutStaysOnTheReviewWithTheButtonLive() async {
        let model = await inReview()
        gateway.checkoutReply = { throw InstamartFailure.rejected(message: "Below the minimum order.") }

        await model.placeOrder(expectedTotal: 120)
        XCTAssertEqual(review(model)?.placing, false)
        XCTAssertEqual(model.message, "Below the minimum order.")
        XCTAssertEqual(reloads, 0)
    }

    func testAnUnconfirmedCheckoutClosesAndAsksTheListToReload() async {
        let model = await inReview()
        gateway.checkoutReply = { throw InstamartFailure.checkoutUnconfirmed(message: "Check your Swiggy orders.") }

        await model.placeOrder(expectedTotal: 120)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.message, "Check your Swiggy orders.")
        XCTAssertEqual(reloads, 1)
        XCTAssertTrue(placed.isEmpty)
        XCTAssertEqual(gateway.checkoutRequests.count, 1, "never retried")
    }

    func testDismissIsRefusedWhilePlacingAndTheOrderStillLands() async {
        let model = await inReview()
        let gate = Gate<CheckoutResponse>()
        gateway.checkoutReply = { try await gate.wait() }

        let placing = Task { await model.placeOrder(expectedTotal: 120) }
        await waitUntil { self.gateway.checkoutRequests.count == 1 }
        model.dismiss()
        XCTAssertEqual(review(model)?.placing, true)

        gate.open(.success(CheckoutResponse(orderId: "o1")))
        await placing.value
        guard case .placed = model.phase else { return XCTFail("Expected placed") }
        XCTAssertEqual(placed.map(\.order.orderId), ["o1"])
    }

    func testAnOrderPlacedWithNobodyListeningIsDeliveredOnceSomeoneIs() async {
        let model = subject(listening: false)
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)
        await model.placeOrder(expectedTotal: 120)
        XCTAssertTrue(placed.isEmpty)

        model.onOrderPlaced = { [unowned self] in placed.append($0) }
        XCTAssertEqual(placed.map(\.order.orderId), ["o1"])
        // Delivered once, not on every re-assignment.
        model.onOrderPlaced = { [unowned self] in placed.append($0) }
        XCTAssertEqual(placed.count, 1)
    }

    func testDismissClosesAReviewAndALogoutResetsTheFlow() async {
        let model = await inReview()
        model.dismiss()
        XCTAssertEqual(model.phase, .idle)

        await model.order(F.request)
        guard case .review = model.phase else { return XCTFail("Expected a review") }
        await model.refresh(user: nil)
        XCTAssertEqual(model.offer, .hidden)
        XCTAssertEqual(model.phase, .idle)
    }

    // MARK: - Funnel events
    //
    // One event per step, named and shaped as on the web and Android, so one
    // Mixpanel funnel covers all three. The table is in the webapp's
    // feature-readmes/SWIGGY_INSTAMART.md.

    /// The properties of every `action` event so far.
    private func fired(_ action: String) -> [[String: Any]] {
        events.filter { $0.action == action }.map(\.parameters)
    }

    func testTheButtonIsCountedOncePerWeekWithWhatATapWouldDo() async {
        gateway.statusResult = .success(.lapsed)
        let model = subject()
        await model.refresh(user: F.flaggedUser)

        model.onButtonShown(week: F.week, toBuyCount: 3)
        model.onButtonShown(week: F.week, toBuyCount: 3)
        let shown = fired(AnalyticsEvents.Shopping.swiggyButtonShown)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown.first?["connected"] as? Bool, false)
        XCTAssertEqual(shown.first?["had_session"] as? Bool, true)
        XCTAssertEqual(shown.first?["to_buy_count"] as? Int, 3)
        XCTAssertEqual(shown.first?["week_start"] as? String, F.week)
        XCTAssertTrue(events.allSatisfy { $0.category == "shopping" && $0.label == "instamart" })
    }

    func testAHiddenButtonIsNotCountedAsShown() async {
        gateway.statusResult = .success(.unavailable)
        let model = subject()
        await model.refresh(user: F.flaggedUser)

        model.onButtonShown(week: F.week, toBuyCount: 3)
        XCTAssertTrue(fired(AnalyticsEvents.Shopping.swiggyButtonShown).isEmpty)
    }

    func testTheTapRecordsHowManyItemsArePicked() async {
        gateway.statusResult = .success(.disconnected)
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        var request = F.request
        request.pickedCount = 2
        await model.order(request)

        XCTAssertEqual(fired(AnalyticsEvents.Shopping.swiggyButtonTap).first?["picked_count"] as? Int, 2)
    }

    func testTheTapTheExplainerAndPuttingItOffAreRecorded() async {
        gateway.statusResult = .success(.disconnected)
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)
        model.dismiss()

        let tap = fired(AnalyticsEvents.Shopping.swiggyButtonTap)
        XCTAssertEqual(tap.count, 1)
        XCTAssertEqual(tap.first?["connected"] as? Bool, false)
        XCTAssertEqual(tap.first?["to_buy_count"] as? Int, 3)
        XCTAssertEqual(tap.first?["picked_count"] as? Int, 0)
        let shown = fired(AnalyticsEvents.Shopping.swiggyExplainerShown)
        XCTAssertEqual(shown.first?["variant"] as? String, "first")
        XCTAssertEqual(shown.first?["trigger"] as? String, "tap")
        let dismissed = fired(AnalyticsEvents.Shopping.swiggyExplainerDismiss)
        XCTAssertEqual(dismissed.count, 1)
        XCTAssertEqual(dismissed.first?["variant"] as? String, "first")
        XCTAssertEqual(dismissed.first?["week_start"] as? String, F.week)
    }

    func testTheSignInStartingAndAStartThatFailedAreRecorded() async {
        gateway.statusResult = .success(.lapsed)
        gateway.connectResult = .failure(URLError(.timedOut))
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)
        await model.continueSignIn()

        XCTAssertEqual(fired(AnalyticsEvents.Shopping.swiggySignInStart).first?["variant"] as? String, "returning")
        XCTAssertEqual(fired(AnalyticsEvents.Shopping.swiggySignInResult).map { $0["outcome"] as? String }, ["start_failed"])
    }

    func testHowTheSignInCameBackIsRecorded() async {
        gateway.statusResult = .success(.disconnected)
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)
        await model.continueSignIn()
        await model.signInFinished()

        await model.order(F.request)
        await model.continueSignIn()
        gateway.statusResult = .success(.connected)
        await model.signInFinished()

        XCTAssertEqual(
            fired(AnalyticsEvents.Shopping.swiggySignInResult).map { $0["outcome"] as? String },
            ["not_connected", "connected"]
        )
    }

    func testALapsedSessionFoundWhileBuildingIsRecordedWithTheExplainerItOpens() async {
        gateway.build = { throw InstamartFailure.reconnect(message: "Swiggy session expired") }
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)

        let failed = fired(AnalyticsEvents.Shopping.swiggyCartBuildFailed)
        XCTAssertEqual(failed.first?["reason"] as? String, "reconnect")
        XCTAssertEqual(failed.first?["stage"] as? String, "build")
        let shown = fired(AnalyticsEvents.Shopping.swiggyExplainerShown)
        XCTAssertEqual(shown.first?["variant"] as? String, "returning")
        XCTAssertEqual(shown.first?["trigger"] as? String, "reconnect")
    }

    func testAFailedBuildIsRecordedWithTheServersReason() async {
        gateway.build = { throw InstamartFailure.rejected(message: "No address", code: "no_address", status: 422) }
        let model = subject()
        await model.refresh(user: F.flaggedUser)
        await model.order(F.request)

        XCTAssertEqual(fired(AnalyticsEvents.Shopping.swiggyCartBuildFailed).map { $0["reason"] as? String }, ["no_address"])
    }

    func testItemsTakenOutOfTheCartAreRecorded() async {
        let model = await inReview()
        await model.rebuild(keptSpinIds: [])

        let rebuilt = fired(AnalyticsEvents.Shopping.swiggyCartRebuild)
        XCTAssertEqual(rebuilt.first?["kept_count"] as? Int, 0)
        XCTAssertEqual(rebuilt.first?["removed_count"] as? Int, F.firstBuild.plan.lines.count)
    }

    func testTheConfirmAndWhyTheOrderFailedAreRecorded() async {
        gateway.checkoutReply = {
            throw InstamartFailure.rejected(message: "Too large", code: "over_limit", status: 422)
        }
        let model = await inReview()
        await model.placeOrder(expectedTotal: 120)

        let confirm = fired(AnalyticsEvents.Shopping.swiggyOrderConfirm)
        XCTAssertEqual(confirm.first?["total"] as? Double, 120)
        XCTAssertEqual(confirm.first?["item_count"] as? Int, 1)
        XCTAssertEqual(fired(AnalyticsEvents.Shopping.swiggyOrderFailed).map { $0["reason"] as? String }, ["over_limit"])
    }

    func testClosingTheReviewWithoutOrderingIsRecorded() async {
        let model = await inReview()
        model.dismiss()

        XCTAssertEqual(fired(AnalyticsEvents.Shopping.swiggyReviewCancel).map { $0["item_count"] as? Int }, [1])
    }
}

/// Records what the view model reports to the rating ask.
@MainActor
final class RecordingRatingSignals: RatingSignals {
    private(set) var wins: [RatingTrigger] = []
    private(set) var weeks: [String] = []
    private(set) var failures = 0

    func reportWin(_ trigger: RatingTrigger) { wins.append(trigger) }
    func reportWeekGenerated(_ weekStart: String) { weeks.append(weekStart) }
    func reportFailure() { failures += 1 }
}
