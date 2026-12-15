import SwiftUI
import AppKit

// MARK: - Types

private struct DistEntry: Identifiable {
    let name: String
    let ram: Double
    let fraction: Double
    let color: Color
    let isRest: Bool
    var id: String { name }
}

/// A kill action awaiting user confirmation (kept inline — the menu bar
/// panel can't present system dialogs without dismissing itself).
private enum PendingKill: Equatable {
    case single(ProcInfo)
    case group(OwnerGroup)
    case bulk([ProcInfo])
}

// MARK: - Panel

/// Performance model: `body` never computes — it renders `displayedGroups`,
/// rebuilt only when the scan, search, filter or sort actually change.
/// Rows are Equatable so unchanged rows skip re-rendering entirely.
struct PanelView: View {
    @ObservedObject var model: AppModel
    /// Headless render mode (ImageRenderer): no ScrollView wrapper —
    /// ScrollView renders blank offscreen.
    var headless: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var searchText = ""
    @State private var sortBy: SortOrder = .memory
    @State private var filter: ScopeFilter = .all
    @State private var expandedOwners: Set<String> = []

    // Kill flow (inline bar, not dialogs — dialogs dismiss the menu bar window).
    @State private var pendingKill: PendingKill?
    @State private var resultMessage = ""
    @State private var resultIsError = false
    @State private var showResultBanner = false
    @State private var resultID = 0

    // Cached display state — the single source for list + distribution bar.
    @State private var displayedGroups: [OwnerGroup] = []
    @State private var distEntries: [DistEntry] = []
    @State private var rebuildTask: Task<Void, Never>?

    enum SortOrder: String, CaseIterable, Identifiable {
        case memory = "Memory"
        case cpu = "CPU"
        case name = "Name"
        var id: String { rawValue }
    }

