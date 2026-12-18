import SwiftUI
import AppKit
import CryptoKit
import Security

// Design sync through One-Auth.
//
// By default every design is sealed on this Mac (zlib, then AES-256-GCM with a key that never leaves the device) before it is
// uploaded, so the server stores opaque bytes: it can count, version and delete them, never read them. The key lives in
// the Keychain; a recovery key (shown once) is how a second Mac gets it. Server API: one-auth /api/v1/sync/*.
// With encryption turned off, designs go up merely compressed, so one-auth.net can preview and edit them.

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

    /// The unencrypted format (2): compressed only, readable by the server.
    static func readable(_ plain: Data) throws -> Data {
        Data([2]) + (try (plain as NSData).compressed(using: .zlib) as Data)
    }

    static func isReadable(_ blob: Data) -> Bool { blob.first == 2 }

    static func open(_ blob: Data, id: String, key: SymmetricKey) throws -> Data {
        if isReadable(blob) { return try (Data(blob.dropFirst()) as NSData).decompressed(using: .zlib) as Data }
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
            req.timeoutInterval = max(60, Double(body.count) / 50_000)   // big uploads on slow connections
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
    var plain: Bool? = nil    // the cloud copy was unencrypted
    var reseal: Bool? = nil   // encryption was switched here: upload again, even if nothing else changed
}

struct SyncState: Codable {
    var records: [String: SyncRecord] = [:]
    var lastSync: Double?
    /// Whether the cloud copies' shared titles match the "show names" setting (nil = never sent any).
    var namesSynced: Bool?
    /// The asset library's records, by cloud id ("asset-…").
    var assets: [String: SyncRecord]?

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
    /// Turning sync off or signing out on the last syncing device also removes the cloud copy.
    var deleteOnLeave: Bool = UserDefaults.standard.object(forKey: "syncDeleteOnLeave") as? Bool ?? true {
        didSet { UserDefaults.standard.set(deleteOnLeave, forKey: "syncDeleteOnLeave") }
    }
    /// On but not running: nothing is sent or fetched until resumed. A pass already under way finishes.
    var paused: Bool = UserDefaults.standard.bool(forKey: "syncPaused") {
        didSet {
            guard paused != oldValue else { return }
            UserDefaults.standard.set(paused, forKey: "syncPaused")
            if paused { debounce?.cancel(); error = nil }
            else { Task { await syncNow() } }
        }
    }
    /// The account default for designs without their own choice: off = readable, for collaborating on one-auth.net.
    var encrypt: Bool = UserDefaults.standard.object(forKey: "syncEncrypt") as? Bool ?? true {
        didSet {
            guard encrypt != oldValue else { return }
            UserDefaults.standard.set(encrypt, forKey: "syncEncrypt")
            for id in state.records.keys { state.records[id]?.reseal = true }
            state.save()
            tooBig = [:]
            if enabled { Task { await syncNow() } }
        }
    }
    /// Library assets: off = encrypted end to end, on = readable, so collaborators on one-auth.net can see them.
    var assetsReadable: Bool = UserDefaults.standard.bool(forKey: "syncAssetsReadable") {
        didSet {
            guard assetsReadable != oldValue else { return }
            UserDefaults.standard.set(assetsReadable, forKey: "syncAssetsReadable")
            if enabled { Task { await syncNow() } }
        }
    }
    /// Collaborating designs show their names on the website anyway (see `collaborates`).
    private var sendNames: Bool { shareNames }
    /// Whether a design is kept readable in the cloud for collaboration. Its own choice, else the account default.
    /// Everything else is encrypted end to end; assets have their own choice (`assetsReadable`).
    func collaborates(_ p: Project) -> Bool { p.collab ?? !encrypt }
    func collaborates(id: String) -> Bool { model?.projects.first { $0.id == id }.map(collaborates) ?? false }
    /// Some design is set up for collaboration (so the live features have something to do).
    /// "None", "2 designs" … for the status line.
    var collabSummary: String {
        let n = model?.projects.filter { collaborates($0) }.count ?? 0
        return n == 0 ? "None" : "\(n) design\(n == 1 ? "" : "s")"
    }
    var anyCollab: Bool { model?.projects.contains { collaborates($0) } ?? false }
    /// Opt-in: also send each design's title, unencrypted, so the One-Auth website can list designs by name.
    var shareNames: Bool = UserDefaults.standard.bool(forKey: "syncShareNames") {
        didSet {
            UserDefaults.standard.set(shareNames, forKey: "syncShareNames")
            if enabled { Task { await syncNow() } }
        }
    }
    /// What goes to the cloud. Turning one off stops syncing it; copies already in the cloud stay as they are.
    var includeDesigns: Bool = UserDefaults.standard.object(forKey: "syncDesigns") as? Bool ?? true {
        didSet { UserDefaults.standard.set(includeDesigns, forKey: "syncDesigns"); if includeDesigns && enabled { Task { await syncNow() } } }
    }
    var includeArchived: Bool = UserDefaults.standard.object(forKey: "syncArchived") as? Bool ?? true {
        didSet { UserDefaults.standard.set(includeArchived, forKey: "syncArchived"); if includeArchived && enabled { Task { await syncNow() } } }
    }
    var includeAssets: Bool = UserDefaults.standard.object(forKey: "syncAssetLibrary") as? Bool ?? true {
        didSet { UserDefaults.standard.set(includeAssets, forKey: "syncAssetLibrary"); if includeAssets && enabled { Task { await syncNow() } } }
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
    /// Designs the server refused for their size, by content: not sent again until they change.
    private var tooBig: [String: (hash: String, name: String)] = [:]

    private var tooBigNotice: String? {
        let names = tooBig.values.map { "“\($0.name)”" }.sorted()
        return names.isEmpty ? nil : "Too big to sync, kept on this Mac only: \(names.joined(separator: ", "))."
    }
    private var lastActivation = Date.distantPast

    private init() { lastSync = state.lastSync.map { Date(timeIntervalSince1970: $0) } }

    // MARK: Wiring

    func attach(_ model: AppModel) {
        self.model = model
        RemotePrompts.shared.start()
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
            let assets = (try? await fetchRemote(assets: true)) ?? [:]
            paused = false
            enabled = true
            lastBeat = nil
            if SyncCrypto.hasKey { needsKey = false }
            else if remote.values.contains(where: { !$0.deleted }) || assets.values.contains(where: { !$0.deleted }) { needsKey = true; return }
            else { SyncCrypto.save(SyncCrypto.newKey()); needsKey = false; showRecovery = true }
            await syncNow()
        } catch { self.error = error.localizedDescription }
    }

