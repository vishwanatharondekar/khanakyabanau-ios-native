import Foundation
import KhanaKit
import UIKit
import WidgetKit

/// Keeps the widget's shared snapshot in step with the app.
///
/// The extension cannot fetch, cannot wait, and cannot ask a question, so
/// everything it needs is resolved here — in the app, where there is already a
/// network and a user watching a spinner. This is the iOS counterpart of
/// Android's `requestRefresh()`.
///
/// Every dependency is injected so the writer is testable without a container,
/// a network, or WidgetKit: `loadWeek` stands in for `MealRepository`, and
/// `reloadTimelines` for `WidgetCenter`.
@MainActor
final class WidgetSnapshotWriter {

    private let container: WidgetContainer?
    private let settings: SettingsRepository
    private let loadWeek: (String) async throws -> MealPlan
    private let reloadTimelines: () -> Void
    private let isAuthenticated: () -> Bool

    /// Re-entrancy guard: a rebuild asked for while one is running is dropped.
    ///
    /// This is not what stops the writer re-triggering itself — the guard is
    /// down again before a hook queued by its own reads would run. Reading
    /// quietly does that; see `following(_:…)`.
    ///
    /// A plain flag rather than a queue: the rebuild reads whatever is current
    /// when it runs, so a change arriving mid-rebuild is either already included
    /// or will arrive with the next hook. There is nothing to remember.
    private var isRebuilding = false

    /// Matches Android's widget thumbnail budget. Anything larger is wasted on a
    /// 72pt row and costs shared-container space that nothing ever reclaims.
    private static let thumbnailPixels: CGFloat = 256

    init(
        container: WidgetContainer? = WidgetContainer.shared(),
        settings: SettingsRepository,
        loadWeek: @escaping (String) async throws -> MealPlan,
        isAuthenticated: @escaping () -> Bool,
        reloadTimelines: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        self.container = container
        self.settings = settings
        self.loadWeek = loadWeek
        self.isAuthenticated = isAuthenticated
        self.reloadTimelines = reloadTimelines
    }

    /// A writer that keeps in step with `meals`: it reads weeks through it, and
    /// rebuilds whenever it resolves or saves a week the widget could be showing.
    ///
    /// Here rather than in the composition root so the two halves of that
    /// cycle are wired, and tested, in one place.
    static func following(
        _ meals: MealRepository,
        settings: SettingsRepository,
        container: WidgetContainer? = WidgetContainer.shared(),
        isAuthenticated: @escaping () -> Bool,
        reloadTimelines: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) -> WidgetSnapshotWriter {
        let writer = WidgetSnapshotWriter(
            container: container,
            settings: settings,
            // Quietly: the writer's own reads are not changes. Announced, each
            // one queued another rebuild, which read again, and so on for as
            // long as the app was open — neither the window check below (these
            // are always covered weeks) nor `isRebuilding` (lowered before the
            // queued rebuild runs) stopped it.
            loadWeek: { [weak meals] week in
                guard let meals else { throw APIError.unauthorized }
                return try await meals.week(week, announcingChange: false)
            },
            isAuthenticated: isAuthenticated,
            reloadTimelines: reloadTimelines
        )

        // Rebuild only for a week the widget could actually be showing. Every
        // other week the app loads — history, whatever the user is browsing —
        // would otherwise spend a widget reload on data nobody can see.
        meals.onWeekChanged = { [weak writer] weekStartDate in
            guard WidgetWindow.covers(weekStartDate: weekStartDate, today: .today()) else { return }
            Task { @MainActor [weak writer] in
                await writer?.rebuild()
            }
        }
        return writer
    }

