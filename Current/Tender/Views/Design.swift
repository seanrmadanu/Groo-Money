import SwiftUI
import UIKit

enum Ink {
    static let green = Color(light: 0x1F3329, dark: 0xDDE8DC, duskLight: 0x1A2447, duskDark: 0xE8EDFF)
    static let paper = Color(light: 0xE9EEE5, dark: 0x0B120F, duskLight: 0xEDF0FB, duskDark: 0x0D1531)
    static let card = Color(light: 0xF8FAF5, dark: 0x142019, duskLight: 0xFFFFFF, duskDark: 0x18234A)
    static let muted = Color(light: 0x4F6156, dark: 0xA3B5A5, duskLight: 0x525C80, duskDark: 0xAEB9DE)
    static let line = Color(light: 0xB4C3B2, dark: 0x425A4B, duskLight: 0xBCC5E2, duskDark: 0x4A5A92)
    static let heading = Color(light: 0x12241B, dark: 0xEEF4EA, duskLight: 0x0B1638, duskDark: 0xFFFFFF)
    static let rule = Color(light: 0xDBE3D7, dark: 0x26382E, duskLight: 0xDFE4F4, duskDark: 0x2C3A6C)
    static let periodControl = Color(light: 0xDFE7DB, dark: 0x1F2F26, duskLight: 0xE7EBF9, duskDark: 0x25325F)
    static let accent = Color(light: 0x2F6448, dark: 0xA3C7A2, duskLight: 0x2F49C9, duskDark: 0x9DB8FF)
    /// Filled buttons and what sits on them.
    static let action = Color(light: 0x24523C, dark: 0xA9C9A4, duskLight: 0x22328F, duskDark: 0x8CEAF3)
    static let onAction = Color(light: 0xF4F8F1, dark: 0x0F1D16, duskLight: 0xFFFFFF, duskDark: 0x0B1638)
    /// The selected tab and other small raised controls.
    static let raised = Color(light: 0xDBE3D7, dark: 0x2A4034, duskLight: 0xDFE4F4, duskDark: 0x2C3A6C)
    static let bar = Color(InkValue(0xF8FAF5, 0.95), InkValue(0x16231C, 0.95))
    /// A fill under white text in both appearances. Use `danger` for red text.
    static let destructive = Color(light: 0xA63D38, dark: 0xA63D38)
    static let danger = Color(light: 0xA63D38, dark: 0xE8A097, duskLight: 0xBF2440, duskDark: 0xFF9DA5)
    static let warning = Color(light: 0x865021, dark: 0xDDB78C, duskLight: 0xAE3A1C, duskDark: 0xFFB08F)
}
/// The app's spacing. Use these instead of new numbers, so screens line up with each other.
enum Gap {
    /// Between lines of text that belong together.
    static let line: CGFloat = 4
    /// Between small controls that sit side by side.
    static let small: CGFloat = 8
    /// Between an icon and its text, and between the parts of a card.
    static let item: CGFloat = 12
    /// Inside a card, and from the screen's edge to its content.
    static let card: CGFloat = 16
    /// Between cards.
    static let section: CGFloat = 20
    /// Above and below a row in a list.
    static let row: CGFloat = 6
}
/// The app's corner sizes. Pictures of cards and capsules keep their own.
enum Round {
    static let card: CGFloat = 20
    /// Buttons and text fields.
    static let control: CGFloat = 16
    /// Boxes and icon tiles inside a card.
    static let inner: CGFloat = 14
}
struct Engraving: View {
    var light = false

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let span = min(size.width / 2, 390)
            let ink = light ? Color.white : Ink.accent
            var ribbons = Path()
            for line in 0..<15 {
                let spacing = CGFloat(line) * 4.5
                for direction in [-1.0, 1.0] {
                    for step in 0...144 {
                        let x = CGFloat(step - 72) / 72
                        let pinch = 1 - x * x
                        let wave = cos(x * .pi * 2) * (15 + spacing * 0.14)
                        let y = direction * (32 + spacing + pinch * wave)
                        let point = CGPoint(x: center.x + x * span, y: center.y + y)
                        if step == 0 { ribbons.move(to: point) }
                        else { ribbons.addLine(to: point) }
                    }
                }
            }
            context.stroke(ribbons, with: .color(ink.opacity(0.12)), lineWidth: 0.55)

