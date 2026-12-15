import SwiftUI

// MARK: - Empty & error states

// Learning applied (Memorisely "designing-empty-and-error-states"):
//  - A no-results state echoes WHAT was searched, gives one line of recovery
//    guidance, and leads with a prominent primary action ("Clear filters") —
//    often the single most useful element on the screen.
//  - An error state answers three questions: what happened, why, what to do now.

/// Shown when the scan succeeded but the search query and/or scope filter
/// removed every row. Sized for the ~560–600pt dark menu-bar panel.
struct NoResultsView: View {
    /// The raw search text. Echoed back to the user in the title.
    let query: String
    /// Clears the search text and resets the scope filter.
    var onClear: () -> Void

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    private var title: String {
        trimmedQuery.isEmpty ? "No processes match" : "No processes match \u{201C}\(trimmedQuery)\u{201D}"
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28))
                .foregroundStyle(.quaternary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text("Check the spelling, or clear the search and filters.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Button("Clear filters", action: onClear)
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// Shown when the process scan fails and no valid data is on screen.
/// Answers: what happened (title), why (message), what to do now (Retry).
struct ScanErrorView: View {
    /// Why the scan failed — the underlying error text from the scanner.
    let message: String
    /// Runs the scan again.
    var onRetry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            Text("Process scan failed")
                .font(.system(size: 13, weight: .semibold))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            Text("Running processes are unaffected. Retry the scan to reload the list.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Button("Retry", action: onRetry)
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
