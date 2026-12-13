import Foundation

/// What Add to Cart sends, given the items picked for Instamart with their
/// row's cart button — see `InstamartPicks.cartList`.
///
/// `scoped` is the list narrowed to the picks still to buy, or the whole list
/// when none are. `names` are what will be sent, as raw names in `toBuy` order:
/// the building screen's chips and the explainer's count. `pickedCount` is 0
/// for the whole list; `toBuyCount` is everything still to buy, for the
/// funnel's `to_buy_count`.
public struct InstamartCartList: Hashable, Sendable {
    public var scoped: ScopedShoppingList
    public var names: [String]
    public var pickedCount: Int
    public var toBuyCount: Int

    public init(scoped: ScopedShoppingList, names: [String], pickedCount: Int, toBuyCount: Int) {
        self.scoped = scoped
        self.names = names
        self.pickedCount = pickedCount
        self.toBuyCount = toBuyCount
    }
}

/// Port of the webapp's `lib/swiggy/picks.ts` — keep the three clients in
/// lockstep.
///
/// The list is narrowed here, on the device, before `POST /api/groceries/cart`:
/// the route already prices whatever list it is given, so no API changes.
/// Picks are normalized names. Only the ones still on the to-buy list count —
/// an item marked "have", ordered, or outside the chosen days is not sent — and
/// with none left the whole list goes, as it did before picking existed.
public enum InstamartPicks {
    /// The server's `MAX_CART_INGREDIENTS` (`lib/swiggy/match.ts`): a cart takes
    /// this many ingredients and silently leaves the rest out.
    public static let maxCartIngredients = 35

    public static func cartList(
        scoped: ScopedShoppingList,
        toBuy: [String],
        picked: Set<String>
    ) -> InstamartCartList {
        let names = toBuy.filter { picked.contains(ShoppingScope.normalizeIngredientName($0)) }
        guard !names.isEmpty else {
            return InstamartCartList(scoped: scoped, names: toBuy, pickedCount: 0, toBuyCount: toBuy.count)
        }

        let keep = Set(names.map(ShoppingScope.normalizeIngredientName))
        let kept = { (name: String) in keep.contains(ShoppingScope.normalizeIngredientName(name)) }

        let categorized = scoped.categorized.compactMap { section -> CategorySection? in
            let items = section.items.filter { kept($0.name) }
            return items.isEmpty ? nil : CategorySection(name: section.name, items: items)
        }
        return InstamartCartList(
            scoped: ScopedShoppingList(
                categorized: categorized,
                ingredients: scoped.ingredients.filter(kept),
                weights: scoped.weights.filter { kept($0.key) }
            ),
            names: names,
            pickedCount: names.count,
            toBuyCount: toBuy.count
        )
    }

    /// Add to Cart's label when it is not busy. No count past
    /// `maxCartIngredients`: "Add all 48" would promise items that never arrive.
    public static func addToCartLabel(pickedCount: Int, toBuyCount: Int) -> String {
        if (pickedCount > 0 ? pickedCount : toBuyCount) > maxCartIngredients { return "Add to Cart" }
        if pickedCount > 0 { return "Add \(pickedCount) to Cart" }
        if toBuyCount > 1 { return "Add all \(toBuyCount) to Cart" }
        if toBuyCount == 1 { return "Add 1 to Cart" }
        return "Add to Cart"
    }
}
