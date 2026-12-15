import SwiftUI

// MARK: - Badge tones

/// One meaning per semantic colour:
/// success = signed / ok, danger = unsigned / destructive, muted = in progress
/// or informational noise, info = neutral highlight.
enum BadgeTone {
    case success
    case danger
    case muted
    case info

    var color: Color {
        switch self {
        case .success: return .green
        case .danger: return .red
        case .muted: return Color.secondary
        case .info: return .blue
        }
    }
}

// MARK: - StatusPill

/// Small capsule status badge: SF Symbol icon + text on a tinted background,
/// with tone-coloured text and a hairline border of the same hue. Never colour
/// alone — colour always pairs with the icon and the text.
struct StatusPill: View {
    let text: String
    let icon: String
    let tone: BadgeTone

    init(text: String, icon: String, tone: BadgeTone) {
        self.text = text
        self.icon = icon
        self.tone = tone
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .semibold))
            Text(text)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(tone == .muted ? tint.opacity(0.9) : tint)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.12)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 1))
        .help(text)
    }

    private var tint: Color {
        tone.color
    }
}

// MARK: - Signature state

/// Signature status for one process or one owner group, decoupled from the
/// app's own `SigStatus` type so BadgeViews stays self-contained.
enum SignatureState: Equatable {
    case signed(authority: String)
    case unsigned
    case checking
    case appleSystem
}

// MARK: - SignatureBadge

/// Convenience wrapper mapping signature status to a StatusPill. Placement is
/// consistent everywhere: inline, right of the row title, before metadata.
/// Apple system binaries get quiet tertiary text instead of a pill — grey
/// already means "nothing to see here", so it shouldn't shout.
struct SignatureBadge: View {
    let state: SignatureState

    init(_ state: SignatureState) {
        self.state = state
    }

    var body: some View {
        switch state {
        case .signed(let authority):
            StatusPill(text: Self.shortAuthority(authority),
                       icon: "checkmark.shield.fill",
                       tone: .success)
        case .unsigned:
            StatusPill(text: "unsigned",
                       icon: "exclamationmark.shield.fill",
                       tone: .danger)
        case .checking:
            StatusPill(text: "verifying",
                       icon: "shield.lefthalf.filled",
                       tone: .muted)
        case .appleSystem:
            HStack(spacing: 3) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 8))
                Text("Apple system binary")
                    .font(.system(size: 9))
            }
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
    }

    // MARK: Authority shortening

    /// Strip known codesigning prefixes, then a trailing "(TEAMID)".
    static func shortAuthority(_ authority: String) -> String {
        var a = authority
        for prefix in ["Developer ID Application: ",
                       "Apple Mac OS Application Signing: ",
                       "Apple Development: ",
                       "Apple Application Signing: "] {
            if a.hasPrefix(prefix) {
                a = String(a.dropFirst(prefix.count))
                break
            }
        }
        if let range = a.range(of: #"\s*\([A-Z0-9]{10}\)$"#, options: .regularExpression) {
            a = String(a[..<range.lowerBound])
        }
        return a
    }
}
