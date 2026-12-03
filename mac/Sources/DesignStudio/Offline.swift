import Foundation

/// Offline mode's check: which internet hosts a design would still load something from.
/// Only things a page loads count (scripts, stylesheets, images, fonts, imports); ordinary links don't.
enum Offline {
    private static let patterns: [NSRegularExpression] = [
        #"<(?:script|img|source|video|audio|iframe|embed)\b[^>]*?\s(?:src|poster|srcset)\s*=\s*["']?(?:https?:)?//([A-Za-z0-9.-]+)"#,
        #"<link\b(?![^>]*rel\s*=\s*["']?(?:canonical|alternate|author|me)\b)[^>]*?\shref\s*=\s*["']?(?:https?:)?//([A-Za-z0-9.-]+)"#,
        #"url\(\s*["']?(?:https?:)?//([A-Za-z0-9.-]+)"#,
        #"@import\s+["'](?:https?:)?//([A-Za-z0-9.-]+)"#,
        #"(?:\bfrom|\bimport)\s*\(?\s*["']https?://([A-Za-z0-9.-]+)"#,
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    private static let importMap = try! NSRegularExpression(pattern: #"<script[^>]*type\s*=\s*["']importmap["'][^>]*>([\s\S]*?)</script>"#, options: .caseInsensitive)
    private static let mapped = try! NSRegularExpression(pattern: #":\s*"https?://([A-Za-z0-9.-]+)"#)

    static func remoteHosts(in texts: [String]) -> [String] {
        var hosts = Set<String>()
        for t in texts {
            let ns = t as NSString
            for block in importMap.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                for m in mapped.matches(in: t, range: block.range(at: 1)) { hosts.insert(ns.substring(with: m.range(at: 1)).lowercased()) }
            }
            for re in patterns {
                for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                    hosts.insert(ns.substring(with: m.range(at: 1)).lowercased())
                }
            }
        }
        return hosts.sorted()
    }
}
