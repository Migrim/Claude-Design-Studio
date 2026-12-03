import SwiftUI
import AppKit
import CryptoKit
import Security

// Encrypted design sync through One-Auth.
//
// Every design is sealed on this Mac (zlib, then AES-256-GCM with a key that never leaves the device) before it is
// uploaded, so the server stores opaque bytes: it can count, version and delete them, never read them. The key lives in
// the Keychain; a recovery key (shown once) is how a second Mac gets it. Server API: one-auth /api/v1/sync/*.

// MARK: - Crypto

enum SyncCrypto {
    struct Failure: LocalizedError { var errorDescription: String? }

    private static let service = "local.designstudio.sync"
    private static let account = "master_key"
    /// Set by `--synctest` only.
    nonisolated(unsafe) static var testKey: SymmetricKey?

    static func loadKey() -> SymmetricKey? {
        if let testKey { return testKey }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }

    static var hasKey: Bool { loadKey() != nil }

    static func save(_ key: SymmetricKey) {
        deleteKey()
        let data = key.withUnsafeBytes { Data($0) }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: data,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                                kSecAttrLabel as String: "Design Studio – sync encryption key"]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func deleteKey() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    static func newKey() -> SymmetricKey { SymmetricKey(size: .bits256) }

    // MARK: Recovery key: 32 key bytes + 3 checksum bytes = 35 bytes = exactly 56 base32 characters

    static func recoveryString(_ key: SymmetricKey) -> String {
        let raw = key.withUnsafeBytes { Data($0) }
        let code = Base32.encode(raw + Data(SHA256.hash(data: raw).prefix(3)))
        return stride(from: 0, to: code.count, by: 4).map { i in
            let s = code.index(code.startIndex, offsetBy: i)
            return String(code[s..<code.index(s, offsetBy: 4)])
        }.joined(separator: "-")
    }

    static func key(fromRecovery text: String) -> SymmetricKey? {
        let map: [Character: Character] = ["0": "O", "1": "I", "8": "B"]   // look-alikes people mistype
        let clean = text.uppercased().filter { $0.isLetter || $0.isNumber }.map { map[$0] ?? $0 }
        guard clean.count == 56, let data = Base32.decode(String(clean)), data.count == 35 else { return nil }
        let raw = data.prefix(32)
        guard Data(SHA256.hash(data: raw).prefix(3)) == data.suffix(3) else { return nil }
        return SymmetricKey(data: raw)
    }

    // MARK: Seal / open. The project id is authenticated, so the server can't swap one design's bytes for another's.

    static func seal(_ plain: Data, id: String, key: SymmetricKey) throws -> Data {
        let compressed = try (plain as NSData).compressed(using: .zlib) as Data
        let box = try AES.GCM.seal(compressed, using: key, authenticating: Data(id.utf8))
        guard let combined = box.combined else { throw Failure(errorDescription: "Couldn't encrypt the design.") }
        return Data([1]) + combined   // format version 1
    }

    static func open(_ blob: Data, id: String, key: SymmetricKey) throws -> Data {
        guard blob.first == 1 else { throw Failure(errorDescription: "This design was saved by a newer version of Design Studio. Please update the app.") }
        do {
            let box = try AES.GCM.SealedBox(combined: blob.dropFirst())
            let compressed = try AES.GCM.open(box, using: key, authenticating: Data(id.utf8))
            return try (compressed as NSData).decompressed(using: .zlib) as Data
        } catch is CryptoKitError {
            throw Failure(errorDescription: "wrong_key")
        }
    }
}

private enum Base32 {
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func encode(_ data: Data) -> String {
        var out = "", buffer = 0, bits = 0
        for b in data {
            buffer = (buffer << 8) | Int(b); bits += 8
            while bits >= 5 { out.append(alphabet[(buffer >> (bits - 5)) & 31]); bits -= 5 }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return out
    }

    static func decode(_ s: String) -> Data? {
        var out = Data(), buffer = 0, bits = 0
        for ch in s {
            guard let v = alphabet.firstIndex(of: ch) else { return nil }
            buffer = (buffer << 5) | v; bits += 5
            if bits >= 8 { out.append(UInt8((buffer >> (bits - 8)) & 0xFF)); bits -= 8 }
            buffer &= (1 << bits) - 1
        }
        return out
    }
}

// MARK: - Design <-> bytes

enum SyncCodec {
    /// Stable bytes for a design (sorted keys), so the same content always hashes the same.
    static func canonical(_ p: Project) -> Data? {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try? e.encode(p)
    }

