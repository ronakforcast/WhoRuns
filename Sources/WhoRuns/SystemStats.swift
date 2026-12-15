import Foundation

/// System-wide resource usage.
/// CPU comes from `top` (two samples 1s apart so numbers are instantaneous).
/// Memory comes from `vm_stat` + Mach page stats, split the way Activity
/// Monitor presents it: apps, wired, compressed, cached files, free.
struct SystemStats {
    let cpuUsed: Double          // percent of total CPU that is busy
    let ramAppsGB: Double        // active app memory
    let ramWiredGB: Double       // locked kernel/driver memory
    let ramCompressedGB: Double  // inactive memory squeezed to avoid swapping
    let ramCachedGB: Double      // reclaimable cache (inactive + speculative + purgeable)
    let ramFreeGB: Double        // truly unused

    /// Activity-Monitor-style "Memory Used": apps + wired + compressed.
    var ramUsedGB: Double { ramAppsGB + ramWiredGB + ramCompressedGB }
    var totalGB: Double { ramUsedGB + ramCachedGB + ramFreeGB }
}

enum SystemStatsReader {

    static func read() -> SystemStats? {
        guard let cpuUsed = readCPU(), let mem = readMemory() else { return nil }
        return SystemStats(
            cpuUsed: cpuUsed,
            ramAppsGB: mem.apps,
            ramWiredGB: mem.wired,
            ramCompressedGB: mem.compressed,
            ramCachedGB: mem.cached,
            ramFreeGB: mem.free
        )
    }

    // MARK: - CPU (top, two samples)

    private static func readCPU() -> Double? {
        guard let output = runTop() else { return nil }
        var cpuUsed: Double?
        // The output contains two samples; keep the last (current) one.
        for rawLine in output.split(separator: "\n") {
            let comps = rawLine.split(separator: " ")
            guard comps.contains("idle"),
                  let prev = comps.last(where: { $0.hasSuffix("%") && $0 != "%" }),
                  let v = Double(prev.dropLast()) else { continue }
            cpuUsed = max(0, 100 - v)
        }
        return cpuUsed
    }

    private static func runTop() -> String? {
        runProcess("/usr/bin/top", ["-l", "2", "-s", "1", "-n", "0"])
    }

    // MARK: - Memory (vm_stat)

    private struct MemorySplit {
        let apps: Double
        let wired: Double
        let compressed: Double
        let cached: Double
        let free: Double
    }

    private static func readMemory() -> MemorySplit? {
        guard let output = runProcess("/usr/bin/vm_stat", []) else { return nil }
        // Format (macOS 26): "(page size of 16384 bytes)" then lines like
        // "Pages free:      8383." — raw page counts, no MB conversion.
        var pageSize: Double = 16384
        for raw in output.split(separator: "\n") {
            let comps = raw.split(separator: " ")
            if let i = comps.firstIndex(of: "of"), comps.count > i + 1,
               comps[i - 1] == "size", let ps = Double(comps[i + 1]) {
                pageSize = ps
            }
        }
        func pages(_ key: String) -> Double {
            for raw in output.split(separator: "\n") {
                let line = String(raw)
                if line.hasPrefix(key),
                   let token = line.split(separator: " ").last {
                    let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    if let value = Double(cleaned) { return value }
                }
            }
            return 0
        }
        let gb: (Double) -> Double = { $0 * pageSize / (1024 * 1024 * 1024) }
        let free = pages("Pages free")
        let active = pages("Pages active")
        let inactive = pages("Pages inactive")
        let wired = pages("Pages wired down")
        let compressed = pages("Pages occupied by compressor")
        let fileBacked = pages("File-backed pages")
        let speculative = pages("Pages speculative")
        let purgeable = pages("Pages purgeable")
        // Activity-Monitor-style split: apps = anonymous resident memory
        // (active + inactive); cached = reclaimable file cache.
        return MemorySplit(
            apps: gb(active + inactive),
            wired: gb(wired),
            compressed: gb(compressed),
            cached: gb(fileBacked + speculative + purgeable),
            free: gb(free)
        )
    }

    // MARK: - Process helper

    private static func runProcess(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
