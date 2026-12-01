import KhanaKit
import StoreKit
import SwiftUI
import UIKit

extension View {
    /// Asks for an App Store rating at the first calm moment after a win.
    ///
    /// Calm means all of these, for `RatingPromptPolicy.calmMillis` in a row:
    /// the app is active (a system permission alert or Control Center makes it
    /// inactive), the user is on a main tab rather than a Today drill-down, and
    /// nothing is presented over it.
    ///
    /// Applied once, on the signed-in shell (`HomeView`).
    func ratingPromptHost(onMainTab: Bool) -> some View {
        modifier(RatingPromptHost(onMainTab: onMainTab))
    }
}

private struct RatingPromptHost: ViewModifier {
    @Environment(\.app) private var env
    @Environment(\.requestReview) private var requestReview

    let onMainTab: Bool

    /// Restarting on either change keeps the loop honest: a new win starts a
    /// fresh wait, and leaving the main tabs ends one (this struct's
    /// `onMainTab` is a copy, so the loop could not see it change otherwise).
    private struct WatchKey: Equatable {
        var pendingAt: Int64?
        var onMainTab: Bool
    }

    func body(content: Content) -> some View {
        content.task(id: WatchKey(pendingAt: env.rating.pending?.atMillis, onMainTab: onMainTab)) {
            await waitForCalmThenAsk()
        }
    }

    /// Polls twice a second while a win is pending. Polling rather than
    /// observing because the share sheet is presented by UIKit
    /// (`SharePresenter`), outside any SwiftUI state this view could watch.
    private func waitForCalmThenAsk() async {
        guard onMainTab else { return }
        var calmSince: Date?
        while !Task.isCancelled, env.rating.pending != nil {
            let app = UIApplication.shared
            if app.applicationState == .active, !app.kkbIsPresentingAnything {
                let since = calmSince ?? Date()
                calmSince = since
                if Date().timeIntervalSince(since) * 1000 >= Double(RatingPromptPolicy.calmMillis) {
                    ask()
                    return
                }
            } else {
                calmSince = nil
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func ask() {
        guard let trigger = env.rating.claimAsk() else { return }
        let state = env.rating.recordAsked()
        // "Requested", not "shown": iOS reports nothing back, not even whether
        // its quota let the alert appear.
        env.analytics.track(
            AnalyticsEvents.Rating.promptRequested,
            category: AnalyticsEvents.Category.rating,
            parameters: [
                AnalyticsProperties.trigger: trigger.rawValue,
                AnalyticsProperties.activeDays: state.activeDayCount,
                AnalyticsProperties.askNumber: state.askCount,
            ]
        )
        requestReview()
    }
}

extension UIApplication {
    /// Whether anything is presented over the app: a sheet, an alert, a
    /// confirmation dialog, the share sheet. Walks every foreground window's
    /// controller tree, because a presentation can hang off a child (a tab's
    /// hosting controller) as well as the root.
    @MainActor
    var kkbIsPresentingAnything: Bool {
        connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .filter { !$0.isHidden }
            .contains { window in
                guard let root = window.rootViewController else { return false }
                return Self.isPresenting(root)
            }
    }

    @MainActor
    private static func isPresenting(_ controller: UIViewController) -> Bool {
        if controller.presentedViewController != nil { return true }
        return controller.children.contains { isPresenting($0) }
    }
}
