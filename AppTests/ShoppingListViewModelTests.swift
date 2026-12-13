import KhanaKit
import XCTest
@testable import KhanaKyaBanau

/// App-layer behaviour that isn't covered by the pure-logic suite in `KhanaKit`.
@MainActor
final class ShoppingListViewModelTests: XCTestCase {

    private func makeList() -> ShoppingList {
        ShoppingList(
            categorized: [
                "Vegetables": [Ingredient(name: "Onion", amount: 300, unit: "g")],
                "Grains & Pulses": [Ingredient(name: "Rajma", amount: 200, unit: "g")],
            ],
            dayWise: [
                "monday": [
                    "lunch": MealIngredients(
                        name: "Rajma Chawal",
                        ingredients: [
                            Ingredient(name: "Onion", amount: 100, unit: "g"),
                            Ingredient(name: "Rajma", amount: 200, unit: "g"),
                        ]
                    ),
                ],
                "tuesday": [
                    "dinner": MealIngredients(
                        name: "Pulao",
                        ingredients: [Ingredient(name: "onion", amount: 900, unit: "g")]
                    ),
                ],
            ],
            haveAlready: ["rajma"],
            newItems: ["onion"]
        )
    }

    private func makeModel() -> ShoppingListViewModel {
        ShoppingListViewModel(
            env: AppEnvironment(), list: makeList(), weekStartDate: "2026-08-03"
        )
    }

    func testSeedsHaveAlreadyFromTheServer() {
        let model = makeModel()
        XCTAssertTrue(model.isHad("Rajma"))
        XCTAssertFalse(model.isHad("Onion"))
    }

    func testNewItemsAreFlaggedCaseInsensitively() {
        let model = makeModel()
        XCTAssertTrue(model.isNew("Onion"))
        XCTAssertTrue(model.isNew("onion"))
    }

    func testTogglingHaveFlipsTheCounts() {
        let model = makeModel()
        model.selectedDays = [.monday]
        let before = model.toBuyCount
        model.toggleHave("Onion")
        XCTAssertEqual(model.toBuyCount, before - 1)
        XCTAssertTrue(model.isHad("Onion"))
    }

    func testCategoryToggleTicksAllThenUnticksAll() {
        let model = makeModel()
        model.selectedDays = [.monday]
        guard let vegetables = model.scoped.categorized.first(where: { $0.name == "Vegetables" })
        else { return XCTFail("Expected a Vegetables section") }

        model.toggleCategory(vegetables)
        XCTAssertTrue(vegetables.items.allSatisfy { model.isHad($0.name) })

        model.toggleCategory(vegetables)
        XCTAssertTrue(vegetables.items.allSatisfy { !model.isHad($0.name) })
    }

    func testScopeNarrowingRecomputesQuantities() {
        let model = makeModel()
        model.selectedDays = [.monday, .tuesday]
        let bothDays = model.scoped.categorized
            .first { $0.name == "Vegetables" }?.items.first
        // 100 g + 900 g rolls over into kilograms.
        XCTAssertEqual(bothDays?.unit, "kg")
        XCTAssertEqual(bothDays?.amount, 1.0)

        model.selectedDays = [.monday]
        let mondayOnly = model.scoped.categorized
            .first { $0.name == "Vegetables" }?.items.first
        XCTAssertEqual(mondayOnly?.unit, "g")
        XCTAssertEqual(mondayOnly?.amount, 100)
    }

    func testContextLineListsTheDishesAnIngredientIsFor() {
        let model = makeModel()
        model.selectedDays = [.monday, .tuesday]
        XCTAssertEqual(model.meals(for: "Onion"), ["Rajma Chawal", "Pulao"])
    }

    func testDefaultScopeIsSeededFromTheWeek() {
        // A past week scopes to all seven days.
        let model = ShoppingListViewModel(
            env: AppEnvironment(), list: makeList(), weekStartDate: "2020-01-06"
        )
        XCTAssertEqual(model.selectedDays.count, 7)
    }

    // MARK: - Picking items for Instamart

