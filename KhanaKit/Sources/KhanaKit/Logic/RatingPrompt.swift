import Foundation

/// When to ask for an App Store rating. Pure: the coordinator in the app target
/// owns storage, the clock and the session; this decides.
///
/// Same rules, constants and test table as Android's `RatingPromptPolicy`
/// (`:core:model`). Spec:
/// weekly-food-planner/docs/superpowers/specs/2026-12-01-app-rating-prompt-design.md
///
/// The OS sheet (`requestReview`) is the only in-app ask; there is no
/// "Enjoying the app?" question before it — Play policy forbids that, so both
/// apps pick satisfied users by what they just did instead.

/// A user-initiated task that just succeeded. Raw values are the Mixpanel
/// `trigger` property, shared with Android.
public enum RatingTrigger: String, Codable, Sendable, CaseIterable {
    /// Instamart checkout succeeded.
    case orderPlaced = "order_placed"
    /// Shopping list shared, copied, or exported as PDF.
    case listSent = "list_sent"
    /// Week plan exported as PDF.
    case planSent = "plan_sent"
    /// A plan generated for a week the user hasn't generated before — and
    /// not their first, which onboarding fills in.
    case weekPlanned = "week_planned"
}

/// What survives relaunches. Per install, on the device; never per account.
public struct RatingPromptState: Codable, Equatable, Sendable {
    public var activeDayCount: Int
    /// `yyyy-MM-dd` in the device's zone, so a day is counted once.
    public var lastActiveDay: String?
    /// Week start dates the user has generated, most recent last, capped at
    /// `RatingPromptPolicy.maxPlannedWeeks`.
    public var plannedWeeks: [String]
    public var lastAskedAtMillis: Int64?
    public var askCount: Int
    public var manualRateAtMillis: Int64?

    public init(
        activeDayCount: Int = 0,
        lastActiveDay: String? = nil,
        plannedWeeks: [String] = [],
        lastAskedAtMillis: Int64? = nil,
        askCount: Int = 0,
        manualRateAtMillis: Int64? = nil
    ) {
        self.activeDayCount = activeDayCount
        self.lastActiveDay = lastActiveDay
        self.plannedWeeks = plannedWeeks
        self.lastAskedAtMillis = lastAskedAtMillis
        self.askCount = askCount
        self.manualRateAtMillis = manualRateAtMillis
    }
}

/// A win waiting for a calm moment. Held in memory only, so a cold start can
/// never trigger an ask.
public struct PendingWin: Equatable, Sendable {
    public var trigger: RatingTrigger
    public var atMillis: Int64

    public init(trigger: RatingTrigger, atMillis: Int64) {
        self.trigger = trigger
        self.atMillis = atMillis
    }
}

/// What lives and dies with the app process.
public struct RatingSession: Equatable, Sendable {
    public var pending: PendingWin?
    /// A win flow failed this session (generation, Instamart, an export): the
    /// user hit friction, so no ask until the process restarts.
    public var hadFailure: Bool
    public var askedThisSession: Bool

    public init(pending: PendingWin? = nil, hadFailure: Bool = false, askedThisSession: Bool = false) {
        self.pending = pending
        self.hadFailure = hadFailure
        self.askedThisSession = askedThisSession
    }
}

public enum RatingPromptPolicy {
    public static let minActiveDays = 3
    /// Matches Apple's 3-per-365-days quota, so each of our asks can show.
    public static let cooldownDays: Int64 = 120
    /// Someone who tapped "Rate the app" has probably rated already.
    public static let manualRateSuppressDays: Int64 = 365
    /// How long the screen must stay calm after a win before asking.
    public static let calmMillis: Int64 = 2_000
    /// A win older than this is forgotten, so a next-day reopen is not an ask on launch.
    public static let pendingWinTTLMillis: Int64 = 600_000
    public static let maxPlannedWeeks = 10

    private static let dayMillis: Int64 = 86_400_000

    /// `yyyy-MM-dd` for `date` in `timeZone`, Gregorian regardless of the
    /// user's calendar setting.
    public static func localDay(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public static func recordActiveDay(_ state: RatingPromptState, today: String) -> RatingPromptState {
        guard state.lastActiveDay != today else { return state }
        var next = state
        next.activeDayCount += 1
        next.lastActiveDay = today
        return next
    }

    /// Records a generated week. A win only when the week is new *and* the
    /// user has generated another before it.
    public static func recordWeekGenerated(
        _ state: RatingPromptState, weekStart: String
    ) -> (state: RatingPromptState, isWin: Bool) {
        guard !state.plannedWeeks.contains(weekStart) else { return (state, false) }
        var next = state
        next.plannedWeeks = Array((state.plannedWeeks + [weekStart]).suffix(maxPlannedWeeks))
        return (next, !state.plannedWeeks.isEmpty)
    }

    public static func isExpired(_ pending: PendingWin, nowMillis: Int64) -> Bool {
        nowMillis - pending.atMillis > pendingWinTTLMillis
    }

    public static func shouldAsk(_ state: RatingPromptState, session: RatingSession, nowMillis: Int64) -> Bool {
        guard let pending = session.pending, !isExpired(pending, nowMillis: nowMillis) else { return false }
        guard !session.hadFailure, !session.askedThisSession else { return false }
        guard state.activeDayCount >= minActiveDays else { return false }
        if let asked = state.lastAskedAtMillis, nowMillis - asked < cooldownDays * dayMillis { return false }
        if let rated = state.manualRateAtMillis, nowMillis - rated < manualRateSuppressDays * dayMillis { return false }
        return true
    }

    public static func recordAsked(_ state: RatingPromptState, nowMillis: Int64) -> RatingPromptState {
        var next = state
        next.lastAskedAtMillis = nowMillis
        next.askCount += 1
        return next
    }

    public static func recordManualRate(_ state: RatingPromptState, nowMillis: Int64) -> RatingPromptState {
        var next = state
        next.manualRateAtMillis = nowMillis
        return next
    }
}
