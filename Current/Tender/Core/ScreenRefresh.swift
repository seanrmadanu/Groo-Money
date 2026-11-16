enum ScreenRefresh {
    case accounts, planning, settings, subscriptionEmails, ledger

    enum Source {
        case bank, cloud, profile, email
    }

    private var sources: [Source] {
        switch self {
        case .accounts: [.bank, .cloud]
        case .planning: [.cloud, .bank]
        case .settings: [.profile, .cloud]
        case .subscriptionEmails: [.cloud, .email]
        case .ledger: [.cloud]
        }
    }

    @MainActor
    func run(_ refresh: (Source) async -> Bool) async -> [Source] {
        var failures: [Source] = []
        for source in sources {
            guard !Task.isCancelled else { break }
            if !(await refresh(source)) { failures.append(source) }
        }
        return failures
    }
}
