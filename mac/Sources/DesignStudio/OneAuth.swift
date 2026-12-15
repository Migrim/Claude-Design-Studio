import SwiftUI
import AppKit
import Security

// MARK: - Configuration

/// One-Auth settings, baked into Info.plist by build.sh from mac/oneauth.env
/// (environment variables override them, for development).
enum OneAuthConfig {
    private static func value(_ plistKey: String, env: String) -> String? {
        if let v = ProcessInfo.processInfo.environment[env], !v.isEmpty { return v }
        if let v = Bundle.main.object(forInfoDictionaryKey: plistKey) as? String, !v.isEmpty { return v }
        return nil
    }
    static var baseURL: URL { URL(string: value("OneAuthBaseURL", env: "ONEAUTH_BASE_URL") ?? "https://one-auth.net")! }
    /// Public app identifier (not a secret): it ships in the app, can't create or change licences and is revocable server-side.
    static var apiKey: String? { value("OneAuthAPIKey", env: "ONEAUTH_API_KEY") }
    static var product: String? { value("OneAuthProduct", env: "ONEAUTH_PRODUCT") }
    static var dashboardURL: URL { baseURL.appendingPathComponent("dashboard") }
}

// MARK: - Keychain (account token)

enum OneAuthKeychain {
    private static let service = "local.designstudio.one-auth"
    private static let account = "account_token"

    static func read() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func save(_ token: String) {
        delete()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(token.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                                kSecAttrLabel as String: "Design Studio – One-Auth account"]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Device info (shown to the account owner under Dashboard → Apps)

enum DeviceInfo {
    static var fields: [String: String] {
        var d: [String: String] = ["hostname": String(hostname.prefix(100)), "os": os, "app_version": appVersion]
        if let m = macAddress { d["mac"] = m }
        return d
    }

    static var hostname: String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    static var os: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "dev"
        return (info?["CFBundleVersion"] as? String).map { "\(v) (\($0))" } ?? v
    }

    /// The hardware address of en0, as aa:bb:cc:dd:ee:ff.
    static let macAddress: String? = {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: p.pointee.ifa_name) == "en0" else { continue }
            let raw = UnsafeRawPointer(addr)
            let sdl = raw.assumingMemoryBound(to: sockaddr_dl.self).pointee
            guard sdl.sdl_alen == 6, let offset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) else { continue }
            let bytes = raw + offset + Int(sdl.sdl_nlen)
            return (0..<6).map { String(format: "%02x", bytes.load(fromByteOffset: $0, as: UInt8.self)) }.joined(separator: ":")
        }
        return nil
    }()
}

// MARK: - API

enum OneAuthAPI {
    struct Failure: LocalizedError {
        var reason: String
        var status: Int
        var errorDescription: String? { OneAuthAPI.message(for: reason) }
    }

    /// Response of the sign-in and refresh calls (lenient: every field is optional).
    struct Reply {
        var status: Int
        var json: [String: Any]
        var valid: Bool { json["valid"] as? Bool ?? false }
        var reason: String? { json["reason"] as? String ?? json["error"] as? String }
        var token: String? { json["account_token"] as? String }
        var user: [String: Any]? { json["user"] as? [String: Any] }
        var expiresAt: String? { json["expires_at"] as? String ?? (json["license"] as? [String: Any])?["expires_at"] as? String }
    }

    static func message(for reason: String) -> String {
        switch reason {
        case "access_denied": "The sign-in was declined in the browser."
        case "expired_token": "The sign-in code expired. Please try again."
        case "no_license": "This account has no Design Studio license."
        case "expired": "The Design Studio license on this account has expired."
        case "revoked": "The Design Studio license on this account was revoked."
        case "suspended": "This account is suspended."
        case "invalid_token": "Your session ended (signed out from the dashboard, password changed, or 90 days unused). Please sign in again."
        case "unauthorized": "Please update the app."
        case "rate_limited": "Too many attempts, try again in a few minutes."
        case "not_configured": "One-Auth isn't configured in this build (missing API key or product). See mac/oneauth.env."
        case "network": "Couldn't reach One-Auth. Check your connection."
        case "signed_out": "Sign in with One-Auth to sync."
        case "quota_exceeded": "Your cloud storage is full. Delete old designs from the cloud (Settings → Accounts) or upgrade."
        case "file_too_large": "A design is too large to sync."
        case "server_full": "The sync server is full right now. Try again later."
        case "wrong_product": "This account token isn't for Design Studio. Please sign in again."
        case let r where r.hasPrefix("http_5"): "One-Auth is down right now. Try again later."
        default: "One-Auth returned an error (\(reason))."
        }
    }

