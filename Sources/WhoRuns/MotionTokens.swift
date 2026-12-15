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

    // MARK: Animation presets

    /// Apple-style springs (the "apple-design" skill, after WWDC "Designing
    /// Fluid Interfaces"): springs animate from the current value, so they
    /// are interruptible and re-target smoothly mid-flight — fixed-duration
    /// curves are not. Damping 1.0 = critically damped (calm settle, no
    /// overshoot); damping 0.8 = the slight life of a sheet arriving.
    /// Component transitions: expanding a card (calm, no overshoot).
    static let enter: Animation = .spring(response: 0.3, dampingFraction: 1.0)
    /// Sheet-like elements: confirm/result bars sliding in (slight life).
    static let enterFast: Animation = .spring(response: 0.3, dampingFraction: 0.8)
    /// Anything leaving the screen — slightly faster, ease-in accelerates out of view.
    static let exit: Animation = .easeIn(duration: fast)
    /// Hover and hover-exit feedback — instant, no spring needed.
    static let hoverAnimation: Animation = .easeOut(duration: hover)

    /// The preset for a role (springs for entries, per the apple-design skill).
    static func animation(for role: Role) -> Animation {
        switch role {
        case .fast: return enterFast
        case .base: return enter
        case .slow: return .spring(response: 0.4, dampingFraction: 1.0)
        }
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
    /// When `reduceMotion` is true the animation becomes a short opacity
    /// cross-fade (the apple-design skill's reduced-motion guidance: reduce
    /// to fades, never remove feedback). Callers pair this with
    /// `.transition(.opacity)` under Reduce Motion so nothing slides.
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
        animation(reduceMotion ? Animation.easeOut(duration: Motion.fast) : Motion.animation(for: role), value: value)
    }
}
