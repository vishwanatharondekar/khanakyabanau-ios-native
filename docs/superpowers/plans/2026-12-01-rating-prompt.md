# Store Rating Prompt (iOS) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ask established users for an App Store rating with `requestReview` right after a win, and add an always-available "Rate the app" row in Me. Track both in Mixpanel.

**Architecture:** The rules are a pure policy in `KhanaKit`, the same rules and test table as Android's `RatingPromptPolicy`. A `@MainActor @Observable` coordinator in the app target keeps the persisted state (`UserDefaults`, JSON) and the in-memory session state. View models report wins and failures through a `RatingSignals` protocol. A view modifier on `HomeView` checks twice a second, while a win is pending: the app is active, the user is on a main tab, and nothing is presented. Once that has held for 2 seconds, it calls `requestReview`.

**Tech Stack:** Swift, SwiftUI, StoreKit (`@Environment(\.requestReview)`, iOS 16+; the target is 17.0), XCTest, XcodeGen.

**Spec:** `weekly-food-planner/docs/superpowers/specs/2026-12-01-app-rating-prompt-design.md`. Android counterpart: `khanakyabanau-android-native/docs/superpowers/plans/2026-12-01-rating-prompt.md`.

## Global Constraints

- `minActiveDays = 3`, `cooldownDays = 120`, `manualRateSuppressDays = 365`, `calmMillis = 2000`, `pendingWinTTLMillis = 600_000`, `maxPlannedWeeks = 10`.
- Trigger raw values: `order_placed`, `list_sent`, `plan_sent`, `week_planned`.
- Mixpanel: category `rating`; actions `prompt_requested`, `link_open` (iOS has no `prompt_closed` or `prompt_error`).
- Properties: `trigger`, `active_days`, `ask_number`, `source` (`"me"`), `destination` (always `"store_app"`).
- The store link is `https://apps.apple.com/app/id<appStoreID>?action=write-review`, with `appStoreID = "6804193865"` read from `Brand.current.stores`.
- The "Rate the app" row never calls `requestReview`.
- Launch arguments:
  - `-KKBResetState` also clears the rating state.
  - `-KKBNoReviewPrompt` makes `claimAsk()` always return nil.
  - `-KKBForceRatingPrompt` (`#if DEBUG` only) skips eligibility but not expiry.
- New files need `xcodegen generate` before `xcodebuild`.
- No commits unless the user asks.

## Review Focus

1. **The share sheet is presented by UIKit** (`SharePresenter`), not by SwiftUI state, so `HomeView` can't see it. The "nothing presented" check must walk every foreground window's view-controller tree for a `presentedViewController`. Task 4 pins this in `UIApplication.kkbIsPresentingAnything`.
2. **A system permission alert or Control Center makes the app `.inactive`.** Calm requires `UIApplication.shared.applicationState == .active`. Task 4.
3. **A Today drill-down (Tomorrow or Meal Detail) is not a main tab.** `onMainTab = tab != .today || path.isEmpty`. Task 4.
4. **A newer win replaces a pending one**, and an ineligible claim drops it. Task 3 tests.
5. **UI tests run debug builds, where the alert always shows.** Every `AppUITests` launch passes `-KKBNoReviewPrompt`. Task 5.

---

### Task 1: Pure policy in KhanaKit, and the store ID in `Brand`

**Files:**
- Create: `KhanaKit/Sources/KhanaKit/Logic/RatingPrompt.swift`
- Modify: `KhanaKit/Sources/KhanaKit/Logic/Brand.swift`
- Test: `KhanaKit/Tests/KhanaKitTests/RatingPromptPolicyTests.swift`, and `BrandTests.swift` (one assertion added)

**Interfaces:**
- Produces, all `public`:
  - `enum RatingTrigger: String, Codable, Sendable { case orderPlaced = "order_placed", listSent = "list_sent", planSent = "plan_sent", weekPlanned = "week_planned" }`
  - `struct RatingPromptState: Codable, Equatable, Sendable { activeDayCount: Int = 0, lastActiveDay: String? = nil, plannedWeeks: [String] = [], lastAskedAtMillis: Int64? = nil, askCount: Int = 0, manualRateAtMillis: Int64? = nil }`, with a memberwise public init whose parameters all have defaults
  - `struct PendingWin: Equatable, Sendable { trigger: RatingTrigger; atMillis: Int64 }`
  - `struct RatingSession: Equatable, Sendable { pending: PendingWin? = nil; hadFailure = false; askedThisSession = false }`
  - `enum RatingPromptPolicy`, holding the constants above plus:
    - `static func localDay(_ date: Date, timeZone: TimeZone) -> String` (`yyyy-MM-dd`, Gregorian)
    - `static func recordActiveDay(_ state:, today: String) -> RatingPromptState`
    - `static func recordWeekGenerated(_ state:, weekStart: String) -> (state: RatingPromptState, isWin: Bool)`
    - `static func isExpired(_ pending: PendingWin, nowMillis: Int64) -> Bool` (expired when the elapsed time is `> pendingWinTTLMillis`)
    - `static func shouldAsk(_ state:, session:, nowMillis: Int64) -> Bool`
    - `static func recordAsked(_ state:, nowMillis:) -> RatingPromptState`
    - `static func recordManualRate(_ state:, nowMillis:) -> RatingPromptState`
  - `struct BrandStores: Hashable, Sendable { public var appStoreID: String }`. Add `Brand.stores` as a new `init` parameter; `current` uses `"6804193865"`.