    func turnOff() {
        let wasOn = enabled
        enabled = false; paused = false; needsKey = false; debounce?.cancel()
        if wasOn { Task { await leaveCloud() } }
    }

    /// Asks before this Mac stops syncing, when that may remove the cloud copy. False = the user said no.
    func confirmLeaving(_ title: String, button: String) -> Bool {
        guard enabled, deleteOnLeave else { return true }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = "If no other device is syncing, your designs and assets are also deleted from One-Auth. Designs on this Mac stay."
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    /// Signs out, first leaving the cloud (while the sign-in still works). Gives up waiting after 15 seconds.
    func signOutAccount() async {
        guard confirmLeaving("Sign out of One-Auth?", button: "Sign Out") else { return }
        if enabled {
            enabled = false; paused = false; needsKey = false; debounce?.cancel()
            await withTaskGroup(of: Void.self) { g in
                g.addTask { await self.leaveCloud() }
                g.addTask { try? await Task.sleep(for: .seconds(15)) }
                await g.next()
                g.cancelAll()
            }
        }
        OneAuthAccount.shared.signOut()
    }

    /// A pass that has finished when this returns (also if one was already running).
    func syncAndWait() async {
        await syncNow()
        while syncing { try? await Task.sleep(for: .milliseconds(300)) }
    }

    /// A second Mac enters the recovery key from the first.
    func unlock(recovery: String) async -> Bool {
        error = nil
        guard let key = SyncCrypto.key(fromRecovery: recovery) else {
            error = "That recovery key isn't valid. Check it and try again."; return false
        }
        do {
            // Prove the key by opening one of the stored designs.
            let remote = try await fetchRemote()
            let assets = (try? await fetchRemote(assets: true)) ?? [:]
            for sample in Array(remote.values) + Array(assets.values) where !sample.deleted {
                let r = try await SyncAPI.send("GET", "api/v1/sync/projects/\(sample.id)")
                try r.require()
                if SyncCrypto.isReadable(r.data) { continue }   // opens with any key, so proves nothing
                do { _ = try SyncCrypto.open(r.data, id: sample.id, key: key) }
                catch { self.error = "That recovery key doesn't match the one used for your synced designs."; return false }
                break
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
            for r in Array(try await fetchRemote().values) + Array(try await fetchRemote(assets: true).values) {
                try await SyncAPI.send("DELETE", "api/v1/sync/projects/\(r.id)", query: ["now": "1"]).require()
            }
            state = SyncState(); state.save()
            await refreshUsage()
        } catch { self.error = error.localizedDescription }
    }

    // MARK: Devices
    //
    // Each Mac that syncs keeps a small record in the cloud ("device-<id>"). When a Mac stops syncing it removes its own,
    // and if nobody else is left the cloud copy goes too. If it can't be sure (offline, server error), nothing is deleted.

    struct Device: Identifiable, Equatable { var id: String; var name: String; var seen: Date?; var isThis: Bool }
    private struct DeviceWire: Codable { var name: String; var seen: Double }

    private static let staleAfter: TimeInterval = 90 * 86_400   // a device unseen this long no longer counts
    var devices: [Device] = []
    private var lastBeat: Date?

    private static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: "syncDeviceID") { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: "syncDeviceID")
        return id
    }
    private var deviceRID: String { "device-" + Self.deviceID }

    private func listAll() async throws -> [Remote] {
        let r = try await SyncAPI.send("GET", "api/v1/sync/projects")
        try r.require()
        return (r.json["projects"] as? [[String: Any]] ?? []).compactMap { p in
            guard let id = p["id"] as? String else { return nil }
            return Remote(id: id, version: p["version"] as? Int ?? 0, sha: p["sha256"] as? String ?? "",
                          deleted: !(p["deleted_at"] is NSNull) && p["deleted_at"] != nil)
        }
    }

    /// Tells the cloud this Mac is syncing (at most every 6 hours).
    func beat() async {
        guard enabled, !paused, OneAuthAccount.shared.isSignedIn else { return }
        if let t = lastBeat, Date().timeIntervalSince(t) < 6 * 3600 { return }
        do {
            let wire = DeviceWire(name: Host.current().localizedName ?? "Mac", seen: Date().timeIntervalSince1970)
            let blob = try SyncCrypto.readable(JSONEncoder().encode(wire))
            let mine = try await listAll().first { $0.id == deviceRID && !$0.deleted }
            let headers = mine.map { ["If-Match": "\"\($0.sha)\""] } ?? ["If-None-Match": "*"]
            try await SyncAPI.send("PUT", "api/v1/sync/projects/\(deviceRID)", body: blob, headers: headers).require()
            lastBeat = Date()
        } catch { /* the next pass tries again */ }
    }

