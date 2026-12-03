import Foundation

/// Token usage for one request, as reported by Claude Code's `result` event.
struct UsageRecord: Codable, Hashable {
    var at: Double            // seconds since 1970
    var model: String
    var input: Int
    var output: Int
    var cacheRead: Int
    var cacheWrite: Int
    var thinking: Int
    var durationMs: Double? = nil      // wall time of the request (recorded from now on)
    var total: Int { input + output + cacheRead + cacheWrite }
}

/// One plan window (5-hour session or 7-day week) from Claude Code's `rate_limit_event`.
struct LimitWindow: Codable, Hashable {
    var utilization: Double   // 0…1
    var resetsAt: Double      // seconds since 1970
    var status: String
}

struct PlanLimits: Codable, Hashable {
    var session: LimitWindow?
    var week: LimitWindow?
    var updatedAt: Double
}

enum UsageStore {
    private static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Design Studio")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private static var recordsURL: URL { folder.appendingPathComponent("usage.json") }
    private static var limitsURL: URL { folder.appendingPathComponent("limits.json") }

    static func loadRecords() -> [UsageRecord] {
        (try? JSONDecoder().decode([UsageRecord].self, from: Data(contentsOf: recordsURL))) ?? []
    }
    static func save(_ r: [UsageRecord]) { try? JSONEncoder().encode(r).write(to: recordsURL, options: .atomic) }
    static func loadLimits() -> PlanLimits? { try? JSONDecoder().decode(PlanLimits.self, from: Data(contentsOf: limitsURL)) }
    static func save(_ l: PlanLimits) { try? JSONEncoder().encode(l).write(to: limitsURL, options: .atomic) }

    static func parseLimits(_ info: [String: Any]) -> PlanLimits? {
        guard let windows = info["unifiedWindows"] as? [String: Any] else { return nil }
        func window(_ k: String) -> LimitWindow? {
            guard let w = windows[k] as? [String: Any], let u = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
            return LimitWindow(utilization: u, resetsAt: (w["resetsAt"] as? NSNumber)?.doubleValue ?? 0, status: w["status"] as? String ?? "allowed")
        }
        return PlanLimits(session: window("five_hour"), week: window("seven_day"), updatedAt: Date().timeIntervalSince1970)
    }

    static func parseUsage(_ result: [String: Any], model: String) -> UsageRecord? {
        guard let u = result["usage"] as? [String: Any] else { return nil }
        func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
        let thinking = ((u["output_tokens_details"] as? [String: Any])?["thinking_tokens"] as? NSNumber)?.intValue ?? 0
        return UsageRecord(at: Date().timeIntervalSince1970, model: model, input: n("input_tokens"), output: n("output_tokens"),
                           cacheRead: n("cache_read_input_tokens"), cacheWrite: n("cache_creation_input_tokens"), thinking: thinking,
                           durationMs: (result["duration_ms"] as? NSNumber)?.doubleValue)
    }
}

extension Int {
    /// 1234 → "1.2K", 2_500_000 → "2.5M"
    var compact: String {
        switch self {
        case 1_000_000...: String(format: "%.1fM", Double(self) / 1_000_000)
        case 10_000...: String(format: "%.0fK", Double(self) / 1_000)
        case 1_000...: String(format: "%.1fK", Double(self) / 1_000)
        default: "\(self)"
        }
    }
}
