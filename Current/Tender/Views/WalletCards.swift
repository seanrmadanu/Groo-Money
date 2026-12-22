import SwiftUI

/// The front of one card in the wallet: a nature picture, original bank artwork, or the standard display.
struct WalletCard: View {
    let account: Account
    let balanceVisible: Bool
    var isPrimary = true
    private var footer: String {
        if account.isCash == true { return "CASH" }
        if account.bankAccountKey == nil { return "OFFLINE" }
        return isPrimary ? "PRIMARY" : "CARD"
    }

    var body: some View {
        if let artwork = CardArtworkLibrary.catalog.artwork(for: account) {
            original(artwork)
        } else if let design = NatureCardDesign.design(for: account) {
            NatureCardFace(design: design) { details }
        } else if account.isCash == true {
            CashWalletCard(account: account, balanceVisible: balanceVisible)
        } else {
            standard
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Text(account.bankDetails?.institutionName ?? account.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 6)
                Image(systemName: "wave.3.right").font(.subheadline.weight(.semibold))
            }
            Spacer(minLength: 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(account.bankAccountKey == nil ? "RECORDED AVAILABLE" : "BANK AVAILABLE").font(.caption2.weight(.semibold)).tracking(1.1)
                WalletRollingBalance(amount: account.available, roll: balanceVisible)
            }.opacity(balanceVisible ? 1 : 0)
            Spacer(minLength: 2)
            HStack {
                Text(footer).font(.caption2.weight(.semibold)).tracking(1.8)
                Spacer()
                if let mask = account.bankDetails?.mask { Text("•••• " + mask).font(.caption.weight(.medium).monospacedDigit()) }
            }
        }.padding(20)
    }

    private func original(_ artwork: CardArtwork) -> some View {
        GeometryReader { geometry in
            Image(artwork.assetName).resizable().scaledToFit()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background(.black)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(account.bankAccountKey == nil ? "RECORDED AVAILABLE" : "BANK AVAILABLE")
                            Spacer(minLength: 4)
                            if let mask = account.bankDetails?.mask { Text("•••• " + mask) }
                        }.font(.caption2.weight(.semibold))
                        WalletRollingBalance(amount: account.available, roll: balanceVisible)
                    }.padding(10).foregroundStyle(.white)
                        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 10))
                        .padding(10).opacity(balanceVisible ? 1 : 0)
                }
        }.clipShape(RoundedRectangle(cornerRadius: 17))
    }

    private var standard: some View {
        let palette = WalletCardPalette(institutionColor: account.bankDetails?.institutionPrimaryColor)
        return details.foregroundStyle(palette.foreground)
            .background { LinearGradient(colors: palette.gradient, startPoint: .topLeading, endPoint: .bottomTrailing) }
            .clipShape(RoundedRectangle(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(palette.foreground.opacity(0.2), lineWidth: 1) }
    }
}

/// A picture with shading that keeps white text readable. It stays green while Nova is on.
struct NatureCardFace<Content: View>: View {
    let design: NatureCardDesign
    @ViewBuilder var content: Content
    private static var shade: Color { Color(fixed: 0x070E0B) }
    var body: some View {
        content.foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    Color(fixed: 0x0B1511)
                        .overlay { Image(design.assetName).resizable().scaledToFill() }
                    LinearGradient(stops: [.init(color: Self.shade.opacity(0.5), location: 0), .init(color: Self.shade.opacity(0), location: 0.4)], startPoint: .top, endPoint: .bottom)
                    LinearGradient(stops: [.init(color: Self.shade.opacity(0.55), location: 0), .init(color: Self.shade.opacity(0), location: 0.72)], startPoint: .leading, endPoint: .trailing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(Color(fixed: 0xCDE4C8, 0.2)) }
    }
}

struct WalletCardPalette {
    var gradient = [Color(red: 0.13, green: 0.22, blue: 0.19), Color(red: 0.035, green: 0.065, blue: 0.055)]
    var foreground = Color(red: 0.95, green: 0.93, blue: 0.85)

