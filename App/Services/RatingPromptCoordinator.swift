import Foundation
import KhanaKit

/// What view models tell the rating ask: a win just happened, or a win flow
/// just failed. A protocol so view-model tests can record calls without a
/// coordinator, `UserDefaults` or a clock.
@MainActor
protocol RatingSignals: AnyObject {
    func reportWin(_ trigger: RatingTrigger)
    /// A plan was generated for `weekStart`. Only a week that is new, and not
    /// the user's first, becomes a `.weekPlanned` win — see `RatingPromptPolicy`.
    func reportWeekGenerated(_ weekStart: String)
    func reportFailure()
}

/// Owns the rating ask's state: what is stored (active days, planned weeks,
/// when we last asked) and what lives only as long as the process (the pending
/// win, a failure this session, whether we already asked). The rules are in
/// `RatingPromptPolicy`; the calm-moment wait and the `requestReview` call are
/// in `RatingPromptHost`.
///
/// Spec: weekly-food-planner/docs/superpowers/specs/2026-12-01-app-rating-prompt-design.md
@MainActor
@Observable
final class RatingPromptCoordinator: RatingSignals {
    static let storageKey = "kkb.ratingPrompt.state"

    /// The win waiting for a calm moment. Observed by the host, which starts
    /// watching for calm whenever this changes.
    private(set) var pending: PendingWin?

    @ObservationIgnored private var state: RatingPromptState
    @ObservationIgnored private var hadFailure = false
    @ObservationIgnored private var askedThisSession = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// `-KKBNoReviewPrompt`: UI tests run debug builds, where the system alert
    /// shows on every request and would block their taps.
    @ObservationIgnored private let disabled: Bool
    /// `-KKBForceRatingPrompt`, debug only: skip eligibility (days, cooldown,
    /// session rules) to see the flow on demand. Expiry still applies.
    @ObservationIgnored private let bypassEligibility: Bool

    init(
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.defaults = defaults
        self.now = now
        if arguments.contains("-KKBResetState") {
            defaults.removeObject(forKey: Self.storageKey)
        }
        disabled = arguments.contains("-KKBNoReviewPrompt")
        #if DEBUG
        bypassEligibility = arguments.contains("-KKBForceRatingPrompt")
        #else
        bypassEligibility = false
        #endif
        state = Self.load(from: defaults)
    }

    private var nowMillis: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded()) }

    /// Counts today as a day the app was used. Safe to call on every foreground.
    func onForeground() {
        let today = RatingPromptPolicy.localDay(now(), timeZone: .current)
        let next = RatingPromptPolicy.recordActiveDay(state, today: today)
        guard next != state else { return }
        state = next
        save()
    }

    /// A newer win replaces a pending one, with a fresh timestamp.
    func reportWin(_ trigger: RatingTrigger) {
        pending = PendingWin(trigger: trigger, atMillis: nowMillis)
    }

    func reportWeekGenerated(_ weekStart: String) {
        let result = RatingPromptPolicy.recordWeekGenerated(state, weekStart: weekStart)
        if result.state != state {
            state = result.state
            save()
        }
        if result.isWin { reportWin(.weekPlanned) }
    }

    func reportFailure() {
        hadFailure = true
    }

    /// Called at a calm moment. Either way the pending win is spent: an
    /// eligible one becomes this session's ask, an ineligible or expired one is
    /// dropped so it can't fire later.
    func claimAsk() -> RatingTrigger? {
        guard let win = pending else { return nil }
        pending = nil
        guard !disabled else { return nil }
        let session = RatingSession(pending: win, hadFailure: hadFailure, askedThisSession: askedThisSession)
        let eligible = bypassEligibility
            ? !RatingPromptPolicy.isExpired(win, nowMillis: nowMillis)
            : RatingPromptPolicy.shouldAsk(state, session: session, nowMillis: nowMillis)
        guard eligible else { return nil }
        askedThisSession = true
        return win.trigger
    }

    /// Stamps the ask we just made. Returns the new state so the caller can
    /// report `active_days` and `ask_number`.
    @discardableResult
    func recordAsked() -> RatingPromptState {
        state = RatingPromptPolicy.recordAsked(state, nowMillis: nowMillis)
        save()
        return state
    }

    /// The user tapped "Rate the app": no automatic ask for a year.
    func recordManualRate() {
        state = RatingPromptPolicy.recordManualRate(state, nowMillis: nowMillis)
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// Unreadable data reads as a fresh install: the worst it costs is a later ask.
    private static func load(from defaults: UserDefaults) -> RatingPromptState {
        guard let data = defaults.data(forKey: storageKey),
              let state = try? JSONDecoder().decode(RatingPromptState.self, from: data)
        else { return RatingPromptState() }
        return state
    }
}