    private func device(from r: Remote) async -> Device {
        let unknown = Device(id: r.id, name: "Another Mac", seen: nil, isThis: r.id == deviceRID)
        guard let resp = try? await SyncAPI.send("GET", "api/v1/sync/projects/\(r.id)"), resp.ok, SyncCrypto.isReadable(resp.data),
              let plain = try? SyncCrypto.open(resp.data, id: r.id, key: SymmetricKey(size: .bits256)),
              let w = try? JSONDecoder().decode(DeviceWire.self, from: plain) else { return unknown }
        return Device(id: r.id, name: w.name, seen: Date(timeIntervalSince1970: w.seen), isThis: r.id == deviceRID)
    }

    /// The Macs that sync to this account, for Settings.
    func loadDevices() async {
        guard OneAuthAccount.shared.isSignedIn, let all = try? await listAll() else { return }
        var out: [Device] = []
        for r in all where r.id.hasPrefix("device-") && !r.deleted { out.append(await device(from: r)) }
        devices = out.sorted { ($0.isThis ? 1 : 0, $0.seen ?? .distantPast) > ($1.isThis ? 1 : 0, $1.seen ?? .distantPast) }
    }

    /// Takes a device that no longer syncs (a Mac that was sold, say) out of the list.
    func removeDevice(_ id: String) async {
        guard id.hasPrefix("device-") else { return }
        _ = try? await SyncAPI.send("DELETE", "api/v1/sync/projects/\(id)", query: ["now": "1"])
        await loadDevices()
    }

    /// Whether another Mac still syncs. Throws when that can't be told, so callers keep the data.
    private func othersStillSync() async throws -> Bool {
        for r in try await listAll() where r.id.hasPrefix("device-") && r.id != deviceRID && !r.deleted {
            let d = await device(from: r)
            guard let seen = d.seen else { return true }   // can't read it: assume it's alive
            if Date().timeIntervalSince(seen) < Self.staleAfter { return true }
        }
        return false
    }

    /// This Mac stops syncing: its record goes, and if it was the last one (and the setting is on) so does the cloud copy.
    func leaveCloud() async {
        for _ in 0..<60 where syncing { try? await Task.sleep(for: .milliseconds(500)) }   // let a running pass finish
        guard OneAuthAccount.shared.isSignedIn else { return }
        do {
            let r = try await SyncAPI.send("DELETE", "api/v1/sync/projects/\(deviceRID)", query: ["now": "1"])
            if !r.ok && r.status != 404 { return }   // couldn't leave properly: keep everything
            lastBeat = nil; devices = []
            guard deleteOnLeave else { return }
            if try await !othersStillSync() { await deleteCloudData() }
        } catch { /* offline or server trouble: keep the cloud copy */ }
    }

    // MARK: The pass

    struct Remote { var id: String; var version: Int; var sha: String; var deleted: Bool }

