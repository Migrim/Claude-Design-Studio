import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Editor

enum SystemTab: String, CaseIterable, Identifiable {
    case preview = "Preview", tokens = "Tokens", components = "Components", guidelines = "Guidelines", assets = "Assets", css = "CSS"
    var id: String { rawValue }
}

struct SystemEditorView: View {
    @Environment(AppModel.self) var model
    let systemID: String
    @State var tab: SystemTab = .preview
    @AppStorage("systemClaudePanel") var showClaude = true
    @State var confirmDelete = false

    var body: some View {
        let s = model.systems
        if let doc = s.doc(systemID) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Group {
                        switch tab {
                        case .preview: SystemPreviewTab(doc: doc)
                        case .tokens: TokensTab(systemID: systemID)
                        case .components: ComponentsTab(systemID: systemID)
                        case .guidelines: TextTab(systemID: systemID, keyPath: \.guidelines, mono: false,
                                                  placeholder: "Principles, rules, voice… Claude follows these for every design.")
                        case .assets: AssetsTab(systemID: systemID)
                        case .css: TextTab(systemID: systemID, keyPath: \.css, mono: true, placeholder: "tokens.css")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if showClaude {
                        Divider()
                        ClaudeSystemPanel(systemID: systemID, open: { tab = $0 }).frame(width: 320)
                    }
                }
            }
            // The system's name is the window title; double-click it to rename.
            .navigationTitle(Binding(get: { doc.name }, set: { v in
                let name = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { s.update(systemID) { $0.meta.name = name } }
            }))
            .toolbar { editorToolbar(doc: doc) }
            .confirmationDialog("Delete “\(doc.name)”?", isPresented: $confirmDelete) {
                Button("Move to Trash", role: .destructive) { s.delete(systemID); model.openSystems() }
            }
        }
    }
}

extension SystemEditorView {
    @ToolbarContentBuilder
    func editorToolbar(doc: DesignSystemDoc) -> some ToolbarContent {
        let s = model.systems
        let isDefault = s.defaultID == systemID
        ToolbarItem(placement: .navigation) {
            Button { model.openSystems() } label: { Label("All Design Systems", systemImage: "chevron.left") }
                .help("All design systems")
        }
        ToolbarItem(placement: .principal) {
            Picker("Section", selection: $tab) { ForEach(SystemTab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { isDefault }, set: { _ in s.defaultID = systemID })) {
                Label(isDefault ? "Default" : "Make Default", systemImage: isDefault ? "star.fill" : "star")
            }
            .help(isDefault ? "Used for new designs" : "Use this system for new designs")
            Menu {
                Menu("History") {
                    let h = s.history(systemID)
                    if h.isEmpty { Text("No earlier versions yet") }
                    ForEach(h) { e in
                        Button("\(e.date.formatted(date: .abbreviated, time: .shortened)): \(e.label)") { s.restore(systemID, entry: e) }
                    }
                }
                Button("Duplicate") { if let id = s.duplicate(systemID) { model.openSystem(id) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([doc.folder]) }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete = true }
            } label: { Label("More", systemImage: "ellipsis.circle") }
            .help("History, duplicate, delete")
            Toggle(isOn: $showClaude) { Label("Claude", systemImage: "sparkles") }
                .help("Edit with Claude")
        }
    }
}

// MARK: Preview tab

struct SystemPreviewTab: View {
    @Environment(AppModel.self) private var model
    let doc: DesignSystemDoc
    @State private var dark = false

    var body: some View {
        let html = StyleGuide.html(doc, tokens: CSSTokens.parse(doc.css), store: model.systems)
        ZStack(alignment: .topTrailing) {
            WebPreview(html: html, interactive: false, appearance: NSAppearance(named: dark ? .darkAqua : .aqua))
            Picker("", selection: $dark) {
                Image(systemName: "sun.max").tag(false)
                Image(systemName: "moon").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .padding(14)
            .help("Preview light / dark mode")
        }
    }
}

// MARK: Tokens tab

struct TokensTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    @State private var query = ""
    @State private var adding = false

    var body: some View {
        let css = model.systems.doc(systemID)?.css ?? ""
        let tokens = CSSTokens.parse(css).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let hasDark = CSSTokens.hasDarkBlock(css)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("Filter tokens", text: $query).textFieldStyle(.plain)
                }
                .font(.system(size: 12.5))
                .padding(.horizontal, 9).frame(width: 220, height: 28)
                .background(.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.1)))
                Spacer()
                Text(hasDark ? "Light · Dark" : "Light only").font(.system(size: 11)).foregroundStyle(.secondary)
                Button { adding = true } label: { Label("Add Token", systemImage: "plus") }.controlSize(.small)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26, pinnedViews: []) {
                    if tokens.isEmpty {
                        Text(query.isEmpty ? "No tokens yet. Add one, or ask Claude to generate the system." : "No tokens match “\(query)”.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
                    }
                    ForEach(TokenCategory.allCases) { cat in
                        let items = tokens.filter { $0.category == cat }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(cat.rawValue, systemImage: cat.symbol)
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                    .padding(.bottom, 6)
                                ForEach(items) { t in TokenRow(systemID: systemID, token: t, hasDark: hasDark) }
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 900, alignment: .leading)
            }
        }
        .sheet(isPresented: $adding) { AddTokenSheet(systemID: systemID) }
    }
}

