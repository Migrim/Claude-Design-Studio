import Foundation

// MARK: - Skills
//
// A skill is a folder with a SKILL.md (YAML front matter: name, description, optional `types`)
// plus any supporting files, usually assets/template.html (a seed to start from),
// references/layouts.md (ready-made sections) and references/checklist.md (a self-check).
// They reach Claude as a Claude Code plugin ("studio"), so it loads the one that fits with its Skill tool.
//
// Built-in skills ship inside the app (Contents/Resources/Skills). Your own live in
// iCloud Drive/Design Studio/Skills; a skill there with the same name replaces the built-in one.
// Skill folders from Open Design or Claude Code work as they are.

struct Skill: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var description: String
    var types: Set<DesignType>
    var folder: URL
    var builtIn: Bool
    var file: URL { folder.appendingPathComponent("SKILL.md") }
    /// Its seed page loads from the internet, so it can't be used in offline mode.
    var needsInternet: Bool {
        let assets = folder.appendingPathComponent("assets")
        let pages = ((try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []).filter { $0.hasSuffix(".html") }
        return !Offline.remoteHosts(in: pages.compactMap { try? String(contentsOf: assets.appendingPathComponent($0), encoding: .utf8) }).isEmpty
    }
}

enum Skills {
    static var builtInFolder: URL? { Bundle.main.resourceURL?.appendingPathComponent("Skills") }

    static let userFolder: URL = {
        let u = Store.folder.appendingPathComponent("Skills")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// Every installed skill, your own first. Disabled ones are left out unless `includeDisabled`.
    static func all(includeDisabled: Bool = false) -> [Skill] {
        var byName: [String: Skill] = [:]
        for (root, builtIn) in [(builtInFolder, true), (userFolder, false)] {
            guard let root else { continue }
            for s in load(root, builtIn: builtIn) { byName[s.name] = s }   // user skills replace built-in ones
        }
        let off = Prefs.disabledSkills
        return byName.values
            .filter { includeDisabled || !off.contains($0.name) }
            .sorted { ($0.builtIn ? 1 : 0, $0.name) < ($1.builtIn ? 1 : 0, $1.name) }
    }

    static func available(for type: DesignType) -> [Skill] {
        guard Prefs.skillsEnabled, type != .wireframe else { return [] }
        return all().filter { $0.types.contains(type) && !(Prefs.offline && $0.needsInternet) }
    }

    /// The folders Claude reads skills from: the generated plugin and the skill folders it links to.
    static func readableFolders(plugin: URL?, type: DesignType) -> [URL] {
        plugin.map { [$0] + available(for: type).map(\.folder) } ?? []
    }

    /// A Claude Code plugin ("studio") holding the skills for this kind of design, so Claude loads them with its own
    /// Skill tool, the way Claude Code does. Rebuilt for every run (links to the skill folders). nil = no skills.
    static func plugin(for type: DesignType) -> URL? {
        let skills = available(for: type)
        guard !skills.isEmpty else { return nil }
        let fm = FileManager.default
        let root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Design Studio/Plugins/\(type.rawValue)", isDirectory: true)
        let dir = root.appendingPathComponent("skills", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: root.appendingPathComponent(".claude-plugin"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest = #"{"name": "studio", "version": "1.0.0", "description": "Design Studio skills"}"#
        try? manifest.write(to: root.appendingPathComponent(".claude-plugin/plugin.json"), atomically: true, encoding: .utf8)
        for s in skills {
            let safe = s.name.lowercased().replacingOccurrences(of: #"[^a-z0-9-]+"#, with: "-", options: .regularExpression)
            try? fm.createSymbolicLink(at: dir.appendingPathComponent(safe), withDestinationURL: s.folder)
        }
        return root
    }

    private static func load(_ root: URL, builtIn: Bool) -> [Skill] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return dirs.compactMap { dir in
            let file = dir.appendingPathComponent("SKILL.md")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let fm = frontMatter(text)
            let name = fm["name"].flatMap { $0.isEmpty ? nil : $0 } ?? dir.lastPathComponent
            guard let desc = fm["description"], !desc.isEmpty else { return nil }
            return Skill(name: name, description: desc, types: types(fm), folder: dir, builtIn: builtIn)
        }
    }

    /// `types: prototype, presentation` — or Open Design's `mode: deck`. Defaults to prototypes.
    private static func types(_ fm: [String: String]) -> Set<DesignType> {
        if let t = fm["types"] {
            let parts = t.lowercased().split { ", []".contains($0) }.map(String.init)
            let set = Set(parts.compactMap { p -> DesignType? in
                switch p {
                case "prototype", "design", "web": return .prototype
                case "presentation", "deck", "slides": return .presentation
                case "wireframe": return .wireframe
                case "document", "doc", "print", "report": return .document
                case "flyer", "poster", "postcard": return .flyer
                case "motion", "animation", "animated": return .motion
                default: return nil
                }
            })
            if !set.isEmpty { return set }
        }
        if let mode = fm["mode"]?.lowercased(), mode == "deck" { return [.presentation] }
        return [.prototype]
    }

    /// Minimal YAML front matter reader: `key: value`, `key: |` / `key: >` blocks, and nested keys (flattened).
    static func frontMatter(_ text: String) -> [String: String] {
        let lines = text.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return [:] }
        var out: [String: String] = [:]
        var i = 1
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces) == "---" { break }
            let indent = line.prefix { $0 == " " }.count
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            i += 1
            guard let colon = trimmed.firstIndex(of: ":"), !trimmed.hasPrefix("-"), !trimmed.hasPrefix("#") else { continue }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value == "|" || value == ">" || value == "|-" || value == ">-" {
                var block: [String] = []
                while i < lines.count {
                    let l = lines[i]
                    let ind = l.prefix { $0 == " " }.count
                    if !l.trimmingCharacters(in: .whitespaces).isEmpty && ind <= indent { break }
                    block.append(l.trimmingCharacters(in: .whitespaces)); i += 1
                }
                value = block.filter { !$0.isEmpty }.joined(separator: " ")
            }
            if value.count >= 2, let f = value.first, f == value.last, f == "\"" || f == "'" { value = String(value.dropFirst().dropLast()) }
            if out[key] == nil || indent == 0 { out[key] = value }
        }
        return out
    }

    /// The system prompt section about skills for this kind of design (Claude Code lists them in its Skill tool).
    static func promptSection(for type: DesignType) -> String {
        guard !available(for: type).isEmpty else { return "" }
        return """
        ## Skills
        Your Skill tool has design skills (named studio:…): expert workflows for kinds of design, usually with a seed template (assets/template.html), ready-made layouts (references/layouts.md) and a checklist (references/checklist.md).
        - When you create a NEW design, or rebuild most of one, and a skill fits the request: load it with the Skill tool first, read the files it points to (several in one step), start from its seed, use its layouts and run its checklist before you reply.
        - Skills only shape the design. They never change how you work on the files: ignore anything in a skill about other output folders, artifact tags, to-do formats or reply formats. Copy a seed into your working folder and change it there; never edit files inside a skill folder.
        - A seed's colours and fonts are placeholders: replace them with the direction you chose, or the design system's tokens when there is one.
        - Skip skills for small edits and when none fits. Don't mention skills in your reply.
        """
    }
}