            var rosette = Path()
            for ring in 0..<18 {
                let coreRadius = span * (0.11 + CGFloat(ring) * 0.024)
                for step in 0..<288 {
                    let angle = CGFloat(step) * .pi / 144
                    let radius = coreRadius * (1 + cos(angle * 12) * 0.14 + cos(angle * 24) * 0.035)
                    let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                    if step == 0 { rosette.move(to: point) }
                    else { rosette.addLine(to: point) }
                }
                rosette.closeSubpath()
            }
            context.stroke(rosette, with: .color(ink.opacity(0.18)), lineWidth: 0.55)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PaperBackground: View {
    @Environment(\.paletteMood) private var mood
    var body: some View {
        Group { if mood == .dusk { DuskSky() } else { Ink.paper } }
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    /// The floating bar at the bottom. Nearly solid, so nothing behind it has to be blurred while scrolling.
    func dockSurface<S: InsettableShape>(_ shape: S, solid: Bool) -> some View {
        background(solid ? Ink.card : Ink.bar, in: shape)
            .overlay { shape.strokeBorder(solid ? Ink.line : Ink.rule).allowsHitTesting(false) }
    }
}

/// A form whose rows all sit on the card color, in light and dark.
struct PaperForm<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { Form { content.listRowBackground(Ink.card).listRowSeparatorTint(Ink.rule) } }
}

struct PaperDivider: View {
    @Environment(\.pixelLength) private var pixelLength

    var body: some View {
        Rectangle().fill(Ink.rule).frame(height: pixelLength)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    @Entry var floatingDockHeight: CGFloat = 0
}

struct PaperScreen<Content: View>: View {
    @Environment(\.floatingDockHeight) private var dockHeight
    private let source: StaticString
    private let line: UInt
    private let usesStandardHeader: Bool
    private let content: Content
    init(source: StaticString = #fileID, line: UInt = #line, usesStandardHeader: Bool = true,
         @ViewBuilder content: () -> Content) {
        self.source = source
        self.line = line
        self.usesStandardHeader = usesStandardHeader
        self.content = content()
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.section) { content }
                .padding(.horizontal, Gap.card).padding(.top, Gap.card).padding(.bottom, dockHeight + 28)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
        }.scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            .background { if usesStandardHeader { PaperBackground() } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .foregroundStyle(Ink.green, Ink.muted)
            .onAppear { TenderTrace.point(.screen, source: source, line: line) }
    }
}
struct SectionHeading: View {
    var title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.line) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Ink.heading)
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(Ink.muted) }
        }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}
struct PaperCard<Content: View>: View {
    var spacing: CGFloat = Gap.item
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }.padding(Gap.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
            .overlay { RoundedRectangle(cornerRadius: Round.card).strokeBorder(Ink.rule, lineWidth: 1).allowsHitTesting(false) }
    }
}

struct PaperRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let items: Data
    @ViewBuilder let row: (Data.Element) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id { PaperDivider() }
                row(item)
            }
        }
    }
}

struct PaperPeriodHeader<Title: View, Controls: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder var title: Title
    @ViewBuilder var controls: Controls

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { title; controls }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                title.lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity, alignment: .leading)
                controls.fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

struct PaperMonthTitle: View {
    @ScaledMetric(relativeTo: .title2) private var size = 22.0
    let month: Date
    var calendar: Calendar = .current

    var body: some View {
        let format = Date.FormatStyle(calendar: calendar)
        Text(month, format: format.month(.wide).year())
            .font(.system(size: size, weight: .semibold)).foregroundStyle(Ink.heading).accessibilityAddTraits(.isHeader)
    }
}

struct PaperPeriodArrow: View {
    @Environment(\.isEnabled) private var isEnabled
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Ink.heading)
            .opacity(isEnabled ? 1 : 0.45).accessibilityLabel(label)
    }
}

struct PaperPeriodPill: View {
    @ScaledMetric(relativeTo: .subheadline) private var size = 14.0
    let title: String
    var minWidth: CGFloat = 86