struct TokenRow: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let token: CSSToken
    let hasDark: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Text("--\(token.name)")
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
                .frame(width: 210, alignment: .leading)
                .textSelection(.enabled)
            TokenValueEditor(systemID: systemID, token: token, dark: false)
            if hasDark {
                TokenValueEditor(systemID: systemID, token: token, dark: true)
            }
            Button {
                model.systems.update(systemID) { $0.css = CSSTokens.remove($0.css, name: token.name) }
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .opacity(hover ? 1 : 0)
                .help("Delete token")
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hover ? 0.04 : 0)))
        .onHover { hover = $0 }
    }
}

struct TokenValueEditor: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let token: CSSToken
    let dark: Bool

    static let googleFonts = ["Inter", "Geist", "Manrope", "DM Sans", "Plus Jakarta Sans", "Outfit", "Space Grotesk", "Sora",
                              "IBM Plex Sans", "Work Sans", "Poppins", "Montserrat", "Nunito", "Roboto", "Open Sans", "Lato",
                              "Source Sans 3", "Figtree", "Onest", "Instrument Sans", "Playfair Display", "Fraunces", "DM Serif Display",
                              "Lora", "Newsreader", "JetBrains Mono", "IBM Plex Mono", "Space Mono"]

    var body: some View {
        let value = (dark ? token.dark : token.light) ?? ""
        let binding = Binding<String>(get: { value }, set: { write($0) })
        HStack(spacing: 6) {
            if token.category == .colors {
                let color = CSSColor.parse(value)
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: color ?? .clear) },
                    set: { write(CSSColor.hex(NSColor($0))) }
                ), supportsOpacity: true)
                .labelsHidden()
                .frame(width: 34)
                .opacity(value.isEmpty && dark ? 0.35 : 1)
            }
            TextField(dark ? "same as light" : "value", text: binding)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 7).frame(height: 24)
                .background(.background, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.1)))
            if token.isFontFamily && !dark {
                Menu {
                    ForEach(Self.googleFonts, id: \.self) { f in
                        Button(f) {
                            let fallback = f.contains("Mono") ? "ui-monospace, monospace" : (["Playfair Display", "Fraunces", "DM Serif Display", "Lora", "Newsreader"].contains(f) ? "Georgia, serif" : "system-ui, sans-serif")
                            model.systems.update(systemID) {
                                $0.css = CSSTokens.ensureGoogleFont($0.css, family: f)
                                $0.css = CSSTokens.set($0.css, name: token.name, value: "\"\(f)\", \(fallback)", dark: false)
                            }
                        }
                    }
                } label: { Image(systemName: "textformat") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Choose a Google Font")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func write(_ v: String) {
        let clean = v.replacingOccurrences(of: ";", with: "").replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        guard !clean.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.systems.update(systemID) { $0.css = CSSTokens.set($0.css, name: token.name, value: clean, dark: dark) }
    }
}

struct AddTokenSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let systemID: String
    @State private var name = ""
    @State private var value = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Token").font(.system(size: 15, weight: .semibold))
            Field("Name", hint: "Without the leading --, e.g. color-accent or space-10") {
                TextField("color-accent", text: $name).textFieldStyle(.roundedBorder)
            }
            Field("Value") {
                TextField("#ff6a3d", text: $value).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    let n = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "--", with: "").replacingOccurrences(of: " ", with: "-")
                    model.systems.update(systemID) { $0.css = CSSTokens.set($0.css, name: n, value: value, dark: false) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 380)
    }
}

// MARK: Components tab (markup + live preview)

