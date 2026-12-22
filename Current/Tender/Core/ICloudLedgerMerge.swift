import Foundation

/// Rules for the copy kept in the person's own iCloud.
///
/// The ledger on the phone is always the working copy. iCloud holds one shared
/// copy, and every phone merges with it by comparing both against the last copy
/// that phone and iCloud agreed on. Different edits are combined; the same detail
/// edited two ways is a conflict for the person to settle.
public enum ICloudLedger {
    /// Raise when an older app could lose information by saving over a newer copy.
    public static let format = 1

    /// The ledger as it is stored in iCloud. Leaves out what belongs to one phone.
    public static func shared(_ ledger: Ledger) -> Ledger {
        var copy = ledger
        copy.assistantScreenRequest = nil // Would open a screen on every phone.
        copy.subscriptionMailboxes = nil // Gmail access is saved in one phone's Keychain.
        copy.bankSync?.pendingImport = false
        return copy
    }

    /// Puts this phone's own settings back on a copy that came from iCloud.
    public static func personalize(_ copy: Ledger, from phone: Ledger) -> Ledger {
        var ledger = copy
        ledger.assistantScreenRequest = phone.assistantScreenRequest
        ledger.subscriptionMailboxes = phone.subscriptionMailboxes
        if phone.bankSync?.pendingImport == true {
            if ledger.bankSync == nil { ledger.bankSync = BankSyncRecord() }
            ledger.bankSync?.pendingImport = true
        }
        return ledger
    }

    /// True once the ledger holds anything a person entered. Accounts and activity
    /// a bank refresh brings back by itself don't count.
    public static func hasOwnRecords(_ ledger: Ledger) -> Bool {
        let defaults = Ledger.empty().categories
        let defaultEnvelopes = ledger.categories.count == defaults.count && zip(ledger.categories, defaults).allSatisfy {
            $0.name == $1.name && $0.symbol == $1.symbol && $0.limit == 0
        }
        let archive = ledger.archivedItems
        return !defaultEnvelopes || ledger.accounts.contains { $0.bankAccountKey == nil || $0.isArchived == true || $0.cardArtworkID != nil } ||
            !ledger.expenses.isEmpty || !ledger.recurring.isEmpty || !ledger.groceries.isEmpty ||
            !(ledger.fixedExpenses ?? []).isEmpty || (ledger.monthlyFixedExpenses ?? [:]).values.contains { !$0.isEmpty } ||
            (ledger.monthlyAllocation ?? 0) != 0 || !(ledger.monthlyBudgetPlans ?? [:]).isEmpty ||
            !(archive?.envelopes ?? []).isEmpty || !(archive?.expenses ?? []).isEmpty || !(archive?.recurring ?? []).isEmpty || !(archive?.groceries ?? []).isEmpty ||
            !(ledger.archivedCards ?? []).isEmpty || !(ledger.bankTransactionDetails ?? [:]).isEmpty ||
            !(ledger.ignoredSubscriptionIDs ?? []).isEmpty || ledger.profilePhoto != nil
    }

    /// Combines this phone's ledger with the iCloud copy. All three are `shared` ledgers.
    /// Without a `preference`, conflicting edits throw and nothing is chosen for the person.
    /// With one, only the conflicting details follow it and every other edit is kept.
    public static func merge(base: Ledger, phone: Ledger, cloud: Ledger, preference: CloudMergePreference? = nil) throws -> Ledger {
        _ = try base.validated(); _ = try phone.validated(); _ = try cloud.validated()
        if phone == cloud || cloud == base { return phone }
        if phone == base { return cloud }
        var base = base, phone = phone, cloud = cloud
        matchNewBankRecords(base: base, phone: &phone, cloud: cloud)
        settleBankUpdates(base: &base, phone: &phone, cloud: &cloud)
        settleAppearance(base: base, phone: phone, cloud: &cloud)
        let balances = settleBalances(base: base, phone: &phone, cloud: &cloud, preference: preference)
        var merged = try CloudLedgerMerge.threeWay(base: base, local: phone, remote: cloud, preference: preference)
        for balance in balances {
            guard let i = merged.accounts.firstIndex(where: { $0.id == balance.accountID }) else { continue }
            merged.accounts[i].available = balance.beforeExpenses - merged.appliedExpenses(accountID: balance.accountID, revision: balance.revision)
        }
        merged.repairReferences()
        do { return try merged.validated() }
        catch { throw CloudMergeError.conflict(["Linked records"]) }
    }