    static func hash(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    static func unpack(_ blob: Data, id: String, key: SymmetricKey) throws -> Project {
        let plain = try SyncCrypto.open(blob, id: id, key: key)
        var p = try JSONDecoder().decode(Project.self, from: plain)
        p.id = id
        return p
    }
}

// MARK: - HTTP

enum SyncAPI {
    struct Response {
        var status: Int
        var data: Data
        var version: Int?
        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }
        var reason: String? { json["reason"] as? String ?? json["error"] as? String }
        var ok: Bool { (200..<300).contains(status) }
        /// Throws the server's reason unless the call succeeded.
        func require() throws { if !ok { throw OneAuthAPI.Failure(reason: reason ?? "http_\(status)", status: status) } }
    }

    static func send(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:],
                     query: [String: String] = [:]) async throws -> Response {
        guard let key = OneAuthConfig.apiKey else { throw OneAuthAPI.Failure(reason: "not_configured", status: 0) }
        guard let token = SyncEngine.testToken ?? OneAuthKeychain.read() else { throw OneAuthAPI.Failure(reason: "signed_out", status: 0) }
        var comps = URLComponents(url: OneAuthConfig.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!, timeoutInterval: 60)
        req.httpMethod = method
        req.setValue(key, forHTTPHeaderField: "X-License-Api-Key")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let body {
            req.httpBody = body
            if req.value(forHTTPHeaderField: "Content-Type") == nil { req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type") }
        }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) } catch { throw OneAuthAPI.Failure(reason: "network", status: 0) }
        let http = resp as? HTTPURLResponse
        return Response(status: http?.statusCode ?? 0, data: data,
                        version: (http?.value(forHTTPHeaderField: "X-Sync-Version")).flatMap { Int($0) })
    }
}

// MARK: - Per-device state

struct SyncRecord: Codable {
    var remoteSha: String     // hash of the encrypted bytes we last uploaded or downloaded
    var remoteVersion: Int
    var localHash: String     // hash of the design as it was then
    var mtime: Double         // the design file's date and size then: if both match, it hasn't changed
    var size: Int
}

struct SyncState: Codable {
    var records: [String: SyncRecord] = [:]
    var lastSync: Double?
    /// Whether the cloud copies' shared titles match the "show names" setting (nil = never sent any).
    var namesSynced: Bool?

    static var url: URL {
        let fm = FileManager.default
        let dir: URL
        if let o = ProcessInfo.processInfo.environment["DESIGN_STUDIO_DATA"], !o.isEmpty { dir = URL(fileURLWithPath: o) }
        else { dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Design Studio") }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sync-state.json")
    }

    static func load() -> SyncState { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) } ?? SyncState() }
    func save() { if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.url, options: .atomic) } }
}

// MARK: - Engine

@MainActor
@Observable
final class SyncEngine {
    static let shared = SyncEngine()
    /// Set by `--synctest` only.
    nonisolated(unsafe) static var testToken: String?

    struct Usage: Equatable {
        var used: Int, limit: Int, projects: Int, tier: String
        var maxFile: Int, snapshots: Int, retentionDays: Int
    }

