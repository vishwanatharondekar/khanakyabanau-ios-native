import Foundation

/// What the meal-suggestion loader shows while the AI call runs. Port of the
/// webapp's `describeGeneration` (lib/generation-loader.ts).
///
/// The call can take most of a minute with nothing partial to report. Like the
/// shopping-list loader, the loader fills that wait with what is true of this
/// request — the cuisines and ingredients it is cooked from, the days being
/// planned — rather than a "please wait".
public struct GenerationLoad: Equatable, Sendable {
    /// Slots this generation will fill; 0 only if a caller let an empty request through.
    public var mealCount: Int
    /// Lines the loader walks through, one at a time, in order. Never empty.
    public var captions: [String]
    /// A row per day (Monday first), a slot per enabled meal type: true = a dish that stays.
    public var outline: [[Bool]]
    /// One reassuring line about dishes already on the week, or nil when there are none.
    public var footnote: String?

    public init(mealCount: Int, captions: [String], outline: [[Bool]], footnote: String?) {
        self.mealCount = mealCount
        self.captions = captions
        self.outline = outline
        self.footnote = footnote
    }

    /// Generation here only fills empty slots — there is no overwrite path.
    public static func describe(
        plan: MealPlan,
        enabledTypes: [MealType],
        moodCuisines: [String],
        cuisines: [String],
        ingredients: [String],
        restrictToIngredients: Bool,
        vegetarian: Bool
    ) -> GenerationLoad {
        let outline = DayOfWeek.allCases.map { day in enabledTypes.map { !plan[day, $0].isEmpty } }
        let staying = outline.joined().filter { $0 }.count

        var captions: [String] = []
        // The prompt puts a picked mood ahead of the saved cuisines.
        let mood = cleanNames(moodCuisines)
        let saved = cleanNames(cuisines)
        if !mood.isEmpty {
            captions.append("In the mood for \(listPhrase(mood))")
        } else if !saved.isEmpty {
            captions.append("Leaning into your \(listPhrase(saved)) favourites")
        }
        let have = cleanNames(ingredients).map { $0.lowercased() }
        if !have.isEmpty {
            captions.append(restrictToIngredients
                ? "Using only \(listPhrase(have))"
                : "Finding dishes with \(listPhrase(have))")
        }
        if vegetarian { captions.append("Keeping it vegetarian") }
        for (d, day) in DayOfWeek.allCases.enumerated() {
            let planning = enabledTypes.enumerated().filter { !outline[d][$0.offset] }.map(\.element)
            guard !planning.isEmpty else { continue }
            let what = planning.count > 2 ? "meals" : listPhrase(planning.map { $0.displayName.lowercased() })
            captions.append("Planning \(day.displayName)'s \(what)")
        }
        captions.append("Keeping every day different")

        return GenerationLoad(
            mealCount: outline.joined().count - staying,
            captions: captions,
            outline: outline,
            footnote: staying > 0 ? "Meals you've already planned stay as they are" : nil
        )
    }

    /// Trimmed, inner spaces collapsed, blanks dropped, repeats (any case) dropped.
    private static func cleanNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.compactMap { raw in
            let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { return nil }
            return name
        }
    }

    /// "A", "A and B", "A, B and C", then "A, B and 2 more".
    private static func listPhrase(_ names: [String]) -> String {
        switch names.count {
        case 0, 1: names.joined()
        case 2: "\(names[0]) and \(names[1])"
        case 3: "\(names[0]), \(names[1]) and \(names[2])"
        default: "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }
}
