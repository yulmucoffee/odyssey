import SwiftUI

/// "Silence" tokens (PLAN §10.2). White ink at four opacities, hairlines, one thin family.
public enum Ink {
    public static let primary = Color.white.opacity(0.92)
    public static let secondary = Color.white.opacity(0.56)
    public static let tertiary = Color.white.opacity(0.28)
    public static let hairline = Color.white.opacity(0.18)
    /// The window dimmed behind the Log and Settings (never a panel; just less light).
    public static let dim = Color.black.opacity(0.62)
}

public enum Metric {
    public static let hairline: CGFloat = 0.5
    public static let margin: CGFloat = 24
    public static let grid: CGFloat = 8
    /// Height of the bottom band that carries the slot marks and their gestures.
    public static let marksBand: CGFloat = 112
}

public enum Motion {
    public static let reveal = Animation.easeInOut(duration: 0.8)
    public static let fade = Animation.easeInOut(duration: 1.2)
    public static let slow = Animation.easeInOut(duration: 1.6)
    /// Release of a hold that did not complete.
    public static let release = Animation.easeOut(duration: 0.5)

    /// Reduce Motion → plain, shorter cross-fades.
    public static func adapt(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.35) : animation
    }

    public static let launchHold: Double = 1.5
    public static let dockHold: Double = 2.0
    public static let controlsLinger: Double = 3.0
}

public extension Font {
    static let voyageTimer = Font.system(size: 15, weight: .thin).monospacedDigit()
    static let label = Font.system(size: 11, weight: .regular)
    static let chartNumeral = Font.system(size: 120, weight: .ultraLight).monospacedDigit()
    static let logLine = Font.system(size: 13, weight: .light).monospacedDigit()
    static let arrivalName = Font.system(size: 28, weight: .thin)
    static let caretLine = Font.system(size: 17, weight: .light)
}

public struct CapsLabel: ViewModifier {
    public func body(content: Content) -> some View {
        content.font(.label).tracking(11 * 0.2).textCase(.uppercase)
    }
}

public extension View {
    func capsLabel() -> some View { modifier(CapsLabel()) }

    /// A caps label in the given ink.
    func capsLabel(_ ink: Color) -> some View { modifier(CapsLabel()).foregroundStyle(ink) }
}

/// A 0.5 pt horizontal rule in hairline ink.
public struct Hairline: View {
    public var ink: Color
    public init(_ ink: Color = Ink.hairline) { self.ink = ink }
    public var body: some View {
        Rectangle().fill(ink).frame(height: Metric.hairline)
    }
}