    /// Onion and Tomato on Monday, nothing had.
    private func makePickModel(
        picked: Set<String> = [],
        track: ((AnalyticsEvent) -> Void)? = nil
    ) -> ShoppingListViewModel {
        let both = [
            Ingredient(name: "Onion", amount: 300, unit: "g"),
            Ingredient(name: "Tomato", amount: 200, unit: "g"),
        ]
        let model = ShoppingListViewModel(
            env: AppEnvironment(),
            list: ShoppingList(
                categorized: ["Vegetables": both],
                dayWise: ["monday": ["lunch": MealIngredients(name: "Sabzi", ingredients: both)]]
            ),
            weekStartDate: "2026-08-03",
            instamart: FakeInstamartGateway(),
            picked: picked,
            track: track
        )
        model.selectedDays = [.monday]
        return model
    }

    func testPickingNarrowsTheCartToThePickedItems() {
        let model = makePickModel()
        model.togglePick("Onion")
        XCTAssertEqual(model.instamartCart.names, ["Onion"])
        XCTAssertEqual(model.instamartCart.pickedCount, 1)
        XCTAssertEqual(model.instamartCart.toBuyCount, 2)
    }

    func testAPickThatIsHadIsNotSent() {
        let model = makePickModel()
        model.togglePick("Onion")
        model.toggleHave("Onion")
        XCTAssertEqual(model.instamartCart.pickedCount, 0)
        XCTAssertEqual(model.instamartCart.names, ["Tomato"])
    }

    /// The pane's model is rebuilt on every show, so picks come from the week
    /// and go back to it.
    func testPicksAreSeededAndWrittenBack() {
        let model = makePickModel(picked: ["onion"])
        XCTAssertEqual(model.instamartCart.pickedCount, 1)

        var written: [Set<String>] = []
        model.onPicksChange = { written.append($0) }
        model.togglePick("Tomato")
        XCTAssertEqual(written, [["onion", "tomato"]])
    }

    func testPickingTracksTheEventButUnpickingDoesNot() {
        var events: [AnalyticsEvent] = []
        let model = makePickModel(track: { events.append($0) })
        model.togglePick("Onion")
        model.togglePick("Onion")

        XCTAssertEqual(events.map(\.action), [AnalyticsEvents.Shopping.swiggyItemPick])
        XCTAssertEqual(events.first?.label, "instamart")
        XCTAssertEqual(events.first?.parameters[AnalyticsProperties.pickedCount] as? Int, 1)
        XCTAssertEqual(events.first?.parameters[AnalyticsProperties.weekStart] as? String, "2026-08-03")
    }

    func testAnOrderClearsThePicks() async {
        let model = makePickModel()
        model.togglePick("Onion")
        var written: [Set<String>] = []
        model.onPicksChange = { written.append($0) }

        await model.onOrderPlaced(PlacedOrder(
            order: StoredOrder(orderId: "o1", status: "live"),
            recorded: true,
            weekStartDate: "2026-08-03"
        ))

        XCTAssertTrue(model.picked.isEmpty)
        XCTAssertEqual(written, [[]])
    }

    /// A write-back for a week no longer shown is ignored, as ticks are.
    func testTheWeekKeepsPicksOnlyForTheWeekShown() {
        let week = WeekViewModel(env: AppEnvironment())
        week.shoppingSession = ShoppingSession(list: ShoppingList(), weekStartDate: "2026-08-03")

        week.adoptPicks(weekStartDate: "2026-08-10", picked: ["onion"])
        XCTAssertEqual(week.shoppingSession?.picked, [])

        week.adoptPicks(weekStartDate: "2026-08-03", picked: ["onion"])
        XCTAssertEqual(week.shoppingSession?.picked, ["onion"])
    }

    /// Amounts are a right-hand column on iOS, so a row that loses its cart
    /// button keeps the space: ticking "have" must not shift the amount.
    func testRowsKeepTheCartButtonsSlotOnceHad() {
        let model = makePickModel()
        XCTAssertEqual(model.pickSlot(for: "Onion", offered: true), .button(picked: false))
        model.togglePick("Onion")
        XCTAssertEqual(model.pickSlot(for: "Onion", offered: true), .button(picked: true))
        model.toggleHave("Onion")
        XCTAssertEqual(model.pickSlot(for: "Onion", offered: true), .placeholder)
        XCTAssertEqual(model.pickSlot(for: "Tomato", offered: false), .none)
    }
}
