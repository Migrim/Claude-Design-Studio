import Foundation
import Network

/// A small MCP server inside the app (streamable HTTP with plain JSON replies, on 127.0.0.1 only) that gives
/// Claude design tools of its own. Today that's `screenshot`: render a page of the design it's working on,
/// exactly as the app shows it, and look at it. Each run gets its own secret URL that only reaches its own
/// working folder.
@MainActor
final class DesignTools {
    static let shared = DesignTools()

    /// What a run's tools work on.
    struct Context {
        var workspace: URL
        var deck: Bool
        var motion = false
        var web = false                               // capture_site is offered (the "web" setting)
        var render: @MainActor (String) -> String     // the design system applied, as on the canvas
    }

    nonisolated static let serverName = "design"
    nonisolated static let screenshotTool = "mcp__design__screenshot"
    nonisolated static let captureTool = "mcp__design__capture_site"

    private var listener: NWListener?
    private var port: UInt16?
    private var starting: [CheckedContinuation<UInt16?, Never>] = []
    private var contexts: [String: Context] = [:]

    /// Registers a run. Returns its token and the `--mcp-config` JSON for the CLI, or nil if the server can't start.
    func register(_ ctx: Context) async -> (token: String, config: String)? {
        guard let port = await start() else { return nil }
        let token = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        contexts[token] = ctx
        let config = #"{"mcpServers":{"\#(Self.serverName)":{"type":"http","url":"http://127.0.0.1:\#(port)/mcp/\#(token)"}}}"#
        return (token, config)
    }

    func unregister(_ token: String) { contexts[token] = nil }

