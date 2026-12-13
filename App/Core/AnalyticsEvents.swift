import Foundation

/// The event vocabulary, copied from Android's `AnalyticsEvents.kt` and the web
/// app's `lib/analytics.ts`.
///
/// Mixpanel event names are `"{category}_{action}"`, so a rename here silently
/// forks the funnels the other two clients already populate. Treat these strings
/// as a wire contract.
enum AnalyticsEvents {
    enum Category {
        static let auth = "auth"
        static let mealPlanning = "meal_planning"
        static let aiFeatures = "ai_features"
        static let preferences = "preferences"
        static let navigation = "navigation"
        static let onboarding = "onboarding"
        static let pdf = "pdf"
        static let shopping = "shopping"
        static let share = "share"
        static let mood = "mood"
        static let videoManagement = "video_management"
        /// The store-rating ask and the "Rate the app" row. Mixpanel names are
        /// `rating_prompt_requested` and `rating_link_open`, same as Android.
        static let rating = "rating"
    }

    enum Auth {
        static let login = "login"
        static let register = "register"
        static let logout = "logout"
        static let guestStart = "guest_start"
        static let deleteAccount = "delete_account"
    }

    enum Meal {
        static let add = "meal_add"
        static let update = "meal_update"
        static let delete = "meal_delete"
        static let clearWeek = "meal_clear_week"
    }

    enum AI {
        static let generateMeals = "ai_generate_meals"
        static let suggestMeal = "ai_suggest_meal"
        static let extractIngredients = "ai_extract_ingredients"
    }

    enum Preferences {
        static let updateDietary = "preferences_update_dietary"
        static let updateCuisine = "preferences_update_cuisine"
        static let updateLanguage = "preferences_update_language"
        static let updateMealSettings = "preferences_update_meal_settings"
        static let updateNotifications = "preferences_update_notifications"
    }

    enum Navigation {
        static let weekChange = "navigation_week_change"
        static let modeSwitch = "navigation_mode_switch"
        static let preferencesOpen = "navigation_preferences_open"
        static let overflowOpen = "navigation_overflow_open"
    }

    enum Onboarding {
        static let start = "onboarding_start"
        static let complete = "onboarding_complete"
    }

    enum PDF {
        static let generateMealPlan = "pdf_generate_meal_plan"
        static let generateShoppingList = "pdf_generate_shopping_list"
        static let downloadMealPlan = "pdf_download_meal_plan"
        static let downloadShoppingList = "pdf_download_shopping_list"
    }

    enum Shopping {
        static let listShare = "shopping_list_share"
        static let listCopy = "shopping_list_copy"
        static let scopeChange = "shopping_list_scope_change"
        static let pruneToggle = "shopping_list_prune_toggle"
        /// Swiggy answered a cart build with something to review. Carries
        /// `matched_count` / `missed_count`. Android's `SWIGGY_CART_BUILT`.
        static let swiggyCartBuilt = "swiggy_cart_built"
        /// A checkout came back 2xx — an order exists. Carries the confirmed
        /// `total`. Android's `SWIGGY_ORDER_PLACED`.
        static let swiggyOrderPlaced = "swiggy_order_placed"

        // The rest of the Instamart funnel, one event per step, named as on
        // the web and Android. Table: the webapp's feature-readmes/SWIGGY_INSTAMART.md.
        static let swiggyButtonShown = "swiggy_button_shown"
        static let swiggyItemPick = "swiggy_item_pick"
        static let swiggyButtonTap = "swiggy_button_tap"
        static let swiggyExplainerShown = "swiggy_explainer_shown"
        static let swiggyExplainerDismiss = "swiggy_explainer_dismiss"
        static let swiggySignInStart = "swiggy_signin_start"
        static let swiggySignInResult = "swiggy_signin_result"
        static let swiggyCartBuildFailed = "swiggy_cart_build_failed"
        static let swiggyCartRebuild = "swiggy_cart_rebuild"
        static let swiggyOrderConfirm = "swiggy_order_confirm"
        static let swiggyOrderFailed = "swiggy_order_failed"
        static let swiggyReviewCancel = "swiggy_review_cancel"
    }

    enum Share {
        static let whatsappWeekPlan = "share_whatsapp_week_plan"
        static let whatsappShoppingList = "share_whatsapp_shopping_list"
    }

    enum Mood {
        static let open = "mood_open"
        static let submit = "mood_submit"
        static let applySuggestion = "mood_apply_suggestion"
    }

    enum Video {
        static let openModal = "video_open_modal"
        static let addURL = "video_add_url"
        static let play = "video_play"
    }

    /// iOS has no `prompt_closed` or `prompt_error`: `requestReview` reports
    /// nothing back, not even whether anything was shown. So
    /// `prompt_requested` means "we asked the OS", never "the user saw it".
    enum Rating {
        static let promptRequested = "prompt_requested"
        static let linkOpen = "link_open"
    }
}

enum AnalyticsProperties {
    static let device = "device"
    static let day = "day"
    static let mealType = "meal_type"
    static let mealName = "meal_name"
    static let isNewMeal = "is_new_meal"
    static let weekStart = "week_start"
    static let userID = "user_id"
    static let isGuest = "is_guest"
    static let fromMode = "from_mode"
    static let toMode = "to_mode"
    static let ingredientCount = "ingredient_count"
    static let hasIngredients = "has_ingredients"
    static let moodCuisineCount = "mood_cuisine_count"
    static let restrictToIngredients = "restrict_to_ingredients"
    static let source = "source"
    static let shareTarget = "share_target"
    static let language = "language"
    static let isVegetarian = "is_vegetarian"
    static let enabledMealTypes = "enabled_meal_types"
    static let direction = "direction"
    static let screen = "screen"
    static let cuisineCount = "cuisine_count"
    static let itemCount = "item_count"
    static let dayCount = "day_count"
    static let prunedCount = "pruned_count"
    static let videoURL = "video_url"
    /// Which affordance opened something, when more than one leads to the same
    /// place. `video_open_modal` carries "meal_card" or "video_button".
    static let trigger = "trigger"
    /// Instamart cart lines Swiggy matched, and names it could not.
    static let matchedCount = "matched_count"
    static let missedCount = "missed_count"
    /// The To-pay figure the user confirmed at checkout, in rupees.
    static let total = "total"
    /// Instamart funnel properties (`trigger` and `item_count` are shared, above).
    static let connected = "connected"
    static let hadSession = "had_session"
    static let toBuyCount = "to_buy_count"
    static let pickedCount = "picked_count"
    static let variant = "variant"
    static let outcome = "outcome"
    static let reason = "reason"
    static let stage = "stage"
    static let keptCount = "kept_count"
    static let removedCount = "removed_count"
    /// Rating ask: distinct days the app was used, and which ask this is.
    static let activeDays = "active_days"
    static let askNumber = "ask_number"
    /// Where "Rate the app" sent the user. Always "store_app" on iOS.
    static let destination = "destination"
}

struct AnalyticsEvent {
    var action: String
    var category: String
    var label: String?
    var value: Double?
    var parameters: [String: Any]

    init(
        action: String,
        category: String,
        label: String? = nil,
        value: Double? = nil,
        parameters: [String: Any] = [:]
    ) {
        self.action = action
        self.category = category
        self.label = label
        self.value = value
        self.parameters = parameters
    }

    /// Mixpanel's name for this event.
    var name: String { "\(category)_\(action)" }
}