    var body: some View {
        Text(title).font(.system(size: size, weight: .medium)).lineLimit(1).padding(.horizontal, 12)
            .frame(minWidth: minWidth, minHeight: 34).raisedPill(Capsule())
            .frame(minHeight: 44).contentShape(Rectangle()).foregroundStyle(Ink.heading)
    }
}
struct PrimaryButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity).padding(.vertical, Gap.card).background(Ink.action.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: Round.control)).foregroundStyle(Ink.onAction)
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}
struct SecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity).padding(.vertical, Gap.card)
            .background(Ink.periodControl.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: Round.control))
            .foregroundStyle(Ink.heading).opacity(enabled ? 1 : 0.45)
    }
}
struct CategoryIcon: View {
    var symbol: String
    var isDecorative = true
    /// Envelopes get their own green. Other icons use a quiet tile.
    var tinted = false
    var body: some View { Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(tinted ? Color(fixed: 0x0F1D16) : Ink.accent).frame(width: 44, height: 44).background(tinted ? CategoryTile.color(symbol) : Ink.periodControl, in: RoundedRectangle(cornerRadius: Round.inner)).accessibilityHidden(isDecorative) }
}
struct AmountRow: View {
    var label: String
    var amount: Int64
    var warning = false
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { Text(label).foregroundStyle(Ink.muted); Spacer(minLength: 16); value.fixedSize() }
            VStack(alignment: .leading, spacing: Gap.line) { Text(label).foregroundStyle(Ink.muted); value }
        }.font(.subheadline).accessibilityElement(children: .combine)
    }
    private var value: some View { MoneyText(amount: amount).fontWeight(.semibold).foregroundStyle(amount < 0 || warning ? Ink.warning : Ink.green) }
}

struct MoneyText: View {
    var amount: Int64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Text(Money.format(amount)).monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText(value: Double(amount)))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: amount)
    }
}

struct BudgetMeter: View {
    var spent: Int64
    var limit: Int64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var fraction: Double { min(1, max(0, Double(spent) / Double(max(1, limit)))) }
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.periodControl)
                Capsule().fill(spent > limit ? Ink.warning : Ink.accent).frame(width: proxy.size.width * fraction)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: fraction)
            }
        }.frame(height: 8).accessibilityLabel("\(Money.format(spent)) spent of \(Money.format(limit)) allocated")
    }
}

extension View {
    func paperPeriodSwipe(_ change: @escaping (Int) -> Void) -> some View {
        gesture(PeriodSwipe(change: change))
    }

    func pullToRefresh(_ screen: ScreenRefresh) -> some View {
        modifier(ScreenRefreshModifier(screen: screen))
    }

    func paperNavigationRule(visible: Bool = true) -> some View {
        navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .top) { if visible { PaperDivider() } }
    }

    func paperTitle(_ title: String) -> some View {
        navigationTitle(title).toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(.title3.bold()).foregroundStyle(Ink.heading)
                    .lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
            }
        }
    }

    func paperForm(source: StaticString = #fileID, line: UInt = #line) -> some View {
        modifier(FormEndSpacing())
            .scrollIndicators(.hidden).scrollContentBackground(.hidden).background(Ink.paper.ignoresSafeArea())
            .foregroundStyle(Ink.green, Ink.muted)
            .paperNavigationRule(visible: false).tint(Ink.accent)
            .onAppear { TenderTrace.point(.screen, source: source, line: line) }
    }

    func paperListRows() -> some View {
        listRowBackground(Ink.card).listRowSeparatorTint(Ink.rule)
    }
}

private struct PeriodSwipe: UIGestureRecognizerRepresentable {
    let change: (Int) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.maximumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = true
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .ended else { return }
        let movement = recognizer.translation(in: recognizer.view)
        guard abs(movement.x) >= 60, abs(movement.x) > abs(movement.y) * 1.5 else { return }
        change(movement.x < 0 ? 1 : -1)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let movement = pan.translation(in: pan.view)
            return abs(movement.x) > abs(movement.y) * 1.5
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // The vertical scroll view can also recognize a pan that starts on a row.
            (other.view as? UIScrollView)?.panGestureRecognizer === other
        }
    }
}

