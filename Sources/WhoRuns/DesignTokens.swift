import SwiftUI

// MARK: - Design tokens

/// Single source of truth for spacing, type sizes and semantic colours.
/// Values are named once here and referenced everywhere; nothing in this
/// enum is constructible — it is a pure namespace of constants.
enum DesignTokens {

    /// Spacing on a 4px scale. Use these for padding and stack gaps;
    /// never inline a raw number.
    enum Spacing {
        /// 4pt — tight, inside a chip or between related lines.
        static let xs: CGFloat = 4
        /// 8pt — standard row padding.
        static let sm: CGFloat = 8
        /// 12pt — panel and card padding.
        static let md: CGFloat = 12
        /// 16pt — section separation.
        static let lg: CGFloat = 16
        /// 24pt — large, whole-block separation.
        static let xl: CGFloat = 24
    }

    /// The type scale: exactly five sizes. Anything new must fit one of these.
    enum TypeScale {
        /// 9pt — captions, legends, badges.
        static let caption: CGFloat = 9
        /// 10pt — monospaced file paths.
        static let pathMono: CGFloat = 10
        /// 11pt — meta text and numbers (PID, CPU %, MB).
        static let meta: CGFloat = 11
        /// 13pt — body, row titles.
        static let body: CGFloat = 13
        /// 16pt — panel title.
        static let title: CGFloat = 16
    }

    // MARK: Fonts

    /// 9pt caption — legends, badges, tertiary labels.
    static let captionFont = Font.system(size: TypeScale.caption)
    /// 9pt semibold caption — "Kill all", signature badges.
    static let captionFontSemibold = Font.system(size: TypeScale.caption, weight: .semibold)
    /// 10pt monospaced — file paths.
    static let pathMonoFont = Font.system(size: TypeScale.pathMono, design: .monospaced)
    /// 11pt meta with tabular digits — PID, CPU %, memory sizes.
    static let metaFont = Font.system(size: TypeScale.meta).monospacedDigit()
    /// 11pt meta (proportional) — banner and status text.
    static let metaFontPlain = Font.system(size: TypeScale.meta)
    /// 13pt body.
    static let bodyFont = Font.system(size: TypeScale.body)
    /// 13pt semibold body — row and card titles.
    static let bodyFontSemibold = Font.system(size: TypeScale.body, weight: .semibold)
    /// 16pt heavy title — the panel header.
    static let titleFont = Font.system(size: TypeScale.title, weight: .heavy)
    /// Size-specific tracking (apple-design skill §15): large text gets
    /// negative letter-spacing; applied on the Text, since Font has no kerning.
    static let titleKerning: CGFloat = -0.3

    // MARK: Semantic colours

    /// The app tint, named by role so call sites never say `.blue` or `.accentColor`.
    static let accent = Color.accentColor
    /// Green — signed, healthy, safe states.
    static let success = Color.green
    /// Green at low opacity — tinted backgrounds behind success content.
    static let successBackground = Color.green.opacity(0.12)
    /// Red — kill actions, unsigned binaries, destructive states.
    static let danger = Color.red
    /// Red at low opacity — tinted backgrounds behind danger content.
    static let dangerBackground = Color.red.opacity(0.12)
    /// Red softened for small inline controls (row kill buttons).
    static let dangerMuted = Color.red.opacity(0.8)
    /// Orange — warnings: compressed memory, warm CPU, partial results.
    static let warning = Color.orange
    /// Orange at low opacity — tinted backgrounds behind warning content.
    static let warningBackground = Color.orange.opacity(0.12)
    /// Blue — informational highlights.
    static let info = Color.blue
}