    /// Two phones can each import the same new bank account, or file the same bank
    /// purchase, under different IDs. Use iCloud's ID so it is never counted twice.
    private static func matchNewBankRecords(base: Ledger, phone: inout Ledger, cloud: Ledger) {
        let knownAccounts = Set(base.accounts.map(\.id))
        for account in phone.accounts where !knownAccounts.contains(account.id) {
            guard let key = account.bankAccountKey, let match = cloud.accounts.first(where: { $0.bankAccountKey == key }), match.id != account.id,
                  !phone.accounts.contains(where: { $0.id == match.id }) else { continue }
            phone.replaceAccountID(account.id, with: match.id)
        }
        let knownExpenses = Set(base.expenses.map(\.id))
        for expense in phone.expenses where !knownExpenses.contains(expense.id) {
            guard let bankID = expense.bankTransactionID, let match = cloud.expenses.first(where: { $0.bankTransactionID == bankID }), match.id != expense.id,
                  !phone.expenses.contains(where: { $0.id == match.id }) else { continue }
            phone.replaceExpenseID(expense.id, with: match.id)
            // Filed from the bank, so neither was taken out of a balance by hand.
            if let i = phone.expenses.firstIndex(where: { $0.id == match.id }), expense.balanceAppliedAt == nil, match.balanceAppliedAt == nil {
                phone.expenses[i].balanceRevision = match.balanceRevision
            }
        }
    }

    /// Bank information is a snapshot of the bank, so the newest check wins outright.
    private static func settleBankUpdates(base: inout Ledger, phone: inout Ledger, cloud: inout Ledger) {
        for i in phone.accounts.indices {
            guard phone.accounts[i].bankAccountKey != nil, let j = cloud.accounts.firstIndex(where: { $0.id == phone.accounts[i].id }),
                  phone.accounts[i].bankAccountKey == cloud.accounts[j].bankAccountKey,
                  phone.accounts[i].balanceRevision != cloud.accounts[j].balanceRevision else { continue }
            let phoneIsNewer = (phone.accounts[i].snapshotAt ?? .distantPast) > (cloud.accounts[j].snapshotAt ?? .distantPast)
            let newest = phoneIsNewer ? phone.accounts[i] : cloud.accounts[j]
            phone.accounts[i].takeBankUpdate(from: newest)
            cloud.accounts[j].takeBankUpdate(from: newest)
        }
        // Banks refresh in any order, and that order means nothing.
        base.bankActivity?.sort { $0.id < $1.id }; phone.bankActivity?.sort { $0.id < $1.id }; cloud.bankActivity?.sort { $0.id < $1.id }
        for item in phone.bankActivity ?? [] {
            guard let i = phone.bankActivity?.firstIndex(where: { $0.id == item.id }), let j = cloud.bankActivity?.firstIndex(where: { $0.id == item.id }),
                  let other = cloud.bankActivity?[j], item != other, item.checkedAt != other.checkedAt else { continue }
            if (item.checkedAt ?? .distantPast) > (other.checkedAt ?? .distantPast) { cloud.bankActivity?[j] = item } else { phone.bankActivity?[i] = other }
        }
        if phone.bankSync != cloud.bankSync, let mine = phone.bankSync, let theirs = cloud.bankSync {
            let newest = BankSyncRecord(balancesCheckedAt: latest(mine.balancesCheckedAt, theirs.balancesCheckedAt),
                                        activityCheckedAt: latest(mine.activityCheckedAt, theirs.activityCheckedAt))
            phone.bankSync = newest; cloud.bankSync = newest
        }
    }

    private struct SharedBalance { var accountID: UUID; var revision: UUID?; var beforeExpenses: Int64 }

    /// Two phones can each take a purchase from the same balance. Work the balance out
    /// again from the purchases that end up in the merged ledger, so every one counts
    /// exactly once. A balance corrected on either phone has a new revision and is left
    /// as an ordinary edit, which conflicts if the other phone changed the balance too.
    private static func settleBalances(base: Ledger, phone: inout Ledger, cloud: inout Ledger, preference: CloudMergePreference?) -> [SharedBalance] {
        var settled: [SharedBalance] = []
        for i in phone.accounts.indices {
            guard let b = base.accounts.firstIndex(where: { $0.id == phone.accounts[i].id }),
                  let c = cloud.accounts.firstIndex(where: { $0.id == phone.accounts[i].id }) else { continue }
            let start = base.accounts[b], mine = phone.accounts[i], theirs = cloud.accounts[c]
            if mine.updated != start.updated && theirs.updated != start.updated {
                let newest = max(mine.updated, theirs.updated)
                phone.accounts[i].updated = newest; cloud.accounts[c].updated = newest
            }
            guard start.balanceRevision == mine.balanceRevision, start.balanceRevision == theirs.balanceRevision else {
                // Balance and revision belong together, so a chosen side supplies both.
                if let preference, mine.balanceRevision != theirs.balanceRevision, mine.available != start.available, theirs.available != start.available {
                    let chosen = preference == .phone ? mine : theirs
                    phone.accounts[i].takeBalance(from: chosen); cloud.accounts[c].takeBalance(from: chosen)
                }
                continue
            }
            func beforeExpenses(_ account: Account, _ ledger: Ledger) -> Int64 {
                account.available + ledger.appliedExpenses(accountID: account.id, revision: account.balanceRevision)
            }
            let first = beforeExpenses(start, base)
            let total = beforeExpenses(mine, phone) + beforeExpenses(theirs, cloud) - first
            settled.append(SharedBalance(accountID: start.id, revision: start.balanceRevision, beforeExpenses: total))
            phone.accounts[i].available = start.available; cloud.accounts[c].available = start.available
        }
        return settled
    }

