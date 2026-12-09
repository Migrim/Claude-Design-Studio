#if DEBUG
import Foundation

/// `Design Studio --offlinetest <folder-with-html> <out-folder>`: makes the pages in a folder offline (real downloads),
/// writes the result to `<out-folder>` and checks that nothing is left on the web.
@MainActor
enum OfflineBundleTest {
    static func run(src: String, out: String) {
        Task {
            let dir = URL(fileURLWithPath: src)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: src)) ?? []).filter { $0.hasSuffix(".html") }.sorted()
            let pages = names.compactMap { n in (try? String(contentsOfFile: dir.appendingPathComponent(n).path, encoding: .utf8)).map { DesignPage(name: n, title: n, html: $0) } }
            let before = OfflineBundle.online(pages: pages, files: [])
            print("online before: \(before.count)"); before.forEach { print("  \($0.kind)  \($0.url)") }
            let o = await OfflineBundle.localize(pages: pages, files: [], latinOnly: true) { print("  …\($0)") }
            let after = OfflineBundle.online(pages: o.pages, files: o.files)
            print("downloaded: \(o.downloaded), failed: \(o.failed.count), online after: \(after.count)")
            o.failed.forEach { print("  FAILED \($0.url) \($0.reason)") }
            after.forEach { print("  STILL \($0.url)") }
            o.sources.forEach { print("  \($0.kind)  \($0.path)  \($0.bytes)  <- \($0.url)") }
            try? OfflineBundle.write(o, to: URL(fileURLWithPath: out))
            // putting one back online and re-saving it must round-trip
            if let s = o.sources.first(where: { $0.kind == "image" }) {
                let back = OfflineBundle.putOnline(s, pages: o.pages, files: o.files)
                let again = OfflineBundle.online(pages: back.pages, files: back.files)
                print("put back online: \(s.url) -> online refs now \(again.count) (expected \(after.count + 1))")
            }
            exit(after.isEmpty && o.failed.isEmpty ? 0 : 1)
        }
    }
}
#endif
