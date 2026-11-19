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