    enum ScopeFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case apps = "Apps"
        case system = "System"
        var id: String { rawValue }
    }

    /// Headless-render support: seeds display state without relying on
    /// onAppear/task lifecycle (ImageRenderer fires neither).
    init(model: AppModel, query: String = "", pendingGroup: OwnerGroup? = nil, expanded: Set<String> = [], headless: Bool = false) {
        self._model = ObservedObject(wrappedValue: model)
        self.headless = headless
        self._searchText = State(initialValue: query)
        self._pendingKill = State(initialValue: pendingGroup.map { PendingKill.group($0) })
        self._expandedOwners = State(initialValue: expanded)
        self._displayedGroups = State(initialValue: Self.buildDisplayState(groups: model.groups, filter: .all, sortBy: .memory, query: query))
        self._distEntries = State(initialValue: Self.buildDistEntries(groups: model.groups, totalRAM: model.totalRAM))
    }

    private static let palette: [Color] = [.blue, .purple, .teal, .orange, .pink, .indigo, .mint, .yellow]

    // MARK: Body

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                dashboardHeader
                filterBar
                Divider()
                if let scanError = model.scanError {
                    ScanErrorView(message: scanError) {
                        Task { await model.rescan() }
                    }
                } else if model.groups.isEmpty && model.lastUpdated == nil {
                    loadingState
                } else if displayedGroups.isEmpty {
                    emptyState
                } else {
                    contentList
                }
            }
            if pendingKill != nil {
                confirmBar
                    .transition(barTransition)
            }
            if showResultBanner {
                resultBar
                    .id(resultID)
                    .transition(barTransition)
            }
        }
        .whoRunsAnimation(reduceMotion: reduceMotion, role: .fast, value: pendingKill)
        .whoRunsAnimation(reduceMotion: reduceMotion, role: .fast, value: showResultBanner)
        .onAppear {
            model.panelVisible = true
            rebuildDisplayed()
            Task { await model.rescan() }
        }
        .onDisappear { model.panelVisible = false }
        .onChange(of: model.lastUpdated) { _ in rebuildDisplayed() }
        .onChange(of: filter) { _ in rebuildDisplayed() }
        .onChange(of: sortBy) { _ in rebuildDisplayed() }
        .onChange(of: searchText) { _ in
            // Debounced search: rebuild at most ~8x/second while typing.
            rebuildTask?.cancel()
            rebuildTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                rebuildDisplayed()
            }
        }
        .task {
            // Refresh every 30 seconds while the panel is open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled else { break }
                await model.rescan()
            }
        }
    }

    // MARK: - Inline confirm / result bars

    /// Material arriving: slide + fade + slight scale (the apple-design skill:
    /// "materialize, don't just fade"). Under Reduce Motion: a plain
    /// opacity cross-fade — nothing slides.
    private var barTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .move(edge: .bottom)
            .combined(with: .opacity)
            .combined(with: .scale(scale: 0.98))
    }

    /// Translucent material; goes solid when Reduce Transparency is on
    /// (the apple-design skill §14: frostier surfaces, no blur).
    private var barBackground: some View {
        Group {
            if reduceTransparency {
                Rectangle().fill(.background)
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
    }

    private var confirmBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DesignTokens.danger)
                Text(pendingKillTitle)
                    .font(DesignTokens.metaFont.weight(.medium))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel") {
                    withAnimation { pendingKill = nil }
                }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
                Button("Kill") {
                    executePendingKill()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(DesignTokens.danger)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.vertical, 10)
            .background(barBackground)
        }
    }

    private var pendingKillTitle: String {
        switch pendingKill {
        case .single(let p):
            return "Kill \(p.name) (PID \(p.id))? Unsaved data may be lost."
        case .group(let g):
            return "Kill all \(g.procs.count) processes owned by \(g.name)? Unsaved data may be lost."
        case .bulk(let list):
            return "Kill all \(list.count) non-system processes? This quits your apps. Unsaved data may be lost."
        case nil:
            return ""
        }
    }

    private var resultBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Image(systemName: resultIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                    .foregroundStyle(resultIsError ? DesignTokens.warning : DesignTokens.success)
                Text(resultMessage)
                    .font(DesignTokens.metaFont)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("OK") {
                    withAnimation { showResultBanner = false }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.vertical, 10)
            .background(barBackground)
        }
        .task {
            // Auto-dismiss after 6 seconds.
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled {
                withAnimation { showResultBanner = false }
            }
        }
    }

    private func executePendingKill() {
        switch pendingKill {
        case .single(let target):
            resultMessage = model.terminate(target)
            resultIsError = resultMessage.hasPrefix("Could not")
        case .group(let group):
            let outcome = model.terminateAll(group.procs)
            let (text, failed) = outcomeText(outcome, total: group.procs.count,
                                             subject: "processes owned by \(group.name)")
            resultMessage = text
            resultIsError = failed
        case .bulk(let list):
            let outcome = model.terminateAll(list)
            let (text, failed) = outcomeText(outcome, total: list.count, subject: "non-system processes")
            resultMessage = text
            resultIsError = failed
        case nil:
            return
        }
        resultID += 1
        withAnimation {
            pendingKill = nil
            showResultBanner = true
        }
        // Killed processes take a moment to leave the process table.
        // Refresh immediately, then twice more so the list converges fast.
        Task { await model.rescan() }
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            await model.rescan()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await model.rescan()
        }
    }

    private func outcomeText(_ outcome: AppModel.KillOutcome, total: Int, subject: String) -> (text: String, failed: Bool) {
        var text = "Killed \(outcome.killedCount) of \(total) \(subject)."
        let failed = !outcome.failures.isEmpty
        if failed {
            let list = outcome.failures.prefix(4).map { "\($0.name): \($0.reason)" }.joined(separator: "\n")
            text += "\nFailed:\n" + list
            if outcome.failures.count > 4 {
                text += "\n…and \(outcome.failures.count - 4) more"
            }
        }
        return (text, failed)
    }

    // MARK: - Display-state builder (the ONLY place grouping/filtering happens)

    private func rebuildDisplayed() {
        displayedGroups = Self.buildDisplayState(groups: model.groups, filter: filter, sortBy: sortBy, query: searchText)
        distEntries = Self.buildDistEntries(groups: model.groups, totalRAM: model.totalRAM)
    }

    static func buildDisplayState(groups: [OwnerGroup], filter: ScopeFilter, sortBy: SortOrder, query rawQuery: String) -> [OwnerGroup] {
        let query = rawQuery.trimmingCharacters(in: .whitespaces).lowercased()
        var source = groups
        switch filter {
        case .all: break
        case .apps: source = source.filter { $0.name != "Apple" }
        case .system: source = source.filter { $0.name == "Apple" }
        }
        var result: [OwnerGroup] = []
        for group in source {
            var procs = group.procs
            if sortBy != .memory {
                procs = sortedProcs(procs, by: sortBy)
            }
            if !query.isEmpty {
                procs = procs.filter { matches($0, query: query) }
            }
            if !procs.isEmpty {
                result.append(OwnerGroup(name: group.name, procs: procs))
            }
        }
        return result
    }

    private static func matches(_ proc: ProcInfo, query: String) -> Bool {
        proc.name.lowercased().contains(query)
            || proc.path.lowercased().contains(query)
            || proc.owner.lowercased().contains(query)
            || proc.user.lowercased().contains(query)
            || String(proc.id) == query
    }

    private static func buildDistEntries(groups: [OwnerGroup], totalRAM: Double) -> [DistEntry] {
        let total = max(totalRAM, 1)
        var entries: [DistEntry] = []
        var restRAM: Double = 0
        for (index, group) in groups.enumerated() {
            if index < 7 {
                let color: Color = group.name == "Apple" ? .gray : Self.palette[index % Self.palette.count]
                entries.append(DistEntry(name: group.name, ram: group.totalRAM,
                                         fraction: group.totalRAM / total, color: color, isRest: false))
            } else {
                restRAM += group.totalRAM
            }
        }
        if restRAM > 0 {
            entries.append(DistEntry(name: "Other", ram: restRAM,
                                     fraction: restRAM / total, color: Color.secondary.opacity(0.45), isRest: true))
        }
        return entries
    }

    // MARK: - Dashboard header

    private var dashboardHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("WhoRuns")
                        .font(DesignTokens.titleFont)
                        .kerning(DesignTokens.titleKerning)
                    if let updated = model.lastUpdated {
                        Text("updated \(updated, style: .time)")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                statChip(icon: "square.grid.2x2", value: "\(model.procs.count)", label: "processes")
                statChip(icon: "cpu.fill",
                         value: cpuChipValue,
                         label: cpuChipLabel,
                         tint: cpuTint(model.stats?.cpuUsed ?? model.totalCPU))
                statChip(icon: "memorychip.fill",
                         value: ramChipValue,
                         label: ramChipLabel,
                         tint: .purple)
                Button {
                    let targets = model.nonSystemProcs()
                    guard !targets.isEmpty else { return }
                    withAnimation { pendingKill = .bulk(targets) }
                } label: {
                    Image(systemName: "xmark.bin")
                        .font(DesignTokens.metaFont.weight(.semibold))
                        .foregroundStyle(DesignTokens.dangerMuted)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(DesignTokens.dangerBackground))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Kill every non-system process (apps and background tools)")
                Button {
                    Task { await model.rescan() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(DesignTokens.metaFont.weight(.semibold))
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Refresh process list and system stats")
            }
            ramDistribution
            memoryBreakdown
        }
        .padding(DesignTokens.Spacing.md)
    }

    private func statChip(icon: String, value: String, label: String, tint: Color = .accentColor) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                Text(label).font(.system(size: 8)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(Capsule().fill(.quinary))
        .help("\(label): \(value)")
    }

    /// Segmented bar showing each owner's share of total RAM, with a top-3 legend.
    private var ramDistribution: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(distEntries) { entry in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(entry.color)
                            .frame(width: geo.size.width * entry.fraction)
                    }
                }
            }
            .frame(height: 6)
            HStack(spacing: 10) {
                ForEach(distEntries.filter { !$0.isRest }.prefix(3)) { entry in
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Circle().fill(entry.color).frame(width: 6, height: 6)
                        Text("\(entry.name) \(formatMB(entry.ram))")
                            .font(DesignTokens.captionFont)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text("RAM by owner")
                    .font(DesignTokens.captionFont)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// Segmented bar splitting RAM the way Activity Monitor does:
    /// apps / wired / compressed / cached / free, with tooltips.
    private var memoryBreakdown: some View {
        let s = model.stats
        let total = max(s?.totalGB ?? model.totalRAM / 1024, 1)
        let segments: [(name: String, gb: Double, color: Color, help: String)] = [
            ("Apps", s?.ramAppsGB ?? 0, DesignTokens.accent,
             "Apps: memory actively used by running apps and their work."),
            ("Wired", s?.ramWiredGB ?? 0, .gray,
             "Wired: locked kernel, drivers and system components. Can't be paged out."),
            ("Compressed", s?.ramCompressedGB ?? 0, DesignTokens.warning,
             "Compressed: inactive memory squeezed to avoid swapping."),
            ("Cached", s?.ramCachedGB ?? 0, DesignTokens.success,
             "Cached: recently used files macOS keeps in RAM to stay snappy. Released instantly when an app needs it — this is not lost memory."),
            ("Free", s?.ramFreeGB ?? 0, Color.secondary.opacity(0.35),
             "Free: truly unused memory. macOS keeps this small on purpose — unused RAM is wasted RAM.")
        ]
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(segments.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(segments[i].color)
                            .frame(width: geo.size.width * (segments[i].gb / total))
                            .help(segments[i].help)
                    }
                }
            }
            .frame(height: 6)
            HStack(spacing: 10) {
                ForEach(segments.indices, id: \.self) { i in
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Circle().fill(segments[i].color).frame(width: 6, height: 6)
                        Text(segments[i].name + " " + String(format: "%.1f", segments[i].gb))
                            .font(DesignTokens.captionFont)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .help(segments[i].help)
                }
                Spacer()
                Text("Memory breakdown · GB")
                    .font(DesignTokens.captionFont)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Filter bar

    private var filterBar: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                TextField("Search name, path, owner, PID…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.borderless)
                    .help("Clear search")
                }
            }
            Picker("Scope", selection: $filter) {
                ForEach(ScopeFilter.allCases) { f in Text(f.rawValue).tag(f) }
            }
            .pickerStyle(.segmented)
            .frame(width: 140)
            Picker("Sort", selection: $sortBy) {
                ForEach(SortOrder.allCases) { s in Text(s.rawValue).tag(s) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 88)
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    // MARK: - Content

    private var contentList: some View {
        Group {
            if headless {
                // ScrollView renders blank offscreen (ImageRenderer limitation).
                listContent
            } else {
                ScrollView { listContent }
            }
        }
    }

    /// Eager stack: rows are Equatable (skips re-rendering unchanged rows),
    /// and eager rendering keeps headless captures complete and the app's
    /// first frame correct.
    private var listContent: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            ForEach(displayedGroups) { group in
                ownerCard(group)
            }
        }
        .padding(DesignTokens.Spacing.md)
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Scanning processes…")
                .font(DesignTokens.metaFontPlain)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var emptyState: some View {
        NoResultsView(query: searchText) {
            searchText = ""
            filter = .all
        }
    }

    // MARK: - Owner card

    private func ownerCard(_ group: OwnerGroup) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                GroupIconView(owner: group.name, representativePath: group.procs.first?.path, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(group.name)
                            .font(DesignTokens.bodyFont.weight(.bold))
                            .lineLimit(1)
                        signatureBadge(group)
                    }
                    Text("\(group.procs.count) procs · \(formatMB(group.totalRAM)) · \(String(format: "%.1f%%", group.totalCPU)) CPU")
                        .font(DesignTokens.metaFont)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                killAllControl(group)
                Button {
                    toggleExpanded(group)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Show processes")
            }
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.top, DesignTokens.Spacing.sm)
            .padding(.bottom, DesignTokens.Spacing.sm)
            .contentShape(Rectangle())
            .onTapGesture { toggleExpanded(group) }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary.opacity(0.5))
                    Capsule().fill(Color.accentColor.opacity(0.55))
                        .frame(width: geo.size.width * ramFraction(group))
                }
            }
            .frame(height: 3)
            .padding(.horizontal, DesignTokens.Spacing.md)
            .padding(.bottom, isExpanded(group) ? 0 : DesignTokens.Spacing.sm)

            if isExpanded(group) {
                VStack(spacing: 0) {
                    ForEach(Array(group.procs.enumerated()), id: \.element.id) { index, proc in
                        if index > 0 {
                            Divider().opacity(0.4)
                                .padding(.leading, DesignTokens.Spacing.md)
                        }
                        ProcRowView(proc: proc,
                                    sig: model.status(for: proc)) { target in
                            withAnimation { pendingKill = .single(target) }
                        }
                        .equatable()
                    }
                }
                .padding(.top, DesignTokens.Spacing.sm)
                .padding(.bottom, DesignTokens.Spacing.sm)
                .transition(.opacity)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(.quinary.opacity(0.55)))
        .whoRunsAnimation(reduceMotion: reduceMotion, role: .base, value: expandedOwners)
    }

    @ViewBuilder
    private func killAllControl(_ group: OwnerGroup) -> some View {
        if group.name == "Apple" {
            Label("Kill all", systemImage: "xmark.bin")
                .font(DesignTokens.captionFontSemibold)
                .foregroundStyle(.quaternary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(.quinary))
                .help("System processes can't be bulk-killed for safety")
        } else {
            Button {
                withAnimation { pendingKill = .group(group) }
            } label: {
                Label("Kill all", systemImage: "xmark.bin")
                    .font(DesignTokens.captionFontSemibold)
                    .foregroundStyle(DesignTokens.dangerMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(DesignTokens.dangerBackground))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Kill all \(group.procs.count) processes owned by \(group.name)")
        }
    }

    private func signatureBadge(_ group: OwnerGroup) -> some View {
        SignatureBadge(groupBadgeState(group))
    }

    /// Derives the group badge state from its processes' signature
    /// statuses: unsigned wins, then verifying, else signed.
    private func groupBadgeState(_ group: OwnerGroup) -> SignatureState {
        if group.name == "Apple" { return .appleSystem }
        let statuses = group.procs.map { model.status(for: $0) }
        if statuses.contains(.unsigned) { return .unsigned }
        if !statuses.contains(.checking) {
            if case .signed(let authority)? = statuses.first {
                return .signed(authority: authority)
            }
        }
        return .checking
    }

    // MARK: - Helpers

    private static func sortedProcs(_ procs: [ProcInfo], by order: SortOrder) -> [ProcInfo] {
        switch order {
        case .memory:
            return procs
        case .cpu:
            return procs.sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.name < $1.name }
        case .name:
            return procs.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private func isExpanded(_ group: OwnerGroup) -> Bool {
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        return expandedOwners.contains(group.name)
    }

    private func toggleExpanded(_ group: OwnerGroup) {
        if expandedOwners.contains(group.name) {
            expandedOwners.remove(group.name)
        } else {
            expandedOwners.insert(group.name)
        }
    }

    // MARK: - Formatting

    private var cpuChipValue: String {
        if let s = model.stats { return String(format: "%.0f%%", s.cpuUsed) }
        return String(format: "%.0f%%", model.totalCPU)
    }

    private var cpuChipLabel: String {
        if let s = model.stats { return String(format: "CPU · %.0f%% free", 100 - s.cpuUsed) }
        return "CPU"
    }

    private var ramChipValue: String {
        if let s = model.stats { return String(format: "%.1f GB", s.ramUsedGB) }
        return formatGB(model.totalRAM)
    }

    private var ramChipLabel: String {
        if let s = model.stats { return String(format: "RAM · %.1f GB free", s.ramFreeGB) }
        return "RAM"
    }

    private func formatMB(_ mb: Double) -> String {
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        return String(format: "%.0f MB", mb)
    }

    private func formatGB(_ mb: Double) -> String {
        String(format: "%.1f GB", mb / 1024)
    }

    private func cpuTint(_ cpu: Double) -> Color {
        if cpu > 50 { return .red }
        if cpu > 10 { return .orange }
        return .accentColor
    }

    private func ramFraction(_ group: OwnerGroup) -> Double {
        let total = max(model.totalRAM, 1)
        return min(group.totalRAM / total, 1)
    }
}

// MARK: - Process row (Equatable: unchanged rows are never re-rendered)

private struct ProcRowView: View, Equatable {
    let proc: ProcInfo
    let sig: SigStatus
    let onKill: (ProcInfo) -> Void
    @State private var hovered = false

    static func == (lhs: ProcRowView, rhs: ProcRowView) -> Bool {
        lhs.proc == rhs.proc && lhs.sig == rhs.sig
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(proc.name)
                        .font(DesignTokens.bodyFont.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("PID \(proc.id)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text(proc.user)
                        .font(DesignTokens.captionFont)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(String(format: "%.1f%%", proc.cpu))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(cpuTint(proc.cpu))
                        .frame(width: 48, alignment: .trailing)
                    Text(formatMB(proc.rssMB))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .trailing)
                }
                Text(proc.path)
                    .font(DesignTokens.pathMonoFont)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                signatureLine
            }
            Button {
                onKill(proc)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.red.opacity(0.6))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(.red.opacity(0.08)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Kill \(proc.name) (PID \(proc.id))")
        }
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(hovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .onHover { hovered = $0 }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    private var signatureLine: some View {
        SignatureBadge(signatureState)
    }

    private var signatureState: SignatureState {
        switch sig {
        case .apple: return .appleSystem
        case .checking: return .checking
        case .signed(let authority): return .signed(authority: authority)
        case .unsigned: return .unsigned
        }
    }

    private func cpuTint(_ cpu: Double) -> Color {
        if cpu > 50 { return .red }
        if cpu > 10 { return .orange }
        return .accentColor
    }

    private func formatMB(_ mb: Double) -> String {
        if mb >= 1024 { return String(format: "%.1f GB", mb / 1024) }
        return String(format: "%.0f MB", mb)
    }
}