    var enabled: Bool = UserDefaults.standard.bool(forKey: "syncEnabled") {
        didSet { UserDefaults.standard.set(enabled, forKey: "syncEnabled") }
    }
    /// Opt-in: also send each design's title, unencrypted, so the One-Auth website can list designs by name.
    var shareNames: Bool = UserDefaults.standard.bool(forKey: "syncShareNames") {
        didSet {
            UserDefaults.standard.set(shareNames, forKey: "syncShareNames")
            if enabled { Task { await syncNow() } }
        }
    }
    private(set) var syncing = false
    private(set) var lastSync: Date?
    private(set) var error: String?
    private(set) var notice: String?
    private(set) var usage: Usage?
    /// Designs are in the cloud but this Mac doesn't have their key yet.
    private(set) var needsKey = false
    /// What went wrong, in words for the user (nil = no problem).
    var problemMessage: String? {
        if needsKey { return "Your designs in the cloud are encrypted with a key from another Mac. Enter your recovery key in Settings → Accounts to unlock them here." }
        return error
    }

    /// Show the recovery key (right after it was made, or when asked).
    var showRecovery = false

    weak var model: AppModel?
    private var state = SyncState.load()
    private var debounce: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var rerun = false
    private var lastActivation = Date.distantPast

    private init() { lastSync = state.lastSync.map { Date(timeIntervalSince1970: $0) } }

    // MARK: Wiring

