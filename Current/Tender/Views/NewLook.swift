import SwiftUI
import UIKit

/// The three moods of the app. Screens never read this directly: every `Ink` color resolves it.
enum PaletteMood: Int { case green = 0, sea = 1, dusk = 2 }

private struct PaletteTrait: UITraitDefinition {
    static let defaultValue = PaletteMood.green.rawValue
    static let affectsColorAppearance = true
    static let name = "MoneyPalette"
    static let identifier = "com.sean.tender.palette"
}
private struct PaletteKey: EnvironmentKey, UITraitBridgedEnvironmentKey {
    static let defaultValue = PaletteMood.green
    static func read(from traits: UITraitCollection) -> PaletteMood { PaletteMood(rawValue: traits[PaletteTrait.self]) ?? .green }
    static func write(to traits: inout UIMutableTraits, value: PaletteMood) { traits[PaletteTrait.self] = value.rawValue }
}
extension EnvironmentValues {
    var paletteMood: PaletteMood {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// An sRGB color with alpha, plus the shift from green to blue that marks Nova being on.
struct InkValue: Hashable {
    var red, green, blue, alpha: Double
    init(_ hex: UInt32, _ alpha: Double = 1) {
        red = Double((hex >> 16) & 255) / 255; green = Double((hex >> 8) & 255) / 255; blue = Double(hex & 255) / 255
        self.alpha = alpha
    }
    private init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }
    private static func light(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * pow(r, 2.2) + 0.7152 * pow(g, 2.2) + 0.0722 * pow(b, 2.2) }

    /// Moves greens toward blue and keeps their brightness, so text contrast is unchanged.
    var sea: InkValue {
        let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
        guard delta > 0 else { return self }
        let sum = high + low
        let saturation = sum > 1 ? delta / (2 - sum) : delta / sum
        var hue = high == red ? (green - blue) / delta : high == green ? (blue - red) / delta + 2 : (red - green) / delta + 4
        hue = (hue * 60).truncatingRemainder(dividingBy: 360); if hue < 0 { hue += 360 }
        guard (55...190).contains(hue) else { return self }
        let newHue = (hue + (208 - hue) * 0.78) / 360, newSaturation = min(1, saturation * 1.25)
        let target = Self.light(red, green, blue)
        func rgb(_ lightness: Double) -> (Double, Double, Double) {
            let q = lightness < 0.5 ? lightness * (1 + newSaturation) : lightness + newSaturation - lightness * newSaturation
            let p = 2 * lightness - q
            func channel(_ offset: Double) -> Double {
                var t = newHue + offset; if t < 0 { t += 1 }; if t > 1 { t -= 1 }
                if t < 1 / 6 { return p + (q - p) * 6 * t }
                if t < 1 / 2 { return q }
                if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
                return p
            }
            return (channel(1 / 3), channel(0), channel(-1 / 3))
        }
        var lower = 0.0, upper = 1.0
        for _ in 0..<14 {
            let middle = (lower + upper) / 2, color = rgb(middle)
            if Self.light(color.0, color.1, color.2) < target { lower = middle } else { upper = middle }
        }
        let color = rgb((lower + upper) / 2)
        return InkValue(red: color.0, green: color.1, blue: color.2, alpha: alpha)
    }
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }
}

extension UIColor {
    /// Values are worked out once here, so changing appearance only picks one of them.
    static func ink(light: InkValue, dark: InkValue, duskLight: InkValue? = nil, duskDark: InkValue? = nil, shifts: Bool = true) -> UIColor {
        let green = (light.uiColor, dark.uiColor)
        let sea = shifts ? (light.sea.uiColor, dark.sea.uiColor) : green
        let dusk = ((duskLight ?? light).uiColor, (duskDark ?? dark).uiColor)
        return UIColor { traits in
            let pair: (UIColor, UIColor)
            switch PaletteMood(rawValue: traits[PaletteTrait.self]) ?? .green {
            case .green: pair = green
            case .sea: pair = sea
            case .dusk: pair = dusk
            }
            return traits.userInterfaceStyle == .dark ? pair.1 : pair.0
        }
    }
}
extension Color {
    init(light: UInt32, dark: UInt32) { self.init(uiColor: .ink(light: InkValue(light), dark: InkValue(dark))) }
    init(light: UInt32, dark: UInt32, duskLight: UInt32, duskDark: UInt32) {
        self.init(uiColor: .ink(light: InkValue(light), dark: InkValue(dark), duskLight: InkValue(duskLight), duskDark: InkValue(duskDark)))
    }
    init(_ light: InkValue, _ dark: InkValue) { self.init(uiColor: .ink(light: light, dark: dark)) }
    /// The same color in every mood and appearance.
    init(fixed hex: UInt32, _ alpha: Double = 1) { self.init(uiColor: InkValue(hex, alpha).uiColor) }
    /// The same color in light and dark, still following Nova's blue shift.
    init(both hex: UInt32, _ alpha: Double = 1) { self.init(InkValue(hex, alpha), InkValue(hex, alpha)) }
}

