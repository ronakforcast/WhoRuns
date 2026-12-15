import SwiftUI

// MARK: - Motion tokens

/// Role-based motion tokens for WhoRuns (Memorisely motion system).
///
/// Durations are named by role, not by value, so the app's feel can be
/// retimed by editing this file alone. Rules encoded here:
/// - ease-out for anything entering or responding to input,
/// - exits slightly faster (ease-in) so they never make the user wait,
/// - all durations are short enough that motion never blocks input,
/// - with Reduce Motion on, callers pass `reduceMotion: true` and the view
///   snaps instead of animating — feedback (the state change) is kept,
///   only the motion is removed.
///
/// Usage in views (see `whoRunsAnimation(reduceMotion:role:value:)`):
///
///     .whoRunsAnimation(reduceMotion: reduceMotion, role: .fast, value: showBanner)
enum Motion {
    /// Semantic duration buckets. `hover` has no Role — it is applied via
    /// `Motion.hoverAnimation` directly on hover modifiers.
    enum Role {
        /// ~150 ms — small state changes: banners, small reflows.
        case fast
        /// ~200 ms — component transitions: expanding a card.
        case base
        /// ~300 ms — large movements of whole sections.
        case slow

        var duration: TimeInterval {
            switch self {
            case .fast: return Motion.fast
            case .base: return Motion.base
            case .slow: return Motion.slow
            }
        }
    }

    // Durations (seconds).
    /// Small state changes / banners.
    static let fast: TimeInterval = 0.15
    /// Component transitions (e.g. expanding a card).
    static let base: TimeInterval = 0.2
    /// Large movements.
    static let slow: TimeInterval = 0.3
    /// Hover feedback — must feel instant.
    static let hover: TimeInterval = 0.12

    // MARK: Easing presets

    /// Anything entering the screen or responding to input (easeOut decelerates — reads as "arriving").
    static let enter: Animation = .easeOut(duration: base)
    /// Small elements entering: banners, inline rows.
    static let enterFast: Animation = .easeOut(duration: fast)
    /// Anything leaving the screen — slightly faster, ease-in accelerates out of view.
    static let exit: Animation = .easeIn(duration: fast)
    /// Hover and hover-exit feedback.
    static let hoverAnimation: Animation = .easeOut(duration: hover)

    /// The easing preset for a role (ease-out at the role's duration).
    static func animation(for role: Role) -> Animation {
        .easeOut(duration: role.duration)
    }

    /// The duration for a role.
    static func duration(for role: Role) -> TimeInterval {
        role.duration
    }
}

// MARK: - View extension

extension View {
    /// Attaches a role-based animation scoped to `value`.
    ///
    /// When `reduceMotion` is true the animation is `nil`, so the change
    /// applies instantly: zero motion, full feedback. (An "opacity-only"
    /// fallback cannot be enforced generically here because spatial
    /// transitions are declared by the caller with `.transition(...)`; the
    /// nil-animation snap is the safe, deterministic equivalent.)
    ///
    /// - Parameters:
    ///   - reduceMotion: typically `@Environment(\.accessibilityReduceMotion)`.
    ///   - role: how big the change is — `.fast` for small state changes,
    ///     `.base` for component transitions, `.slow` for large movements.
    ///   - value: the state whose change triggers the animation.
    func whoRunsAnimation(
        reduceMotion: Bool,
        role: Motion.Role = .base,
        value: some Equatable
    ) -> some View {
        animation(reduceMotion ? nil : Motion.animation(for: role), value: value)
    }
}