struct ComponentsTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    @State private var dark = false
    @AppStorage("componentsShowCode") private var showCode = false

    var body: some View {
        if let doc = model.systems.doc(systemID) {
            HStack(spacing: 0) {
                if showCode {
                    CodeEditor(text: Binding(get: { doc.components }, set: { v in model.systems.update(systemID) { $0.components = v } }))
                        .frame(minWidth: 320, maxWidth: .infinity)
                    Divider()
                }
                let page = "<!doctype html><html><head><meta charset=\"utf-8\"><style>body{padding:28px} section{margin-bottom:36px}</style></head><body>\(doc.components)</body></html>"
                let marks = model.systemMarks[systemID] ?? []
                ZStack(alignment: .topTrailing) {
                    WebPreview(html: model.systems.render(page, systemID: systemID), inspecting: model.markingComponents,
                               marks: marks.map(\.selector),
                               appearance: NSAppearance(named: dark ? .darkAqua : .aqua),
                               onPick: { sel in model.toggleMark(sel, systemID: systemID) })
                    HStack(spacing: 6) {
                        HeaderButton(symbol: "chevron.left.forwardslash.chevron.right", label: "Code", on: showCode,
                                     help: "Code") { showCode.toggle() }
                        HeaderButton(symbol: "cursorarrow.and.square.on.square.dashed", label: marks.isEmpty ? "Mark" : "Mark · \(marks.count)",
                                     on: model.markingComponents,
                                     help: "Select components") {
                            model.markingComponents.toggle()
                        }
                        Picker("", selection: $dark) { Image(systemName: "sun.max").tag(false); Image(systemName: "moon").tag(true) }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(12)
                }
                .overlay(alignment: .bottom) {
                    if model.markingComponents {
                        Text(marks.isEmpty ? "Click components to mark them for Claude" : "\(marks.count) marked · describe the change in the Claude panel")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 16)
                    }
                }
                .frame(minWidth: 320, maxWidth: .infinity)
            }
        }
    }
}

// MARK: Text tabs (guidelines / CSS)

struct TextTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let keyPath: WritableKeyPath<DesignSystemDoc, String>
    let mono: Bool
    let placeholder: String

    var body: some View {
        if let doc = model.systems.doc(systemID) {
            let binding = Binding<String>(get: { doc[keyPath: keyPath] }, set: { v in model.systems.update(systemID) { $0[keyPath: keyPath] = v } })
            ZStack(alignment: .topLeading) {
                if mono {
                    CodeEditor(text: binding)
                } else {
                    TextEditor(text: binding)
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 28).padding(.vertical, 20)
                        .frame(maxWidth: 860, maxHeight: .infinity)
                        .frame(maxWidth: .infinity)
                }
                if doc[keyPath: keyPath].isEmpty {
                    Text(placeholder).foregroundStyle(.tertiary).padding(.horizontal, mono ? 18 : 34).padding(.vertical, 20).allowsHitTesting(false)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

struct CodeEditor: View {
    @Binding var text: String
    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 12, design: .monospaced))
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .padding(12)
            .background(Color(nsColor: .textBackgroundColor))
    }
}

// MARK: Assets tab

struct AssetsTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    @State private var dropping = false

    var body: some View {
        if let doc = model.systems.doc(systemID) {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button { pick() } label: { Label("Add Files", systemImage: "plus") }.controlSize(.small)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                Divider()
                ScrollView {
                    if doc.meta.assets.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30)).foregroundStyle(.quaternary)
                            Text("Drop logos, images or fonts here").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 90)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                            ForEach(doc.meta.assets) { a in AssetCard(systemID: systemID, doc: doc, asset: a) }
                        }
                        .padding(20)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.appAccent, lineWidth: dropping ? 2 : 0).padding(6))
                .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                    for p in providers {
                        _ = p.loadObject(ofClass: URL.self) { url, _ in
                            if let url { Task { @MainActor in model.systems.addAsset(systemID, from: url) } }
                        }
                    }
                    return true
                }
            }
        }
    }

    private func pick() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        p.allowedContentTypes = [.png, .jpeg, .gif, .webP, .svg, .font, UTType(filenameExtension: "woff2") ?? .data, UTType(filenameExtension: "woff") ?? .data]
        if p.runModal() == .OK { for u in p.urls { model.systems.addAsset(systemID, from: u) } }
    }
}

struct AssetCard: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let doc: DesignSystemDoc
    let asset: DSAsset
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                AssetThumb(url: model.systems.assetURL(doc, asset)).frame(height: 110)
                if hover {
                    Button { model.systems.removeAsset(systemID, file: asset.file) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).padding(6)
                        .background(.regularMaterial, in: Circle()).padding(6)
                        .help("Move to Trash").accessibilityLabel("Move to Trash")
                }
            }
            HStack(spacing: 4) {
                Text("assets/\(asset.file)").font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString("assets/\(asset.file)", forType: .string)
                } label: { Image(systemName: "doc.on.doc").font(.system(size: 10)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Copy path")
            }
            TextField("Describe it (e.g. primary logo, light backgrounds)", text: Binding(
                get: { asset.description },
                set: { v in model.systems.update(systemID) { d in
                    if let i = d.meta.assets.firstIndex(where: { $0.file == asset.file }) { d.meta.assets[i].description = v }
                } }
            ), axis: .vertical)
            .textFieldStyle(.plain).font(.system(size: 11.5)).lineLimit(1...3)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
        .onHover { hover = $0 }
    }
}

