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
        // "Free size:            21924 pages =        342 MB"  -> values in "= X MB"
        func gb(_ key: String) -> Double? {
            for raw in output.split(separator: "\n") {
                let line = String(raw)
                if line.contains(key), let eq = line.range(of: "= ") {
                    let parts = line[eq.upperBound...].split(separator: " ")
                    guard let num = Double(parts.first ?? "") else { continue }
                    let unit = parts.count > 1 ? String(parts[1]) : "bytes"
                    switch unit {
                    case "GB": return num
                    case "MB": return num / 1024
                    case "KB": return num / (1024 * 1024)
                    default: return num / (1024 * 1024 * 1024)
                    }
                }
            }
            return nil
        }
        guard let free = gb("Free size"),
              let active = gb("Pages active"),
              let wired = gb("Pages wired down"),
              let compressed = gb("Pages occupied by compressor") else { return nil }
        let speculative = gb("Pages speculative") ?? 0
        let purgeable = gb("Pages purgeable") ?? 0
        let inactive = gb("Pages inactive") ?? 0
        // Cached/reclaimable: inactive + speculative + purgeable pages.
        return MemorySplit(apps: active, wired: wired, compressed: compressed,
                           cached: inactive + speculative + purgeable, free: free)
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
