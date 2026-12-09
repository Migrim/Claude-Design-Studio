#if DEBUG
import Foundation

/// `DESIGN_STUDIO_DATA=<folder> Design Studio --storetest`: converts the designs in `<folder>/designs` (copies of real
/// ones will do) to the per-version layout and checks that nothing changes. Refuses to run on the real library.
@MainActor
enum StoreTest {
    static func run() {
        guard let env = ProcessInfo.processInfo.environment["DESIGN_STUDIO_DATA"], !env.isEmpty else {
            print("Set DESIGN_STUDIO_DATA to a scratch folder."); exit(2)
        }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            print((ok ? "  ok   " : "  FAIL ") + name + (detail.isEmpty ? "" : " — " + detail))
        }
        func ms(_ work: () -> Void) -> Double { let t = Date(); work(); return Date().timeIntervalSince(t) * 1000 }
        func bytes(_ id: String) -> Int { (try? Data(contentsOf: Store.url(id)).count) ?? 0 }
        func canon(_ p: Project) -> String { SyncCodec.canonical(p).map(SyncCodec.hash) ?? "unreadable" }

        var sample = Project.new(name: "store test")
        sample.addVersion(DesignVersion(html: "<h1>one</h1>", prompt: "a", at: 1))
        sample.addVersion(DesignVersion(html: "<h1>two</h1>", pages: [DesignPage(name: "index.html", title: "A", html: "<h1>two</h1>"), DesignPage(name: "b.html", title: "B", html: "b")],
                                        files: [DesignFile(path: "x.css", text: "a{}")], prompt: "b", at: 2))
        try? JSONEncoder().encode(sample).write(to: Store.url(sample.id))   // the old layout

        var old: [Project] = []
        let tOld = ms { old = Store.loadAll() }
        let hashes = Dictionary(uniqueKeysWithValues: old.map { ($0.id, canon($0)) })
        let sizeOld = old.reduce(0) { $0 + bytes($1.id) }
        let tFirst = ms { old.forEach(Store.save) }
        Store.flush()
        let sizeNew = old.reduce(0) { $0 + bytes($1.id) }

        var new: [Project] = []
        let tNew = ms { new = Store.loadAll() }
        check("every design loads", new.count == old.count, "\(new.count) of \(old.count)")
        check("no version content is read at load", new.allSatisfy { $0.versions.allSatisfy { !$0.body.isLoaded } })
        let tSave = ms { new.forEach(Store.save) }
        let tWrite = ms { Store.flush() }
        check("saving reads no content", new.allSatisfy { $0.versions.allSatisfy { !$0.body.isLoaded } })
        check("page counts survive without loading", new.first { $0.id == sample.id }?.versions.map(\.isMultiPage) == [false, true])
        let changed = Store.loadAll().filter { canon($0) != hashes[$0.id] }.map(\.name)
        check("content is identical after converting (also what sync sees)", changed.isEmpty, changed.joined(separator: ", "))
        check("the old files are kept as backups", old.allSatisfy { FileManager.default.fileExists(atPath: Store.backups.appendingPathComponent("\($0.id).json").path) })

        var p = Store.load(sample.id)!
        p.versions[0].html = "<h1>edited</h1>"
        p.addVersion(DesignVersion(html: "three", prompt: "c", at: 3))
        let copy = { var c = Store.load(sample.id)!; c.id = "copy-" + c.id; return c }()
        Store.save(p); Store.save(copy)
        check("edits and new versions survive", Store.load(p.id)?.versions.map(\.html) == ["<h1>edited</h1>", "<h1>two</h1>", "three"])
        check("a duplicate gets its own version files", Store.load(copy.id)?.versions.first?.html == "<h1>one</h1>"
              && FileManager.default.fileExists(atPath: Store.versionsFolder(copy.id).path))

        if let trashed = Store.trash(copy.id) {
            let whole = (try? Data(contentsOf: trashed)).flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
            check("a trashed design is complete in one file", whole?.versions.map(\.html) == ["<h1>one</h1>", "<h1>two</h1>"])
            try? FileManager.default.removeItem(at: trashed)
        } else { check("trash", false) }

        let victim = Store.load(p.id)!
        try? FileManager.default.removeItem(at: VersionBody.file(victim.versions[1].body.knownHash!, in: Store.versionsFolder(p.id)))
        check("a design with a missing version file isn't loaded", Store.load(p.id) == nil)
        check("…and sync can't encode it as empty", SyncCodec.canonical(victim) == nil)

        print(String(format: "\n%d designs. Design files: %d KB → %d KB.", old.count, sizeOld / 1024, sizeNew / 1024))
        print(String(format: "Load all: %.1f ms → %.1f ms. Save all, time on the main thread: %.1f ms (writing %.1f ms in the background; first conversion %.0f ms).",
                     tOld, tNew, tSave, tWrite, tFirst))
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 3)
    }
}
#endif