    private func start() async -> UInt16? {
        if let port { return port }
        if listener != nil { return await withCheckedContinuation { starting.append($0) } }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: params) else { return nil }
        listener = l
        l.newConnectionHandler = { conn in
            Task { @MainActor in DesignTools.shared.serve(conn) }
        }
        return await withCheckedContinuation { c in
            starting.append(c)
            l.stateUpdateHandler = { state in
                Task { @MainActor in
                    let me = DesignTools.shared
                    switch state {
                    case .ready:
                        me.port = l.port?.rawValue
                        me.starting.forEach { $0.resume(returning: me.port) }; me.starting = []
                    case .failed, .cancelled:
                        me.listener = nil; me.port = nil
                        me.starting.forEach { $0.resume(returning: nil) }; me.starting = []
                    default: break
                    }
                }
            }
            l.start(queue: .main)
        }
    }

    // MARK: HTTP

    private func serve(_ conn: NWConnection) {
        conn.start(queue: .main)
        receive(conn, Data())
    }

    private func receive(_ conn: NWConnection, _ buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
            Task { @MainActor in
                var buf = buffer
                if let data { buf.append(data) }
                if let req = Self.parse(buf) {
                    let reply = await DesignTools.shared.respond(req)
                    conn.send(content: reply, completion: .contentProcessed { _ in conn.cancel() })
                } else if done || error != nil || buf.count > 8 << 20 {
                    conn.cancel()
                } else {
                    DesignTools.shared.receive(conn, buf)
                }
            }
        }
    }

    private struct Request { var method: String; var path: String; var body: Data }

    /// A complete HTTP request in `data`, or nil while more bytes are needed.
    private static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return Request(method: "", path: "", body: Data()) }
        var length = 0
        for l in lines.dropFirst() {
            let kv = l.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                length = Int(kv[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }
        return Request(method: String(first[0]), path: String(first[1]), body: data.subdata(in: bodyStart..<bodyStart + length))
    }

    private static func http(_ status: String, json: Any? = nil) -> Data {
        let body = json.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        var head = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        if json != nil { head += "Content-Type: application/json\r\n" }
        return Data((head + "\r\n").utf8) + body
    }

    private func respond(_ req: Request) async -> Data {
        let token = req.path.split(separator: "/").last.map(String.init) ?? ""
        guard req.path.hasPrefix("/mcp/"), let ctx = contexts[token] else { return Self.http("404 Not Found") }
        guard req.method == "POST" else { return Self.http("405 Method Not Allowed") }
        guard let msg = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any],
              let method = msg["method"] as? String else { return Self.http("400 Bad Request") }
        guard let id = msg["id"] else { return Self.http("202 Accepted") }   // a notification
        func ok(_ result: [String: Any]) -> Data { Self.http("200 OK", json: ["jsonrpc": "2.0", "id": id, "result": result]) }
        switch method {
        case "initialize":
            let version = (msg["params"] as? [String: Any])?["protocolVersion"] as? String ?? "2025-06-18"
            return ok(["protocolVersion": version, "capabilities": ["tools": [:]],
                       "serverInfo": ["name": "design-studio", "version": "1"]])
        case "ping":
            return ok([:])
        case "tools/list":
            return ok(["tools": [Self.screenshotSpec(deck: ctx.deck, motion: ctx.motion)] + (ctx.web ? [Self.captureSpec] : [])])
        case "tools/call":
            let params = msg["params"] as? [String: Any] ?? [:]
            let args = params["arguments"] as? [String: Any] ?? [:]
            switch params["name"] as? String {
            case "screenshot": return ok(await screenshot(args, ctx))
            case "capture_site" where ctx.web: return ok(await captureSite(args, ctx))
            default: return Self.http("200 OK", json: ["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Unknown tool"]])
            }
        default:
            return Self.http("200 OK", json: ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]])
        }
    }

    // MARK: Tools

    private static func screenshotSpec(deck: Bool, motion: Bool = false) -> [String: Any] {
        if motion {
            return ["name": "screenshot",
                    "description": "Renders the motion design (index.html in your working directory) exactly as the app shows it, paused at moments of its timeline, and returns the frames (the stage scaled to 1280 wide), plus problems found while rendering (JavaScript errors). Use it to check composition, timing and the poster frames.",
                    "inputSchema": ["type": "object", "properties": [
                        "time": ["type": "number", "description": "Only this moment, in seconds. Omit for frames at 5%, 30%, 55% and 90% of the duration."]
                    ]]]
        }
        if deck {
            return ["name": "screenshot",
                    "description": "Renders the deck (index.html in your working directory) exactly as the app shows it and returns screenshots of the slides (1280×720 each), plus problems found while rendering (JavaScript errors, content that overflows a slide). Use it to check your work visually.",
                    "inputSchema": ["type": "object", "properties": [
                        "slide": ["type": "integer", "description": "Only this slide (1-based). Omit for all slides (up to 12)."]
                    ]]]
        }
        return ["name": "screenshot",
                "description": "Renders a page of the design in your working directory exactly as the app shows it and returns screenshots, plus problems found while rendering (JavaScript errors, failed loads, horizontal scrolling on mobile). Desktop: 1280px wide, one image per screen from the top (up to 4). Mobile: 390px wide, up to 3 screens side by side, reading left to right. Use it to check your work visually.",
                "inputSchema": ["type": "object", "properties": [
                    "page": ["type": "string", "description": "File name, e.g. index.html (the default)."],
                    "device": ["type": "string", "enum": ["desktop", "mobile"], "description": "Default: desktop."]
                ]]]
    }

    private static let captureSpec: [String: Any] = [
        "name": "capture_site",
        "description": "Opens a live web page (a site to match, clone, or take inspiration from) and returns screenshots plus a structured style report: colours by use, fonts and sizes per role (h1, h2, body, links), buttons, corner radii, shadows, CSS variables, content widths, the page outline (navigation, headings, sections in order), and brand details. With `selector` it also returns that element's HTML and computed styles. The logo, favicon and main images are saved into your working folder under assets/<host>/ (the result lists the paths), so you can use the real ones. Public http(s) pages only; no login. Take the facts (colours, fonts, structure) from the report instead of guessing from the pixels.",
        "inputSchema": ["type": "object", "required": ["url"], "properties": [
            "url": ["type": "string", "description": "The page, e.g. https://example.com/pricing"],
            "device": ["type": "string", "enum": ["desktop", "mobile"], "description": "Default: desktop (1280px). Mobile: 390px, screens side by side."],
            "selector": ["type": "string", "description": "A CSS selector (e.g. header, .hero, #pricing) to also get that element's HTML and computed styles."],
            "save_assets": ["type": "boolean", "description": "Save the logo, favicon and main images into the working folder. Default true."]
        ]]]

    private func captureSite(_ args: [String: Any], _ ctx: Context) async -> [String: Any] {
        func fail(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": true] }
        guard let url = (args["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty else { return fail("Give the URL of the page.") }
        let mobile = (args["device"] as? String) == "mobile"
        let selector = (args["selector"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        do {
            let r = try await SiteCapture.capture(url: url, mobile: mobile, selector: selector,
                                                  saveAssets: (args["save_assets"] as? Bool) ?? true, into: ctx.workspace)
            var content: [[String: Any]] = r.images.map { ["type": "image", "data": $0.base64EncodedString(), "mimeType": "image/png"] }
            content.append(["type": "text", "text": SiteCapture.text(r, mobile: mobile)])
            return ["content": content]
        } catch let e as SiteCapture.SiteError {
            return fail(e.message)
        } catch {
            return fail("Couldn't capture the page: \(error.localizedDescription)")
        }
    }

    private func screenshot(_ args: [String: Any], _ ctx: Context) async -> [String: Any] {
        func fail(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": true] }
        var page = (args["page"] as? String ?? "index.html").trimmingCharacters(in: .whitespaces)
        if ctx.deck || ctx.motion || page.isEmpty { page = "index.html" }
        page = URL(fileURLWithPath: page).lastPathComponent   // only top-level files of this run's folder
        guard let html = Workspace.read(page, in: ctx.workspace), !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let pages = Workspace.htmlFiles(in: ctx.workspace)
            return fail("\(page) doesn't exist in the working directory." + (pages.isEmpty ? "" : " Pages: " + pages.joined(separator: ", ")))
        }
        var content: [[String: Any]] = []
        func image(_ d: Data) { content.append(["type": "image", "data": d.base64EncodedString(), "mimeType": "image/png"]) }
        var summary: String
        var issues: [String]
        if ctx.motion {
            let rendered = ctx.render(Workspace.inline(html, dir: ctx.workspace))
            let at = (args["time"] as? NSNumber)?.doubleValue
            let moments: [(Double, Double?)] = at.map { [(0, $0)] } ?? [(0.05, nil), (0.3, nil), (0.55, nil), (0.9, nil)]
            issues = []
            for (f, sec) in moments {
                let r = await DesignSnapshotter.screens(Motion.wrap(rendered, mode: .still(fraction: f, seconds: sec)), mobile: false, liveFrames: false)
                if let first = r.images.first { image(first) }
                for i in r.issues where !issues.contains(i) { issues.append(i) }
            }
            summary = at.map { "\(page) paused at \($0)s." } ?? "\(page) paused at 5%, 30%, 55% and 90% of its duration, in order."
        } else if ctx.deck {
            let only = (args["slide"] as? NSNumber)?.intValue
            let r = await DeckRenderer.slideShots(ctx.render(Workspace.inline(html, dir: ctx.workspace)), only: only.map { $0 - 1 }, max: 12)
            r.shots.forEach(image)
            issues = r.issues
            summary = r.total == 0 ? "The deck has no slides." :
                only != nil ? "Slide \(only!) of \(r.total)." : "\(r.shots.count) of \(r.total) slides, in order."
        } else {
            let mobile = (args["device"] as? String) == "mobile"
            let r = await DesignSnapshotter.screens(ctx.render(Workspace.inline(html, dir: ctx.workspace)), mobile: mobile)
            r.images.forEach(image)
            issues = r.issues
            summary = mobile ? "\(page) at 390px (mobile)." : "\(page) at 1280px (desktop): \(r.images.count) screen\(r.images.count == 1 ? "" : "s") from the top."
        }
        summary += issues.isEmpty ? " No render problems." : "\nRender problems:\n" + issues.map { "- " + $0 }.joined(separator: "\n")
        content.append(["type": "text", "text": summary])
        return ["content": content]
    }
}