    private func fetchRemote(assets: Bool = false) async throws -> [String: Remote] {
        let r = try await SyncAPI.send("GET", "api/v1/sync/projects", query: assets ? ["kind": "assets"] : [:])
        try r.require()
        var out: [String: Remote] = [:]
        for p in r.json["projects"] as? [[String: Any]] ?? [] {
            // A server that doesn't know about assets lists them with the designs: they are not designs.
            guard let id = p["id"] as? String, !id.hasPrefix("device-"), id.hasPrefix("asset-") == assets else { continue }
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
        guard enabled, !paused, SyncEngine.testToken != nil || OneAuthAccount.shared.isSignedIn else { return }
        if syncing { rerun = true; return }
        guard let key = SyncCrypto.loadKey() else { needsKey = true; return }
        syncing = true; error = nil
        defer { syncing = false }
        if usage == nil { await refreshUsage() }   // the size limit, before the first upload
        var passes = 0
        repeat {
            rerun = false; passes += 1
            do {
                let summary = try await pass(key: key)
                lastSync = Date(); state.lastSync = lastSync?.timeIntervalSince1970; state.save()
                if let p = summary.namesProblem { self.error = p }
                notice = summary.conflicts > 0
                    ? "\(summary.conflicts) design\(summary.conflicts == 1 ? " was" : "s were") changed on two devices. Both versions were kept; look for “conflict copy”."
                    : summary.refused > 0
                    ? "Skipped \(summary.refused) design\(summary.refused == 1 ? "" : "s") the cloud holds unencrypted. Turn on Collaborate for \(summary.refused == 1 ? "it" : "them") to sync."
                    : tooBigNotice
                if summary.changedLocal.isEmpty == false || summary.removedLocal.isEmpty == false {
                    model?.syncApplied(changed: summary.changedLocal, removed: summary.removedLocal)
                }
            } catch {
                self.error = error.localizedDescription
                rerun = false
            }
        } while rerun && passes < 3   // a follow-up pass (conflict copies, stale uploads); never loops for ever
        await refreshUsage()
        await beat()
    }

    private struct Summary { var changedLocal: [String] = [], removedLocal: [String] = [], conflicts = 0, refused = 0, namesProblem: String? }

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
        if tooBig[p.id]?.hash == hash { return .skipped }
        let plain = collaborates(p)
        let blob = plain ? try SyncCrypto.readable(canon) : try SyncCrypto.seal(canon, id: p.id, key: key)
        if let max = usage?.maxFile, max > 0, blob.count > max { tooBig[p.id] = (hash, p.name); return .skipped }
        var headers: [String: String] = [:]
        if let ifMatch { headers["If-Match"] = "\"\(ifMatch)\"" } else { headers["If-None-Match"] = "*" }
        if sendNames || plain { headers["X-Design-Name"] = Self.encodedTitle(p.name) }
        let wasPlain = state.records[p.id]?.plain == true
        let r: SyncAPI.Response
        do { r = try await SyncAPI.send("PUT", "api/v1/sync/projects/\(p.id)", body: blob, headers: headers) }
        catch let e as OneAuthAPI.Failure where e.reason == "network" && blob.count > 4_000_000 {
            // The pass already reached the server: a big upload it cuts off is a size problem, not the connection.
            tooBig[p.id] = (hash, p.name)
            return .skipped
        }
        switch r.status {
        case 200, 201:
            let j = r.json
            state.records[p.id] = SyncRecord(remoteSha: j["sha256"] as? String ?? "", remoteVersion: j["version"] as? Int ?? 0,
                                             localHash: hash, mtime: mtime, size: size, plain: plain)
            tooBig[p.id] = nil
            // No longer collaborating: take its title off the website too, unless the user chose to show names.
            if !plain, !sendNames, wasPlain {
                let body = try? JSONSerialization.data(withJSONObject: ["name": NSNull()])
                _ = try? await SyncAPI.send("PUT", "api/v1/sync/projects/\(p.id)/meta", body: body, headers: ["Content-Type": "application/json"])
            }
            state.save()   // at once: a later failure in this pass must not forget it (that caused conflict copies)
            return .ok
        case 409, 428: return .conflict
        // A web server in front of One-Auth refuses big uploads without a reason: that must not stop the other designs.
        case 413 where r.reason == nil || r.reason == "file_too_large":
            tooBig[p.id] = (hash, p.name)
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
            let title: Any = sendNames || collaborates(p) ? p.name : NSNull()
            let body = try JSONSerialization.data(withJSONObject: ["name": title])
            let r = try await SyncAPI.send("PUT", "api/v1/sync/projects/\(id)/meta", body: body, headers: ["Content-Type": "application/json"])
            if r.status == 405 || (r.status == 404 && r.reason == nil) {   // an older server without this endpoint
                throw SyncCrypto.Failure(errorDescription: "The One-Auth server doesn't support design names yet. It needs the latest update. Everything else is syncing normally; turn the setting off to hide this message.")
            }
            if r.status != 404 { try r.require() }
        }
        state.namesSynced = sendNames
    }

    private func download(_ id: String, key: SymmetricKey) async throws -> (Project, sha: String, version: Int, plain: Bool) {
        let r = try await SyncAPI.send("GET", "api/v1/sync/projects/\(id)")
        try r.require()
        let plain = SyncCrypto.isReadable(r.data)
        do {
            let p = try SyncCodec.unpack(r.data, id: id, key: key)
            // Readable data is only accepted for designs that collaborate (or that this Mac itself uploaded that way):
            // otherwise the server could slip in content of its own.
            if plain, !collaborates(p), state.records[id]?.plain != true { throw SyncCrypto.Failure(errorDescription: "unencrypted") }
            return (p, SyncCodec.hash(r.data), r.version ?? 0, plain)
        } catch let e as SyncCrypto.Failure where e.errorDescription == "wrong_key" {
            needsKey = true
            throw SyncCrypto.Failure(errorDescription: "The sync key on this Mac doesn't match your synced designs. Enter your recovery key in Settings → Accounts.")
        }
    }

    /// Writes a downloaded design and records it as in sync.
    private func apply(_ p: Project, sha: String, version: Int, plain: Bool) {
        // Still to be re-uploaded if encryption was switched and this copy is in the old form.
        let reseal = plain != collaborates(p)
        if reseal { rerun = true }
        Store.save(p)
        let s = stamp(p.id)
        let hash = Store.load(p.id).flatMap(SyncCodec.canonical).map(SyncCodec.hash) ?? ""
        state.records[p.id] = SyncRecord(remoteSha: sha, remoteVersion: version, localHash: hash, mtime: s?.mtime ?? 0, size: s?.size ?? 0,
                                         plain: plain, reseal: reseal ? true : nil)
        state.save()
    }

    /// Whether `old` is just an earlier state of `new`: every version, message and comment of it is in there.
    static func isContained(_ old: Project, in new: Project) -> Bool {
        let versions = Set(new.versions.map(\.at)), messages = Set(new.messages.map { "\($0.role)|\($0.at)" })
        let comments = Set((new.comments ?? []).map { $0.id + $0.text })
        return old.versions.allSatisfy { versions.contains($0.at) }
            && old.messages.allSatisfy { messages.contains("\($0.role)|\($0.at)") }
            && (old.comments ?? []).allSatisfy { comments.contains($0.id + $0.text) }
    }

