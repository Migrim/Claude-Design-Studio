import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - GitHub connection (personal access token in the Keychain)

enum GitHubAuth {
    private static let service = "local.designstudio.github"
    private static let account = "token"

    private static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private static func write(_ value: String, _ account: String) {
        remove(account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                                kSecAttrLabel as String: "Design Studio – GitHub"]
        SecItemAdd(q as CFDictionary, nil)
    }

    private static func remove(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }

    static var token: String? { read(account) }
    /// GitHub App tokens can expire (8 hours); the refresh token gets a new one without signing in again.
    static var refreshToken: String? { read("refresh") }

    static func save(_ token: String, refresh: String? = nil) {
        write(token, account)
        if let refresh { write(refresh, "refresh") } else { remove("refresh") }
    }

    static func delete() { remove(account); remove("refresh") }

    /// Extra `git` arguments that authenticate an https clone from github.com (nothing is written to the repo's config).
    static func gitAuthArgs(for url: String) -> [String] {
        guard let t = token, url.contains("github.com"), url.hasPrefix("https://") else { return [] }
        let basic = Data("x-access-token:\(t)".utf8).base64EncodedString()
        return ["-c", "http.https://github.com/.extraheader=AUTHORIZATION: basic \(basic)"]
    }
}

/// "Sign in with GitHub" through the Design Studio GitHub App (device flow: no secret, no callback server).
enum GitHubDeviceFlow {
    static let clientID = "Iv23li2o0YioUX0HjnY4"
    /// Where people install the app on their repos (set the slug once the app's public page is known).
    static let installURL = URL(string: "https://github.com/apps/\(Bundle.main.object(forInfoDictionaryKey: "GitHubAppSlug") as? String ?? "claude-design-studio")/installations/new")!

    struct Code: Decodable {
        var device_code: String
        var user_code: String
        var verification_uri: String
        var expires_in: Int
        var interval: Int
    }

