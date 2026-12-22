import Foundation

/// Pictures that ship with the app and can go on any card, cash and offline accounts included.
/// The choice is saved in `Account.cardArtworkID`, the same place as original bank artwork.
enum NatureCardDesign: String, CaseIterable, Identifiable, Sendable {
    case hibiscus, tulips, dahlia, egret, hummingbird, swallowtail
    case mistyForest = "misty-forest", foggyValley = "foggy-valley", fern

    enum Group: String, CaseIterable, Identifiable, Sendable {
        case flowers = "Flowers", animals = "Animals", landscapes = "Landscapes"
        var id: String { rawValue }
        var designs: [NatureCardDesign] { NatureCardDesign.allCases.filter { $0.group == self } }
    }

    private static let prefix = "nature-"
    var id: String { Self.prefix + rawValue }
    var assetName: String { "Nature-" + rawValue }
    var title: String {
        switch self {
        case .mistyForest: "Misty forest"
        case .foggyValley: "Foggy valley"
        default: rawValue.capitalized
        }
    }
    var group: Group {
        switch self {
        case .hibiscus, .tulips, .dahlia: .flowers
        case .egret, .hummingbird, .swallowtail: .animals
        case .mistyForest, .foggyValley, .fern: .landscapes
        }
    }
    init?(id: String) {
        guard id.hasPrefix(Self.prefix) else { return nil }
        self.init(rawValue: String(id.dropFirst(Self.prefix.count)))
    }

    static func automatic(for account: Account) -> NatureCardDesign {
        if account.isCash == true { return .egret }
        return account.bankAccountKey == nil ? .mistyForest : .hibiscus
    }
    /// Nil when the person chose the standard display or original bank artwork.
    static func design(for account: Account) -> NatureCardDesign? {
        guard account.usesStandardCardDisplay != true else { return nil }
        guard let id = account.cardArtworkID else { return automatic(for: account) }
        return NatureCardDesign(id: id)
    }
}

extension Ledger {
    mutating func chooseCardDesign(_ design: NatureCardDesign, accountID: UUID) throws {
        guard let index = accounts.firstIndex(where: { $0.id == accountID && $0.isArchived != true }) else { throw LedgerError.invalidBackup }
        accounts[index].cardArtworkID = design.id
        accounts[index].usesStandardCardDisplay = nil
    }
    /// Cash has no original artwork, so its automatic and standard choices are set here.
    mutating func resetCashCardDesign(standard: Bool, accountID: UUID) throws {
        guard let index = accounts.firstIndex(where: { $0.id == accountID && $0.isArchived != true && $0.isCash == true }) else { throw LedgerError.invalidBackup }
        accounts[index].cardArtworkID = nil
        accounts[index].usesStandardCardDisplay = standard ? true : nil
    }
}
