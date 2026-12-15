import Foundation

/// System-wide resource usage, read from `top` (two samples 1s apart so the
/// CPU numbers are instantaneous rather than since-boot averages).
struct SystemStats {
    let cpuUsed: Double      // percent of total CPU that is busy
    let ramUsedGB: Double
    let ramFreeGB: Double
}

enum SystemStatsReader {

    static func read() -> SystemStats? {
        guard let output = runTop() else { return nil }
        var cpuUsed: Double?
        var ramUsed: Double?
        var ramFree: Double?
        // The output contains two samples; the loop keeps the last (current) one.
        for rawLine in output.split(separator: "\n") {
            let comps = rawLine.split(separator: " ")
            guard !comps.isEmpty else { continue }

            // "CPU usage: 8.26% user, 9.73% sys, 82.01% idle"
            if comps.contains("idle"), let prev = comps.last(where: { $0.hasSuffix("%") && $0 != "%" }),
               let v = Double(prev.dropLast()) {
                cpuUsed = max(0, 100 - v)
            }

            // "PhysMem: 21G used (3385M wired, 4163M compressor), 2342M unused."
            for (i, comp) in comps.enumerated() {
                if comp == "used", i >= 2, comps[i - 2] == "PhysMem:" {
                    ramUsed = parseMemToken(String(comps[i - 1]))
                }
                let bare = comp.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:()"))
                if bare == "unused", i > 0 {
                    ramFree = parseMemToken(String(comps[i - 1]))
                }
            }
        }
        guard let cpuUsed, let ramUsed, let ramFree else { return nil }
        return SystemStats(cpuUsed: cpuUsed, ramUsedGB: ramUsed, ramFreeGB: ramFree)
    }

    /// "2342M" -> 2.29, "21G" -> 21.0
    private static func parseMemToken(_ token: String) -> Double? {
        guard token.count >= 2 else { return nil }
        let unit = String(token.suffix(1))
        guard let value = Double(token.dropLast()) else { return nil }
        return toGB(value: value, unit: unit)
    }

    private static func toGB(value: Double, unit: String) -> Double {
        switch unit {
        case "G": return value
        case "M": return value / 1024
        case "K": return value / (1024 * 1024)
        default: return value / (1024 * 1024 * 1024)
        }
    }

    private static func runTop() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        process.arguments = ["-l", "2", "-s", "1", "-n", "0"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