    init(institutionColor: String?) {
        guard let hex = institutionColor, hex.hasPrefix("#"), hex.utf8.count == 7,
              let rgb = UInt32(hex.dropFirst(), radix: 16), rgb <= 0xFFFFFF else { return }
        let red = Double((rgb >> 16) & 255) / 255
        let green = Double((rgb >> 8) & 255) / 255
        let blue = Double(rgb & 255) / 255
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        // At this luminance, black and white have equal contrast. Shade away from the text color.
        let darkText = luminance >= 0.1791287847
        let lightening = darkText ? 0.20 : 0.0
        foreground = darkText ? .black : .white
        gradient = [Color(red: red, green: green, blue: blue),
            Color(red: red * 0.80 + lightening, green: green * 0.80 + lightening, blue: blue * 0.80 + lightening)]
    }
}

/// The wallet's own surfaces. They look the same in light and dark, and follow Nova's blue shift.
enum WalletSurface {
    static let text = Color(both: 0xEEF4EA)
    static let button = Color(both: 0xA9C9A4)
    static let buttonText = Color(both: 0x0F1D16)
    static let pill = Color(both: 0x0D1A14)
    static let edge = Color(both: 0xCDE4C8, 0.24)

    struct Back: View {
        var body: some View {
            RoundedRectangle(cornerRadius: 26)
                .fill(LinearGradient(colors: [Color(both: 0x2B4437), Color(both: 0x14231C)], startPoint: .top, endPoint: .bottom))
                .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color(both: 0xCDE4C8, 0.14)) }
        }
    }
    struct Front: View {
        var body: some View {
            WalletPocket()
                .fill(LinearGradient(colors: [Color(both: 0x1B3027), Color(both: 0x16291F), Color(both: 0x1F3D2E)], startPoint: .top, endPoint: .bottom))
                .overlay {
                    EllipticalGradient(stops: [.init(color: Color(both: 0xA8CB9A, 0.8), location: 0), .init(color: Color(both: 0x5E9570, 0.42), location: 0.4),
                                               .init(color: Color(both: 0x2B5A48, 0), location: 1)],
                                       center: UnitPoint(x: 0.86, y: 1.06), startRadiusFraction: 0, endRadiusFraction: 0.62)
                        .clipShape(WalletPocket())
                }
                .overlay { PaperGrain(opacity: 0.3).clipShape(WalletPocket()) }
                .overlay { WalletPocket().stroke(LinearGradient(colors: [WalletSurface.edge, WalletSurface.edge.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
        }
    }
}

struct WalletPocket: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        return Path { path in
            path.move(to: CGPoint(x: 0, y: 18))
            path.addQuadCurve(to: CGPoint(x: 20, y: 1), control: .zero)
            path.addLine(to: CGPoint(x: w * 0.22, y: 1))
            path.addCurve(to: CGPoint(x: w * 0.5, y: 22), control1: CGPoint(x: w * 0.33, y: 1), control2: CGPoint(x: w * 0.39, y: 22))
            path.addCurve(to: CGPoint(x: w * 0.78, y: 1), control1: CGPoint(x: w * 0.61, y: 22), control2: CGPoint(x: w * 0.67, y: 1))
            path.addLine(to: CGPoint(x: w - 20, y: 1))
            path.addQuadCurve(to: CGPoint(x: w, y: 18), control: CGPoint(x: w, y: 0))
            path.addLine(to: CGPoint(x: w, y: h - 26))
            path.addQuadCurve(to: CGPoint(x: w - 26, y: h), control: CGPoint(x: w, y: h))
            path.addLine(to: CGPoint(x: 26, y: h))
            path.addQuadCurve(to: CGPoint(x: 0, y: h - 26), control: CGPoint(x: 0, y: h))
            path.closeSubpath()
        }
    }
}

/// The flower pressed into the wallet's front.
struct WalletStamp: View {
    static let height: CGFloat = 26
    var body: some View {
        ZStack {
            art.foregroundStyle(Color(both: 0x06120C, 0.55)).offset(y: -2.0 / 3)
            art.foregroundStyle(Color(both: 0xE4EDDC, 0.72))
        }.accessibilityHidden(true)
    }
    private var art: some View { Image("WalletStamp").resizable().scaledToFit().frame(height: Self.height) }
}
