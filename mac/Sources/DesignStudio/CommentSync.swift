import AppKit

// A design's comments are kept on one-auth.net as well, so the people it is shared with see them in the web
// editor and can answer. Only for designs set to collaborate (the server has to read them). The app merges
// what the server has with its own list every few seconds while the Comments panel is open.

extension AppModel {
    private static var commentSyncRunning = false

    var commentsOnline: Bool {
        let sync = SyncEngine.shared
        guard sync.enabled, !sync.paused, !sync.needsKey, OneAuthAccount.shared.isSignedIn, let id = selectedID else { return false }
        return sync.collaborates(id: id)
    }

    /// Sharing needs the design readable on the server: turns collaboration on, syncs it, then opens its page on
    /// one-auth.net, where people are invited and view links are made.
    func shareOnWeb(_ id: String) {
        setCollab(id, true)
        Task {
            await SyncEngine.shared.syncAndWait()
            NSWorkspace.shared.open(OneAuthConfig.baseURL.appendingPathComponent("studio/\(id)"))
        }
    }

    /// Turns collaboration on or off for one design: readable in the cloud (comments, live pointers, web editing) or encrypted.
    func setCollab(_ id: String, _ on: Bool) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        var p = projects[i]
        guard SyncEngine.shared.collaborates(p) != on else { return }
        p.collab = on
        projects[i] = p; Store.save(p)
        if SyncEngine.shared.enabled { Task { await SyncEngine.shared.syncNow() } }
    }

    private func commentPath(_ pid: String, _ id: Int? = nil) -> String {
        "api/v1/sync/projects/\(pid)/comments" + (id.map { "/\($0)" } ?? "")
    }

    @discardableResult
    private func commentCall(_ method: String, _ path: String, _ body: [String: Any]? = nil) async -> SyncAPI.Response? {
        let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        return try? await SyncAPI.send(method, path, body: data, headers: data == nil ? [:] : ["Content-Type": "application/json"])
    }

    /// Soon, rather than at the next tick.
    func kickCommentSync() {
        guard commentsOnline else { return }
        Task { await syncComments() }
    }

    func deleteRemoteComments(_ ids: [Int]) {
        guard commentsOnline, !ids.isEmpty, let pid = selectedID else { return }
        Task { for id in ids { await commentCall("DELETE", commentPath(pid, id)) } }
    }

    private static func millis(_ iso: String?) -> Double {
        guard let iso, let d = ISO8601DateFormatter().date(from: iso) else { return Date().timeIntervalSince1970 * 1000 }
        return d.timeIntervalSince1970 * 1000
    }

    func syncComments() async {
        guard commentsOnline, let pid = selectedID, !Self.commentSyncRunning else { return }
        Self.commentSyncRunning = true
        defer { Self.commentSyncRunning = false }
        guard let r = await commentCall("GET", commentPath(pid)), r.ok, let threads = r.json["threads"] as? [[String: Any]] else { return }
        guard let p = projects.first(where: { $0.id == pid }) else { return }

        var list = p.comments ?? []
        let before = list
        var pushes: [(Int, [String: Any])] = []
        var seen = Set<Int>()
        let version = p.versions.isEmpty ? 1 : p.number(at: p.versions.count - 1)

        for t in threads {
            guard let rid = t["id"] as? Int else { continue }
            seen.insert(rid)
            let resolved = t["resolved"] as? Bool ?? false
            let replies = (t["replies"] as? [[String: Any]] ?? []).map {
                CommentReply(author: $0["author"] as? String ?? "", text: $0["text"] as? String ?? "", at: Self.millis($0["at"] as? String))
            }
            if let i = list.firstIndex(where: { $0.remote == rid }) {
                var c = list[i]
                let localResolved = c.resolvedIn != nil
                if c.remoteResolved != resolved {              // changed on the website since the last sync: follow it
                    if resolved && !localResolved { c.resolvedIn = version }
                    if !resolved && localResolved { c.resolvedIn = nil }
                    c.remoteResolved = resolved
                } else if localResolved != resolved {          // changed here: tell the server
                    pushes.append((rid, ["resolved": localResolved]))
                    c.remoteResolved = localResolved
                }
                if let text = t["text"] as? String, text != c.text {
                    if c.author == nil { pushes.append((rid, ["text": c.text])) } else { c.text = text }
                }
                c.replies = replies.isEmpty ? nil : replies
                list[i] = c
            } else {
                list.append(DesignComment(text: t["text"] as? String ?? "", selector: t["selector"] as? String ?? "",
                                          label: t["label"] as? String ?? "", snippet: String((t["html"] as? String ?? "").prefix(1500)),
                                          page: (t["page"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                          at: Self.millis(t["at"] as? String), version: version,
                                          resolvedIn: resolved ? version : nil, remote: rid,
                                          author: t["author"] as? String, replies: replies.isEmpty ? nil : replies, remoteResolved: resolved))
            }
        }
        // Gone from the server: deleted on the website (or by another Mac).
        list.removeAll { $0.remote != nil && !seen.contains($0.remote!) }

        if list != before {
            guard var q = projects.first(where: { $0.id == pid }) else { return }
            q.comments = list.isEmpty ? nil : list
            persist(q)
        }
        for (rid, body) in pushes { await commentCall("POST", commentPath(pid, rid), body) }

        // Written here and not on the server yet.
        for c in list where c.remote == nil {
            var body: [String: Any] = ["text": c.text, "selector": c.selector, "label": c.label, "html": c.snippet, "resolved": c.resolvedIn != nil]
            if let page = c.page { body["page"] = page }
            guard let res = await commentCall("POST", commentPath(pid), body), res.ok, let rid = res.json["id"] as? Int,
                  var q = projects.first(where: { $0.id == pid }), let i = q.comments?.firstIndex(where: { $0.id == c.id }) else { continue }
            q.comments?[i].remote = rid
            q.comments?[i].remoteResolved = c.resolvedIn != nil
            persist(q)
        }
    }
}