    private static func post(_ url: String, _ form: [String: String]) async throws -> [String: Any] {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("DesignStudio", forHTTPHeaderField: "User-Agent")
        r.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.value)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: r)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Step 1: get a one-time code for the user to enter on github.com.
    static func start() async throws -> Code {
        let j = try await post("https://github.com/login/device/code", ["client_id": clientID])
        guard let d = try? JSONSerialization.data(withJSONObject: j), let c = try? JSONDecoder().decode(Code.self, from: d) else {
            throw ClaudeError(message: (j["error_description"] as? String) ?? "GitHub didn't return a sign-in code. Check that Device Flow is enabled for the app.")
        }
        return c
    }

    /// A new access token from a refresh token (nil when GitHub refuses it: the person has to sign in again).
    static func refresh(_ refreshToken: String) async -> (access: String, refresh: String?)? {
        guard let j = try? await post("https://github.com/login/oauth/access_token",
                                      ["client_id": clientID, "grant_type": "refresh_token", "refresh_token": refreshToken]),
              let t = j["access_token"] as? String else { return nil }
        return (t, j["refresh_token"] as? String ?? refreshToken)
    }

    /// Step 2: wait until the user approves, then return the access token.
    static func waitForToken(_ c: Code) async throws -> (access: String, refresh: String?) {
        var interval = max(c.interval, 5)
        let deadline = Date().addingTimeInterval(TimeInterval(c.expires_in))
        while Date() < deadline {
            try await Task.sleep(for: .seconds(interval))
            let j = try await post("https://github.com/login/oauth/access_token",
                                   ["client_id": clientID, "device_code": c.device_code,
                                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
            if let t = j["access_token"] as? String { return (t, j["refresh_token"] as? String) }
            switch j["error"] as? String {
            case "authorization_pending": continue
            case "slow_down": interval += 5
            case "access_denied": throw ClaudeError(message: "Sign-in was cancelled on GitHub.")
            case "expired_token": throw ClaudeError(message: "The code expired. Try again.")
            default: throw ClaudeError(message: (j["error_description"] as? String) ?? "GitHub sign-in failed.")
            }
        }
        throw ClaudeError(message: "The code expired. Try again.")
    }
}

struct GitHubRepo: Decodable, Identifiable, Hashable {
    var id: Int
    var full_name: String
    var `private`: Bool
    var description: String?
    var updated_at: String?
    var language: String?
}

/// GitHub no longer accepts the saved token (expired, revoked or the app was removed).
struct GitHubAuthError: LocalizedError {
    var errorDescription: String? { "Your GitHub sign-in has expired. Sign in again." }
}

enum GitHubAPI {
    static func request(_ path: String, token: String) async throws -> Data {
        var r = URLRequest(url: URL(string: "https://api.github.com" + path)!)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("DesignStudio", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw GitHubAuthError() }
        guard code == 200 else {
            throw ClaudeError(message: code == 401 ? "GitHub rejected the token. Check that it is valid and not expired."
                                                   : "GitHub returned an error (\(code)).")
        }
        return data
    }

    /// The login the token belongs to.
    struct User: Decodable { var login: String; var avatar_url: String?; var name: String? }

    static func user(token: String) async throws -> User {
        try JSONDecoder().decode(User.self, from: try await request("/user", token: token))
    }

    static func login(token: String) async throws -> String { try await user(token: token).login }

    /// Repos the token can read, most recently updated first (up to 300).
    static func repos(token: String) async throws -> [GitHubRepo] {
        var all: [GitHubRepo] = []
        for page in 1...3 {
            let d = try await request("/user/repos?per_page=100&sort=updated&affiliation=owner,collaborator,organization_member&page=\(page)", token: token)
            let batch = try JSONDecoder().decode([GitHubRepo].self, from: d)
            all += batch
            if batch.count < 100 { break }
        }
        return all
    }
}

// MARK: - Importing a codebase: copy or clone, then strip what a designer doesn't need

enum CodebaseImporter {
    struct Result { var dir: URL; var kept: Int; var removed: Int; var bytes: Int64 }

    /// Where imported codebases live: one folder per design, kept so later edits can read the code again.
    static let root: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Design Studio/Codebases")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// Short label for a source: "owner/repo" or the folder name.
    static func label(_ source: String) -> String {
        if source.hasPrefix("/") || source.hasPrefix("~") { return (source as NSString).lastPathComponent }
        return source.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "github.com/", with: "")
            .replacingOccurrences(of: ".git", with: "")
    }

    /// Clones (GitHub/git) or copies (local folder) the source into this design's folder and prunes it.
    static func importSource(_ source: String, designID: String, progress: @escaping @Sendable (String) -> Void) throws -> Result {
        let fm = FileManager.default
        let dest = root.appendingPathComponent(designID)
        try? fm.removeItem(at: dest)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)

        let expanded = (source as NSString).expandingTildeInPath
        let codeDir: URL
        if expanded.hasPrefix("/") {
            progress("Copying \(label(source))")
            let src = URL(fileURLWithPath: expanded)
            codeDir = dest.appendingPathComponent(src.lastPathComponent)
            try copyFiltered(from: src, to: codeDir)
        } else {
            progress("Cloning \(label(source))")
            codeDir = try RepoFetcher.fetch(source, into: dest)
        }
        progress("Removing files a design doesn't need")
        var r = prune(codeDir)
        r.dir = codeDir
        return r
    }

    // What gets removed.
    static let junkDirs: Set<String> = [
        ".git", ".github", ".gitlab", ".husky", ".idea", ".vscode", ".fleet", "node_modules", "bower_components", "vendor",
        "dist", "build", "out", ".next", ".nuxt", ".output", ".svelte-kit", ".turbo", ".vercel", ".netlify", ".cache",
        ".parcel-cache", ".expo", "coverage", ".nyc_output", "__pycache__", ".pytest_cache", ".mypy_cache", ".venv", "venv",
        "env", "target", ".gradle", "Pods", "DerivedData", ".build", ".swiftpm", "__tests__", "__mocks__", "__snapshots__",
        "e2e", "cypress", "playwright-report", "test-results", "tmp", "logs", "migrations",
    ]
    static let junkFiles: Set<String> = [
        "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock", "Cargo.lock", "Podfile.lock",
        "Gemfile.lock", "poetry.lock", "composer.lock", "Package.resolved", "go.sum", "uv.lock", ".DS_Store",
        "CHANGELOG.md", "LICENSE", "LICENSE.md", "CODE_OF_CONDUCT.md", "CONTRIBUTING.md", "SECURITY.md",
    ]
    static let junkExts: Set<String> = [
        "map", "zip", "gz", "tgz", "tar", "rar", "7z", "dmg", "pkg", "exe", "dll", "so", "dylib", "a", "o", "class", "jar",
        "wasm", "mp4", "mov", "avi", "mkv", "webm", "mp3", "wav", "aac", "flac", "psd", "ai", "sketch", "fig", "xd",
        "sqlite", "db", "log", "pyc", "bin", "dat", "iso", "pdf", "snap", "env", "pem", "key", "p12", "keystore",
    ]
    static let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "ico", "bmp", "tiff", "heic"]

    private static func isJunk(_ url: URL, isDir: Bool, size: Int) -> Bool {
        let name = url.lastPathComponent
        if isDir { return junkDirs.contains(name) }
        if junkFiles.contains(name) || name.hasPrefix(".env") { return true }
        let ext = url.pathExtension.lowercased()
        if junkExts.contains(ext) { return true }
        if name.hasSuffix(".min.js") || name.hasSuffix(".min.css") || name.hasSuffix(".bundle.js") { return true }
        if name.contains(".test.") || name.contains(".spec.") || name.contains(".stories.snap") { return true }
        if imageExts.contains(ext) { return size > 1_500_000 }     // keep logos and UI images, drop photo dumps
        return size > 600_000                                      // generated or data files
    }

    /// True when the codebase is a plain web app (HTML entry files, no framework build step), so its real
    /// HTML/CSS/JS can be copied into the design as they are.
    static func isStaticWeb(_ dir: String) -> Bool {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: dir)
        let build = ["package.json", "vite.config.js", "vite.config.ts", "next.config.js", "next.config.mjs", "nuxt.config.ts",
                     "svelte.config.js", "angular.json", "webpack.config.js", "astro.config.mjs", "Gemfile", "composer.json"]
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return false }
        var html = 0
        for case let u as URL in e {
            let depth = u.pathComponents.count - root.pathComponents.count
            if depth > 3 { e.skipDescendants(); continue }
            if build.contains(u.lastPathComponent) && depth <= 2 { return false }
            if u.pathExtension.lowercased() == "html" { html += 1 }
        }
        return html > 0
    }

    /// Deletes junk in place. Returns counts.
    static func prune(_ dir: URL) -> Result {
        let fm = FileManager.default
        var kept = 0, removed = 0, bytes: Int64 = 0
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey]
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: keys) else { return Result(dir: dir, kept: 0, removed: 0, bytes: 0) }
        var toDelete: [URL] = []
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: Set(keys))
            let isDir = v?.isDirectory ?? false, size = v?.fileSize ?? 0
            if v?.isSymbolicLink == true || isJunk(u, isDir: isDir, size: size) {
                toDelete.append(u); removed += 1
                if isDir { e.skipDescendants() }
            } else if !isDir { kept += 1; bytes += Int64(size) }
        }
        toDelete.forEach { try? fm.removeItem(at: $0) }
        removeEmptyDirs(dir)
        return Result(dir: dir, kept: kept, removed: removed, bytes: bytes)
    }

    /// Copies a local folder without its junk (so huge node_modules never get copied).
    private static func copyFiltered(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey]
        guard let e = fm.enumerator(at: src, includingPropertiesForKeys: keys) else { return }
        let base = src.standardizedFileURL.path
        var count = 0
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: Set(keys))
            let isDir = v?.isDirectory ?? false
            if v?.isSymbolicLink == true || isJunk(u, isDir: isDir, size: v?.fileSize ?? 0) {
                if isDir { e.skipDescendants() }; continue
            }
            let rel = String(u.standardizedFileURL.path.dropFirst(base.count + 1))
            if Task.isCancelled { throw CancellationError() }
            let target = dst.appendingPathComponent(rel)
            if isDir { try? fm.createDirectory(at: target, withIntermediateDirectories: true) }
            else {
                try? fm.copyItem(at: u, to: target)
                count += 1
                if count > 20_000 { throw ClaudeError(message: "That folder is too large to import (over 20,000 source files). Pick the app's own folder.") }
            }
        }
    }

    private static func removeEmptyDirs(_ dir: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for u in items where (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            removeEmptyDirs(u)
            if (try? fm.contentsOfDirectory(atPath: u.path).isEmpty) == true { try? fm.removeItem(at: u) }
        }
    }

    static func delete(designID: String) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(designID))
    }

    /// Copies a design's codebase folder for a duplicated design. Returns the copy's codebase path.
    static func duplicate(_ dir: String, from srcID: String, to newID: String) -> String? {
        let src = root.appendingPathComponent(srcID), dst = root.appendingPathComponent(newID)
        guard dir.hasPrefix(src.path + "/"), FileManager.default.fileExists(atPath: src.path) else { return nil }
        do { try FileManager.default.copyItem(at: src, to: dst) } catch { return nil }
        return dst.path + dir.dropFirst(src.path.count)
    }

    /// Removes codebase folders whose design no longer exists (deleted designs, after their Undo window).
    /// Runs at launch; designs iCloud has offloaded still count as existing.
    static func removeOrphans() {
        Task.detached(priority: .utility) {
            let ids = Store.allIDs()
            guard !ids.isEmpty else { return }   // design folder unreadable: don't risk deleting anything
            let fm = FileManager.default
            for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !name.hasPrefix(".") && !ids.contains(name) {
                try? fm.removeItem(at: root.appendingPathComponent(name))
            }
        }
    }
}