    /// Rebuild and publish the snapshot.
    ///
    /// Silent on every failure. A widget that cannot be updated is a widget
    /// showing slightly old meals; surfacing that to someone who is in the middle
    /// of editing their week would be noise about a screen they are not looking at.
    func rebuild() async {
        guard let container, !isRebuilding else { return }
        isRebuilding = true
        defer { isRebuilding = false }

        guard isAuthenticated() else {
            // Explicitly publish the signed-out state rather than leaving the old
            // snapshot in place: a stale widget showing the previous account's
            // meals after a sign-out is a privacy problem, not a staleness one.
            try? WidgetSnapshotStore.write(
                WidgetSnapshot(isAuthenticated: false, writtenAt: Date(), days: []),
                to: container
            )
            WidgetSnapshotStore.pruneThumbnails(keeping: [], in: container)
            reloadTimelines()
            return
        }

        // The whole window, not just today and tomorrow: the extension rolls the
        // day over by itself from this, so the widget stays right on mornings the
        // app is not opened. The window always spans this week and next.
        let weeks = WidgetWindow.weeks(from: PlanDate.today())
        guard let first = weeks.first.map(WeekDates.format),
              let thisWeek = try? await loadWeek(first)
        else { return }

        // Next week is best-effort. Its days drop out of the snapshot if it fails,
        // which shortens the window without touching today.
        var plans = [first: thisWeek]
        for week in weeks.dropFirst().map(WeekDates.format) {
            plans[week] = try? await loadWeek(week)
        }

        var snapshot = WidgetSnapshot.build(
            weeks: plans,
            on: Date(),
            enabledTypes: settings.enabledTypes,
            isAuthenticated: true,
            thumbnailKey: { meal in
                guard let url = meal.imageUrl, !url.isEmpty else { return nil }
                return WidgetSnapshotStore.thumbnailKey(forImageURL: url)
            }
        )

        await cacheThumbnails(for: Array(plans.values), snapshot: &snapshot, in: container)

        try? WidgetSnapshotStore.write(snapshot, to: container)
        WidgetSnapshotStore.pruneThumbnails(
            keeping: Set(snapshot.days.flatMap { $0.meals.compactMap(\.thumbnailKey) }),
            in: container
        )
        reloadTimelines()
    }

    /// Download any thumbnail the container does not already hold.
    ///
    /// Keys that fail are cleared from the snapshot rather than left dangling, so
    /// the extension never asks for a file that is not there and renders its
    /// emoji placeholder instead — the same fallback Android uses.
    private func cacheThumbnails(
        for plans: [MealPlan],
        snapshot: inout WidgetSnapshot,
        in container: WidgetContainer
    ) async {
        // Only rows the snapshot actually carries. The plans also hold days
        // already past and days beyond the window, whose images would be
        // downloaded only to be pruned straight after.
        let wanted = Set(snapshot.days.flatMap { $0.meals.compactMap(\.thumbnailKey) })
        var urlsByKey: [String: String] = [:]
        for plan in plans {
            for day in plan.meals.values {
                for type in MealType.allCases {
                    let meal = day[type]
                    guard let url = meal.imageUrl, !url.isEmpty else { continue }
                    let key = WidgetSnapshotStore.thumbnailKey(forImageURL: url)
                    if wanted.contains(key) { urlsByKey[key] = url }
                }
            }
        }

        var usable = Set(urlsByKey.keys.filter {
            WidgetSnapshotStore.thumbnailData(key: $0, in: container) != nil
        })

        for (key, url) in urlsByKey where !usable.contains(key) {
            guard let data = await downscaled(from: url) else { continue }
            guard (try? WidgetSnapshotStore.writeThumbnail(data, key: key, to: container)) != nil
            else { continue }
            usable.insert(key)
        }

        snapshot.days = snapshot.days.map { day in
            var day = day
            day.meals = day.meals.map { meal in
                var meal = meal
                if let key = meal.thumbnailKey, !usable.contains(key) { meal.thumbnailKey = nil }
                return meal
            }
            return day
        }
    }

    private func downscaled(from url: String) async -> Data? {
        guard let url = URL(string: url) else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data)
        else { return nil }

        let side = Self.thumbnailPixels
        let scale = min(side / max(image.size.width, 1), side / max(image.size.height, 1), 1)
        guard scale < 1 else { return image.jpegData(compressionQuality: 0.8) }

        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.8)
    }
}