    func attach(_ model: AppModel) {
        self.model = model
        guard loop == nil else { return }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, Date().timeIntervalSince(self.lastActivation) > 60 else { return }
                self.lastActivation = Date()
                await self.syncNow()
            }
        }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            while !Task.isCancelled {
                await self?.syncNow()
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }

    /// A design file changed on disk: sync soon (after things have been quiet for a while, as Claude saves often).
    func noteChanged() {
        guard enabled else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    /// A deleted design was brought back: treat it as new here, so the cloud copy is restored instead of deleting it again.
    func forget(_ id: String) { state.records[id] = nil; state.save() }

    // MARK: Turning on / off

    func turnOn() async {
        error = nil
        guard OneAuthAccount.shared.isSignedIn else { error = OneAuthAPI.message(for: "signed_out"); return }
        do {
            let remote = try await fetchRemote()
            enabled = true
            if SyncCrypto.hasKey { needsKey = false }
            else if remote.values.contains(where: { !$0.deleted }) { needsKey = true; return }
            else { SyncCrypto.save(SyncCrypto.newKey()); needsKey = false; showRecovery = true }
            await syncNow()
        } catch { self.error = error.localizedDescription }
    }

    func turnOff() { enabled = false; needsKey = false; debounce?.cancel() }

    /// A second Mac enters the recovery key from the first.
    func unlock(recovery: String) async -> Bool {
        error = nil
        guard let key = SyncCrypto.key(fromRecovery: recovery) else {
            error = "That recovery key isn't valid. Check it and try again."; return false
        }
        do {
            // Prove the key by opening one of the stored designs.
            let remote = try await fetchRemote()
            if let sample = remote.values.first(where: { !$0.deleted }) {
                let r = try await SyncAPI.send("GET", "api/v1/sync/projects/\(sample.id)")
                try r.require()
                do { _ = try SyncCodec.unpack(r.data, id: sample.id, key: key) }
                catch { self.error = "That recovery key doesn't match the one used for your synced designs."; return false }
            }
            SyncCrypto.save(key); needsKey = false
            await syncNow()
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    var recoveryKey: String? { SyncCrypto.loadKey().map(SyncCrypto.recoveryString) }

    /// Permanently removes everything this account has in the cloud (designs on this Mac stay).
    func deleteCloudData() async {
        error = nil
        do {
            for r in try await fetchRemote().values {
                try await SyncAPI.send("DELETE", "api/v1/sync/projects/\(r.id)", query: ["now": "1"]).require()
            }
            state = SyncState(); state.save()
            await refreshUsage()
        } catch { self.error = error.localizedDescription }
    }

    // MARK: The pass

    struct Remote { var id: String; var version: Int; var sha: String; var deleted: Bool }

    private func fetchRemote() async throws -> [String: Remote] {
        let r = try await SyncAPI.send("GET", "api/v1/sync/projects")
        try r.require()
        var out: [String: Remote] = [:]
        for p in r.json["projects"] as? [[String: Any]] ?? [] {
            guard let id = p["id"] as? String else { continue }
            out[id] = Remote(id: id, version: p["version"] as? Int ?? 0, sha: p["sha256"] as? String ?? "",
                             deleted: !(p["deleted_at"] is NSNull) && p["deleted_at"] != nil)
        }
        return out
    }

    func refreshUsage() async {
        guard let r = try? await SyncAPI.send("GET", "api/v1/sync/usage"), r.ok else { return }
        let j = r.json
        usage = Usage(used: j["used"] as? Int ?? 0, limit: j["limit"] as? Int ?? 0, projects: j["projects"] as? Int ?? 0,
                      tier: j["tier"] as? String ?? "free", maxFile: j["max_file"] as? Int ?? 0,
                      snapshots: j["max_snapshots"] as? Int ?? 0, retentionDays: j["retention_days"] as? Int ?? 0)
    }

    func syncNow() async {
        guard enabled, SyncEngine.testToken != nil || OneAuthAccount.shared.isSignedIn else { return }
        if syncing { rerun = true; return }
        guard let key = SyncCrypto.loadKey() else { needsKey = true; return }
        syncing = true; error = nil
        defer { syncing = false }
        var passes = 0
        repeat {
            rerun = false; passes += 1
            do {
                let summary = try await pass(key: key)
                lastSync = Date(); state.lastSync = lastSync?.timeIntervalSince1970; state.save()
                if let p = summary.namesProblem { self.error = p }
                notice = summary.conflicts > 0
                    ? "\(summary.conflicts) design\(summary.conflicts == 1 ? " was" : "s were") changed on two devices. Both versions were kept; look for “conflict copy”."
                    : nil
                if summary.changedLocal.isEmpty == false || summary.removedLocal.isEmpty == false {
                    model?.syncApplied(changed: summary.changedLocal, removed: summary.removedLocal)
                }
            } catch {
                self.error = error.localizedDescription
                rerun = false
            }
        } while rerun && passes < 3   // a follow-up pass (conflict copies, stale uploads); never loops for ever
        await refreshUsage()
    }

    private struct Summary { var changedLocal: [String] = [], removedLocal: [String] = [], conflicts = 0, namesProblem: String? }

    private enum LocalRead {
        case missing, unreadable
        case present(hash: String, mtime: Double, size: Int, project: Project?)
    }

    private func stamp(_ id: String) -> (mtime: Double, size: Int)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: Store.url(id).path) else { return nil }
        return ((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0, (a[.size] as? Int) ?? 0)
    }

    private func readLocal(_ id: String, known: Set<String>, rec: SyncRecord?) -> LocalRead {
        guard known.contains(id) else { return .missing }
        guard let s = stamp(id) else { return .unreadable }   // e.g. an iCloud placeholder
        if let rec, rec.mtime == s.mtime, rec.size == s.size { return .present(hash: rec.localHash, mtime: s.mtime, size: s.size, project: nil) }
        guard let p = Store.load(id), let canon = SyncCodec.canonical(p) else { return .unreadable }
        return .present(hash: SyncCodec.hash(canon), mtime: s.mtime, size: s.size, project: p)
    }

    private enum Upload { case ok, conflict, skipped }

    private func upload(_ p: Project, hash: String, mtime: Double, size: Int, key: SymmetricKey,
                        ifMatch: String?) async throws -> Upload {
        guard let canon = SyncCodec.canonical(p) else { return .skipped }
        let blob = try SyncCrypto.seal(canon, id: p.id, key: key)
        var headers: [String: String] = [:]
        if let ifMatch { headers["If-Match"] = "\"\(ifMatch)\"" } else { headers["If-None-Match"] = "*" }
        if shareNames { headers["X-Design-Name"] = Self.encodedTitle(p.name) }
        let r = try await SyncAPI.send("PUT", "api/v1/sync/projects/\(p.id)", body: blob, headers: headers)
        switch r.status {
        case 200, 201:
            let j = r.json
            state.records[p.id] = SyncRecord(remoteSha: j["sha256"] as? String ?? "", remoteVersion: j["version"] as? Int ?? 0,
                                             localHash: hash, mtime: mtime, size: size)
            return .ok
        case 409, 428: return .conflict
        case 413 where r.reason == "file_too_large":
            notice = "“\(p.name)” is too large to sync (limit \((usage?.maxFile ?? 0) / 1_048_576) MB)."
            return .skipped
        default:
            try r.require()
            return .skipped
        }
    }

    /// A title as the server wants it in a header: cut to 120 characters, percent-encoded.
    private static func encodedTitle(_ name: String) -> String {
        String(name.prefix(120)).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    /// Brings the cloud copies' shared titles in line with the setting (sends them all, or clears them all).
    private func syncNames(known: Set<String>) async throws {
        for id in state.records.keys.sorted() where known.contains(id) {
            guard let p = Store.load(id) else { continue }
            let title: Any = shareNames ? p.name : NSNull()
            let body = try JSONSerialization.data(withJSONObject: ["name": title])
            let r = try await SyncAPI.send("PUT", "api/v1/sync/projects/\(id)/meta", body: body, headers: ["Content-Type": "application/json"])
            if r.status == 405 || (r.status == 404 && r.reason == nil) {   // an older server without this endpoint
                throw SyncCrypto.Failure(errorDescription: "The One-Auth server doesn't support design names yet. It needs the latest update. Everything else is syncing normally; turn the setting off to hide this message.")
            }
            if r.status != 404 { try r.require() }
        }
        state.namesSynced = shareNames
    }

    private func download(_ id: String, key: SymmetricKey) async throws -> (Project, sha: String, version: Int) {
        let r = try await SyncAPI.send("GET", "api/v1/sync/projects/\(id)")
        try r.require()
        do {
            let p = try SyncCodec.unpack(r.data, id: id, key: key)
            return (p, SyncCodec.hash(r.data), r.version ?? 0)
        } catch let e as SyncCrypto.Failure where e.errorDescription == "wrong_key" {
            needsKey = true
            throw SyncCrypto.Failure(errorDescription: "The sync key on this Mac doesn't match your synced designs. Enter your recovery key in Settings → Accounts.")
        }
    }

    /// Writes a downloaded design and records it as in sync.
    private func apply(_ p: Project, sha: String, version: Int) {
        Store.save(p)
        let s = stamp(p.id)
        let hash = Store.load(p.id).flatMap(SyncCodec.canonical).map(SyncCodec.hash) ?? ""
        state.records[p.id] = SyncRecord(remoteSha: sha, remoteVersion: version, localHash: hash, mtime: s?.mtime ?? 0, size: s?.size ?? 0)
    }

    /// Both sides changed: the newer one stays under the design's name, the other is kept as a copy.
    private func resolveConflict(local: Project, hash: String, mtime: Double, size: Int, remote: Remote, key: SymmetricKey,
                                 summary: inout Summary) async throws {
        let (theirs, sha, version) = try await download(local.id, key: key)
        summary.conflicts += 1
        var copy = theirs.updatedAt > local.updatedAt ? local : theirs
        copy.id = UUID().uuidString.lowercased(); copy.name += " (conflict copy)"; copy.archivedAt = nil
        for i in copy.versions.indices { copy.versions[i].session = nil; copy.versions[i].fromSession = nil; copy.versions[i].lane = nil }
        copy.interruptedSession = nil; copy.contexts = nil; copy.freshSession = nil
        Store.save(copy); summary.changedLocal.append(copy.id)
        rerun = true   // the copy is a new design: upload it in a follow-up pass
        if theirs.updatedAt > local.updatedAt {
            apply(theirs, sha: sha, version: version); summary.changedLocal.append(local.id)
        } else if try await upload(local, hash: hash, mtime: mtime, size: size, key: key, ifMatch: sha) == .conflict {
            rerun = true
        }
        _ = remote
    }

    private func pass(key: SymmetricKey) async throws -> Summary {
        var summary = Summary(namesProblem: nil)
        let remote = try await fetchRemote()
        let known = Store.allIDs()
        let ids = known.union(remote.keys).union(state.records.keys).sorted()
        var storageFull = false

        for id in ids {
            if model?.runs[id] != nil { continue }   // Claude is working on it right now
            let rec = state.records[id]
            let r = remote[id]
            let live = r.flatMap { $0.deleted ? nil : $0 }
            let local = readLocal(id, known: known, rec: rec)
            if case .unreadable = local { continue }

            switch local {
            case .unreadable: continue

            case .missing:
                if let live {
                    if rec != nil { // deleted on this Mac: remove it from the cloud (restorable there for a while)
                        try await SyncAPI.send("DELETE", "api/v1/sync/projects/\(id)").require()
                        state.records[id] = nil
                    } else {        // new from another device
                        let (p, sha, v) = try await download(id, key: key)
                        apply(p, sha: sha, version: v); summary.changedLocal.append(id)
                    }
                } else { state.records[id] = nil }

            case .present(let hash, let mtime, let size, let loaded):
                func project() -> Project? { loaded ?? Store.load(id) }
                let localChanged = rec.map { $0.localHash != hash } ?? true

                if let live {
                    if let rec {
                        let remoteChanged = rec.remoteSha != live.sha
                        if localChanged && remoteChanged {
                            guard let p = project() else { continue }
                            try await resolveConflict(local: p, hash: hash, mtime: mtime, size: size, remote: live, key: key, summary: &summary)
                        } else if localChanged {
                            guard !storageFull, let p = project() else { continue }
                            switch try await upload(p, hash: hash, mtime: mtime, size: size, key: key, ifMatch: rec.remoteSha) {
                            case .conflict: rerun = true
                            default: break
                            }
                        } else if remoteChanged {
                            let (p, sha, v) = try await download(id, key: key)
                            apply(p, sha: sha, version: v); summary.changedLocal.append(id)
                        } else if rec.mtime != mtime || rec.size != size {
                            state.records[id]?.mtime = mtime; state.records[id]?.size = size
                        }
                    } else {
                        // First time this Mac sees both sides (e.g. iCloud already copied the file): same content = in sync.
                        let (theirs, sha, v) = try await download(id, key: key)
                        if SyncCodec.canonical(theirs).map(SyncCodec.hash) == hash {
                            state.records[id] = SyncRecord(remoteSha: sha, remoteVersion: v, localHash: hash, mtime: mtime, size: size)
                        } else if let p = project() {
                            try await resolveConflict(local: p, hash: hash, mtime: mtime, size: size, remote: live, key: key, summary: &summary)
                        }
                    }
                } else if let r, r.deleted {
                    if rec != nil && !localChanged {   // deleted on another device and untouched here: follow (into the Trash)
                        _ = Store.trash(id); state.records[id] = nil; summary.removedLocal.append(id)
                    } else {                      // edited here, or restored here: keep it and bring the cloud copy back
                        guard !storageFull, let p = project() else { continue }
                        try await SyncAPI.send("POST", "api/v1/sync/projects/\(id)/restore").require()
                        if try await upload(p, hash: hash, mtime: mtime, size: size, key: key, ifMatch: r.sha) == .conflict { rerun = true }
                    }
                } else {
                    // Not in the cloud. New here, or removed from the cloud (e.g. from the dashboard) while unchanged here.
                    if rec != nil && !localChanged { continue }
                    guard !storageFull, let p = project() else { continue }
                    state.records[id] = nil
                    do { _ = try await upload(p, hash: hash, mtime: mtime, size: size, key: key, ifMatch: nil) }
                    catch let f as OneAuthAPI.Failure where f.reason == "quota_exceeded" {
                        storageFull = true
                        error = OneAuthAPI.message(for: "quota_exceeded")
                    }
                }
            }
        }
        if (state.namesSynced ?? false) != shareNames {
            do { try await syncNames(known: known) } catch { summary.namesProblem = error.localizedDescription }
        }
        state.save()
        return summary
    }
}

// MARK: - Settings

struct SyncSettingsSection: View {
    @State private var sync = SyncEngine.shared
    @State private var account = OneAuthAccount.shared
    @State private var recoveryInput = ""
    @State private var confirmDelete = false
    @State private var unlocking = false

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { sync.enabled }, set: { on in
                if on { Task { await sync.turnOn() } } else { sync.turnOff() }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync designs")
                    Text("End-to-end encrypted").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            .disabled(!account.isSignedIn)

            if !account.isSignedIn {
                Text("Sign in with One-Auth to turn on sync.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            } else if sync.enabled {
                if sync.needsKey { unlock } else { status }
            }
            if let e = sync.error { Text(e).font(.system(size: 11.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if let n = sync.notice { Text(n).font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        } header: {
            Text("Sync")
        }
        .sheet(isPresented: $sync.showRecovery) { RecoveryKeySheet() }
        .confirmationDialog("Delete all synced designs from One-Auth?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete from the Cloud", role: .destructive) { Task { await sync.deleteCloudData() } }
        } message: {
            Text("This removes every synced design and its history from the server. Designs on your Macs stay. Sync keeps running unless you turn it off.")
        }
    }

    @ViewBuilder private var status: some View {
        LabeledContent("Status") {
            HStack(spacing: 6) {
                if sync.syncing { ProgressView().controlSize(.small); Text("Syncing…") }
                else if let d = sync.lastSync { Text("Last synced \(d.formatted(.relative(presentation: .named)))") }
                else { Text("Not synced yet") }
            }
            .foregroundStyle(.secondary)
        }
        if let u = sync.usage {
            LabeledContent("Plan") { PlanBadge(tier: u.tier) }
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(min(u.used, u.limit)), total: Double(max(u.limit, 1)))
                Text("\(Self.size(u.used)) of \(Self.size(u.limit)) used · \(u.projects) design\(u.projects == 1 ? "" : "s")")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
        Toggle(isOn: Binding(get: { sync.shareNames }, set: { sync.shareNames = $0 })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Show design names on one-auth.net")
                Text("Sends each design's title unencrypted so the website can list it.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        HStack {
            Button { Task { await sync.syncNow() } } label: { Label("Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(sync.syncing)
            Button { sync.showRecovery = true } label: { Label("Recovery Key…", systemImage: "key") }
            Spacer()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Cloud Data…", systemImage: "trash") }
        }
    }

    @ViewBuilder private var unlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your designs in the cloud are encrypted with a key from your other Mac. Enter its recovery key to unlock them here.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("XXXX-XXXX-XXXX-…", text: $recoveryInput)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    .onSubmit(submit)
                Button("Unlock") { submit() }.buttonStyle(.borderedProminent).disabled(recoveryInput.isEmpty || unlocking)
            }
        }
    }

    private func submit() {
        unlocking = true
        Task { if await sync.unlock(recovery: recoveryInput) { recoveryInput = "" }; unlocking = false }
    }

    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)   // 1 GB limit = 1 GiB, like the dashboard
    }
}

struct RecoveryKeySheet: View {
    @State private var sync = SyncEngine.shared
    @State private var copied = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "key.fill").font(.system(size: 30)).foregroundStyle(Color.appAccent)
            Text("Your recovery key").font(.system(size: 16, weight: .semibold))
            Text("Your designs are encrypted with a key that only exists on your devices. Save this recovery key somewhere safe (a password manager is ideal). You need it to open your designs on a new Mac.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(sync.recoveryKey ?? "No key on this Mac")
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center).textSelection(.enabled)
                .padding(12).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            Text("If you lose every device and this key, nobody, including One-Auth, can recover your synced designs.")
                .font(.system(size: 11.5)).foregroundStyle(.orange).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(copied ? "Copied" : "Copy Key") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sync.recoveryKey ?? "", forType: .string)
                    copied = true
                }
                .disabled(sync.recoveryKey == nil)
                Button("Done") { sync.showRecovery = false }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(26)
        .frame(width: 420)
    }
}

