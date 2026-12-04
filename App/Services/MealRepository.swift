import Foundation
import KhanaKit

/// Reads and writes meal plans, and resolves dish thumbnails.
@MainActor
final class MealRepository {
    private let api: APIClient

    /// Lowercased dish name → resolved URL. Misses are cached as `nil` too, so
    /// reopening a sheet doesn't re-ask the server about a dish it has no photo for.
    private var imageCache: [String: String?] = [:]

    /// Fired with the week's start date after a week is resolved or saved.
    ///
    /// A closure rather than a direct call into the widget writer: this type has
    /// no business knowing widgets exist, and the composition root is where that
    /// wiring belongs. Android does the same thing by calling `requestRefresh()`
    /// from its repository's caller rather than from the repository.
    var onWeekChanged: ((String) -> Void)?

    init(api: APIClient) {
        self.api = api
    }

    /// The GET creates an empty plan server-side when none exists, so this never
    /// 404s and callers don't need a "no plan yet" branch.
    ///
    /// `announcingChange: false` skips `onWeekChanged`. Only the widget writer
    /// passes it: it reads through here to rebuild, so announcing its own reads
    /// asked it to rebuild again — forever, three GETs a second, for as long as
    /// the app stayed open.
    func week(_ weekStartDate: String, announcingChange: Bool = true) async throws -> MealPlan {
        let plan = try await api.send(Endpoints.week(weekStartDate), as: MealPlan.self)
        if announcingChange { onWeekChanged?(weekStartDate) }
        return plan.normalizingImageURLs(MealImageURLs.absolutize)
    }

    /// Saves the whole grid and returns only the server-assigned identifiers.
    ///
    /// The response deliberately is **not** adopted as the new local plan: PUT
    /// echoes back exactly what we sent, with no image enhancement (only the GET
    /// path enhances). Replacing local state with it would strip every cached
    /// `imageUrl` and shimmer the entire week.
    @discardableResult
    func save(_ plan: MealPlan) async throws -> (id: String?, userId: String?) {
        let response = try await api.send(
            Endpoints.saveWeek(plan.weekStartDate, SaveMealsRequest(meals: plan.meals)),
            as: MealPlan.self
        )
        onWeekChanged?(plan.weekStartDate)
        NotificationCenter.default.post(
            name: .mealWeekSaved, object: nil, userInfo: ["weekStartDate": plan.weekStartDate]
        )
        return (response.id, response.userId)
    }

    /// Previous weeks, newest first, used to seed local suggestions.
    /// Week starts that hold a plan. `direction: "back"` looks at weeks already
    /// gone; nil looks forward.
    ///
    /// A failure here must not take the week down — the caller falls back to
    /// this-week/next-week, which is what almost everyone sees anyway.
    func weeksWithPlans(from: String, direction: String? = nil) async -> [String] {
        do {
            return try await api.send(
                Endpoints.weeksWithPlans(from: from, direction: direction),
                as: WeeksWithPlansResponse.self
            ).weekStartDates
        } catch {
            return []
        }
    }

    func history(targetWeek: String, limit: Int = 10) async throws -> [MealPlan] {
        try await api.send(
            Endpoints.history(targetWeek: targetWeek, limit: limit), as: [MealPlan].self
        )
    }

    /// Asks the server to generate advance prep, then returns the refreshed plan so
    /// the caller can merge **only** prep across via `withPrepFrom`.
    func generatePrep(
        weekStartDate: String,
        targets: [(day: DayOfWeek, type: MealType)] = [],
        wholeWeek: Bool = false
    ) async throws -> MealPlan? {
        var didUpdate = false

        if wholeWeek {
            let response = try await api.send(
                Endpoints.generatePrep(weekStartDate, GeneratePrepRequest()),
                as: GeneratePrepResponse.self
            )
            didUpdate = response.updated > 0
        } else {
            for target in targets {
                let response = try await api.send(
                    Endpoints.generatePrep(
                        weekStartDate,
                        GeneratePrepRequest(day: target.day.key, mealType: target.type.key)
                    ),
                    as: GeneratePrepResponse.self
                )
                didUpdate = didUpdate || response.updated > 0
            }
        }

        guard didUpdate else { return nil }
        return try await week(weekStartDate)
    }

    func setSlotVideo(
        weekStartDate: String,
        day: DayOfWeek,
        type: MealType,
        videoUrl: String
    ) async throws {
        _ = try await api.send(Endpoints.setSlotVideo(
            weekStartDate,
            SetSlotVideoRequest(day: day.key, mealType: type.key, videoUrl: videoUrl)
        ))
    }

    // MARK: - Images

    /// Resolves thumbnails for the given dish names, consulting the in-memory cache
    /// first. The endpoint is unauthenticated and never errors — it returns `{}` on
    /// any server-side problem — so a failure here degrades to placeholder tiles.
    func resolveImages(for names: [String]) async -> [String: String] {
        var resolved: [String: String] = [:]
        var missing: [String] = []

        for name in names {
            let key = name.lowercased()
            if let cached = imageCache[key] {
                if let cached { resolved[key] = cached }
            } else {
                missing.append(name)
            }
        }
        guard !missing.isEmpty else { return resolved }

        do {
            let response = try await api.send(
                Endpoints.imageMapping(ImageMappingRequest(mealNames: missing)),
                as: ImageMappingResponse.self
            )
            for name in missing {
                let key = name.lowercased()
                let raw = response.mealImageMappings[name] ?? response.mealImageMappings[key]
                let absolute = MealImageURLs.absolutize(raw)
                // Cache misses as nil so we stop asking about dishes with no photo.
                imageCache[key] = absolute
                if let absolute { resolved[key] = absolute }
            }
        } catch {
            // Leave `missing` uncached so a transient failure can be retried.
        }
        return resolved
    }

    /// A single dish's thumbnail, for suggestion cards.
    func image(for name: String) async -> String? {
        await resolveImages(for: [name])[name.lowercased()]
    }

    func clearImageCache() {
        imageCache.removeAll()
    }
}

extension Notification.Name {
    /// Posted after a week is saved, with `weekStartDate` in `userInfo`.
    ///
    /// Separate from `onWeekChanged`, which also fires on every read and is
    /// spoken for by the widgets. Today loads once and keeps its copy, so a week
    /// written on Plan — the first one after onboarding, most visibly — stayed
    /// invisible there until a pull to refresh.
    static let mealWeekSaved = Notification.Name("mealWeekSaved")
}