// MARK: - GitHub connection (shared by the import sheet and Settings)

@MainActor @Observable
final class GitHubConnection {
    static let shared = GitHubConnection()
    var login: String?
    var name: String?
    var avatar: URL?
    var code: GitHubDeviceFlow.Code?
    var error: String?
    var busy = false
    private var task: Task<Void, Never>?

    /// Whether a token is saved (kept as a property so views update when it is dropped).
    private(set) var connected = GitHubAuth.token != nil

    /// Checks the saved token. An expired one is renewed with its refresh token, or dropped so the sign-in shows again.
    func refresh() async {
        guard let t = GitHubAuth.token else { connected = false; login = nil; name = nil; avatar = nil; return }
        connected = true
        do {
            let u = try await GitHubAPI.user(token: t)
            login = u.login; name = u.name; avatar = u.avatar_url.flatMap(URL.init(string:))
        } catch is GitHubAuthError {
            await tokenRejected()
        } catch {}
    }

    /// The saved token was refused: renew it, or sign out with a message.
    func tokenRejected() async {
        if let r = GitHubAuth.refreshToken, let new = await GitHubDeviceFlow.refresh(r) {
            GitHubAuth.save(new.access, refresh: new.refresh)
            if let u = try? await GitHubAPI.user(token: new.access) {
                login = u.login; name = u.name; avatar = u.avatar_url.flatMap(URL.init(string:)); connected = true; error = nil
                return
            }
        }
        GitHubAuth.delete()
        connected = false; login = nil; name = nil; avatar = nil
        error = GitHubAuthError().errorDescription
    }

