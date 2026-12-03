import SwiftUI
import UniformTypeIdentifiers

// MARK: - Projects (folders of designs in the sidebar)
//
// A project groups designs ("Pip app", with its landing page, flyer and pitch deck inside). Each design remembers
// its project (`Project.folderID`); the list of projects lives in one small file next to the designs.

struct DesignFolder: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var createdAt: Double
}

enum FolderStore {
    /// Not ".json": every .json file in the folder is read as a design.
    static var url: URL { Store.folder.appendingPathComponent("Projects.dsfolders") }

    static func load() -> [DesignFolder] {
        guard let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([DesignFolder].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [DesignFolder]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// What the sidebar drags: a design, by id.
struct DraggedDesign: Codable, Transferable {
    var id: String
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .data)
    }
}

extension AppModel {
    /// The project a design is in (nil when it has none, or the project no longer exists).
    func folder(of p: Project) -> DesignFolder? {
        p.folderID.flatMap { id in folders.first { $0.id == id } }
    }

    /// Designs in a project (not archived), in the library's order.
    func designs(in folder: DesignFolder) -> [Project] { activeProjects.filter { $0.folderID == folder.id } }

    /// Designs that are in no project (not archived).
    var ungroupedProjects: [Project] { activeProjects.filter { folder(of: $0) == nil } }

    /// Makes a project, optionally with a design already in it. Returns its id.
    @discardableResult
    func createFolder(named name: String, adding designID: String? = nil) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        let f = DesignFolder(id: UUID().uuidString.lowercased(), name: n, createdAt: Date().timeIntervalSince1970 * 1000)
        folders.append(f)
        if let designID { move(designID, to: f.id) }
        return f.id
    }

    func renameFolder(_ id: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].name = n
    }

    /// Deletes the project only: its designs stay in the library.
    func deleteFolder(_ id: String) {
        for i in projects.indices where projects[i].folderID == id { projects[i].folderID = nil; Store.save(projects[i]) }
        folders.removeAll { $0.id == id }
    }

    /// Puts a design in a project (nil = takes it out). Not an edit: the design keeps its date and place.
    func move(_ designID: String, to folderID: String?) {
        guard let i = projects.firstIndex(where: { $0.id == designID }), projects[i].folderID != folderID else { return }
        projects[i].folderID = folderID
        Store.save(projects[i])
    }
}