    /// Both sides changed: the newer one stays under the design's name, the other is kept as a copy.
    private func resolveConflict(local: Project, hash: String, mtime: Double, size: Int, remote: Remote, key: SymmetricKey,
                                 summary: inout Summary) async throws {
        let (theirs, sha, version, plain) = try await download(local.id, key: key)
        let theirsNewer = theirs.updatedAt > local.updatedAt
        // Ours goes up first: if it can't (too big), nothing gets replaced, so no copy is needed. Making one anyway
        // added another on every sync.
        if !theirsNewer {
            switch try await upload(local, hash: hash, mtime: mtime, size: size, key: key, ifMatch: sha) {
            case .ok: break
            case .skipped: return
            case .conflict: rerun = true; return
            }
        }
        var copy = theirsNewer ? local : theirs
        if Self.isContained(copy, in: theirsNewer ? theirs : local) {   // nothing would be lost: no copy
            if theirsNewer { apply(theirs, sha: sha, version: version, plain: plain); summary.changedLocal.append(local.id) }
            return
        }
        summary.conflicts += 1
        copy.id = UUID().uuidString.lowercased(); copy.name += " (conflict copy)"; copy.archivedAt = nil
        for i in copy.versions.indices { copy.versions[i].session = nil; copy.versions[i].fromSession = nil; copy.versions[i].lane = nil }
        copy.interruptedSession = nil; copy.contexts = nil; copy.freshSession = nil
        Store.save(copy); summary.changedLocal.append(copy.id)
        rerun = true   // the copy is a new design: upload it in a follow-up pass
        if theirsNewer { apply(theirs, sha: sha, version: version, plain: plain); summary.changedLocal.append(local.id) }
        _ = remote
    }

