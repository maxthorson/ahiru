// Shared design values, so motion and surfaces feel the same everywhere.
// The rules behind these are in CLAUDE.md ("Design: follow the apple-design skill").
import SwiftUI

/// The duck brand (docs/brand): cream page, duck-white cards, cocoa ink, one bill-orange accent.
/// Every color lives in Assets.xcassets with light, dark and Increase Contrast versions, so views
/// name what a color is for and never a value.
enum Brand {
    /// Behind everything, like the cream the duck sits on.
    static let page = Color(.brandPage)
    /// Cards and Ahiru's messages: the duck's white (warm dark brown in dark mode).
    static let surface = Color(.brandSurface)
    /// Where you type.
    static let field = Color(.brandField)
    static let edge = Color(.brandEdge)
    /// The wordmark's cocoa brown, for text.
    static let ink = Color(.brandInk)
    static let inkSecondary = Color(.brandInkSecondary)
    /// The bill. Fills only (the one main action, your messages), with `onBill` text on top. It is
    /// too pale to be a text color; use `link` for that.
    static let bill = Color(.brandBill)
    static let onBill = Color(.brandOnBill)
    /// The bill, darkened until it reads as text.
    static let link = Color(.brandLink)

    /// The deeper cream of the app icon, for the small duck to sit on.
    static let perch = Color(.brandPerch)
    static let destructive = Color(.brandDestructive)

    // Where a claim came from. Four hues that stay apart from each other and from the bill.
    static let lecture = Color(.brandLecture)
    static let ahiru = Color(.brandAhiru)
    static let inferred = Color(.brandInferred)
    static let you = Color(.brandYou)

    // The two marks you can make in class.
    static let lost = link
    static let question = Color(.brandQuestion)
    static let onQuestion = Color(.brandOnQuestion)
}

/// The duck. Decoration only, so VoiceOver skips it. It never moves, blinks or talks.
struct Duck: View {
    let height: CGFloat
    var body: some View {
        Image(.duck).resizable().interpolation(.high).scaledToFit().frame(height: height)
            .accessibilityHidden(true)
    }
}

/// The duck and wordmark in the proportions of docs/brand/wordmark.png. Put it directly above a
/// card with no spacing and the duck sits on the card's edge.
struct BrandLockup: View {
    var height: CGFloat = 84
    var body: some View {
        HStack(alignment: .bottom, spacing: height * 0.08) {
            Duck(height: height)
            Image(.wordmark).resizable().interpolation(.high).scaledToFit()
                .frame(height: height * 0.6)
                .padding(.bottom, height * 0.17)
                .foregroundStyle(Brand.ink)
                .accessibilityLabel("Ahiru")
                .accessibilityAddTraits(.isHeader)
        }
    }
}

extension View {
    /// The cream page and cocoa text. Goes on each window's content and on sheets. Only the first
    /// level is set: macOS fills buttons and dividers with the second, which would turn them solid
    /// brown. So quieter text asks for `Brand.inkSecondary` (`.secondary` comes out too faint here).
    func brandPage() -> some View {
        foregroundStyle(Brand.ink)
            .background(Brand.page, ignoresSafeAreaEdges: .all)
    }

    /// Titles use the system serif, which echoes the wordmark. Body text stays in the system sans.
    func brandTitle(_ font: Font) -> some View { self.font(font.bold()).fontDesign(.serif) }

    /// The box around anything you type in.
    func inputSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
        return background(Brand.field, in: shape).overlay(shape.strokeBorder(Brand.edge))
    }
}

/// The main action on a screen: the system's prominent button in bill orange with cocoa text
/// (white on that orange is too faint to read).
struct ProminentButtonStyle: PrimitiveButtonStyle {
    var fill = Brand.bill
    var label = Brand.onBill

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, fill: fill, label: label)
    }

    private struct Styled: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let fill: Color
        let label: Color
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            // The color has to be on the label itself: macOS ignores one set outside the button.
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label.foregroundStyle(isEnabled ? label : Brand.inkSecondary)
            }
            .buttonStyle(.borderedProminent)
            .tint(fill)
        }
    }
}

