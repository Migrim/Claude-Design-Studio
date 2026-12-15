import SwiftUI

// MARK: - Components placed in designs
//
// A component saved to the library carries data-component="<asset id>" on its root. Wherever Claude places it, the
// attribute stays. The app remembers, per design, the library version each placed copy was made from ("stamp"),
// so it can tell which copies are out of date, update them in every design, or cut the link.

struct ComponentUse: Identifiable, Hashable {
    var pid: String
    var name: String
    var stale: Bool
    var origin = false   // the design the component was saved from
    var id: String { pid }
}

extension AppModel {
    private static let stampKey = "componentStamps"
    private var allStamps: [String: [String: Double]] {
        get { UserDefaults.standard.dictionary(forKey: Self.stampKey) as? [String: [String: Double]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.stampKey) }
    }
    private static let originKey = "componentOrigins"
    func setOrigin(_ asset: String, _ pid: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.originKey) as? [String: String] ?? [:]
        all[asset] = pid
        UserDefaults.standard.set(all, forKey: Self.originKey)
    }
    /// Components saved before origins were recorded (or on another Mac) name their design in the note.
    private func origin(of a: LibraryAsset) -> String? {
        (UserDefaults.standard.dictionary(forKey: Self.originKey) as? [String: String])?[a.id]
            ?? projects.first { a.note.hasPrefix("Saved from \($0.name). ") }?.id
    }

    func stamp(_ pid: String, _ asset: String) -> Double? { allStamps[pid]?[asset] }

    func setStamp(_ pid: String, _ asset: String, _ value: Double?) {
        var all = allStamps
        all[pid, default: [:]][asset] = value
        allStamps = all
    }

    /// Ids of library components found in some HTML.
    nonisolated static func componentIDs(in html: String) -> [String] {
        guard html.contains("data-component=") else { return [] }
        let re = try? NSRegularExpression(pattern: #"data-component="([0-9a-f-]{36})""#)
        var seen: [String] = []
        for m in re?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? [] {
            if let r = Range(m.range(at: 1), in: html), !seen.contains(String(html[r])) { seen.append(String(html[r])) }
        }
        return seen
    }

    /// All the markup of a design's newest version (every page).
    private func sourceText(_ p: Project) -> String {
        guard let v = p.versions.last else { return "" }
        return Workspace.contents(of: v).values.joined(separator: "\n")
    }

    /// Placed components of a design that exist in the library.
    private func placedAssets(_ p: Project) -> [LibraryAsset] {
        Self.componentIDs(in: sourceText(p)).compactMap { assets.asset($0) }
    }

    /// After a design changed: copies seen for the first time are from the library's current version.
    func noteComponents(_ pid: String) {
        guard let p = projects.first(where: { $0.id == pid }) else { return }
        let known = allStamps[pid] ?? [:]
        for a in placedAssets(p) where known[a.id] == nil { setStamp(pid, a.id, a.revision) }
    }

    /// Designs that use the component, and whether their copy is out of date.
    func uses(of assetID: String) -> [ComponentUse] {
        guard let a = assets.asset(assetID) else { return [] }
        let from = origin(of: a)
        return projects.compactMap { p in
            if Self.componentIDs(in: sourceText(p)).contains(assetID) {
                let stamp = allStamps[p.id]?[assetID]
                return ComponentUse(pid: p.id, name: p.name, stale: stamp != nil && a.revision > stamp!)
            }
            // The design it was saved from has no marked copy until its first update.
            guard p.id == from else { return nil }
            return ComponentUse(pid: p.id, name: p.name, stale: a.revision > (allStamps[p.id]?[assetID] ?? a.createdAt), origin: true)
        }
    }

    /// Placed components of the open design whose library version is newer.
    var staleComponents: [LibraryAsset] {
        guard let p = project, let html = currentHTML, html.contains("data-component=") else { return [] }
        let stamps = allStamps[p.id] ?? [:]
        return Self.componentIDs(in: html).compactMap { assets.asset($0) }.filter { a in stamps[a.id].map { a.revision > $0 } ?? false }
    }

    private func updatePrompt(_ list: [LibraryAsset]) -> String {
        let names = list.map { "\($0.name) (data-component=\"\($0.id)\")" }.joined(separator: "; ")
        return "Update the placed components to the current library version: \(names). Replace every element carrying one of these data-component ids with the library file's markup and CSS (merge the CSS into the page, replacing the old rules of that component), keep each element's own text if the layout allows, keep the data-component attribute, keep the design's existing image sources unless the component changed them, and change nothing else. If no element carries an id yet, this design is where the component was saved from: find that element and replace it, adding the attribute."
    }

    /// Has Claude swap every placed copy in the open design for the library's current version.
    func updateComponents() {
        guard !isGenerating, let pid = selectedID else { return }
        saveDirectEdits()
        // What can be swapped directly is done at once; Claude only gets the rest.
        let list = staleComponents.filter { !directUpdate(pid, $0) }
        guard !list.isEmpty else { return }
        var use = composerAssetUse; use.ids = Array(Set(use.ids + list.map(\.id))); composerAssetUse = use
        generate(updatePrompt(list), display: "Update \(list.count) component\(list.count == 1 ? "" : "s") from the library", images: [], kind: .fix) { [weak self] _ in
            for a in list { self?.setStamp(pid, a.id, a.revision) }
        }
    }

    /// Updates one component in every design that has an out-of-date copy, one design after another.
    func updateEverywhere(_ assetID: String, only pid: String? = nil) {
        guard let a = assets.asset(assetID), !isGenerating else { return }
        saveDirectEdits()
        let todo = uses(of: assetID).filter { $0.stale && (pid == nil || $0.pid == pid) }.map(\.pid).filter { !directUpdate($0, a) }
        guard !todo.isEmpty else { return }
        runQueue(todo) { [weak self] pid, next in
            guard let self else { return }
            var use = AssetUse(); use.ids = [assetID]
            self.composerAssetUse = use
            self.generate(self.updatePrompt([a]), display: "Update “\(a.name)” from the library", images: [], kind: .fix) { _ in
                self.setStamp(pid, assetID, a.revision); next()
            }
        }
    }

    /// Cuts the link: the copy stays in the design as plain markup.
    func detachComponent(_ assetID: String, in pid: String) {
        guard !isGenerating, let a = assets.asset(assetID) else { return }
        select(pid)
        generate("Remove the data-component=\"\(assetID)\" attribute from every element in the design. Change nothing else.",
                 display: "Detach “\(a.name)” from the library", images: [], kind: .fix) { [weak self] _ in self?.setStamp(pid, assetID, nil) }
    }

    /// Opens each design in turn and runs `step`; `step` calls `next` when its design is done.
    private func runQueue(_ pids: [String], step: @escaping (String, @escaping () -> Void) -> Void) {
        guard let first = pids.first else { return }
        select(first)
        step(first) { [weak self] in self?.runQueue(Array(pids.dropFirst()), step: step) }
    }
}

/// Where a component is used, with a way to update or detach each copy (the asset detail shows it).
struct ComponentUsesView: View {
    @Environment(AppModel.self) private var model
    let assetID: String

    var body: some View {
        let uses = model.uses(of: assetID)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(uses.isEmpty ? "Not used in any design yet" : "Used in \(uses.count) design\(uses.count == 1 ? "" : "s")")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                let n = uses.filter(\.stale).count
                if n > 1 {
                    Button("Update all") { model.updateEverywhere(assetID) }
                        .buttonStyle(.borderedProminent).controlSize(.small).disabled(model.isGenerating)
                }
            }
            ForEach(uses) { u in
                HStack(spacing: 8) {
                    Image(systemName: u.stale ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(u.stale ? Color.orange : Color.green)
                    Text(u.name).font(.system(size: 12.5)).lineLimit(1)
                    Text(u.stale ? "Out of date" : u.origin ? "Saved from here" : "Up to date").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer()
                    if u.stale { Button("Update") { model.updateEverywhere(assetID, only: u.pid) }.controlSize(.small).disabled(model.isGenerating) }
                    if !u.origin { Button("Detach") { model.detachComponent(assetID, in: u.pid) }.controlSize(.small).disabled(model.isGenerating) }
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}