    private static func request(_ path: String, method: String = "POST", body: [String: Any]? = nil,
                                query: [String: String] = [:], token: String? = nil) async throws -> Reply {
        guard let key = OneAuthConfig.apiKey else { throw Failure(reason: "not_configured", status: 0) }
        var comps = URLComponents(url: OneAuthConfig.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue(key, forHTTPHeaderField: "X-License-Api-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) } catch { throw Failure(reason: "network", status: 0) }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return Reply(status: status, json: json)
    }

    struct DeviceStart {
        var deviceCode: String
        var userCode: String
        var verificationURL: URL
        var interval: TimeInterval
        var expiresIn: TimeInterval
    }

    static func startDevice() async throws -> DeviceStart {
        guard let product = OneAuthConfig.product else { throw Failure(reason: "not_configured", status: 0) }
        let r = try await request("api/v1/licenses/device/start", body: ["product": product])
        guard let code = r.json["device_code"] as? String, let user = r.json["user_code"] as? String,
              let uri = (r.json["verification_uri_complete"] as? String).flatMap(URL.init(string:)) else {
            throw Failure(reason: r.reason ?? "http_\(r.status)", status: r.status)
        }
        return DeviceStart(deviceCode: code, userCode: user, verificationURL: uri,
                           interval: (r.json["interval"] as? Double) ?? 5, expiresIn: (r.json["expires_in"] as? Double) ?? 600)
    }

    static func pollToken(_ deviceCode: String) async throws -> Reply {
        try await request("api/v1/licenses/device/token", body: ["device_code": deviceCode, "device": DeviceInfo.fields])
    }

    static func me(token: String, avatarVersion: String?) async throws -> Reply {
        var q = DeviceInfo.fields
        if let avatarVersion { q["avatar_version"] = avatarVersion }
        return try await request("api/v1/account/me", method: "GET", query: q, token: token)
    }
}

// MARK: - Account state

/// The signed-in One-Auth account: the token lives in the Keychain, the profile is cached for offline display.
@MainActor
@Observable
final class OneAuthAccount {
    static let shared = OneAuthAccount()

    struct User: Codable, Equatable {
        var id: Int
        var email: String
        var fullName: String
        var company: String
        var avatar: Data?          // PNG
        var avatarVersion: String?

        var displayName: String { fullName.isEmpty ? email : fullName }
        var initials: String {
            let parts = displayName.split(whereSeparator: { $0 == " " || $0 == "@" || $0 == "." }).prefix(2)
            return parts.compactMap { $0.first.map(String.init) }.joined().uppercased()
        }
    }

    /// A browser sign-in in progress.
    struct Pending: Equatable {
        var userCode: String
        var url: URL
        var expiresAt: Date
    }

    private(set) var user: User? { didSet { saveUser() } }
    /// License state from the last sign-in/refresh (nil = not checked yet).
    private(set) var licenseValid: Bool?
    private(set) var licenseReason: String?
    private(set) var licenseExpires: String?

    var showingSignIn = false
    /// The sign-in was started from Settings, so its sheet belongs to that window.
    private(set) var signInFromSettings = false
    private(set) var pending: Pending?
    private(set) var signInError: String?
    private(set) var refreshing = false

    var isSignedIn: Bool { user != nil }

    private var signInTask: Task<Void, Never>?
    private var refreshLoop: Task<Void, Never>?
    private static let userKey = "oneAuthUser"

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.userKey), let u = try? JSONDecoder().decode(User.self, from: d),
           OneAuthKeychain.read() != nil {
            user = u
        }
    }

    // MARK: Sign in (device flow)

