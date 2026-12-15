import SwiftUI

private let modelNotes = [
    "claude-fable-5-2": "For your toughest challenges",
    "claude-opus-5-5": "For complex work and everyday tasks",
    "claude-sonnet-5-5": "Most efficient for simpler tasks",
    "claude-haiku-5-5": "Fastest for quick answers",
]

/// The model and effort button of a prompt box: each model with what it is for, effort on its own row.
struct ModelMenu<Label: View>: View {
    @Binding var model: String
    @Binding var effort: String
    @ViewBuilder var label: Label
    @State private var open = false
    @State private var efforts = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                label
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Model & effort")
        .popover(isPresented: $open, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(modelOptions, id: \.id) { m in
                    MenuRow(on: m.id == model) { model = m.id; open = false } content: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.label).font(.system(size: 13))
                            if let note = modelNotes[m.id] { Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                        }
                    }
                }
                Divider().padding(.vertical, 4)
                MenuRow(on: false) { efforts.toggle() } content: {
                    HStack {
                        Text("Effort").font(.system(size: 13))
                        Spacer()
                        Text(effortOptions.first { $0.id == effort }?.label ?? effort).font(.system(size: 12)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    }
                }
                .popover(isPresented: $efforts, arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(effortOptions, id: \.id) { e in
                            MenuRow(on: e.id == effort) { effort = e.id; efforts = false; open = false } content: {
                                Text(e.label).font(.system(size: 13))
                            }
                        }
                    }
                    .padding(6).frame(width: 170)
                }
            }
            .padding(6).frame(width: 280)
        }
    }
}

private struct MenuRow<Content: View>: View {
    var on: Bool
    var action: () -> Void
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack {
                content
                Spacer(minLength: 8)
                if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.appAccent) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(hover ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