    /// Device flow: show a code, open GitHub, wait for approval.
    func signIn(onDone: (@MainActor () async -> Void)? = nil) {
        error = nil; busy = true
        task = Task {
            do {
                let c = try await GitHubDeviceFlow.start()
                code = c
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.user_code, forType: .string)
                NSWorkspace.shared.open(URL(string: c.verification_uri)!)
                let t = try await GitHubDeviceFlow.waitForToken(c)
                GitHubAuth.save(t.access, refresh: t.refresh)
                connected = true
                code = nil
                await refresh()
                await onDone?()
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription; code = nil }
            busy = false
        }
    }

    func useToken(_ token: String) async {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true; error = nil
        do { _ = try await GitHubAPI.login(token: t); GitHubAuth.save(t); connected = true; await refresh() }
        catch { self.error = error.localizedDescription }
        busy = false
    }

    func cancel() { task?.cancel(); code = nil; busy = false }

    func disconnect() { cancel(); GitHubAuth.delete(); connected = false; login = nil; name = nil; avatar = nil }
}

/// Sign-in button, or the one-time code while waiting for approval.
struct GitHubSignInView: View {
    var onDone: (@MainActor () async -> Void)? = nil
    @State private var gh = GitHubConnection.shared
    @State private var showToken = false
    @State private var token = ""
    @AppStorage("useWithoutOneAuth") private var withoutOneAuth = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let c = gh.code {
                HStack(spacing: 10) {
                    Text(c.user_code).font(.system(size: 20, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.user_code, forType: .string) }
                    Button("Open GitHub") { NSWorkspace.shared.open(URL(string: c.verification_uri)!) }
                    Spacer()
                    ProgressView().controlSize(.small)
                    Button("Cancel") { gh.cancel() }.buttonStyle(.link)
                }
            } else {
                HStack(spacing: 10) {
                    Button { gh.signIn(onDone: onDone) } label: { Text("Sign in with GitHub").padding(.horizontal, 6) }
                        .buttonStyle(.borderedProminent).disabled(gh.busy)
                    Button("Use a token") { showToken.toggle() }.buttonStyle(.link).font(.system(size: 12))
                }
                if showToken {
                    HStack(spacing: 6) {
                        SecureField("Personal access token", text: $token).textFieldStyle(.roundedBorder)
                            .onSubmit { submit() }
                        Button("Connect") { submit() }.disabled(token.isEmpty || gh.busy)
                        Button("Get one") {
                            NSWorkspace.shared.open(URL(string: "https://github.com/settings/personal-access-tokens/new")!)
                        }.buttonStyle(.link)
                    }
                }
            }
            if let e = gh.error { Text(e).font(.system(size: 11.5)).foregroundStyle(.red) }
        }
    }

    private func submit() { Task { await gh.useToken(token); token = ""; await onDone?() } }
}