- [ ] **Step 1: Write `RatingPromptPolicyTests`.** Port Android's `RatingPromptPolicyTest` one for one: same fixture (`now = 1_000_000_000_000`, `DAY = 86_400_000`), same 20 cases, same values. The test names become `testAnEstablishedUserWithAFreshWinIsAsked`, and so on. The midnight case uses `TimeZone(identifier: "Asia/Kolkata")`, `2026-12-01T18:29:00Z` → `"2026-12-01"`, and `18:31:00Z` → `"2026-12-02"`. Add to `BrandTests`: `XCTAssertEqual(Brand.current.stores.appStoreID, "6804193865")`.
- [ ] **Step 2: Run and confirm the tests fail.** `cd KhanaKit && swift test --filter RatingPromptPolicyTests`. Expected: build error, `cannot find 'RatingPromptPolicy'`.
- [ ] **Step 3: Implement `RatingPrompt.swift` and the `Brand` change.**
- [ ] **Step 4: Run and confirm the tests pass.** `cd KhanaKit && swift test`. Expected: all pass, including the 20 new cases.

### Task 2: Analytics vocabulary

**Files:**
- Modify: `App/Core/AnalyticsEvents.swift`

**Interfaces:**
- Produces:
  - `AnalyticsEvents.Category.rating = "rating"`
  - `enum AnalyticsEvents.Rating { static let promptRequested = "prompt_requested"; static let linkOpen = "link_open" }`
  - `AnalyticsProperties.activeDays = "active_days"`, `.askNumber = "ask_number"`, `.destination = "destination"`. `trigger` and `source` already exist.

- [ ] **Step 1: Add the constants.** They are compiled in Task 3's run.

### Task 3: The coordinator

**Files:**
- Create: `App/Services/RatingPromptCoordinator.swift`
- Modify: `App/AppEnvironment.swift` (add `let rating: RatingPromptCoordinator`)
- Test: `AppTests/RatingPromptCoordinatorTests.swift`

**Interfaces:**
- Consumes: Task 1's types.
- Produces:
  - `@MainActor protocol RatingSignals: AnyObject { func reportWin(_ trigger: RatingTrigger); func reportWeekGenerated(_ weekStart: String); func reportFailure() }`
  - `@MainActor @Observable final class RatingPromptCoordinator: RatingSignals`:
    - `init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init, arguments: [String] = ProcessInfo.processInfo.arguments)`
    - `private(set) var pending: PendingWin?`
    - `func onForeground()`
    - `func claimAsk() -> RatingTrigger?`
    - `func recordAsked() -> RatingPromptState`
    - `func recordManualRate()`
  - State lives in `defaults` under the key `"kkb.ratingPrompt.state"` as JSON. The init removes that key when `arguments` contains `-KKBResetState`. It sets `disabled` from `-KKBNoReviewPrompt`, and `bypassEligibility` from `-KKBForceRatingPrompt` only `#if DEBUG`.
  - `claimAsk` behaves exactly like Android's: if the claim passes, clear the pending win, set `askedThisSession`, return the trigger. Otherwise clear the pending win and return nil. It always returns nil when `disabled`. There is no `releaseAsk`, because `requestReview` cannot fail visibly.

- [ ] **Step 1: Write `RatingPromptCoordinatorTests`.** Each test uses a fresh `UserDefaults(suiteName: UUID().uuidString)!` and a mutable `now`. Port Android's coordinator tests, except `releaseAsk`. Then add:
  - `testNoReviewPromptArgumentDisablesClaims` → with arguments `["-KKBNoReviewPrompt"]`, an eligible state and a fresh win, `claimAsk()` returns nil
  - `testResetStateArgumentClearsStoredState` → seed `activeDayCount = 5` in defaults; a new coordinator with `["-KKBResetState"]` and then `onForeground()` gives `activeDayCount == 1`
