#if canImport(FoundationModels)
import FoundationModels
#endif

/// Request-only interpretation; the model never receives the ledger or computes totals.
enum NovaInterpreter {
    static func suggest(_ request: String, previous: String? = nil) async -> String? {
        if let followup = NovaQuery.followUp(request, previous: previous) { return followup }
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *), SystemLanguageModel.default.isAvailable, request.count <= 500 else { return nil }
        let kinds = ["accounts", "spending", "budget", "groceries", "bills", "trials", "purchases", "receipts", "prices", "archive", "help", "command", "unsupported"]
        let root = DynamicGenerationSchema(name: "NovaRequest", properties: [
            .init(name: "kind", schema: DynamicGenerationSchema(name: "Kind", anyOf: kinds)),
            .init(name: "period", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "merchant", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "category", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "account", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "search", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "command", schema: DynamicGenerationSchema(type: String.self))
        ])
        guard let schema = try? GenerationSchema(root: root, dependencies: []) else { return nil }
        let session = LanguageModelSession(instructions: """
            Interpret a Tender finance request, never answer it. Use unsupported if any filter cannot be represented.
            Preserve every entity and date. Fields merchant/category/account/search must be exact phrases copied from the request, otherwise empty.
            period: none, today, yesterday, this week, last week, last 7 days, this month, last month, this year, last year, all time, YYYY-MM, YYYY-MM-DD, or YYYY-MM-DD to YYYY-MM-DD.
            Spending permits merchant, category, account and period. Accounts permit only account. Budget permits only a month. Receipts/purchases permit search or period. Prices requires search. Other read kinds have no filters.
            Only when the user requests an action use command and keep all other fields empty, period none. Produce one supported canonical command, preserving names and values:
            Add <quantity> <item> to groceries; Set <category> budget to <amount>; Set monthly budget to <amount>;
            I spent <amount> at <merchant> for <category> from <account> (optional category/account);
            Edit purchase at <merchant>; Add subscription <details>; Edit subscription <name>;
            Rename grocery item <name> to <new name>; Set <item> quantity to <number>; Archive <item> from groceries;
            Add fixed expense <name> for <amount>; Mark <fixed bill> paid; Link payment <merchant> to <fixed bill>;
            Set <offline account> balance to <amount>; Turn on reminders; Turn off reminders;
            Open <home/budgets/groceries/activity/settings/shopping/subscriptions/transactions/archive/backup/reminders/privacy/profile>.
            Actions are proposals reviewed by the user; never claim to have performed them. Reject multiple actions and never invent missing values.
            """)
        guard !Task.isCancelled, let response = try? await session.respond(to: request, schema: schema), !Task.isCancelled else { return nil }
        func value(_ field: String) -> String? { try? response.content.value(String.self, forProperty: field) }
        guard let kind = value("kind"), let period = value("period"), let merchant = value("merchant"), let category = value("category"), let account = value("account"), let search = value("search"), let command = value("command") else { return nil }
        return NovaModelRequest(kind: kind, period: period, merchant: merchant, category: category, account: account, search: search, command: command).canonical(source: request)
        #else
        return nil
        #endif
    }
}
