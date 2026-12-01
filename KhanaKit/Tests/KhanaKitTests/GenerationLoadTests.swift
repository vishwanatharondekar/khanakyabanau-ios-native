import XCTest
@testable import KhanaKit

/// The same cases as the webapp's lib/generation-loader.test.ts.
final class GenerationLoadTests: XCTestCase {

    private let lunchDinner: [MealType] = [.lunch, .dinner]
    private let empty = MealPlan.empty(weekStartDate: "2026-11-30")
    private let last = "Keeping every day different"

    private func describe(
        _ plan: MealPlan? = nil,
        enabledTypes: [MealType]? = nil,
        moodCuisines: [String] = [],
        cuisines: [String] = [],
        ingredients: [String] = [],
        restrictToIngredients: Bool = false,
        vegetarian: Bool = false
    ) -> GenerationLoad {
        GenerationLoad.describe(
            plan: plan ?? empty,
            enabledTypes: enabledTypes ?? lunchDinner,
            moodCuisines: moodCuisines,
            cuisines: cuisines,
            ingredients: ingredients,
            restrictToIngredients: restrictToIngredients,
            vegetarian: vegetarian
        )
    }

    // MARK: - What is being planned

    func testCountsTheEmptyEnabledSlotsOfTheWeek() {
        let plan = empty
            .withMeal(day: .monday, type: .lunch, name: "Rajma chawal")
            .withMeal(day: .tuesday, type: .dinner, name: "Dal tadka")
        XCTAssertEqual(describe(plan).mealCount, 12)
    }

    func testIgnoresDishesInMealTypesThatAreOff() {
        let load = describe(empty.withMeal(day: .monday, type: .breakfast, name: "Poha"))
        XCTAssertEqual(load.mealCount, 14)
        XCTAssertNil(load.footnote)
        XCTAssertFalse(load.outline.joined().contains(true))
    }

    func testTreatsABlankNameAsAnEmptySlot() {
        let load = describe(empty.withMeal(day: .monday, type: .lunch, name: "   "))
        XCTAssertEqual(load.mealCount, 14)
        XCTAssertNil(load.footnote)
    }

    func testReassuresThatPlannedMealsStay() {
        let load = describe(empty.withMeal(day: .monday, type: .lunch, name: "Rajma chawal"))
        XCTAssertEqual(load.footnote, "Meals you've already planned stay as they are")
    }

    func testOutlinesTheWeekMarkingTheDishesThatStay() {
        let outline = describe(empty.withMeal(day: .monday, type: .lunch, name: "Rajma chawal")).outline
        XCTAssertEqual(outline.count, 7)
        XCTAssertEqual(outline[0], [true, false])
        XCTAssertTrue(outline.dropFirst().allSatisfy { $0 == [false, false] })
    }

    // MARK: - Captions

    func testWalksThePreferencesThenEachDayBeingPlannedAndEndsOnVariety() {
        var plan = empty.withMeal(day: .monday, type: .lunch, name: "Rajma chawal")
        for day in DayOfWeek.allCases.dropFirst(2) {
            plan = plan.withMeal(day: day, type: .lunch, name: "Dal").withMeal(day: day, type: .dinner, name: "Roti")
        }
        let captions = describe(
            plan,
            cuisines: ["Punjabi", "South Indian"],
            ingredients: ["Paneer", "baby spinach"],
            vegetarian: true
        ).captions
        XCTAssertEqual(captions, [
            "Leaning into your Punjabi and South Indian favourites",
            "Finding dishes with paneer and baby spinach",
            "Keeping it vegetarian",
            "Planning Monday's dinner",
            "Planning Tuesday's lunch and dinner",
            last,
        ])
    }

    func testNamesTheMoodInsteadOfTheSavedCuisines() {
        let captions = describe(moodCuisines: ["Gujarati"], cuisines: ["Punjabi"]).captions
        XCTAssertEqual(captions.first, "In the mood for Gujarati")
        XCTAssertFalse(captions.contains { $0.contains("Punjabi") })
    }

    func testSaysItUsesOnlyTheIngredientsWhenToldTo() {
        let captions = describe(ingredients: ["paneer", "spinach", "okra"], restrictToIngredients: true).captions
        XCTAssertEqual(captions.first, "Using only paneer, spinach and okra")
    }

    func testShortensALongListAfterTwoNames() {
        let captions = describe(cuisines: ["Punjabi", "Gujarati", "Bengali", "Kerala"]).captions
        XCTAssertEqual(captions.first, "Leaning into your Punjabi, Gujarati and 2 more favourites")
    }

    func testDropsBlanksExtraSpacesAndRepeatsRegardlessOfCase() {
        let captions = describe(cuisines: ["Punjabi", " ", "punjabi", "South  Indian"]).captions
        XCTAssertEqual(captions.first, "Leaning into your Punjabi and South Indian favourites")
    }

    func testTreatsANonBreakingSpaceAsASpace() {
        let captions = describe(cuisines: ["South\u{00A0}Indian", "South Indian"]).captions
        XCTAssertEqual(captions.first, "Leaning into your South Indian favourites")
    }

    func testCallsThreeOrMoreSlotsADaysMealsAndNamesSnacksInWords() {
        XCTAssertEqual(describe(enabledTypes: [.breakfast, .lunch, .dinner]).captions.first, "Planning Monday's meals")
        XCTAssertEqual(
            describe(enabledTypes: [.morningSnack, .eveningSnack]).captions.first,
            "Planning Monday's morning snack and evening snack"
        )
    }

    func testStillHasACaptionWhenThereIsNothingLeftToPlan() {
        var plan = empty
        for day in DayOfWeek.allCases {
            plan = plan.withMeal(day: day, type: .lunch, name: "Dal").withMeal(day: day, type: .dinner, name: "Roti")
        }
        XCTAssertEqual(describe(plan).captions, [last])
    }
}