- [ ] **Step 2: Run and confirm the tests fail.** Run `xcodegen generate`, then `xcodebuild -scheme KhanaKyaBanau -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:AppTests/RatingPromptCoordinatorTests`. Expected: compile failure.
- [ ] **Step 3: Implement the coordinator, and add it to `AppEnvironment`.**
- [ ] **Step 4: Run and confirm the tests pass.** Same command. Expected: `** TEST SUCCEEDED **`.

### Task 4: Wins and failures, the host modifier, and the Me row

**Files:**
- Create: `App/Features/Rating/RatingPromptHost.swift` (the view modifier, plus the `UIApplication.kkbIsPresentingAnything` extension)
- Modify: `App/Features/Home/HomeView.swift`, `App/Features/Me/MeView.swift`
- Modify: `App/Features/Week/WeekViewModel.swift`, `App/Features/Week/PlanView.swift`, `App/Features/ShoppingList/ShoppingListViewModel.swift`, `App/Features/Instamart/InstamartViewModel.swift`
- Test: `AppTests/InstamartViewModelTests.swift` (two tests)

**Interfaces:**
- Consumes: `RatingSignals`, `env.rating`, and Task 2's constants.
- Produces:
  - `InstamartViewModel.init` gets a new parameter, `rating: (any RatingSignals)? = nil`, and the convenience init passes `env.rating`. The placed branch calls `rating?.reportWin(.orderPlaced)`; `fail(_:fallback:)` calls `rating?.reportFailure()` first.
  - `WeekViewModel.generateWithAI`:
    - success: `env.rating.reportWeekGenerated(weekStartDate)` after `save`
    - `catch let error as APIError` and the generic `catch`: `env.rating.reportFailure()`
    - guest limit: nothing
  - `ShoppingListViewModel`: `share()` and `copyToPasteboard()` call `env.rating.reportWin(.listSent)`. `exportPDF()` calls `reportWin(.listSent)` on success and `reportFailure()` when the render fails.
  - `PlanView.onShare()`: `env.rating.reportWin(.planSent)` on success, `env.rating.reportFailure()` when the render fails.
  - `extension UIApplication { var kkbIsPresentingAnything: Bool }`: true when any `UIWindowScene` in `.foregroundActive` has a window whose root view-controller tree (the root and its `children`, recursively) contains a non-nil `presentedViewController`.
  - `extension View { func ratingPromptHost(onMainTab: Bool) -> some View }`:
    - It uses `@Environment(\.app)`, `@Environment(\.requestReview)`, and `.task(id: env.rating.pending?.atMillis)`.
    - While a win is pending, it loops every 500 ms. Calm is `UIApplication.shared.applicationState == .active && onMainTab && !UIApplication.shared.kkbIsPresentingAnything`.
    - It tracks `calmSince`. After `calmMillis` of continuous calm, it calls `claimAsk()`. If that returns a trigger, it calls `recordAsked()`, tracks `prompt_requested` with `trigger`, `active_days` and `ask_number`, then calls `requestReview()`.
  - `HomeView`:
    - Applies `.ratingPromptHost(onMainTab: tab != .today || path.isEmpty)`.
    - Calls `env.rating.onForeground()` in `.task` and in the existing `didBecomeActive` handler.
    - Passes `onRateApp` to `MeView`.
  - `MeView` gets `var onRateApp: () -> Void`. Add a row in the "App" group directly after Language: title `"Rate the app"`, `systemImage: "star"`, tint `Kkb.marigold600`, subtitle `"Tell others what you think on the App Store"`. It shows for guests too.
  - `HomeView`'s `onRateApp` opens the review URL with `@Environment(\.openURL)`, then calls `env.rating.recordManualRate()`, then tracks `link_open` with `source: "me"` and `destination: "store_app"`.

- [ ] **Step 1: Add tests to `InstamartViewModelTests`.** Add a `RecordingRatingSignals` fake and pass it to `subject()`.
  - `testPlacingAnOrderReportsAWin` → `wins == [.orderPlaced]`
  - `testAFailedCheckoutReportsAFailure` → `failures == 1` and `wins` is empty. Reuse the existing failing-checkout setup.
- [ ] **Step 2: Run and confirm the tests fail.** `xcodebuild … test -only-testing:AppTests/InstamartViewModelTests`. Expected: compile failure.
- [ ] **Step 3: Implement everything in this task.**
- [ ] **Step 4: Run.** `xcodegen generate`, then `xcodebuild … test -only-testing:AppTests`. Expected: `** TEST SUCCEEDED **`.

### Task 5: Protect the UI tests

**Files:**
- Modify: every `app.launchArguments = [...]` in `AppUITests/*.swift`

- [ ] **Step 1: Append `"-KKBNoReviewPrompt"` to each `launchArguments` array.**
- [ ] **Step 2: Compile only.** `xcodebuild … build-for-testing`. Expected: `** TEST BUILD SUCCEEDED **`. Don't run the UI journeys: they hit production and use up guest allowances.