/// Text that acts: the system's `.link` style takes on the ink color here and stops looking
/// clickable. Red when it deletes something; underlined on hover.
struct TextLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        var body: some View {
            configuration.label
                .foregroundStyle(!isEnabled ? Brand.inkSecondary : configuration.role == .destructive ? Brand.destructive : Brand.link)
                .underline(hovering && isEnabled)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == TextLinkButtonStyle {
    static var textLink: TextLinkButtonStyle { TextLinkButtonStyle() }
}

extension PrimitiveButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
    static func prominent(_ fill: Color, label: Color) -> ProminentButtonStyle { ProminentButtonStyle(fill: fill, label: label) }
}

enum Motion {
    /// The default for anything that moves, appears or resizes: critically damped, no overshoot.
    static let standard = Animation.spring(duration: 0.35, bounce: 0)
    /// Only after a gesture that carried momentum (a flick, a drag release).
    static let momentum = Animation.spring(duration: 0.35, bounce: 0.2)
    /// What Reduce Motion gets instead: a short crossfade, no travel.
    static let crossfade = Animation.easeInOut(duration: 0.2)

    /// Animation for things appearing, disappearing or changing in place.
    static func standard(reduceMotion: Bool) -> Animation { reduceMotion ? crossfade : standard }

    /// Animation for moving the view somewhere (e.g. scrolling to a spot). With Reduce Motion it
    /// happens instantly.
    static func travel(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : standard }
}

extension AnyTransition {
    /// Comes in from `edge` and leaves the same way. With Reduce Motion it's a plain fade.
    static func arrive(from edge: Edge, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }
}

/// A small floating surface (toasts, chips) that respects Reduce Transparency and Increase Contrast.
struct FloatingSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    shape.fill(Brand.surface)
                } else {
                    shape.fill(.regularMaterial)
                }
            }
            .overlay {
                if reduceTransparency || contrast == .increased {
                    shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.6) : Brand.edge)
                }
            }
            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }
}

extension View {
    func floatingSurface<S: InsettableShape>(in shape: S) -> some View { modifier(FloatingSurface(shape: shape)) }
}

/// Corner radii. Small things (quotes, inputs, highlights) and containers (cards, bubbles).
enum Radius {
    static let small: CGFloat = 9
    static let card: CGFloat = 16
}

/// A softly tinted background (banners, quotes, notes from Ahiru). With Increase Contrast the
/// tint gets a solid edge so the shape still reads.
struct TintedSurface: ViewModifier {
    let color: Color
    var radius: CGFloat = Radius.card
    var strength: Double = 0.12
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(color.opacity(contrast == .increased ? strength * 1.6 : strength), in: shape)
            .overlay {
                if contrast == .increased { shape.strokeBorder(color.opacity(0.8)) }
            }
    }
}

extension View {
    func tintedSurface(_ color: Color, radius: CGFloat = Radius.card, strength: Double = 0.12) -> some View {
        modifier(TintedSurface(color: color, radius: radius, strength: strength))
    }
}

/// For whole rows that act as one button (e.g. "Pick up where you left off"): highlights on
/// hover, and darkens the instant it's pressed.
struct RowButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 6).padding(.horizontal, 8)
            .background(
                Brand.ink.opacity(configuration.isPressed ? 0.12 : hovering ? 0.06 : 0),
                in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension Motion {
    /// Press feedback: fast enough to feel instant.
    static let press = Animation.spring(duration: 0.15, bounce: 0)
}

/// The neutral raised surface for cards and Ahiru's messages. Gets a stronger edge with
/// Increase Contrast.
struct PlainSurface: ViewModifier {
    var radius: CGFloat = Radius.card
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Brand.surface, in: shape)
            .overlay(shape.strokeBorder(Brand.edge)) // the color itself gets stronger with Increase Contrast
    }
}

extension View {
    func plainSurface(radius: CGFloat = Radius.card) -> some View { modifier(PlainSurface(radius: radius)) }
}