// MARK: - Test hook

/// `Design Studio --synctest [keygen]`: one sync pass against the server in ONEAUTH_BASE_URL, with the token, key and data
/// folder from SYNC_TEST_TOKEN, SYNC_TEST_KEY (a recovery key) and DESIGN_STUDIO_DATA. Prints the outcome and exits.
enum SyncTest {
    @MainActor static func run() {
        let env = ProcessInfo.processInfo.environment
        if CommandLine.arguments.contains("keygen") { print(SyncCrypto.recoveryString(SyncCrypto.newKey())); exit(0) }
        SyncEngine.testToken = env["SYNC_TEST_TOKEN"]
        SyncCrypto.testKey = env["SYNC_TEST_KEY"].flatMap(SyncCrypto.key(fromRecovery:))
        guard SyncEngine.testToken != nil, SyncCrypto.testKey != nil else { print("needs SYNC_TEST_TOKEN and SYNC_TEST_KEY"); exit(2) }
        Task { @MainActor in
            let e = SyncEngine.shared
            e.shareNames = env["SYNC_TEST_NAMES"] == "1"
            e.enabled = true
            await e.syncNow()
            print("RESULT error=\(e.error ?? "none") notice=\(e.notice ?? "none") used=\(e.usage?.used ?? -1) projects=\(e.usage?.projects ?? -1)")
            exit(e.error == nil ? 0 : 1)
        }
    }
}

