#if canImport(FoundationModels)
import FoundationModels
#endif

enum AssistantNavigation {
    struct Suggestion {
        let destination: VoiceDestination
        let title: String
    }

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    static func suggest(for request: String) async -> Suggestion? {
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { return nil }
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return nil }
        let destinations = [
            "home": Suggestion(destination: .home, title: "Home"),
            "budgets": Suggestion(destination: .budgets, title: "Budgets"),
            "groceries": Suggestion(destination: .groceries, title: "Groceries"),
            "activity": Suggestion(destination: .activity, title: "Activity"),
            "bankTransactions": Suggestion(destination: .transactions, title: "Bank Transactions"),
            "shoppingMode": Suggestion(destination: .shopping, title: "Shopping Mode"),
            "subscriptions": Suggestion(destination: .subscriptions, title: "Subscriptions")
        ]
        let choices = DynamicGenerationSchema(name: "Screen", anyOf: destinations.keys.sorted() + ["unsupported"])
        let suggestion = DynamicGenerationSchema(name: "ScreenSuggestion", properties: [.init(name: "screen", schema: choices)])
        guard let schema = try? GenerationSchema(root: suggestion, dependencies: []) else { return nil }

        // The model sees only the current request. Its result can suggest a screen,
        // and the caller shows that suggestion before navigating.
        let session = LanguageModelSession(model: model, instructions: """
            Suggest one Tender screen only when it clearly relates to the user's request.
            Home is the wallet. Budgets shows allocations. Groceries is the saved list.
            Activity shows spending summaries. Bank transactions shows imported activity.
            Shopping mode checks a planned purchase against the budget.
            Subscriptions lists recurring bills and trials.
            Pick unsupported for actions that change data, multiple destinations, or unrelated requests.
            """)
        guard let response = try? await session.respond(to: request, schema: schema),
              let screen = try? response.content.value(String.self, forProperty: "screen") else { return nil }
        return destinations[screen]
        #else
        return nil
        #endif
    }
}
