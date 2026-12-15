import SwiftUI
import AppKit

enum SigStatus: Equatable {
    case apple
    case checking
    case signed(String)
    case unsigned
}

@MainActor
final class AppModel: ObservableObject {

    // Raw + precomputed data, populated once per scan.
    @Published var procs: [ProcInfo] = []
    @Published var groups: [OwnerGroup] = []
    @Published var signatures: [String: SigInfo] = [:]
    @Published var panelVisible = false
    @Published var lastUpdated: Date?
    @Published var totalCPU: Double = 0
    @Published var totalRAM: Double = 0
    @Published var stats: SystemStats?
    @Published var scanError: String?

    private var pending = Set<String>()
    private var stagedSignatures: [String: SigInfo] = [:]
    private var flushTask: Task<Void, Never>?

    func rescan() async {
        let scanned = await Task.detached(priority: .userInitiated) {
            ProcScanner.scan()
        }.value
        procs = scanned
        // ps returning nothing is the only scan-failure signal we have;
        // show the error state instead of an empty list.
        scanError = scanned.isEmpty ? "The `ps` process table returned no data." : nil
        totalCPU = scanned.reduce(0) { $0 + $1.cpu }
        totalRAM = scanned.reduce(0) { $0 + $1.rssMB }
        groups = ProcScanner.groupByOwner(scanned)
        lastUpdated = Date()
        verifySignatures(for: scanned)
        // System-wide stats arrive ~1s later (top needs two samples);
        // the process list above is already published and visible.
        let stats = await Task.detached(priority: .utility) {
            SystemStatsReader.read()
        }.value
        if let stats {
            self.stats = stats
        }
    }

    func status(for proc: ProcInfo) -> SigStatus {
        if proc.owner == "Apple" { return .apple }
        if let info = signatures[proc.path] {
            if let authority = info.authority { return .signed(authority) }
            return .unsigned
        }
        return .checking
    }

    @discardableResult
    func terminate(_ proc: ProcInfo) -> String {
        if Darwin.kill(proc.id, SIGTERM) == 0 {
            return "Sent SIGTERM to \(proc.name) (PID \(proc.id))."
        }
        let code = errno
        let reason = String(cString: strerror(code))
        return "Could not kill \(proc.name) (PID \(proc.id)): \(reason)"
    }

    struct KillOutcome {
        let killedCount: Int
        let failures: [(name: String, reason: String)]
    }

    @discardableResult
    func terminateAll(_ procs: [ProcInfo]) -> KillOutcome {
        var killed = 0
        var failures: [(name: String, reason: String)] = []
        for proc in procs {
            if Darwin.kill(proc.id, SIGTERM) == 0 {
                killed += 1
            } else {
                failures.append((name: proc.name, reason: String(cString: strerror(errno))))
            }
        }
        return KillOutcome(killedCount: killed, failures: failures)
    }

    private let selfPID = ProcessInfo.processInfo.processIdentifier

    /// Every process that is not an Apple system process, excluding WhoRuns itself
    /// (killing itself mid-sweep would abort the rest).
    func nonSystemProcs() -> [ProcInfo] {
        procs.filter { $0.owner != "Apple" && $0.id != selfPID }
    }

    // MARK: - Signature verification

    /// Kicks off verification for every unseen non-Apple binary.
    /// Results are staged and flushed in batches so the UI re-renders a handful of
    /// times per burst instead of once per binary.
    private func verifySignatures(for procs: [ProcInfo]) {
        let paths = Set(procs.filter { $0.owner != "Apple" }.map { $0.path })
        for path in paths where !pending.contains(path)
            && signatures[path] == nil
            && stagedSignatures[path] == nil {
            pending.insert(path)
            Task { [weak self] in
                guard let self else { return }
                let mtime = Self.mtime(ofBinaryAt: path)
                var info = await SignatureStore.shared.cachedInfo(forBinaryAt: path, mtime: mtime)
                if info == nil {
                    info = await SignatureStore.shared.verify(binaryAt: path, mtime: mtime)
                }
                if let info {
                    self.stageSignature(path, info)
                }
                self.pending.remove(path)
            }
        }
    }

    private func stageSignature(_ path: String, _ info: SigInfo) {
        stagedSignatures[path] = info
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            let staged = self.stagedSignatures
            self.stagedSignatures.removeAll()
            if !staged.isEmpty {
                self.signatures.merge(staged) { _, new in new }
            }
        }
    }

    nonisolated private static func mtime(ofBinaryAt path: String) -> Double {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        if let date = attrs?[.modificationDate] as? Date {
            return date.timeIntervalSince1970
        }
        return 0
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
        // Headless render mode: WhoRuns --render-panel --out x.png [--query q]
        // [--expand-first] [--confirm] — writes the panel as a PNG and exits.
        if CommandLine.arguments.contains("--render-panel") {
            PanelCapture.renderAndExit()
        }
    }
}

/// Renders the panel to a PNG without showing it — the stable, deterministic
/// render environment for the visual design-review loop (no menu bar, no
/// focus, no permissions involved).
enum PanelCapture {
    @MainActor
    static func renderAndExit() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), args.count > i + 1 else { return nil }
            return args[i + 1]
        }
        guard let out = value("--out") else { FileHandle.standardError.write(Data("missing --out\n".utf8)); exit(1) }
        let query = value("--query") ?? ""
        let expandFirst = args.contains("--expand-first")
        let confirm = args.contains("--confirm")

        let model = AppModel()
        let scanned = ProcScanner.scan()
        model.procs = scanned
        model.totalCPU = scanned.reduce(0) { $0 + $1.cpu }
        model.totalRAM = scanned.reduce(0) { $0 + $1.rssMB }
        model.groups = ProcScanner.groupByOwner(scanned)
        model.lastUpdated = Date()
        model.stats = SystemStatsReader.read()

        var expanded: Set<String> = []
        if expandFirst, let g = model.groups.first(where: { $0.name != "Apple" }) {
            expanded = [g.name]
        }
        var pending: OwnerGroup?
        if confirm, let g = model.groups.first(where: { $0.name != "Apple" }) {
            pending = g
        }

        let panel = PanelView(model: model, query: query, pendingGroup: pending, expanded: expanded, headless: true)
            .frame(width: 600)
        let renderer = ImageRenderer(content: panel)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("render failed\n".utf8))
            exit(2)
        }
        try? png.write(to: URL(fileURLWithPath: out))
        exit(0)
    }
}

@main
struct WhoRunsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
                .frame(width: 600, height: 640)
        } label: {
            if model.panelVisible {
                HStack(spacing: 3) {
                    Image(systemName: "scope")
                    Text("\(model.procs.count)").monospacedDigit()
                }
            } else {
                Image(systemName: "scope")
            }
        }
        .menuBarExtraStyle(.window)
    }
}