/// Colored summary cards. Text on them uses `ink` and `soft`.
enum Tone {
    static let budget = Color(light: 0xB3C8A6, dark: 0x3A5140)
    static let grocery = Color(light: 0xAFCDA6, dark: 0x305A3B)
    static let bills = Color(light: 0xCDD0A4, dark: 0x474F2C)
    static let home = Color(light: 0xBFD3BD, dark: 0x2C4A3B)
    static let activity = Color(light: 0xC3D1A8, dark: 0x3D5538)
    static let ink = Color(light: 0x12241B, dark: 0xEAF2E6)
    static let soft = Color(light: 0x2F4639, dark: 0xD3DFD1)
    static let inset = Color(InkValue(0xFFFFFF, 0.42), InkValue(0xEBF5E6, 0.09))
    static let edge = Color(both: 0xCDE4C8, 0.16)
    static let shade = Color(InkValue(0x122C1E, 0.16), InkValue(0x000000, 0.42))
}

/// Text that sits on Home's deep green, below the wallet's top edge. Always light.
enum OnSea {
    static let text = Color(both: 0xEEF4EA)
    static let muted = Color(both: 0xD6E4D3)
    static let accent = Color(both: 0xD0E6CB)
    static let warning = Color(fixed: 0xF2D2AE)
}

/// Quiet text on Home's glow, above the wallet.
enum SkyInk {
    static let muted = Color(light: 0x36493D, dark: 0xC3D2C2)
}

private enum Sky {
    static let top = Color(light: 0xD9E3D4, dark: 0x0A110E)
    static let middle = Color(light: 0x24503E, dark: 0x0C1813)
    static let bottom = Color(light: 0x1B3F31, dark: 0x0B120F)
    static let glow1 = Color(InkValue(0x7EAA76, 0.85), InkValue(0x96BE84, 0.78))
    static let glow2 = Color(InkValue(0x85B087, 0.62), InkValue(0x4E825C, 0.62))
    static let glow3 = Color(InkValue(0x8CB69B, 0.4), InkValue(0x1E4E42, 0.42))
    static let glow4 = Color(InkValue(0x548A6A, 0.42), InkValue(0x246454, 0.5))
    static let hill = Color(light: 0x1E4536, dark: 0x0B1511)
}

