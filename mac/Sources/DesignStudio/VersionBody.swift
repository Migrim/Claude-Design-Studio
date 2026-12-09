import Foundation
import CryptoKit

/// The heavy part of a version: its pages and files. On disk each distinct one is a file of its own
/// (`Versions/<design id>/<hash>.json`) that is written once and read the first time it's needed, so opening the
/// app doesn't read every version of every design, and saving doesn't rewrite them.
///
/// Immutable: changing a version's content makes a new body.
final class VersionBody: @unchecked Sendable {
    struct Content: Codable, Hashable {
        var html: String
        var pages: [DesignPage]? = nil
        var files: [DesignFile]? = nil
    }

    /// What the design file holds in place of the content.
    struct Ref: Codable { var hash: String; var pages: Int }

    struct Unreadable: LocalizedError {
        var hash: String
        var errorDescription: String? { "A version of this design couldn't be read from disk (\(hash.prefix(12)))." }
    }

    /// Set in a coder's `userInfo` to the design's version folder: bodies are then stored there, not inline.
    static let folderKey = CodingUserInfoKey(rawValue: "designVersions")!

    private let lock = NSLock()
    private var loaded: Content?
    private var hash: String?
    private let folder: URL?          // where an unloaded body is read from
    let pageCount: Int

    init(_ content: Content) {
        loaded = content; folder = nil; pageCount = content.pages?.count ?? 0
    }

    init(_ ref: Ref, in folder: URL) {
        hash = ref.hash; pageCount = ref.pages; self.folder = folder
    }

    static func file(_ hash: String, in folder: URL) -> URL { folder.appendingPathComponent("\(hash).json") }

    var isLoaded: Bool { lock.withLock { loaded != nil } }
    var knownHash: String? { lock.withLock { hash } }

    /// The content, read from disk the first time. Throws rather than ever passing off a failed read as empty.
    func content() throws -> Content { try lock.withLock { try contentLocked() } }

    /// For showing on screen: empty if the file can't be read. Saving keeps the reference, so nothing is lost.
    var shown: Content {
        do { return try content() }
        catch { NSLog("Design Studio: %@", error.localizedDescription); return Content(html: "") }
    }

    private func contentLocked() throws -> Content {
        if let loaded { return loaded }
        guard let folder, let hash, let data = try? Data(contentsOf: Self.file(hash, in: folder)),
              let c = try? JSONDecoder().decode(Content.self, from: data) else { throw Unreadable(hash: hash ?? "?") }
        loaded = c
        return c
    }

    /// Makes sure the content is in `target` and returns the reference to it. Only new content is encoded.
    func store(in target: URL) throws -> Ref {
        try lock.withLock {
            let fm = FileManager.default
            if let hash, fm.fileExists(atPath: Self.file(hash, in: target).path) { return Ref(hash: hash, pages: pageCount) }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(contentLocked())
            let h = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let url = Self.file(h, in: target)
            if !fm.fileExists(atPath: url.path) {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
            hash = h
            return Ref(hash: h, pages: pageCount)
        }
    }

    func isSame(as other: VersionBody) -> Bool {
        if self === other { return true }
        if let a = knownHash, let b = other.knownHash, a == b { return true }
        guard let a = try? content(), let b = try? other.content() else { return false }
        return a == b
    }
}
