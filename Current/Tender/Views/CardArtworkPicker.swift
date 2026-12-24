import SwiftUI

struct CardArtworkPicker: View {
    @Environment(LedgerStore.self) private var store
    let accountID: UUID
    private var account: Account? { store.ledger.accounts.first { $0.id == accountID } }
    private var catalog: CardArtworkCatalog { CardArtworkLibrary.catalog }

    /// What the account's card shows now, in words.
    static func designName(for account: Account, catalog: CardArtworkCatalog) -> String {
        if let artwork = catalog.artwork(for: account) { return artwork.productName }
        return NatureCardDesign.design(for: account)?.title ?? "Standard display"
    }

    var body: some View {
        PaperScreen {
            if let account {
                VStack(alignment: .leading, spacing: Gap.line) {
                    Text(account.name).font(.headline).foregroundStyle(Ink.heading)
                    Text("Current design: " + Self.designName(for: account, catalog: catalog)).font(.subheadline).foregroundStyle(Ink.muted)
                    if let id = account.cardArtworkID, NatureCardDesign(id: id) == nil, !catalog.choices(for: account).contains(where: { $0.id == id }) {
                        Text("Your selected design is no longer available. Choose another design or use the standard display.")
                            .font(.footnote).foregroundStyle(Ink.warning)
                    }
                }
                ForEach(NatureCardDesign.Group.allCases) { group in
                    section(group.rawValue) {
                        PaperRows(items: group.designs) { design in natureRow(design, account: account) }
                    }
                }
                section("Other choices") {
                    option("Automatic", subtitle: catalog.automaticArtwork(for: account)?.productName ?? "Use original artwork when an exact match is available, or \(NatureCardDesign.automatic(for: account).title).",
                           selected: account.cardArtworkID == nil && account.usesStandardCardDisplay != true, identifier: "card-artwork-automatic") {
                        choose(.automatic, for: account)
                    }
                    PaperDivider()
                    option("Standard display", subtitle: account.isCash == true ? "Show the banknote and available balance." : "Show the account name and available balance.",
                           selected: account.usesStandardCardDisplay == true, identifier: "card-artwork-standard") {
                        choose(.standard, for: account)
                    }
                }
                if account.isCash != true {
                    let choices = catalog.choices(for: account)
                    section(account.bankDetails?.institutionName ?? "Bank designs") {
                        if choices.isEmpty {
                            Text("Original artwork isn’t available for this bank yet.").font(.subheadline).foregroundStyle(Ink.muted).padding(.vertical, Gap.item)
                        } else {
                            PaperRows(items: choices) { artworkRow($0, account: account) }
                        }
                    }
                }
            }
        }.navigationTitle("Card design")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Gap.small) {
            Text(title.uppercased()).font(.footnote.weight(.semibold)).tracking(1).foregroundStyle(Ink.muted)
                .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0, content: content).padding(.horizontal, Gap.card).padding(.vertical, Gap.line)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
                .overlay { RoundedRectangle(cornerRadius: Round.card).strokeBorder(Ink.rule).allowsHitTesting(false) }
        }
    }
    private func natureRow(_ design: NatureCardDesign, account: Account) -> some View {
        let selected = account.cardArtworkID == design.id && account.usesStandardCardDisplay != true
        return Button { _ = store.update { try $0.chooseCardDesign(design, accountID: accountID) } } label: {
            HStack(spacing: Gap.item) {
                Image(design.assetName).resizable().scaledToFill().frame(width: 72, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                Text(design.title).foregroundStyle(Ink.green)
                Spacer(minLength: 8)
                if selected { check }
            }.padding(.vertical, Gap.small).frame(minHeight: 62).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(design.title + (selected ? ", selected" : "")).accessibilityIdentifier("card-design-" + design.rawValue)
    }
    private func artworkRow(_ art: CardArtwork, account: Account) -> some View {
        let selected = account.cardArtworkID == art.id && account.usesStandardCardDisplay != true
        return Button {
            _ = store.update { try $0.chooseCardArtwork(.artwork(art.id), accountID: accountID, catalog: catalog) }
        } label: {
            HStack(spacing: Gap.item) {
                CardArtworkThumbnail(artwork: art).frame(width: 72, height: 46)
                Text(art.productName).foregroundStyle(Ink.green)
                Spacer(minLength: 8)
                if selected { check }
            }.padding(.vertical, Gap.small).frame(minHeight: 62).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(art.productName + (selected ? ", selected" : ""))
            .accessibilityIdentifier("card-artwork-" + art.id)
    }
    private func option(_ title: String, subtitle: String, selected: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Gap.item) {
                VStack(alignment: .leading, spacing: Gap.line) {
                    Text(title).foregroundStyle(Ink.green)
                    Text(subtitle).font(.footnote).foregroundStyle(Ink.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if selected { check }
            }.padding(.vertical, Gap.small).frame(minHeight: 62).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title + (selected ? ", selected" : "")).accessibilityIdentifier(identifier)
    }
    private var check: some View { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Ink.accent) }
    private func choose(_ choice: CardArtworkChoice, for account: Account) {
        if account.isCash == true {
            var standard = false
            if case .standard = choice { standard = true }
            _ = store.update { try $0.resetCashCardDesign(standard: standard, accountID: accountID) }
        } else {
            _ = store.update { try $0.chooseCardArtwork(choice, accountID: accountID, catalog: catalog) }
        }
    }
}

struct CardArtworkThumbnail: View {
    let artwork: CardArtwork
    var body: some View {
        Image(artwork.assetName).resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(artwork.issuer + " " + artwork.productName + " artwork")
    }
}