// MARK: - Composer "+" button

struct AddMenuButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    @State private var showGitHub = false
    @State private var showReference = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(open ? 0.1 : 0.05)))
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Add")
        .accessibilityLabel("Add")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                row("paperclip", "Upload files") { open = false; model.pickFiles() }
                row("folder", "Local folder") { open = false; model.pickCodebaseFolder() }
                row("chevron.left.forwardslash.chevron.right", "GitHub repository") { open = false; showGitHub = true }
                Divider().padding(.vertical, 4)
                row("link", "Another design…") { open = false; showReference = true }
            }
            .padding(5)
            .frame(width: 200)
        }
        .sheet(isPresented: $showGitHub) { GitHubImportSheet() }
        .sheet(isPresented: $showReference) { ReferencePickerSheet() }
    }

    private func row(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        HoverRow(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 12)).frame(width: 16).foregroundStyle(.secondary)
                Text(title).font(.system(size: 13))
                Spacer(minLength: 0)
            }
        }
    }
}

private struct HoverRow<Content: View>: View {
    var action: () -> Void
    @ViewBuilder var content: Content
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            content
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.primary.opacity(0.07) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - GitHub sheet

struct GitHubImportSheet: View {
    /// Where the chosen repo goes. Nil: it becomes the codebase of the new design.
    var onPick: ((String) -> Void)? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var gh = GitHubConnection.shared
    @State private var repos: [GitHubRepo] = []
    @State private var query = ""
    @State private var manual = ""
    @State private var loading = false
    @State private var awaitingInstall = false

    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("GitHub repository").font(.system(size: 15, weight: .semibold))
                Spacer()
                if gh.connected, let l = gh.login {
                    // Avatar stays outside the Menu label: AppKit menus don't honour sizing of async images inside a label.
                    HStack(spacing: 6) {
                        if let url = gh.avatar { GitHubAvatar(url: url, size: 18) }
                        Menu {
                            Button("Choose Repositories…") { NSWorkspace.shared.open(GitHubDeviceFlow.installURL) }
                            Button("Refresh") { Task { await load() } }
                            Divider()
                            Button("Disconnect", role: .destructive) { gh.disconnect(); repos = [] }
                        } label: { Text("@\(l)").font(.system(size: 12, weight: .medium)) }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
            }

            if gh.connected { repoList } else {
                GitHubSignInView(onDone: { await load(); if repos.isEmpty { await installAndWait() } })
                Spacer(minLength: 0)
            }

            Divider().opacity(0.5)

            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "link").font(.system(size: 11)).foregroundStyle(.tertiary)
                    TextField("owner/repo or URL", text: $manual)
                        .textFieldStyle(.plain).font(.system(size: 12.5))
                        .onSubmit { choose(manual) }
                }
                .modifier(SheetField())
                let empty = manual.trimmingCharacters(in: .whitespaces).isEmpty
                Button("Use") { choose(manual) }
                    .buttonStyle(SheetButton(prominent: true)).disabled(empty)
                Button("Cancel") { dismiss() }
                    .buttonStyle(SheetButton(prominent: false)).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 480, height: gh.connected ? 500 : 220)
        .task { await gh.refresh(); await load() }
        .onDisappear { awaitingInstall = false }
    }

    private var repoList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.tertiary)
                TextField("Search repositories", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12.5))
                    .focused($searchFocused)
            }
            .modifier(SheetField(focused: searchFocused))
            .onAppear { searchFocused = true }

            if loading && repos.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if repos.isEmpty {
                VStack(spacing: 10) {
                    Text("No repositories").font(.system(size: 13, weight: .medium))
                    if awaitingInstall {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Waiting for GitHub…").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    } else {
                        Button("Choose Repositories on GitHub") { Task { await installAndWait() } }
                            .buttonStyle(SheetButton(prominent: true))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                Text("No matches").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(filtered) { r in RepoRow(repo: r) { choose(r.full_name) } }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    private var filtered: [GitHubRepo] {
        query.isEmpty ? repos : repos.filter { $0.full_name.localizedCaseInsensitiveContains(query) }
    }

    private func load() async {
        guard let t = GitHubAuth.token else { return }
        loading = true
        do { repos = try await GitHubAPI.repos(token: t) }
        catch is GitHubAuthError {
            await gh.tokenRejected()
            if let t2 = GitHubAuth.token { repos = (try? await GitHubAPI.repos(token: t2)) ?? [] }
        }
        catch { gh.error = error.localizedDescription }
        loading = false
    }

    /// Opens GitHub's install page and waits until repos show up.
    private func installAndWait() async {
        awaitingInstall = true
        NSWorkspace.shared.open(GitHubDeviceFlow.installURL)
        let deadline = Date().addingTimeInterval(600)
        while awaitingInstall, repos.isEmpty, Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            guard let t = GitHubAuth.token, let r = try? await GitHubAPI.repos(token: t) else { continue }
            repos = r
        }
        awaitingInstall = false
    }

    private func choose(_ source: String) {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if let onPick { onPick(s) } else { model.pendingCodebase = s }
        dismiss()
    }
}

// MARK: - Settings → Accounts

struct AccountsSettings: View {
    @State private var gh = GitHubConnection.shared
    @State private var account = OneAuthAccount.shared
    @State private var showToken = false
    @State private var token = ""
    @AppStorage("useWithoutOneAuth") private var withoutOneAuth = false

    var body: some View {
        Form {
            oneAuth
            SyncSettingsSection()
            Section {
                HStack(spacing: 12) {
                    if gh.connected, let url = gh.avatar { GitHubAvatar(url: url, size: 32) } else { GitHubMark() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(gh.connected ? (gh.name ?? gh.login ?? "GitHub") : "GitHub").font(.system(size: 13, weight: .semibold))
                        Text(status).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if gh.code != nil {
                        Button("Cancel") { gh.cancel() }
                    } else if gh.connected {
                        Button("Disconnect") { gh.disconnect() }
                    } else {
                        Button("Connect") { gh.signIn() }.buttonStyle(.borderedProminent).disabled(gh.busy)
                    }
                }
                .padding(.vertical, 4)

                if let c = gh.code {
                    HStack(spacing: 10) {
                        Text(c.user_code)
                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        ProgressView().controlSize(.small)
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.user_code, forType: .string) }
                        Button("Open GitHub") { NSWorkspace.shared.open(URL(string: c.verification_uri)!) }
                    }
                }

                if gh.connected {
                    LabeledContent("Repositories") {
                        Button("Choose on GitHub…") { NSWorkspace.shared.open(GitHubDeviceFlow.installURL) }
                    }
                } else if gh.code == nil {
                    DisclosureGroup("Personal access token", isExpanded: $showToken) {
                        HStack(spacing: 6) {
                            SecureField("github_pat_…", text: $token).textFieldStyle(.roundedBorder)
                                .onSubmit(submit)
                            Button("Save", action: submit).disabled(token.isEmpty || gh.busy)
                        }
                        .padding(.top, 4)
                    }
                }

                if let e = gh.error { Text(e).font(.system(size: 11.5)).foregroundStyle(.red) }
            } header: {
                Text("GitHub")
            }
        }
        .formStyle(.grouped)
        .task { await gh.refresh() }
        .sheet(isPresented: Binding(get: { account.showingSignIn && account.signInFromSettings }, set: { if !$0 { account.cancelSignIn() } })) {
            OneAuthSignInSheet()
        }
    }

    private var oneAuth: some View {
        Section("One-Auth") {
            HStack(spacing: 12) {
                if account.user == nil && withoutOneAuth { LocalAvatar(size: 32) } else { AccountAvatar(user: account.user, size: 32) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.user?.displayName ?? (withoutOneAuth ? UserProfile.name : "One-Auth")).font(.system(size: 13, weight: .semibold))
                    Text(account.user != nil ? account.licenseLine : withoutOneAuth ? UserProfile.macName : "Not signed in")
                        .font(.system(size: 11.5)).foregroundStyle(account.licenseValid == false ? Color.orange : Color.secondary)
                }
                Spacer()
                if account.user == nil {
                    Button("Sign In") { account.signIn(fromSettings: true) }.buttonStyle(.borderedProminent)
                } else {
                    Button { NSWorkspace.shared.open(OneAuthConfig.dashboardURL) } label: {
                        Label("Manage on the Web", systemImage: "arrow.up.right.square")
                    }
                    .help("Opens your account in the browser")
                    Button(role: .destructive) { Task { await SyncEngine.shared.signOutAccount() } } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .padding(.vertical, 4)
            if account.user == nil {
                Toggle(isOn: $withoutOneAuth) {
                    SettingLabel("Use without One-Auth", "Hides the sign-in banner in the sidebar and shows your Mac account instead. Designs stay on this Mac.")
                }
            }
        }
    }

    private var status: String {
        if gh.code != nil { return "Enter the code on GitHub to continue" }
        if gh.connected { return gh.login.map { "Signed in as @\($0)" } ?? "Connected" }
        return "Not connected"
    }

    private func submit() { Task { await gh.useToken(token); token = ""; showToken = false } }
}

/// The GitHub mark (Octicons "mark-github", MIT) as a template image: it takes the colour of its surroundings.
struct GitHubLogo: View {
    var size: CGFloat = 16
    private static let image: NSImage? = {
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path fill="#000" d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z"/></svg>"##
        guard let img = NSImage(data: Data(svg.utf8)) else { return nil }
        img.size = NSSize(width: 64, height: 64)
        img.isTemplate = true
        return img
    }()
    var body: some View {
        if let img = Self.image {
            Image(nsImage: img).renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: size * 0.8, weight: .bold))
        }
    }
}

