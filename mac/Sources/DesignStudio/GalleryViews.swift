import SwiftUI
import UniformTypeIdentifiers


// MARK: - Designs gallery

struct GalleryView: View {
    @Environment(AppModel.self) private var model
    var query: String
    @State private var deleting: Project?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let items = model.projects.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            || ($0.summary?.localizedCaseInsensitiveContains(query) ?? false) }
        VStack(spacing: 0) {
            ScrollView {
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "square.grid.2x2").font(.system(size: 30)).foregroundStyle(.quaternary)
                        Text(model.projects.isEmpty ? "No designs yet" : "No designs match “\(query)”")
                            .foregroundStyle(.secondary)
                        if model.projects.isEmpty {
                            Button("New Design") { model.goHome() }.buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 100)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 18, alignment: .top)],
                              alignment: .leading, spacing: 18) {
                        ForEach(items) { p in
                            RecentCard(project: p)
                                .contextMenu {
                                    Button("Open") { model.select(p.id) }
                                    Button("Duplicate") { model.duplicate(p.id) }
                                    Divider()
                                    Button("Delete…", role: .destructive) { deleting = p }
                                }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 1200)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Move to Trash", role: .destructive) { if let d = deleting { model.delete(d.id, undoManager: undoManager) } }
        } message: {
            Text("The design and all its versions go to the Trash. Undo with ⌘Z.")
        }
    }
}

// MARK: - Design card

struct RecentCard: View {
    @Environment(AppModel.self) private var model
    let project: Project
    @State private var hover = false

    var body: some View {
        Button { model.select(project.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                // Render the design at 1280×800 and scale it down to fit the card exactly.
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        if project.versions.isEmpty { DotGrid() } else { Color.white }
                        if let v = project.versions.last {
                            ThumbnailView(html: model.thumbnailHTML(v, for: project), identity: model.thumbnailIdentity(v, for: project), deck: project.isDeck)
                                .frame(width: g.size.width, height: g.size.height)
                                .allowsHitTesting(false)
                        } else {
                            let generating = model.isRunning(project.id)
                            VStack(spacing: 6) {
                                Image(systemName: "sparkles").font(.system(size: 18)).foregroundStyle(.secondary)
                                Text(generating ? "Designing…" : "No design yet")
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                    .shimmer(generating)
                            }
                            .frame(width: g.size.width, height: g.size.height)
                        }
                    }
                }
                .aspectRatio(1280 / 800, contentMode: .fit)
                .clipped()
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Text("\(project.versions.count) version\(project.versions.count == 1 ? "" : "s") · \(Date(timeIntervalSince1970: project.updatedAt / 1000).formatted(.relative(presentation: .named)))")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(hover ? 0.18 : 0.08)))
            .shadow(color: .black.opacity(hover ? 0.10 : 0.03), radius: hover ? 8 : 2, y: hover ? 3 : 1)
            .motion(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