    private func pass(key: SymmetricKey) async throws -> Summary {
        var summary = Summary(namesProblem: nil)
        let remote = try await fetchRemote()
        let known = Store.allIDs()
        let ids = known.union(remote.keys).union(state.records.keys).sorted()
        var storageFull = false

        let archived = Set(model?.archivedProjects.map(\.id) ?? [])
        for id in ids {
            if !includeDesigns { break }
            if !includeArchived && archived.contains(id) { continue }   // kept on this Mac only
            if model?.runs[id] != nil { continue }   // Claude is working on it right now
            let rec = state.records[id]
            let r = remote[id]
            let live = r.flatMap { $0.deleted ? nil : $0 }
            let local = readLocal(id, known: known, rec: rec)
            if case .unreadable = local { continue }

            do {
                switch local {
                case .unreadable: continue

                case .missing:
                    if live != nil {
                        if rec != nil { // deleted on this Mac: remove it from the cloud (restorable there for a while)
                            try await SyncAPI.send("DELETE", "api/v1/sync/projects/\(id)").require()
                            state.records[id] = nil
                        } else {        // new from another device
                            let (p, sha, v, plain) = try await download(id, key: key)
                            apply(p, sha: sha, version: v, plain: plain); summary.changedLocal.append(id)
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
                                let (p, sha, v, plain) = try await download(id, key: key)
                                apply(p, sha: sha, version: v, plain: plain); summary.changedLocal.append(id)
                            } else if rec.reseal == true {
                                guard !storageFull, let p = project() else { continue }
                                if rec.plain == collaborates(p) { state.records[id]?.reseal = nil; continue }   // already in the right form
                                if try await upload(p, hash: hash, mtime: mtime, size: size, key: key, ifMatch: rec.remoteSha) == .conflict { rerun = true }
                            } else if rec.mtime != mtime || rec.size != size {
                                state.records[id]?.mtime = mtime; state.records[id]?.size = size
                            }
                        } else {
                            // First time this Mac sees both sides (e.g. iCloud already copied the file): same content = in sync.
                            let (theirs, sha, v, plain) = try await download(id, key: key)
                            if SyncCodec.canonical(theirs).map(SyncCodec.hash) == hash {
                                state.records[id] = SyncRecord(remoteSha: sha, remoteVersion: v, localHash: hash, mtime: mtime, size: size, plain: plain,
                                                               reseal: plain != collaborates(theirs) ? true : nil)
                                if plain != collaborates(theirs) { rerun = true }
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
            } catch let f as SyncCrypto.Failure where f.errorDescription == "unencrypted" {
                summary.refused += 1
            }
        }
        if (state.namesSynced ?? false) != sendNames {
            do { try await syncNames(known: known) } catch { summary.namesProblem = error.localizedDescription }
        }
        state.save()
        do { if includeAssets { try await syncAssets(key: key) } } catch let f as OneAuthAPI.Failure where f.reason == "quota_exceeded" || f.reason == "too_many_assets" {
            summary.namesProblem = summary.namesProblem ?? OneAuthAPI.message(for: f.reason)
        }
        return summary
    }

    // MARK: Assets
    //
    // Each asset of the library is its own cloud item ("asset-<id>"), sealed like a design. Both sides changing is
    // settled by the newer edit: assets are small and nobody edits one on two Macs at once.

    private func unpackAsset(_ blob: Data, id: String, key: SymmetricKey) throws -> AssetWire {
        try JSONDecoder().decode(AssetWire.self, from: try SyncCrypto.open(blob, id: id, key: key))
    }

    /// Uploads one asset. False = not stored this time (too big, or changed meanwhile: the next pass retries).
    private func uploadAsset(_ a: LibraryAsset, canon: Data, hash: String, key: SymmetricKey, ifMatch: String?) async throws -> Bool {
        let rid = a.remoteID
        let plain = assetsReadable
        let blob = plain ? try SyncCrypto.readable(canon) : try SyncCrypto.seal(canon, id: rid, key: key)
        if let max = usage?.maxFile, max > 0, blob.count > max {
            model?.assets.syncIssues[a.id] = "Too big for your plan's sync limit (\(max / 1_000_000) MB per file)."
            return false
        }
        var headers: [String: String] = [:]
        if let ifMatch { headers["If-Match"] = "\"\(ifMatch)\"" } else { headers["If-None-Match"] = "*" }
        let r = try await SyncAPI.send("PUT", "api/v1/sync/projects/\(rid)", body: blob, headers: headers)
        switch r.status {
        case 200, 201:
            model?.assets.syncIssues[a.id] = nil
            state.assets?[rid] = SyncRecord(remoteSha: r.json["sha256"] as? String ?? "", remoteVersion: r.json["version"] as? Int ?? 0,
                                            localHash: hash, mtime: a.updatedAt, size: a.size, plain: plain)
            state.save()
            return true
        case 409, 428: rerun = true; return false
        case 413 where r.reason == nil || r.reason == "file_too_large":
            model?.assets.syncIssues[a.id] = "Too big for the server to accept."
            return false
        default: try r.require(); return false
        }
    }

    private func downloadAsset(_ rid: String, key: SymmetricKey) async throws -> (wire: AssetWire, sha: String, version: Int, plain: Bool)? {
        let r = try await SyncAPI.send("GET", "api/v1/sync/projects/\(rid)")
        try r.require()
        let plain = SyncCrypto.isReadable(r.data)
        if plain, !assetsReadable, state.assets?[rid]?.plain != true { return nil }   // see `download`
        do { return (try unpackAsset(r.data, id: rid, key: key), SyncCodec.hash(r.data), r.version ?? 0, plain) }
        catch let e as SyncCrypto.Failure where e.errorDescription == "wrong_key" {
            needsKey = true
            throw SyncCrypto.Failure(errorDescription: "The sync key on this Mac doesn't match your synced assets. Enter your recovery key in Settings → Accounts.")
        }
    }

    private func syncAssets(key: SymmetricKey) async throws {
        guard let store = model?.assets else { return }
        if state.assets == nil { state.assets = [:] }
        let remote: [String: Remote]
        do { remote = try await fetchRemote(assets: true) }
        catch let f as OneAuthAPI.Failure where f.status == 404 { return }   // an older server
        let local = Dictionary(uniqueKeysWithValues: store.items.map { ($0.remoteID, $0) })
        var storageFull = false

        func take(_ w: AssetWire, _ sha: String, _ version: Int, _ plain: Bool, rid: String) throws {
            try store.apply(w)
            guard let a = store.asset(remoteID: rid), let canon = store.wire(a) else { return }
            state.assets?[rid] = SyncRecord(remoteSha: sha, remoteVersion: version, localHash: SyncCodec.hash(canon),
                                            mtime: a.updatedAt, size: a.size, plain: plain)
            state.save()
        }

        for rid in Set(local.keys).union(remote.keys).union(state.assets?.keys.map { $0 } ?? []).sorted() {
            let rec = state.assets?[rid]
            let live = remote[rid].flatMap { $0.deleted ? nil : $0 }
            do {
                guard let a = local[rid] else {
                    if let live {
                        if rec != nil { try await SyncAPI.send("DELETE", "api/v1/sync/projects/\(rid)").require(); state.assets?[rid] = nil }   // deleted here
                        else if let d = try await downloadAsset(rid, key: key) { try take(d.wire, d.sha, d.version, d.plain, rid: rid) }          // new from another Mac
                    } else { state.assets?[rid] = nil }
                    continue
                }
                if !a.willSync {   // large and not chosen for sync: stays here (a cloud copy from before is removed)
                    if rec != nil {
                        if live != nil { try await SyncAPI.send("DELETE", "api/v1/sync/projects/\(rid)").require() }
                        state.assets?[rid] = nil
                    }
                    continue
                }
                var canon: Data?
                var hash = rec?.localHash ?? ""
                if rec == nil || rec!.mtime != a.updatedAt || rec!.size != a.size {
                    canon = store.wire(a)
                    guard let c = canon else { continue }
                    hash = SyncCodec.hash(c)
                }
                let localChanged = rec.map { $0.localHash != hash } ?? true
                func send(ifMatch: String?) async throws {
                    guard !storageFull else { return }
                    guard let c = canon ?? store.wire(a) else { return }
                    do { _ = try await uploadAsset(a, canon: c, hash: hash, key: key, ifMatch: ifMatch) }
                    catch let f as OneAuthAPI.Failure where f.reason == "quota_exceeded" { storageFull = true; throw f }
                }

                if let live {
                    if let rec {
                        let remoteChanged = rec.remoteSha != live.sha
                        if localChanged && remoteChanged {
                            guard let d = try await downloadAsset(rid, key: key) else { continue }
                            if d.wire.updatedAt > a.updatedAt { try take(d.wire, d.sha, d.version, d.plain, rid: rid) }
                            else { try await send(ifMatch: d.sha) }
                        } else if localChanged { try await send(ifMatch: rec.remoteSha) }
                        else if remoteChanged, let d = try await downloadAsset(rid, key: key) { try take(d.wire, d.sha, d.version, d.plain, rid: rid) }
                        else if (rec.plain == true) != assetsReadable { try await send(ifMatch: rec.remoteSha) }   // not in the chosen form yet: re-upload
                        else if rec.mtime != a.updatedAt || rec.size != a.size { state.assets?[rid]?.mtime = a.updatedAt; state.assets?[rid]?.size = a.size }
                    } else if let d = try await downloadAsset(rid, key: key) {   // both sides have it, never synced here
                        if d.wire.updatedAt > a.updatedAt { try take(d.wire, d.sha, d.version, d.plain, rid: rid) }
                        else if SyncCodec.hash(canon ?? store.wire(a) ?? Data()) == d.sha || d.wire.updatedAt == a.updatedAt {
                            state.assets?[rid] = SyncRecord(remoteSha: d.sha, remoteVersion: d.version, localHash: hash, mtime: a.updatedAt, size: a.size, plain: d.plain)
                        } else { try await send(ifMatch: d.sha) }
                    }
                } else if let r = remote[rid], r.deleted {
                    if rec != nil && !localChanged { store.drop(a.id); state.assets?[rid] = nil }   // deleted on another Mac
                    else {
                        try await SyncAPI.send("POST", "api/v1/sync/projects/\(rid)/restore").require()
                        try await send(ifMatch: r.sha)
                    }
                } else {
                    if rec != nil && !localChanged { continue }
                    state.assets?[rid] = nil
                    try await send(ifMatch: nil)
                }
            } catch let f as OneAuthAPI.Failure where f.reason == "too_many_assets" || f.reason == "quota_exceeded" {
                error = f.reason == "too_many_assets" ? "The cloud holds at most 500 assets." : OneAuthAPI.message(for: "quota_exceeded")
            }
        }
        state.save()
    }
}

// MARK: - Settings

struct SyncSettingsSection: View {
    @State private var sync = SyncEngine.shared
    @State private var account = OneAuthAccount.shared
    @State private var recoveryInput = ""
    @State private var confirmDelete = false
    @State private var confirmDecrypt = false
    @State private var unlocking = false

    var body: some View {
        Group {
            Section("Sync") {
                Toggle(isOn: Binding(get: { sync.enabled }, set: { on in
                    if on { Task { await sync.turnOn() } }
                    else if sync.confirmLeaving("Turn off cloud sync?", button: "Turn Off") { sync.turnOff() }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cloud sync")
                        Text("Encrypted end to end, except designs you collaborate on").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                }
                .disabled(!account.isSignedIn)

                if !account.isSignedIn {
                    Text("Sign in with One-Auth to turn on sync.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                } else if sync.enabled {
                    if sync.needsKey { unlock } else { statusRows }
                }
                if let e = sync.error { Text(e).font(.system(size: 11.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                if let n = sync.notice { Text(n).font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            }
            if account.isSignedIn && sync.enabled && !sync.needsKey {
                Section("What to sync") { whatToSync }
                Section("Devices") { deviceRows }
                Section("Privacy") { privacyRows }
                Section { actionRows }
            }
        }
        .sheet(isPresented: $sync.showRecovery) { RecoveryKeySheet() }
        .confirmationDialog("Delete all synced designs from One-Auth?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete from the Cloud", role: .destructive) { Task { await sync.deleteCloudData() } }
        } message: {
            Text("This removes every synced design and its history from the server. Designs on your Macs stay. Sync keeps running unless you turn it off.")
        }
    }

    @ViewBuilder private var statusRows: some View {
        LabeledContent("Status") {
            HStack(spacing: 6) {
                if sync.syncing { ProgressView().controlSize(.small); Text("Syncing…") }
                else if sync.paused { Text("Paused") }
                else if let d = sync.lastSync { Text("Last synced \(d.formatted(.relative(presentation: .named)))") }
                else { Text("Not synced yet") }
                Button { sync.paused.toggle() } label: {
                    Label(sync.paused ? "Resume" : "Pause", systemImage: sync.paused ? "play.fill" : "pause.fill")
                }
                .controlSize(.small)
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
    }

    /// Designs and assets, assets only, or designs only.
    private enum Scope: String, CaseIterable { case both = "Designs and assets", assets = "Assets only", designs = "Designs only" }
    private var scope: Binding<Scope> {
        Binding(get: { sync.includeDesigns ? (sync.includeAssets ? .both : .designs) : .assets },
                set: { sync.includeDesigns = $0 != .assets; sync.includeAssets = $0 != .designs })
    }

    @ViewBuilder private var whatToSync: some View {
        Picker("Sync", selection: scope) {
            ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        Text(scope.wrappedValue == .assets ? "Your fonts, images and snippets sync. Designs stay on this Mac."
             : scope.wrappedValue == .designs ? "Pages, versions and chats sync. The asset library stays on this Mac."
             : "Designs (pages, versions, chats) and the asset library sync. Large assets are chosen one by one.")
            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if sync.includeDesigns {
            Toggle(isOn: Binding(get: { sync.includeArchived }, set: { sync.includeArchived = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include archived designs")
                    Text("Off: designs in the Archive stay on this Mac.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var deviceRows: some View {
        ForEach(sync.devices) { d in
            LabeledContent {
                if d.isThis { Text("This Mac").foregroundStyle(.secondary) }
                else {
                    Button("Remove") { Task { await sync.removeDevice(d.id) } }.controlSize(.small)
                        .help("Stop counting this Mac as syncing")
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name)
                    if let s = d.seen { Text("Seen \(s.formatted(.relative(presentation: .named)))").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                }
            }
        }
        Toggle(isOn: Binding(get: { sync.deleteOnLeave }, set: { sync.deleteOnLeave = $0 })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Delete from the cloud when the last device leaves")
                Text("Turning off sync or signing out on the last syncing Mac removes the cloud copy. Designs on your Macs stay.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await sync.loadDevices() }
    }

    @ViewBuilder private var privacyRows: some View {
        Toggle(isOn: Binding(get: { !sync.encrypt }, set: { on in
            if on { confirmDecrypt = true } else { sync.encrypt = true }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Collaborate on new designs")
                Text("Off: new designs are encrypted. You can switch single designs on or off below.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Collaborate on new designs?", isPresented: $confirmDecrypt, titleVisibility: .visible) {
            Button("Collaborate") { sync.encrypt = false }
        } message: {
            Text("Designs set to collaborate are readable by One-Auth, including their chats, so people can comment and edit on one-auth.net.")
        }
        if sync.encrypt {
            Toggle(isOn: Binding(get: { sync.shareNames }, set: { sync.shareNames = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show names of encrypted designs on one-auth.net")
                    Text("Sends each title unencrypted so the website can list it.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
        Toggle(isOn: Binding(get: { sync.assetsReadable }, set: { sync.assetsReadable = $0 })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Keep assets readable")
                Text("Off: assets are encrypted. On: One-Auth can read them, so collaborators see them.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        RemotePromptsToggle()
        if let designs = sync.model?.projects, !designs.isEmpty {
            DisclosureGroup("Designs (\(sync.collabSummary == "None" ? "all encrypted" : sync.collabSummary + " collaborating"))") {
                ForEach(designs) { p in
                    Toggle(isOn: Binding(get: { sync.collaborates(p) }, set: { sync.model?.setCollab(p.id, $0) })) {
                        HStack(spacing: 8) {
                            Image(systemName: sync.collaborates(p) ? "person.2.fill" : "lock.fill")
                                .font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 20)
                            Text(p.name).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        Text("Collaborating designs sync readable and show comments and live pointers from others. Everything else is encrypted end to end.")
            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var actionRows: some View {
        HStack {
            Button { Task { await sync.syncNow() } } label: { Label("Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(sync.syncing || sync.paused)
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

#if DEBUG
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
#endif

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
/// Clicking it shows the details; a problem adds a warning triangle.
struct SyncStatusLine: View {
    @State private var sync = SyncEngine.shared
    @State private var account = OneAuthAccount.shared
    @State private var showInfo = false
    @State private var hover = false

    private var problem: Bool { sync.problemMessage != nil }
    /// Layout checks (`DESIGN_STUDIO_DEMO_SYNC=1`) show the line without a real account.
    private static let demo = ProcessInfo.processInfo.environment["DESIGN_STUDIO_DEMO_SYNC"] != nil

    var body: some View {
        if (sync.enabled && account.isSignedIn) || Self.demo {
            TimelineView(.periodic(from: .now, by: 30)) { _ in   // keeps "2 min ago" fresh
                Button { showInfo.toggle() } label: {
                    HStack(spacing: 5) {
                        if problem { Image(systemName: "exclamationmark.triangle.fill") }
                        else if sync.paused { Image(systemName: "pause.fill").font(.system(size: 8)) }
                        else if sync.syncing { ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 10, height: 10) }
                        Text(text)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(problem ? Color.orange : hover ? Color.primary : Color.secondary.opacity(0.8))
                .onHover { hover = $0 }
                .help("Show sync status")
                .popover(isPresented: $showInfo, arrowEdge: .top) { SyncInfoPopover { showInfo = false } }
                .font(.system(size: 10.5))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 6).padding(.top, 3).padding(.bottom, 5)
            }
        }
    }

    private var text: String {
        if problem { return sync.needsKey ? "Sync needs your recovery key" : "Sync problem" }
        if sync.paused { return "Sync paused" }
        if sync.syncing { return "Syncing…" }
        return sync.lastSync.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Sync on"
    }
}

/// How sync is doing: last run, storage, encryption, and any problem, with a way to run it again.
struct SyncInfoPopover: View {
    var close: () -> Void
    @State private var sync = SyncEngine.shared

    var body: some View {
        let problem = sync.problemMessage
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(problem != nil ? "Sync problem" : sync.paused ? "Sync paused" : sync.syncing ? "Syncing…" : "Sync on",
                      systemImage: problem != nil ? "exclamationmark.triangle.fill" : sync.paused ? "pause.circle.fill"
                          : sync.syncing ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(problem != nil ? Color.orange : Color.primary)
                Spacer()
                if let u = sync.usage { PlanBadge(tier: u.tier) }
            }
            if let message = problem ?? sync.notice {
                Text(message)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) {
                row("Last synced", sync.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
                if let u = sync.usage { row("Designs in cloud", "\(u.projects)") }
                row("Collaborating", sync.collabSummary)
                if let u = sync.usage {
                    row("Storage", "\(SyncSettingsSection.size(u.used)) of \(SyncSettingsSection.size(u.limit))")
                    ProgressView(value: Double(min(u.used, u.limit)), total: Double(max(u.limit, 1)))
                }
            }
            HStack {
                if sync.paused {
                    Button { sync.paused = false } label: { Label("Resume", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button { Task { await sync.syncNow() } } label: { Label(problem != nil ? "Try Again" : "Sync Now", systemImage: "arrow.triangle.2.circlepath") }
                        .buttonStyle(.borderedProminent)   // solid accent with white text: readable on the dark popover
                        .disabled(sync.syncing)
                    Button { sync.paused = true } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(.bordered).tint(.primary)
                }
                SettingsLink { Text("Settings…") }
                    .buttonStyle(.bordered).tint(.primary)   // outlined, in the normal text colour
                    .simultaneousGesture(TapGesture().onEnded { UserDefaults.standard.set("Accounts", forKey: "settingsPane"); close() })
            }
            .frame(maxWidth: .infinity)
        }
        .padding(14)
        .frame(width: 290)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
        .font(.system(size: 12))
    }
}
