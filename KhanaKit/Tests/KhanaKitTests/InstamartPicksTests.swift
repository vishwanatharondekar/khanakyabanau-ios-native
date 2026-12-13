import XCTest
@testable import KhanaKit

/// Twin of the webapp's `lib/swiggy/picks.test.ts` and Android's
/// `InstamartPicksTest`: the three clients must send the same list for the same
/// picks and label the button the same way.
final class InstamartPicksTests: XCTestCase {

    // No dayWise, so categorized and weights are keyed by these raw names.
    private let scoped = ShoppingScope.aggregateScopedList(
        dayWise: [:],
        selectedDays: [],
        categorized: [
            "Dairy": [Ingredient(name: "Paneer", amount: 200, unit: "g")],
            "Vegetables": [
                Ingredient(name: "onion", amount: 2, unit: "pcs"),
                Ingredient(name: "Tomato", amount: 3, unit: "pcs"),
            ],
        ]
    )
    private let toBuy = ["Paneer", "onion", "Tomato"]

    func testSendsTheWholeToBuyListWhenNothingIsPicked() {
        let out = InstamartPicks.cartList(scoped: scoped, toBuy: toBuy, picked: [])
        XCTAssertEqual(out.scoped, scoped)
        XCTAssertEqual(out.names, toBuy)
        XCTAssertEqual(out.pickedCount, 0)
        XCTAssertEqual(out.toBuyCount, 3)
    }

    func testNarrowsTheListToThePickedItemsCaseInsensitively() {
        let out = InstamartPicks.cartList(scoped: scoped, toBuy: toBuy, picked: ["paneer", "onion"])
        // The scoped list's own order: Vegetables comes before Dairy.
        XCTAssertEqual(out.scoped.categorized.map(\.name), ["Vegetables", "Dairy"])
        XCTAssertEqual(out.scoped.categorized.map { $0.items.map(\.name) }, [["onion"], ["Paneer"]])
        XCTAssertEqual(out.scoped.ingredients, ["onion", "Paneer"])
        XCTAssertEqual(Set(out.scoped.weights.keys), ["Paneer", "onion"])
        XCTAssertEqual(out.names, ["Paneer", "onion"])
        XCTAssertEqual(out.pickedCount, 2)
        XCTAssertEqual(out.toBuyCount, 3)
    }

    func testIgnoresPicksThatAreNoLongerToBuy() {
        // Tomato picked, then marked have: not in toBuy any more.
        let out = InstamartPicks.cartList(scoped: scoped, toBuy: ["Paneer", "onion"], picked: ["tomato"])
        XCTAssertEqual(out.scoped, scoped)
        XCTAssertEqual(out.names, ["Paneer", "onion"])
        XCTAssertEqual(out.pickedCount, 0)
    }

    func testDropsSectionsLeftEmptyByTheNarrowing() {
        let out = InstamartPicks.cartList(scoped: scoped, toBuy: toBuy, picked: ["tomato"])
        XCTAssertEqual(out.scoped.categorized.map(\.name), ["Vegetables"])
    }

    func testLabelsTheButtonWithWhatItWillSend() {
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 2, toBuyCount: 12), "Add 2 to Cart")
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 0, toBuyCount: 12), "Add all 12 to Cart")
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 0, toBuyCount: 1), "Add 1 to Cart")
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 0, toBuyCount: 0), "Add to Cart")
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 0, toBuyCount: 35), "Add all 35 to Cart")
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 35, toBuyCount: 40), "Add 35 to Cart")
    }

    /// A cart takes 35 ingredients and the rest are left out, so a count above
    /// that would promise items that never arrive.
    func testNamesNoCountPastTheCartLimit() {
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 0, toBuyCount: 36), "Add to Cart")
        XCTAssertEqual(InstamartPicks.addToCartLabel(pickedCount: 36, toBuyCount: 40), "Add to Cart")
    }
}