    /// Names, photos and switches aren't worth stopping for. The phone in hand wins.
    private static func settleAppearance(base: Ledger, phone: Ledger, cloud: inout Ledger) {
        if phone.profilePhoto != base.profilePhoto { cloud.profilePhoto = phone.profilePhoto }
        if phone.profileName != base.profileName { cloud.profileName = phone.profileName }
        if phone.profileFrameSize != base.profileFrameSize { cloud.profileFrameSize = phone.profileFrameSize }
        if phone.appPreferences != base.appPreferences { cloud.appPreferences = phone.appPreferences }
        if phone.primaryAccountID != base.primaryAccountID { cloud.primaryAccountID = phone.primaryAccountID }
    }

    private static func latest(_ a: Date?, _ b: Date?) -> Date? { [a, b].compactMap { $0 }.max() }
}

private extension Account {
    mutating func takeBalance(from other: Account) {
        available = other.available; updated = other.updated; snapshotAt = other.snapshotAt; balanceRevision = other.balanceRevision
    }
    mutating func takeBankUpdate(from other: Account) {
        takeBalance(from: other)
        source = other.source; bankDetails = other.bankDetails; needsReconnection = other.needsReconnection
    }
}

private extension Ledger {
    /// Purchases already taken out of this account's current balance.
    func appliedExpenses(accountID: UUID, revision: UUID?) -> Int64 {
        let putAway = (archivedCards ?? []).filter { $0.id == accountID }.flatMap(\.expenses)
        return (expenses + putAway).filter { $0.accountID == accountID && $0.balanceAppliedAt != nil && $0.balanceRevision == revision }.reduce(0) { $0 + $1.amount }
    }

    mutating func replaceAccountID(_ old: UUID, with new: UUID) {
        for i in accounts.indices where accounts[i].id == old { accounts[i].id = new }
        for i in expenses.indices where expenses[i].accountID == old { expenses[i].accountID = new }
        if primaryAccountID == old { primaryAccountID = new }
        if var archive = archivedItems {
            for i in archive.expenses.indices where archive.expenses[i].expense.accountID == old { archive.expenses[i].expense.accountID = new }
            archivedItems = archive
        }
        if var cards = archivedCards {
            for i in cards.indices where cards[i].id == old {
                cards[i].id = new
                for j in cards[i].expenses.indices { cards[i].expenses[j].accountID = new }
            }
            archivedCards = cards
        }
    }

    mutating func replaceExpenseID(_ old: UUID, with new: UUID) {
        for i in expenses.indices where expenses[i].id == old { expenses[i].id = new }
        for i in groceries.indices where groceries[i].expenseID == old { groceries[i].expenseID = new }
        if var archive = archivedItems {
            for i in archive.envelopes.indices { archive.envelopes[i].expenseIDs = archive.envelopes[i].expenseIDs.map { $0 == old ? new : $0 } }
            archivedItems = archive
        }
    }

    /// One phone can remove an envelope while the other files a purchase in it. Follow
    /// the app's normal rule for that: the purchase stays, in Uncategorized.
    mutating func repairReferences() {
        let known = Set(categories.map(\.id))
        if expenses.contains(where: { !known.contains($0.categoryID) }) || recurring.contains(where: { !known.contains($0.categoryID) }) {
            let fallback = ensureCategory(named: "Uncategorized")
            for i in expenses.indices where !known.contains(expenses[i].categoryID) { expenses[i].categoryID = fallback }
            for i in recurring.indices where !known.contains(recurring[i].categoryID) { recurring[i].categoryID = fallback }
        }
        // A bank refresh on one phone can bring back activity for a card put away on the other.
        let putAway = Set((archivedCards ?? []).map(\.id))
        let keys = Set(accounts.filter { putAway.contains($0.id) }.compactMap(\.bankAccountKey))
        guard !keys.isEmpty, var activity = bankActivity else { return }
        for i in activity.indices { activity[i].transactions.removeAll { keys.contains($0.accountKey) } }
        bankActivity = activity
    }
}
