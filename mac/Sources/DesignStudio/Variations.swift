import SwiftUI

/// Home prompt bar menu: how many directions to generate (Off · 2 · 3 · 4).
struct VariationsPill: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let n = model.variationCount
        let on = n > 1
        Menu {
            Picker("Versions", selection: Binding(get: { model.variationCount }, set: { model.variationCount = $0 })) {
                Text("Off").tag(1)
                ForEach(2...4, id: \.self) { Text("\($0) versions").tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "square.grid.2x2.fill" : "square.grid.2x2").font(.system(size: 11))
                if !compact {
                    Text(on ? "\(n) versions" : "Versions").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }
            }
            .foregroundStyle(on ? Color.appAccent : Color.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 8).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? Color.appAccent.opacity(0.13) : Color.primary.opacity(0.05)))
        .help(on ? "Variations: \(n)" : "Variations")
    }
}

/// Chat card while variations are being generated: one row per direction.
struct VariationsProgress: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let s = Int(ctx.date.timeIntervalSince(model.startedAt))
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Designing \(model.variationJobs.count) versions").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text(String(format: "%d:%02d", s / 60, s % 60)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    Button { model.stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 16)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Stop").accessibilityLabel("Stop")
                }
            }
            ForEach(model.variationJobs) { job in
                let writingCode = job.code > 0 || job.live != nil
                HStack(spacing: 8) {
                    Group {
                        if job.done { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        else if job.failed != nil { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                        else { ProgressView().controlSize(.mini) }
                    }
                    .frame(width: 16)
                    Text("\(job.id) · \(job.name)").font(.system(size: 12, weight: .medium))
                    Text(job.done ? "Done" : job.failed ?? (job.phase == .writing && writingCode ? "Building" : job.phase == .writing ? "Writing" : "Thinking"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .shimmer(!job.done && job.failed == nil, style: job.phase == .writing && writingCode ? .ai : .subtle)
                    Spacer()
                    if job.phase == .writing && !job.done {
                        Text(String(format: "%.1f KB", Double(job.code) / 1024)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Canvas grid comparing variations: live while generating, then click one to continue with it.
struct VariationsGrid: View {
    @Environment(AppModel.self) private var model

    private struct Tile: Identifiable { var id: Int; var title: String; var html: String?; var status: String?; var version: Int? }

    private var tiles: [Tile] {
        if !model.variationJobs.isEmpty {
            return model.variationJobs.map { j in
                return Tile(id: j.id, title: "\(j.id) · \(j.name)",
                            html: j.live.map { h in
                                let r = model.systems.render(h, systemID: model.systemID(for: model.project))
                                return model.isDeck ? Deck.wrap(r) : model.isMotion ? Motion.wrap(r, mode: .still(fraction: 0.5, seconds: nil)) : r
                            },
                            status: j.done ? "Finishing…" : (j.failed ?? (j.phase == .writing ? "Building…" : "Thinking…")), version: nil)
            }
        }
        guard let p = model.project else { return [] }
        return (p.variations ?? []).enumerated().compactMap { i, no in
            guard let idx = p.index(ofNumber: no) else { return nil }
            let v = p.versions[idx]
            return Tile(id: i + 1, title: v.prompt.components(separatedBy: ":").first ?? "Variation \(i + 1)",
                        html: model.render(v, deck: p.isDeck), status: nil, version: no)
        }
    }

    var body: some View {
        let items = tiles
        GeometryReader { geo in
            let cols = items.count <= 2 ? max(items.count, 1) : 2
            let rows = Int(ceil(Double(items.count) / Double(cols)))
            let gap: CGFloat = 16
            let w = (geo.size.width - 40 - gap * CGFloat(cols - 1)) / CGFloat(cols)
            let h = (geo.size.height - 40 - gap * CGFloat(rows - 1)) / CGFloat(max(rows, 1))
            VStack(spacing: gap) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: gap) {
                        ForEach(items.dropFirst(r * cols).prefix(cols)) { t in
                            VariationTile(title: t.title, html: t.html, status: t.status,
                                          selected: t.version != nil && model.viewing == model.project?.index(ofNumber: t.version!)) {
                                if let v = t.version, let idx = model.project?.index(ofNumber: v) { model.show(version: idx); model.showVariations = false }
                            }
                            .frame(width: w, height: h - 26)
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(DotGrid())
    }
}

private struct VariationTile: View {
    var title: String
    var html: String?
    var status: String?
    var selected: Bool
    var onPick: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                if let status { Text(status).font(.system(size: 11)).foregroundStyle(.secondary).shimmer() }
                Spacer()
                if status == nil {
                    Text(hover ? "Use this version" : "").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.appAccent)
                }
            }
            .frame(height: 20)
            GeometryReader { g in
                ZStack {
                    Color.white
                    if let html {
                        WebPreview(html: html, interactive: false)
                            .frame(width: 1280, height: g.size.height / max(g.size.width / 1280, 0.01))
                            .scaleEffect(g.size.width / 1280, anchor: .topLeading)
                            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                            .allowsHitTesting(false)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "sparkles").font(.system(size: 20)).foregroundStyle(.tertiary)
                            Text(status ?? "").font(.system(size: 12)).foregroundStyle(.secondary).shimmer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .controlBackgroundColor))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected || hover ? Color.appAccent : Color.primary.opacity(0.1), lineWidth: selected || hover ? 2 : 1))
                .shadow(color: .black.opacity(hover ? 0.12 : 0.05), radius: hover ? 12 : 6, y: 3)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if status == nil { onPick() } }
        .onHover { hover = $0 && status == nil }
        .motion(.easeOut(duration: 0.15), value: hover)
    }
}

/// Chat card: directions planned for this request, editable before the variations are built.
struct DirectionsCard: View {
    @Environment(AppModel.self) private var model
    let plan: AppModel.DirectionPlan

    private func binding(_ i: Int, _ key: WritableKeyPath<Prompting.Direction, String>) -> Binding<String> {
        Binding(get: { model.directionPlan?.directions[safe: i]?[keyPath: key] ?? "" },
                set: { v in if model.directionPlan?.directions.indices.contains(i) == true { model.directionPlan?.directions[i][keyPath: key] = v } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(plan.prompt).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            if plan.planning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Planning \(plan.count) directions for this request").font(.system(size: 13, weight: .medium)).shimmer()
                    Spacer()
                    Button { model.cancelDirections() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 16)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Cancel").accessibilityLabel("Cancel")
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Directions").font(.system(size: 13, weight: .semibold))
                    Text("Edit, remove or add directions, then build them side by side.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                ForEach(Array(plan.directions.enumerated()), id: \.element.id) { i, _ in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(i + 1)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 18, height: 18).background(Color.primary.opacity(0.06), in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Name", text: binding(i, \.name)).textFieldStyle(.plain).font(.system(size: 12.5, weight: .semibold))
                            TextField("What makes this direction different", text: binding(i, \.brief), axis: .vertical)
                                .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1...5)
                                .shiftReturnNewline()
                        }
                        if plan.directions.count > 2 {
                            Button { model.directionPlan?.directions.remove(at: i) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                                .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove direction").accessibilityLabel("Remove direction")
                        }
                    }
                    .padding(10)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                }
                HStack(spacing: 8) {
                    if plan.directions.count < 4 {
                        Button { model.directionPlan?.directions.append(Prompting.Direction(name: "", brief: "")) } label: { Label("Add", systemImage: "plus") }
                    }
                    Button { model.replanDirections() } label: { Label("New ideas", systemImage: "arrow.clockwise") }
                    Spacer()
                    Button("Cancel") { model.cancelDirections() }
                    Button("Build \(plan.directions.count) versions") { model.buildVariations() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .controlSize(.small)
            }
        }
    }
}
