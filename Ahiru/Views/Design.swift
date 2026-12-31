// Shared design values, so motion and surfaces feel the same everywhere.
// The rules behind these are in CLAUDE.md ("Design: follow the apple-design skill").
import SwiftUI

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
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    shape.fill(.regularMaterial)
                }
            }
            .overlay {
                if reduceTransparency || contrast == .increased {
                    shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.6) : Color(nsColor: .separatorColor))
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
    static let small: CGFloat = 6
    static let card: CGFloat = 10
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
                Color.primary.opacity(configuration.isPressed ? 0.10 : hovering ? 0.05 : 0),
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
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(contrast == .increased ? AnyShapeStyle(Color.primary.opacity(0.5)) : AnyShapeStyle(.separator.opacity(0.6))))
    }
}

extension View {
    func plainSurface(radius: CGFloat = Radius.card) -> some View { modifier(PlainSurface(radius: radius)) }
}
