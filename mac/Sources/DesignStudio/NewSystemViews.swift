import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - New design system

struct NewSystemSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Generate: Claude builds it from what you give it. Starter: a neutral, ready set of tokens, components and
    /// guidelines to edit by hand.
    enum Mode: String, CaseIterable { case generate = "Generate with Claude", starter = "Start from a template" }
    private enum Focus { case name, notes }

    @State private var name = ""
    @State private var notes = ""
    @State private var mode: Mode = .generate
    @State private var sources: [String] = []
    @State private var images: [URL] = []
    @FocusState private var focus: Focus?

    private var busy: Bool { mode == .generate && model.systemJob?.running == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                Text("New Design System").font(.system(size: 15, weight: .semibold))

                HStack(spacing: 4) {
                    ForEach(Mode.allCases, id: \.self) { m in
                        ModeTab(title: m.rawValue, selected: mode == m) { mode = m }
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))

                Field("Name") {
                    TextField("e.g. Acme Product UI", text: $name)
                        .textFieldStyle(.plain).font(.system(size: 12.5))
                        .focused($focus, equals: .name)
                        .modifier(SheetField(focused: focus == .name))
                        .onSubmit { if mode == .generate { focus = .notes } else { create() } }
                }

                // Both modes share one fixed-size area, so the sheet never resizes: only the contents cross-fade.
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 22) {
                        Field("Describe it", optional: true) {
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $notes)
                                .font(.system(size: 12.5))
                                .scrollContentBackground(.hidden)
                                .focused($focus, equals: .notes)
                                .padding(.horizontal, 5).padding(.vertical, 6)
                            if notes.isEmpty {
                                Text("Brand, mood, fonts, colours…")
                                    .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                                    .padding(.horizontal, 10).padding(.vertical, 7).allowsHitTesting(false)
                            }
                        }
                        .frame(height: 88)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(focus == .notes ? Color.appAccent.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: focus == .notes ? 1.5 : 1))
                    }
                    Field("Learn from", optional: true) {
                        SourcesEditor(sources: $sources)
                    }
                    Field("Logos & images", optional: true) {
                        ImageURLPicker(urls: $images)
                    }
                    }
                    .opacity(mode == .generate ? 1 : 0)
                    .allowsHitTesting(mode == .generate)

                    Text("Neutral tokens, components and guidelines, ready to edit.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .opacity(mode == .starter ? 1 : 0)
                }
                .motion(.easeInOut(duration: 0.18), value: mode)
            }
            .padding(24)

            Divider().opacity(0.5)

            HStack(spacing: 8) {
                if busy {
                    Label("Another design system is being generated.", systemImage: "hourglass")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                } else {
                    Text("* optional").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                        .opacity(mode == .generate ? 1 : 0)
                        .motion(.easeInOut(duration: 0.18), value: mode)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SheetButton(prominent: false)).keyboardShortcut(.cancelAction)
                Button { create() } label: {
                    if mode == .generate { Label("Generate", systemImage: "sparkles") } else { Text("Create") }
                }
                .buttonStyle(SheetButton(prominent: true)).keyboardShortcut(.defaultAction).disabled(busy)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 500)
        .onAppear { focus = .name }
    }

    private func create() {
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled system" : name.trimmingCharacters(in: .whitespaces)
        let s = model.systems
        let id: String
        switch mode {
        case .starter: id = s.createStarter(name: title)
        case .generate:
            guard !busy else { return }
            id = s.create(name: title, notes: notes)
            for u in images { s.addAsset(id, from: u, description: "Brand image supplied by the user") }
            let refs = images.filter { $0.pathExtension.lowercased() != "svg" }
                .compactMap { u in (try? Data(contentsOf: u)).flatMap { AppModel.makeAttachment(data: $0, name: u.lastPathComponent) } }
            model.runSystemJob(systemID: id, request: "", isNew: true, sources: sources, images: refs)
        }
        model.openSystem(id)
        dismiss()
    }

    private struct ModeTab: View {
        var title: String
        var selected: Bool
        var action: () -> Void
        var body: some View {
            Button(action: action) {
                Text(title).font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : .secondary)
                    .frame(maxWidth: .infinity).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.primary.opacity(0.10) : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct Field<Content: View>: View {
    var title: String
    var hint: String? = nil
    var optional = false
    @ViewBuilder var content: Content
    init(_ title: String, hint: String? = nil, optional: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title; self.hint = hint; self.optional = optional; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if optional { Text("*").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
            }
            content
            if let hint { Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct SourcesEditor: View {
    @Binding var sources: [String]
    @State private var entry = ""
    @State private var browsing = false
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { browsing = true } label: { GitHubLogo(size: 16).frame(width: 18) }
                    .buttonStyle(SheetButton(prominent: false))
                    .help("Browse your GitHub repositories")
                    .accessibilityLabel("Browse GitHub repositories")
                HStack(spacing: 7) {
                    Image(systemName: "link").font(.system(size: 11)).foregroundStyle(.tertiary)
                    TextField("Website, GitHub repo or folder", text: $entry)
                        .textFieldStyle(.plain).font(.system(size: 12.5))
                        .focused($focused)
                        .onSubmit(add)
                }
                .modifier(SheetField(focused: focused))
                Button("Add", action: add).buttonStyle(SheetButton(prominent: false))
                    .disabled(entry.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Folder…") {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
                    if p.runModal() == .OK { sources += p.urls.map(\.path) }
                }
                .buttonStyle(SheetButton(prominent: false))
            }
            .sheet(isPresented: $browsing) {
                GitHubImportSheet { repo in if !sources.contains(repo) { sources.append(repo) } }
            }
            ForEach(sources, id: \.self) { s in
                HStack(spacing: 8) {
                    Image(systemName: s.hasPrefix("/") ? "folder" : SiteCapture.isSite(s) ? "globe" : "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 14)
                    Text(s).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { sources.removeAll { $0 == s } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.tertiary)
                        .help("Remove source").accessibilityLabel("Remove source")
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            }
        }
    }
    private func add() {
        let s = entry.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !sources.contains(s) else { return }
        sources.append(s); entry = ""
    }
}

struct ImageURLPicker: View {
    @Binding var urls: [URL]
    @State private var dropping = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !urls.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(urls, id: \.self) { u in
                            ZStack(alignment: .topTrailing) {
                                AssetThumb(url: u).frame(width: 64, height: 64)
                                Button { urls.removeAll { $0 == u } } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).offset(x: 5, y: -5)
                            }
                        }
                    }.padding(.top, 6)
                }
            }
            Button { pick() } label: {
                Label("Add logos or images (or drop them here)", systemImage: "photo.badge.plus")
                    .font(.system(size: 12.5))
                    .frame(maxWidth: .infinity).frame(height: 40)
            }
            .buttonStyle(.plain)
            .foregroundStyle(dropping ? Color.appAccent : .secondary)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(dropping ? Color.appAccent.opacity(0.08) : Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(dropping ? Color.appAccent : Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4])))
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in urls.append(url) } } }
                }
                return true
            }
        }
    }
    private func pick() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        p.allowedContentTypes = [.png, .jpeg, .gif, .webP, .svg]
        if p.runModal() == .OK { urls += p.urls }
    }
}

struct AssetThumb: View {
    var url: URL
    var body: some View {
        Group {
            if let img = NSImage(contentsOf: url) {
                Image(nsImage: img).resizable().scaledToFit().padding(6)
            } else {
                Image(systemName: ["woff2", "woff", "ttf", "otf"].contains(url.pathExtension.lowercased()) ? "textformat" : "doc")
                    .font(.system(size: 20)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
    }
}