    func signIn(fromSettings: Bool = false) {
        signInFromSettings = fromSettings
        signInTask?.cancel()
        signInError = nil; pending = nil; showingSignIn = true
        signInTask = Task { [weak self] in
            guard let self else { return }
            do {
                let start = try await OneAuthAPI.startDevice()
                let deadline = Date().addingTimeInterval(start.expiresIn)
                pending = Pending(userCode: start.userCode, url: start.verificationURL, expiresAt: deadline)
                NSWorkspace.shared.open(start.verificationURL)
                var interval = max(start.interval, 2)
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(interval))
                    guard Date() < deadline else { throw OneAuthAPI.Failure(reason: "expired_token", status: 0) }
                    let r = try await OneAuthAPI.pollToken(start.deviceCode)
                    if r.status == 428 || r.reason == "authorization_pending" { continue }
                    if r.reason == "slow_down" { interval += 5; continue }
                    if r.status == 429 { interval += 5; continue }
                    if let token = r.token {
                        OneAuthKeychain.save(token)
                        apply(r)
                        pending = nil; showingSignIn = false
                        startRefreshLoop()
                        return
                    }
                    throw OneAuthAPI.Failure(reason: r.reason ?? "http_\(r.status)", status: r.status)
                }
            } catch is CancellationError {
            } catch {
                pending = nil
                signInError = error.localizedDescription
            }
        }
    }

    func cancelSignIn() {
        signInTask?.cancel(); signInTask = nil
        pending = nil; signInError = nil; showingSignIn = false
    }

    func reopenBrowser() { if let u = pending?.url { NSWorkspace.shared.open(u) } }

    func signOut() {
        refreshLoop?.cancel(); refreshLoop = nil
        OneAuthKeychain.delete()
        user = nil; licenseValid = nil; licenseReason = nil; licenseExpires = nil
    }

    // MARK: Refresh

    /// Call on launch: refreshes now, then every 6 hours while the app runs.
    func start() {
        guard OneAuthKeychain.read() != nil else { if user != nil { user = nil }; return }
        startRefreshLoop()
    }

    private func startRefreshLoop() {
        refreshLoop?.cancel()
        refreshLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func refresh() async {
        guard let token = OneAuthKeychain.read() else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let r = try await OneAuthAPI.me(token: token, avatarVersion: user?.avatarVersion)
            if r.reason == "invalid_token" || r.status == 401 && r.reason != "unauthorized" {
                signOut()
                signInError = OneAuthAPI.message(for: "invalid_token")
                return
            }
            if r.status == 429 { return }
            if r.reason == "unauthorized" {   // the app's API key was revoked
                licenseValid = false; licenseReason = "unauthorized"
                return
            }
            apply(r)
        } catch {
            // Offline or not configured: keep showing the cached account.
        }
    }

    // MARK: Parsing

    private func apply(_ r: OneAuthAPI.Reply) {
        if let token = r.token { OneAuthKeychain.save(token) }   // a renewed token, if the server sends one
        licenseValid = r.valid
        licenseReason = r.valid ? nil : r.reason
        licenseExpires = r.expiresAt
        guard let u = r.user else { return }
        let id = (u["id"] as? Int) ?? Int(u["id"] as? String ?? "") ?? user?.id ?? 0
        var avatar = user?.id == id ? user?.avatar : nil
        if u.keys.contains("avatar") {
            if let s = u["avatar"] as? String, let comma = s.firstIndex(of: ",") {
                avatar = Data(base64Encoded: String(s[s.index(after: comma)...]))
            } else {
                avatar = nil   // explicitly null: no picture
            }
        }
        let version = (u["avatar_version"] ?? r.json["avatar_version"]).map { "\($0)" }
        user = User(id: id, email: u["email"] as? String ?? "", fullName: u["full_name"] as? String ?? "",
                    company: u["company"] as? String ?? "", avatar: avatar, avatarVersion: version ?? user?.avatarVersion)
    }

    private func saveUser() {
        if let user, let d = try? JSONEncoder().encode(user) { UserDefaults.standard.set(d, forKey: Self.userKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.userKey) }
    }
}

// MARK: - Views