/// One tiled picture, so grain is never drawn point by point.
struct PaperGrain: View {
    var opacity = 0.4
    var body: some View {
        Image(decorative: "PaperGrain").resizable(resizingMode: .tile).opacity(opacity)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The grainy glow behind Home. It belongs to the scrolling content, so it moves with the page
/// and nothing is redrawn while scrolling. `horizon` is where the wallet starts.
struct HomeSky: View {
    let horizon: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    private var plain: Bool { solid || contrast == .increased }

    var body: some View {
        GeometryReader { proxy in
            let scale = max(1, proxy.size.width / 390), width = proxy.size.width
            let top = horizon - 273
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    Sky.top.frame(height: max(0, top + 240))
                    LinearGradient(stops: [.init(color: Sky.top, location: 0), .init(color: Sky.middle, location: 380.0 / 620), .init(color: Sky.bottom, location: 1)],
                                   startPoint: .top, endPoint: .bottom).frame(height: 620)
                    Sky.bottom
                }
                if plain {
                    Sky.bottom.frame(width: width, height: max(0, proxy.size.height - horizon + 20)).offset(y: horizon - 20)
                } else {
                    glow([.init(color: Sky.glow1, location: 0), .init(color: Sky.glow2, location: 0.42), .init(color: Sky.glow3, location: 0.7), .init(color: Sky.glow3.opacity(0), location: 1)],
                         width: 330 * scale, height: 760)
                        .rotationEffect(.degrees(38)).offset(x: 120 * scale, y: top - 130)
                    glow([.init(color: Sky.glow4, location: 0), .init(color: Sky.glow4.opacity(0), location: 1)], width: 420 * scale, height: 420)
                        .offset(x: 150 * scale, y: top + 470)
                    glow([.init(color: Sky.hill, location: 0), .init(color: Sky.hill, location: 0.86), .init(color: Sky.hill.opacity(0), location: 1)],
                         width: 640 * scale, height: 620)
                        .offset(x: -336 * scale, y: top + 270)
                    PaperGrain()
                }
            }.frame(width: width, height: proxy.size.height, alignment: .topLeading).clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func glow(_ stops: [Gradient.Stop], width: CGFloat, height: CGFloat) -> some View {
        EllipticalGradient(stops: stops, center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: width, height: height)
    }
}

/// Fills the space seen when the page is pulled past either end.
struct HomeEdges: View {
    var body: some View {
        VStack(spacing: 0) { Sky.top; Sky.bottom }.ignoresSafeArea()
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Nova's sunset chat background.
struct DuskSky: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    private static func pair(_ light: UInt32, _ dark: UInt32, _ lightAlpha: Double = 1, _ darkAlpha: Double = 1) -> Color {
        Color(uiColor: .ink(light: InkValue(light, lightAlpha), dark: InkValue(dark, darkAlpha), shifts: false))
    }
    private static let stops: [Gradient.Stop] = [
        .init(color: pair(0xAFC3F2, 0x171C49), location: 0), .init(color: pair(0xBDB6EA, 0x2A2860), location: 130.0 / 804),
        .init(color: pair(0xE6BCDC, 0x4C3169), location: 280.0 / 804), .init(color: pair(0xF7D2D6, 0x6B3A62), location: 390.0 / 804),
        .init(color: pair(0xF3F3CC, 0x6A4658), location: 480.0 / 804), .init(color: pair(0xA6EADF, 0x2C7480), location: 560.0 / 804),
        .init(color: pair(0x0F5260, 0x0E3547), location: 660.0 / 804), .init(color: pair(0x1B4C86, 0x0F2549), location: 1)]
    private static let rim = pair(0x6EE2F0, 0x48BECD, 0.6, 0.5)
    private static let hillTop = pair(0x0F5A54, 0x0F3F4A)
    private static let hillLow = pair(0x0F5260, 0x0E3547)

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.height / 804
            ZStack(alignment: .topLeading) {
                LinearGradient(stops: Self.stops, startPoint: .top, endPoint: .bottom)
                if !solid && contrast == .standard {
                    let width = proxy.size.width + 240, height = 330 * unit
                    EllipticalGradient(stops: [.init(color: Self.rim, location: 0.84), .init(color: Self.rim.opacity(0), location: 1)],
                                       center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                        .frame(width: width * 1.1, height: height * 1.22).offset(x: -90 - width * 0.05, y: 590 * unit - height * 0.11)
                    Color.clear.frame(width: width, height: height)
                        .overlay {
                            LinearGradient(stops: [.init(color: Self.hillTop, location: 0), .init(color: Self.hillLow, location: 0.45), .init(color: Self.hillLow.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                                .mask {
                                    EllipticalGradient(stops: [.init(color: .white, location: 0.86), .init(color: .clear, location: 1)],
                                                       center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                                }
                        }
                        .offset(x: -90, y: 590 * unit)
                    PaperGrain()
                }
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading).clipped()
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A progress ring. `track` is the same color, faded.
struct ToneRing<Center: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fraction: Double
    var color = Tone.ink
    var line: CGFloat = 5
    @ViewBuilder var center: Center
    var body: some View {
        ZStack {
            Circle().inset(by: line / 2).stroke(color.opacity(0.2), lineWidth: line)
            Circle().inset(by: line / 2).trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: fraction)
            center
        }
    }
}

extension View {
    /// A colored summary card with a soft lit edge.
    func toneCard(_ color: Color, radius: CGFloat = Round.card) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius).fill(color)
                .shadow(color: Tone.shade, radius: 9, y: 6)
        }.overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Tone.edge).allowsHitTesting(false) }
    }
    /// The soft raised capsule used by small header controls.
    func raisedPill<S: InsettableShape>(_ shape: S) -> some View {
        background { shape.fill(Ink.card).shadow(color: Tone.shade.opacity(0.7), radius: 6, y: 3) }
            .overlay { shape.strokeBorder(Ink.rule).allowsHitTesting(false) }
    }
}

/// The round plus button at the top of each screen.
struct AddGlyph: View {
    var size: CGFloat = 40
    var body: some View {
        Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.onAction)
            .frame(width: size, height: size)
            .background { Circle().fill(Ink.action).shadow(color: Tone.shade, radius: 6, y: 3) }
            .frame(minWidth: 44, minHeight: 44).contentShape(Circle())
    }
}

/// Two or three choices in one rounded tray. Assistive technologies still see a standard segmented control.
struct PaperSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, name in
                let selected = value == selection
                Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { selection = value } } label: {
                    Text(name).font(.subheadline.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Ink.accent : Ink.muted)
                        .multilineTextAlignment(.center).padding(.horizontal, 6).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 13).fill(Ink.card)
                                    .shadow(color: Tone.shade, radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "selected", in: space)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(3).background(Ink.periodControl, in: RoundedRectangle(cornerRadius: Round.control))
            .accessibilityRepresentation {
                Picker(title, selection: $selection) { ForEach(options, id: \.0) { value, name in Text(name).tag(value) } }
                    .pickerStyle(.segmented)
            }
    }
}

