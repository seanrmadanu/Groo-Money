import Foundation

/// What a finished touch on Nova means. A swipe is never also a tap.
public enum NovaTouch: Equatable, Sendable {
    case tap, chat, nothing

    /// Letting go this far up opens the chat.
    public static let chatDistance = 40.0
    /// An upward flick opens it from here.
    public static let flickDistance = 14.0
    public static let flickSpeed = 350.0
    /// The "Chat" label appears here.
    public static let hintDistance = 10.0
    private static let tapSlop = 10.0

    /// `x` and `y` are the finger's movement in points and `speed` is points a second. Up is positive.
    public static func finished(x: Double, up: Double, speed: Double) -> NovaTouch {
        if up >= chatDistance || (up >= flickDistance && speed >= flickSpeed) { return .chat }
        return max(abs(x), abs(up)) < tapSlop ? .tap : .nothing
    }
    /// The orb stays under the finger up to the chat point, then resists.
    public static func lift(up: Double) -> Double {
        let up = max(0, up)
        return up <= chatDistance ? up : chatDistance + (up - chatDistance) * 0.25
    }
}
