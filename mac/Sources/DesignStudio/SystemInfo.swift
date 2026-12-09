import Foundation

/// What Settings → Advanced shows about the `claude` command: where it is, its version and the sign-in.
struct ClaudeStatus: Sendable {
    var path: String?
    var version: String?
    var signedIn: Bool?          // nil = couldn't tell
    var plan: String?
    var signInEnds: Date?

    static func check() async -> ClaudeStatus {
        await Task.detached(priority: .userInitiated) {
            var s = ClaudeStatus(path: ClaudeRunner.findBinary())
            guard let path = s.path else { return s }
            s.version = output(path, ["--version"])?.split(separator: " ").first.map(String.init)
            if let text = output(path, ["auth", "status"]), let a = text.firstIndex(of: "{"),
               let o = try? JSONSerialization.jsonObject(with: Data(text[a...].utf8)) as? [String: Any] {
                s.signedIn = o["loggedIn"] as? Bool
                s.plan = o["subscriptionType"] as? String
                if let e = o["loginExpiresAt"] as? String {
                    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                    s.signInEnds = f.date(from: e)
                }
            }
            return s
        }.value
    }

    /// The app's environment without the markers of a surrounding Claude Code session.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        for k in env.keys where k == "CLAUDECODE" || k.hasPrefix("CLAUDE_CODE_") { env.removeValue(forKey: k) }
        return env
    }

    /// Standard output of a short command (stopped after 20 seconds).
    private static func output(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = environment
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe(); p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if p.isRunning { p.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

/// Disk space the app uses, and the part of it that can be thrown away and is rebuilt when needed.
enum AppStorageUse {
    /// Working folders, handoff folders, the generated skills plugin and cached thumbnails.
    @MainActor static var temporaryFolders: [URL] {
        [Workspace.root, Handoff.root, Export.scratchRoot, ClaudeRunner.promptFolder,
         FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Design Studio/Plugins"),
         ThumbnailStore.cacheFolder]
    }

    static func bytes(_ folders: [URL]) async -> Int64 {
        await Task.detached(priority: .utility) {
            var total: Int64 = 0
            for folder in folders {
                let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
                while let u = all?.nextObject() as? URL {
                    total += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
                }
            }
            return total
        }.value
    }

    /// Empties the folders (the folders themselves stay).
    static func empty(_ folders: [URL]) async {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            for folder in folders {
                for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: item) }
            }
        }.value
    }
}
