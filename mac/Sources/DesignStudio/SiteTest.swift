#if DEBUG
import AppKit

/// `Design Studio --sitetest`: checks the capture_site tool against a local fixture page and the address safety rules.
enum SiteTest {
    @MainActor static func run() {
        Task { @MainActor in
            // `--sitetest <url>`: capture a real page and print what Claude would get.
            if let url = CommandLine.arguments.drop(while: { $0 != "--sitetest" }).dropFirst().first {
                let ws = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("site-live-\(UUID().uuidString.prefix(6))")
                try? FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
                do {
                    if url.hasPrefix("file://") { SiteCapture.allowLocal = true }
                    let r = try await SiteCapture.capture(url: url, mobile: false, selector: nil, saveAssets: true, into: ws)
                    for (i, d) in r.images.enumerated() { try? d.write(to: ws.appendingPathComponent("shot-\(i + 1).png")) }
                    print("shots in \(ws.path)")
                    print("\(r.images.count) screenshots; saved \(r.saved)\n" + SiteCapture.text(r, mobile: false))
                } catch { print("ERROR: \((error as? SiteCapture.SiteError)?.message ?? "\(error)")") }
                exit(0)
            }
            var failures = 0
            func check(_ ok: Bool, _ what: String) { print((ok ? "PASS " : "FAIL ") + what); if !ok { failures += 1 }; fflush(stdout) }

            // Address safety (no network needed for literals and local names).
            for bad in ["http://localhost:3000", "http://127.0.0.1/", "https://192.168.1.1/admin", "http://10.0.0.5", "http://169.254.169.254/latest/meta-data",
                        "http://[::1]/", "http://[fd00::1]/", "http://[::ffff:127.0.0.1]/", "http://printer.local/", "http://intranet/", "file:///etc/passwd", "ftp://example.com/x", "http://172.20.0.1", "http://100.64.0.1"] {
                var refused = false
                do { _ = try await SiteCapture.validate(bad) } catch { refused = true }
                check(refused, "refuses \(bad)")
            }
            check(!SiteCapture.isPrivate("8.8.8.8") && !SiteCapture.isPrivate("2606:4700:4700::1111") && !SiteCapture.isPrivate("172.32.0.1"), "public addresses are not private")

            // Design-system sources: which are websites.
            for (src, site) in [("https://stripe.com", true), ("stripe.com", true), ("stripe.com/pricing", true), ("https://www.apple.com/mac", true),
                                ("vercel/next.js", false), ("owner/repo", false), ("https://github.com/owner/repo", false), ("/Users/me/code/app", false),
                                ("~/code/app", false), ("git@github.com:o/r.git", false), ("https://example.com/repo.git", true)] {
                check(SiteCapture.isSite(src) == site, "source \(src) is \(site ? "a website" : "not a website")")
            }

            // The fixture.
            let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("site-test-\(UUID().uuidString.prefix(6))")
            let ws = dir.appendingPathComponent("workspace")
            try? FileManager.default.createDirectory(at: ws, withIntermediateDirectories: true)
            let page = dir.appendingPathComponent("index.html")
            let html = """
            <!doctype html><html lang="en"><head><title>Fixture Co</title><meta name="description" content="A fixture">
            <meta name="theme-color" content="#0a3d62"><link rel="icon" href="icon.svg">
            <style>:root{--brand:#0a3d62;--accent:#e55039;--radius:14px}
            body{margin:0;background:#f7f1e3;color:#2c2c54;font:16px Georgia,serif}
            header{background:#0a3d62;padding:16px 40px;display:flex;gap:24px;align-items:center}
            header a{color:#fff;font:600 14px Helvetica,Arial,sans-serif;text-decoration:none}
            .hero{padding:120px 40px;height:600px}.hero h1{font:700 56px Helvetica,Arial,sans-serif;margin:0 0 16px}
            .btn{display:inline-block;background:#e55039;color:#fff;padding:14px 28px;border-radius:14px;font:600 16px Helvetica,Arial,sans-serif;box-shadow:0 8px 20px rgba(0,0,0,.25)}
            .card{background:#fff;border-radius:14px;padding:24px;width:300px;border:1px solid #d1ccc0}
            section.more{padding:80px 40px;height:700px}</style></head><body>
            <header><a href="/"><img class="logo" alt="Fixture logo" src="logo.svg" width="120" height="40"></a><a href="#">Pricing</a><a href="#">About</a></header>
            <div class="hero"><h1>Build things that last</h1><p>Plain words about the product.</p><a class="btn" href="#">Get started</a></div>
            <section class="more"><h2>Plans</h2><div class="card" id="plan"><h3>Pro</h3><p>All the things</p></div></section>
            <img src="photo.svg" width="600" height="400" alt="Photo"></body></html>
            """
            try? html.write(to: page, atomically: true, encoding: .utf8)
            let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" width="120" height="40"><rect width="120" height="40" fill="#0a3d62"/></svg>"##
            for n in ["logo.svg", "icon.svg", "photo.svg"] { try? svg.write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8) }

            SiteCapture.allowLocal = true
            do {
                let r = try await SiteCapture.capture(url: page.absoluteString, mobile: false, selector: "#plan", saveAssets: true, into: ws)
                let text = SiteCapture.text(r, mobile: false)
                let colors = r.report["colors"] as? [String: Any] ?? [:]
                let typo = r.report["typography"] as? [String: Any] ?? [:]
                check(r.images.count >= 2 && r.images.allSatisfy { NSImage(data: $0) != nil }, "desktop: \(r.images.count) screenshots that decode")
                check(colors["pageBackground"] as? String == "#f7f1e3", "colours: page background is #f7f1e3 (\(colors["pageBackground"] ?? "nil"))")
                check((colors["backgrounds"] as? [String])?.contains { $0.hasPrefix("#0a3d62") } == true, "colours: the header blue is among the backgrounds")
                check(((typo["h1"] as? [String: Any])?["size"] as? String) == "56px" && ((typo["h1"] as? [String: Any])?["font"] as? String) == "Helvetica", "typography: h1 is Helvetica 56px")
                let btn = (r.report["buttons"] as? [[String: Any]])?.first
                check(btn?["background"] as? String == "#e55039" && btn?["radius"] as? String == "14px" && btn?["text"] as? String == "Get started", "buttons: the CTA with its colour and radius")
                check((r.report["radii"] as? [String])?.contains("14px") == true, "radii: 14px")
                check((r.report["shadows"] as? [String])?.isEmpty == false, "shadows: found")
                check((r.report["cssVariables"] as? [String: String])?["--accent"] == "#e55039", "css variables: --accent")
                check(((r.report["outline"] as? [String: Any])?["nav"] as? [String])?.contains("Pricing") == true, "outline: navigation has Pricing")
                check(((r.report["outline"] as? [String: Any])?["headings"] as? [String])?.first == "h1: Build things that last", "outline: the h1")
                let sel = r.report["selection"] as? [String: Any]
                check((sel?["html"] as? String)?.contains("All the things") == true && (sel?["computed"] as? [[String: Any]])?.first?["borderRadius"] as? String == "14px", "selector: the card's HTML and computed styles")
                let names = Set(r.saved.map { ($0 as NSString).lastPathComponent })
                check(names.contains("logo.svg") || names.contains(where: { $0.hasPrefix("logo.") }), "assets: the logo is saved (\(r.saved))")
                check(names.contains(where: { $0.hasPrefix("favicon.") }) && names.contains(where: { $0.hasPrefix("image-") }), "assets: favicon and a main image are saved")
                check(r.saved.allSatisfy { FileManager.default.fileExists(atPath: ws.appendingPathComponent($0).path) }, "assets: every saved path exists in the workspace")
                check(text.count < 14100 && text.contains("saved_files"), "report: compact text for Claude (\(text.count) chars)")

                let m = try await SiteCapture.capture(url: page.absoluteString, mobile: true, selector: nil, saveAssets: false, into: ws)
                check(m.images.count == 1 && NSImage(data: m.images[0]) != nil && m.saved.isEmpty, "mobile: one strip of screens, nothing saved when asked not to")
            } catch {
                check(false, "capture threw: \(error)")
            }
            SiteCapture.allowLocal = false
            try? FileManager.default.removeItem(at: dir)
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
}
#endif