private struct ScreenRefreshModifier: ViewModifier {
    @Environment(LedgerStore.self) private var store
    let screen: ScreenRefresh

    func body(content: Content) -> some View {
        content.scrollBounceBehavior(.always, axes: .vertical)
            .refreshable { await store.refreshScreen(screen) }
    }
}
struct EmptyNote: View {
    var symbol: String
    var title: String
    var message: String
    var body: some View { PaperCard { Image(systemName: symbol).font(.title); Text(title).font(.headline); Text(message).font(.subheadline).foregroundStyle(Ink.muted) } }
}

/// Padding belongs to each field's focus target, preserving native cursor gestures.
struct TenderField: View {
    var title: String
    @Binding var text: String
    var axis: Axis
    var numeric: Bool
    private let autofocus: Bool
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal, numeric: Bool = false, autofocus: Bool = false) {
        self.title = title; self._text = text; self.axis = axis; self.numeric = numeric; self.autofocus = autofocus
    }
    private var input: Binding<String> {
        Binding(get: { numeric && !focused && Money.cents(text) == 0 ? "" : text }, set: { text = $0 })
    }
    var body: some View {
        TextField(title, text: input, selection: $selection, prompt: .hint(title), axis: axis).focused($focused)
            .keyboardType(numeric ? .decimalPad : .default)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .onAppear {
                if autofocus { DispatchQueue.main.async { focused = true } }
            }
            .onChange(of: focused) { _, active in
                guard numeric, active else { return }
                if Money.cents(text) == 0 { text = "" }
                else if !text.isEmpty {
                    let value = text
                    // Let the native tap finish positioning its caret before
                    // selecting the existing amount for replacement.
                    DispatchQueue.main.async {
                        guard focused, text == value else { return }
                        selection = TextSelection(range: text.startIndex..<text.endIndex)
                    }
                }
            }
    }
}
struct FloatingActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Ink.onAction)
            .background { Capsule().fill(Ink.action).shadow(color: Tone.shade, radius: 6, y: 3) }
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
private struct FormEndSpacing: ViewModifier {
    @Environment(\.floatingDockHeight) private var dockHeight

    func body(content: Content) -> some View {
        content.contentMargins(.bottom, dockHeight > 0 ? dockHeight + 28 : nil, for: .scrollContent)
    }
}

struct BottomAdd: ViewModifier {
    @Environment(\.floatingDockHeight) private var dockHeight
    @Environment(\.dynamicTypeSize) private var textSize
    var title: String
    var identifier: String? = nil
    var enabled = true
    let source: StaticString
    let line: UInt
    var action: () -> Void
    func body(content: Content) -> some View {
        // The floating action already contributes its height to the scroll
        // inset. Include the dock once here instead of counting it twice.
        content.environment(\.floatingDockHeight, 0)
            .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                Button {
                    TenderTrace.point(.primaryAction, source: source, line: line)
                    action()
                } label: {
                    if textSize.isAccessibilitySize {
                        Image(systemName: "plus").font(.system(size: 24, weight: .semibold)).frame(width: 56, height: 56)
                    } else {
                        Label(title, systemImage: "plus").font(.headline).padding(.horizontal, 18).frame(minHeight: 52)
                    }
                }
                    .buttonStyle(FloatingActionButtonStyle())
                    .padding(.horizontal, Gap.card).padding(.vertical, Gap.small)
                    .padding(.bottom, dockHeight)
                    .accessibilityIdentifier(identifier ?? title)
                    .accessibilityLabel(title)
                    .disabled(!enabled)
                    .opacity(enabled ? 1 : 0.5)
            }
    }
}
extension View {
    // Pass an identifier when a sheet's button has the same title as one on the screen behind it.
    func bottomAdd(_ title: String, identifier: String? = nil, enabled: Bool = true,
                   source: StaticString = #fileID, line: UInt = #line, action: @escaping () -> Void) -> some View {
        modifier(BottomAdd(title: title, identifier: identifier, enabled: enabled, source: source, line: line, action: action))
    }
}