/// The plan as a clear capsule: Plus is filled in the accent colour, Free is outlined.
struct PlanBadge: View {
    var tier: String
    var body: some View {
        let plus = tier.lowercased() == "plus"
        Text(tier.uppercased())
            .font(.system(size: 11, weight: .bold)).tracking(0.8)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .foregroundStyle(plus ? Color.white : Color.primary.opacity(0.75))
            .background(Capsule().fill(plus ? Color.appAccent : Color.clear))
            .overlay(Capsule().strokeBorder(plus ? Color.clear : Color.primary.opacity(0.3)))
    }
}

/// One quiet line of text just above the sidebar footer: how sync is doing (only while sync is on).
/// A problem shows a warning triangle; clicking it explains what went wrong.
struct SyncStatusLine: View {
    @State private var sync = SyncEngine.shared
    @State private var account = OneAuthAccount.shared
    @State private var showError = false

    private var problem: Bool { sync.problemMessage != nil }
    /// Layout checks (`DESIGN_STUDIO_DEMO_SYNC=1`) show the line without a real account.
    private static let demo = ProcessInfo.processInfo.environment["DESIGN_STUDIO_DEMO_SYNC"] != nil

    var body: some View {
        if (sync.enabled && account.isSignedIn) || Self.demo {
            TimelineView(.periodic(from: .now, by: 30)) { _ in   // keeps "2 min ago" fresh
                Group {
                    if problem {
                        Button { showError.toggle() } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(sync.needsKey ? "Sync needs your recovery key" : "Sync problem")
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.orange)
                        .help("Click to see what went wrong")
                        .popover(isPresented: $showError, arrowEdge: .top) { SyncProblemPopover { showError = false } }
                    } else {
                        HStack(spacing: 5) {
                            if sync.syncing { ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 10, height: 10) }
                            Text(text)
                        }
                        .foregroundStyle(Color.secondary.opacity(0.8))
                    }
                }
                .font(.system(size: 10.5))
                .lineLimit(1)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 14).padding(.top, 5).padding(.bottom, 7)
            }
            .onChange(of: problem) { _, now in if !now { showError = false } }
        }
    }

    private var text: String {
        if sync.syncing { return "Syncing…" }
        return sync.lastSync.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Sync on"
    }
}

/// What the sync problem is, with a way to retry or fix it.
struct SyncProblemPopover: View {
    var close: () -> Void
    @State private var sync = SyncEngine.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Sync problem", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
            Text(sync.problemMessage ?? "Everything is fine now.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { Task { await sync.syncNow() } } label: { Label("Try Again", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(.borderedProminent)   // solid accent with white text: readable on the dark popover
                    .disabled(sync.syncing)
                SettingsLink { Text("Settings…") }
                    .buttonStyle(.bordered).tint(.primary)   // outlined, in the normal text colour
                    .simultaneousGesture(TapGesture().onEnded { UserDefaults.standard.set("Accounts", forKey: "settingsPane"); close() })
            }
        }
        .padding(14)
        .frame(width: 290)
    }
}