/// Simple GitHub-style mark: dark rounded tile with a code glyph.
struct GitHubMark: View {
    var body: some View {
        Image(systemName: "chevron.left.forwardslash.chevron.right")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
    }
}

/// The signed-in GitHub user's profile picture.
struct GitHubAvatar: View {
    var url: URL
    var size: CGFloat
    var body: some View {
        // The frame comes from a clear base, so the image can never size itself (menu labels ignore a frame set after scaledToFill).
        Color.primary.opacity(0.08)
            .frame(width: size, height: size)
            .overlay(AsyncImage(url: url) { img in img.resizable().aspectRatio(contentMode: .fill) } placeholder: { Color.clear })
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
    }
}

// MARK: - GitHub sheet pieces

private struct RepoRow: View {
    var repo: GitHubRepo
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        let parts = repo.full_name.split(separator: "/", maxSplits: 1).map(String.init)
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: repo.private ? "lock.fill" : "book.closed")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).frame(width: 14)
                HStack(spacing: 0) {
                    if parts.count == 2 { Text(parts[0] + "/").foregroundStyle(.secondary) }
                    Text(parts.last ?? repo.full_name)
                }
                .font(.system(size: 12.5)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.appAccent).opacity(hover ? 1 : 0)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hover ? Color.appAccent.opacity(0.12) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Rounded field chrome for the sheet's text inputs.
struct SheetField: ViewModifier {
    var focused = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(focused ? Color.appAccent.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: focused ? 1.5 : 1))
    }
}

struct SheetButton: ButtonStyle {
    var prominent: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(prominent ? Color.onAccent : Color.primary)
            .padding(.horizontal, 14).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(prominent ? Color.appAccent : Color.primary.opacity(0.07)))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
    }
}