/// Muted green tiles behind settings icons. They keep their color while Nova is on.
struct SettingsIconStyle: LabelStyle {
    let tile: UInt32
    @ScaledMetric(relativeTo: .body) private var size = 30.0
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Gap.item) {
            configuration.icon.font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color(fixed: tile), in: RoundedRectangle(cornerRadius: size * 0.28))
                .accessibilityHidden(true)
            configuration.title.foregroundStyle(Ink.green)
        }
    }
}

/// Small capital headers over grouped lists. VoiceOver reads the words as written.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.footnote.weight(.semibold)).tracking(1).textCase(.uppercase)
            .foregroundStyle(Ink.muted).accessibilityLabel(text)
    }
}
extension Section where Parent == SectionTitle, Content: View, Footer == EmptyView {
    init(caps title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { SectionTitle(title) })
    }
}
extension Text {
    /// Placeholder text that stays readable; the system's own gray is too faint on these colors.
    static func hint(_ text: String) -> Text { Text(text).foregroundStyle(Ink.muted) }
}

/// The app's seal with a person inside, shown until a profile photo is chosen.
struct BlankAvatar: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Image(systemName: "seal").font(.system(size: size, weight: .medium))
            Image(systemName: "person.fill").font(.system(size: size * 0.4))
        }.foregroundStyle(Ink.heading).frame(width: size * 1.15, height: size * 1.15)
    }
}

struct SettingsShortcut {
    var avatar: UIImage?
    var open: () -> Void
}
extension EnvironmentValues {
    /// Set only at the top of a tab, so pages opened from elsewhere don't show it.
    @Entry var settingsShortcut: SettingsShortcut? = nil
}

struct SettingsAvatar: View {
    let avatar: UIImage?
    var size: CGFloat = 44
    var body: some View {
        Group {
            if let avatar { Image(uiImage: avatar).resizable().scaledToFill() }
            else { BlankAvatar(size: size * 0.64) }
        }.frame(width: size, height: size).clipShape(Circle())
            .raisedPill(Circle())
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "gearshape.fill").font(.system(size: 9)).foregroundStyle(Ink.heading)
                    .frame(width: 17, height: 17).background(Ink.card, in: Circle())
                    .overlay { Circle().strokeBorder(Ink.rule) }.offset(x: 2, y: 2)
            }.contentShape(Circle())
    }
}
struct SettingsToolbarButton: ToolbarContent {
    let shortcut: SettingsShortcut?
    var body: some ToolbarContent {
        if let shortcut {
            if #available(iOS 26, *) {
                ToolbarItem(placement: .topBarLeading) { button(shortcut) }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { button(shortcut) }
            }
        }
    }
    private func button(_ shortcut: SettingsShortcut) -> some View {
        Button(action: shortcut.open) { SettingsAvatar(avatar: shortcut.avatar, size: 38).frame(width: 44, height: 44) }
            .buttonStyle(.plain).accessibilityLabel("Settings").accessibilityIdentifier("tab-settings")
    }
}

/// The tile color for each envelope icon. These stay green while Nova is on.
enum CategoryTile {
    static func color(_ symbol: String) -> Color {
        switch symbol {
        case "carrot", "basket": Color(fixed: 0x6FA06F)
        case "cup.and.saucer": Color(fixed: 0xA9AD6B)
        case "bag", "gift": Color(fixed: 0x5E9C8C)
        case "tram", "airplane": Color(fixed: 0x8CAF9F)
        case "house": Color(fixed: 0x4F8A7A)
        case "heart": Color(fixed: 0x9BBF8E)
        case "graduationcap": Color(fixed: 0x7F9150)
        default: Color(fixed: 0x83938A)
        }
    }
}

struct AddToolbarButton: ToolbarContent {
    let name: String
    let action: () -> Void
    var body: some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarTrailing) { button }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { button }
        }
    }
    private var button: some View {
        Button(action: action) { AddGlyph(size: 38) }.buttonStyle(.plain).accessibilityLabel(name)
    }
}

/// Sign-in and loading: plain paper with one soft green glow in the corner.
struct WelcomeGlow: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    private static let glow = Color(InkValue(0x7EAA76, 0.6), InkValue(0x4E825C, 0.5))
    var body: some View {
        Ink.paper.overlay(alignment: .topTrailing) {
            if !solid {
                EllipticalGradient(stops: [.init(color: Self.glow, location: 0), .init(color: Self.glow.opacity(0), location: 1)],
                                   center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                    .frame(width: 560, height: 620).offset(x: 150, y: -290)
            }
        }.clipped().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