/// Round account picture (or initials).
/// The Mac user's own picture, or their initials: shown in place of a One-Auth account when working without one.
struct LocalAvatar: View {
    var size: CGFloat = 26
    var body: some View {
        Group {
            if let img = UserProfile.picture {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Color.appAccent.opacity(0.9), Color.appAccent.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(String(UserProfile.name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased())
                        .font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(Color.onAccent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
    }
}

struct AccountAvatar: View {
    var user: OneAuthAccount.User?
    var size: CGFloat = 26

    var body: some View {
        Group {
            if let d = user?.avatar, let img = NSImage(data: d) {
                Image(nsImage: img).resizable().scaledToFill()
            } else if let user {
                ZStack {
                    LinearGradient(colors: [Color.appAccent.opacity(0.9), Color.appAccent.opacity(0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(user.initials).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
                }
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
    }
}

/// Bottom of the sidebar: the One-Auth account (or a sign-in button) and a settings button.
struct SidebarFooter: View {
    @State private var account = OneAuthAccount.shared
    @Environment(AppModel.self) private var model
    @State private var hover = false
    @State private var showAccount = false
    @AppStorage("useWithoutOneAuth") private var withoutOneAuth = false

    var body: some View {
        HStack(spacing: 9) {
            if let user = account.user {
                Button { showAccount.toggle() } label: {
                    HStack(spacing: 9) {
                        AccountAvatar(user: user, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(user.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1).truncationMode(.tail)
                            if account.licenseValid == false {
                                Label(OneAuthAPI.message(for: account.licenseReason ?? "no_license"), systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10.5)).foregroundStyle(.orange)
                                    .lineLimit(1).truncationMode(.tail)
                            } else if !user.company.isEmpty {
                                Text(user.company).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(user.email)
                .popover(isPresented: $showAccount, arrowEdge: .top) {
                    AccountPopover(user: user, licenseLine: licenseLine) { showAccount = false }
                }
            } else if withoutOneAuth {
                Button { showAccount.toggle() } label: {
                    HStack(spacing: 9) {
                        LocalAvatar(size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(UserProfile.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
                            Text(UserProfile.macName).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAccount, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Working without One-Auth").font(.system(size: 13, weight: .semibold))
                        Text("Your designs stay on this Mac. Sign in to sync them between Macs.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Sign in with One-Auth") { showAccount = false; account.signIn() }.buttonStyle(.borderedProminent)
                    }
                    .padding(14).frame(width: 250)
                }
            } else {
                Button { account.signIn() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "person.crop.circle.badge.checkmark").font(.system(size: 16))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Sign in").font(.system(size: 12.5, weight: .semibold))
                            Text("with One-Auth").font(.system(size: 10.5)).opacity(0.8)
                        }
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.appAccent.opacity(0.14)))
                    .foregroundStyle(Color.appAccent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Sign in")
            }

            Spacer(minLength: 4)

            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(hover ? 0.08 : 0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .onHover { hover = $0 }
            .help("Settings (⌘,)")
        }
        .padding(.horizontal, 12)
        .frame(height: FooterBar.height)
        .overlay(alignment: .top) { Divider() }
        .sheet(isPresented: Binding(get: { account.showingSignIn && !account.signInFromSettings && !model.showWelcome }, set: { if !$0 && !model.showWelcome { account.cancelSignIn() } })) {
            OneAuthSignInSheet()
        }
    }

    private var licenseLine: String { account.licenseLine }
}

extension OneAuthAccount {
    var licenseLine: String {
        let account = self
        return switch account.licenseValid {
        case true?: account.licenseExpires.map { "License valid until \($0.prefix(10))" } ?? "License active"
        case false?: OneAuthAPI.message(for: account.licenseReason ?? "no_license")
        case nil: "License not checked yet"
        }
    }
}

/// Account details shown when clicking the account in the sidebar.
struct AccountPopover: View {
    var user: OneAuthAccount.User
    var licenseLine: String
    var close: () -> Void
    @State private var account = OneAuthAccount.shared
    @State private var sync = SyncEngine.shared

    private var syncProblem: Bool { sync.problemMessage != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AccountAvatar(user: user, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(user.displayName).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    Text(user.email).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            if account.licenseValid == false {
                Label(licenseLine, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange)
            }
            if sync.enabled { syncCard }
            Divider()
            VStack(spacing: 1) {
                SettingsLink { PopoverRowLabel(title: "Account Settings…", icon: "gearshape") }
                    .buttonStyle(.plain)
                    .simultaneousGesture(TapGesture().onEnded { UserDefaults.standard.set("Accounts", forKey: "settingsPane"); close() })
                if sync.enabled {
                    PopoverRow(title: sync.paused ? "Sync Paused" : "Sync Now", icon: sync.paused ? "pause.fill" : "arrow.triangle.2.circlepath", busy: sync.syncing) {
                        Task { await account.refresh(); await sync.syncNow() }
                    }
                    .disabled(sync.syncing || sync.paused)
                } else {
                    PopoverRow(title: "Refresh Account", icon: "arrow.clockwise", busy: account.refreshing) {
                        Task { await account.refresh() }
                    }
                }
                PopoverRow(title: "Manage on the Web", icon: "arrow.up.right.square") {
                    NSWorkspace.shared.open(OneAuthConfig.dashboardURL); close()
                }
                Divider().padding(.vertical, 4)
                PopoverRow(title: "Sign Out", icon: "rectangle.portrait.and.arrow.right", destructive: true) {
                    close(); Task { await SyncEngine.shared.signOutAccount() }
                }
            }
        }
        .padding(12)
        .frame(width: 270)
    }

    /// Plan and last sync (storage is shown in the sync popover).
    private var syncCard: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                if let u = sync.usage { PlanBadge(tier: u.tier) }
                if syncProblem {
                    Label("Sync problem", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5)).foregroundStyle(Color.orange).lineLimit(1)
                } else {
                    Text(sync.syncing ? "Syncing…"
                         : sync.lastSync.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Sync on")
                        .font(.system(size: 11.5)).foregroundStyle(Color.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            if let m = sync.problemMessage {
                Text(m).font(.system(size: 11)).foregroundStyle(Color.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8)   // lines up with the rows below
    }
}

/// A menu-style row: icon and title, highlighted on hover.
private struct PopoverRowLabel: View {
    var title: String
    var icon: String
    var busy = false
    var destructive = false
    @State private var hover = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 12.5)).frame(width: 16)
                .foregroundStyle(destructive ? Color.red : Color.secondary)
            Text(title).font(.system(size: 13)).foregroundStyle(destructive ? Color.red : Color.primary)
            Spacer(minLength: 0)
            if busy { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

private struct PopoverRow: View {
    var title: String
    var icon: String
    var busy = false
    var destructive = false
    var action: () -> Void

    var body: some View {
        Button(action: action) { PopoverRowLabel(title: title, icon: icon, busy: busy, destructive: destructive) }
            .buttonStyle(.plain)
    }
}

/// Browser sign-in: shows the code to compare, waits for approval.
struct OneAuthSignInSheet: View {
    @State private var account = OneAuthAccount.shared

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 34)).foregroundStyle(Color.appAccent)
            Text("Sign in with One-Auth").font(.system(size: 16, weight: .semibold))

            if let error = account.signInError {
                Text(error).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { account.cancelSignIn() }.keyboardShortcut(.cancelAction)
                    Button("Try Again") { account.signIn(fromSettings: account.signInFromSettings) }.keyboardShortcut(.defaultAction)
                }
            } else if let p = account.pending {
                Text("Approve the sign-in in your browser. Check that it shows this code:")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Text(p.userCode)
                    .font(.system(size: 26, weight: .semibold, design: .monospaced))
                    .tracking(2)
                    .textSelection(.enabled)
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for approval…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Cancel") { account.cancelSignIn() }.keyboardShortcut(.cancelAction)
                    Button("Open Browser Again") { account.reopenBrowser() }
                }
            } else {
                ProgressView().controlSize(.small)
                Text("Contacting One-Auth…").font(.system(size: 12)).foregroundStyle(.secondary)
                Button("Cancel") { account.cancelSignIn() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(28)
        .frame(width: 360)
    }
}

/// Bottom bars share one height so their top dividers line up across columns (sidebar, comments panel).
enum FooterBar { static let height: CGFloat = 54 }
