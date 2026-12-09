import SwiftUI

/// What Claude is waiting for you to decide, like Claude Code's prompts: questions with options, a plan to approve,
/// or a network host to allow. Shown in the chat while the run waits.
struct PermissionCard: View {
    @Environment(AppModel.self) private var model
    let request: PermissionRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch request.kind {
            case .questions(let qs): QuestionsForm(request: request, questions: qs)
            case .plan(let plan): PlanApproval(request: request, plan: plan)
            case .network(let host): NetworkApproval(request: request, host: host)
            case .tool(let ask): ToolApproval(request: request, ask: ask)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
    }
}

private struct CardHeader: View {
    let icon: String
    let title: String
    var body: some View {
        Label(title, systemImage: icon)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.primary)
    }
}

extension PermissionRequest {
    var isQuestions: Bool { if case .questions = kind { return true } else { return false } }
}

/// Claude's questions, shown in the design window in place of the design until they are answered.
struct QuestionsPanel: View {
    let request: PermissionRequest

    var body: some View {
        if case .questions(let qs) = request.kind {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    QuestionsForm(request: request, questions: qs)
                }
                .padding(20)
                .frame(maxWidth: 560, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                .padding(28)
                .frame(maxWidth: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }
}

private struct QuestionsForm: View {
    @Environment(AppModel.self) private var model
    let request: PermissionRequest
    let questions: [PermissionRequest.Question]
    @State private var picked: [Int: Set<String>] = [:]
    @State private var other: [Int: String] = [:]

    var body: some View {
        CardHeader(icon: "questionmark.bubble", title: questions.count == 1 ? "Claude has a question" : "Claude has \(questions.count) questions")
        ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if !q.header.isEmpty {
                        Text(q.header).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    if q.multiSelect { Text("Choose any").font(.system(size: 10.5)).foregroundStyle(.tertiary) }
                }
                Text(q.question).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                ForEach(q.options, id: \.self) { opt in
                    let on = picked[i, default: []].contains(opt.label)
                    Button {
                        var set = picked[i, default: []]
                        if q.multiSelect { if on { set.remove(opt.label) } else { set.insert(opt.label) } } else { set = [opt.label]; other[i] = "" }
                        picked[i] = set
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: on ? (q.multiSelect ? "checkmark.square.fill" : "largecircle.fill.circle")
                                                 : (q.multiSelect ? "square" : "circle"))
                                .foregroundStyle(on ? Color.appAccent : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(opt.label).font(.system(size: 12.5, weight: .medium))
                                if !opt.description.isEmpty {
                                    Text(opt.description).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(on ? Color.primary.opacity(0.09) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Color.primary.opacity(0.25) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                TextField("Something else…", text: Binding(get: { other[i] ?? "" }, set: {
                    other[i] = $0
                    if !q.multiSelect && !$0.isEmpty { picked[i] = [] }
                }), axis: .vertical)
                .textFieldStyle(.roundedBorder).font(.system(size: 12)).lineLimit(1...4)
                .shiftReturnNewline()
            }
            if i < questions.count - 1 { Divider() }
        }
        HStack {
            Button("Skip") { model.answerPrompt(request, .deny("The user skipped the question. Decide yourself and mention what you assumed.")) }
                .help("Let Claude decide")
            Spacer()
            Button("Answer") { model.answerPrompt(request, .answers(answers)) }
                .buttonStyle(.borderedProminent).tint(.primary)
                .disabled(!complete)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .controlSize(.small)
    }

    private func answer(_ i: Int) -> String {
        let typed = (other[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = questions[i].options.map(\.label).filter { picked[i, default: []].contains($0) }
        return (chosen + (typed.isEmpty ? [] : [typed])).joined(separator: ", ")
    }
    private var complete: Bool { questions.indices.allSatisfy { !answer($0).isEmpty } }
    private var answers: [String: String] {
        Dictionary(questions.indices.map { (questions[$0].question, answer($0)) }, uniquingKeysWith: { a, _ in a })
    }
}

private struct PlanApproval: View {
    @Environment(AppModel.self) private var model
    let request: PermissionRequest
    let plan: String
    @State private var feedback = ""

    var body: some View {
        CardHeader(icon: "list.bullet.clipboard", title: "Claude's plan")
        ScrollView {
            MarkdownText(text: plan, size: 12.5).padding(.trailing, 6)
        }
        .frame(maxHeight: 320)
        TextField("What should change? (optional)", text: $feedback, axis: .vertical)
            .textFieldStyle(.roundedBorder).font(.system(size: 12)).lineLimit(1...4)
            .shiftReturnNewline()
        HStack {
            Button("Keep planning") {
                let f = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
                model.answerPrompt(request, .deny(f.isEmpty ? "The user wants you to keep planning before you change anything. Refine the plan." : "The user wants changes to the plan: \(f)"))
            }
            .help("Revise plan")
            Spacer()
            Button("Approve and build") { model.answerPrompt(request, .approve) }
                .buttonStyle(.borderedProminent).tint(.primary)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .controlSize(.small)
    }
}

private struct NetworkApproval: View {
    @Environment(AppModel.self) private var model
    let request: PermissionRequest
    let host: String

    var body: some View {
        CardHeader(icon: "network", title: "Allow a connection?")
        Text("A command Claude is running wants to reach **\(host)**. Commands run in a sandbox and can only reach package registries and CDNs on their own.")
            .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Don't allow") { model.answerPrompt(request, .deny("The user didn't allow connecting to \(host).")) }
            Spacer()
            Button("Allow") { model.answerPrompt(request, .approve) }
                .buttonStyle(.borderedProminent).tint(.primary)
        }
        .controlSize(.small)
    }
}

private struct ToolApproval: View {
    @Environment(AppModel.self) private var model
    let request: PermissionRequest
    let ask: PermissionRequest.ToolAsk

    var body: some View {
        CardHeader(icon: ask.tool == "Bash" ? "terminal" : "hand.raised", title: "Claude wants to: " + ask.title.prefix(1).lowercased() + ask.title.dropFirst())
        if let d = ask.detail, !d.isEmpty {
            Text(d)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        if let r = ask.reason, !r.isEmpty {
            Text(r).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button("Deny") { model.answerPrompt(request, .deny("The user didn't allow this. Find another way, or say what you couldn't do.")) }
            Spacer()
            if !ask.rules.isEmpty {
                Button("Always allow") { model.answerPrompt(request, .approveAlways) }
                    .help("Always allow")
            }
            Button("Allow") { model.answerPrompt(request, .approve) }
                .buttonStyle(.borderedProminent).tint(.primary)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .controlSize(.small)
    }
}

/// Composer toggle: the next request starts in plan mode (Claude plans, you approve, then it builds).
struct PlanFirstToggle: View {
    @Environment(AppModel.self) private var model
    var compact = false
    @State private var hover = false

    var body: some View {
        Button { model.planFirst.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "list.bullet.clipboard").font(.system(size: 11))
                if !compact { Text("Plan").font(.system(size: 11.5, weight: .medium)) }
            }
            .foregroundStyle(model.planFirst ? Color.appAccent : .secondary)
            .padding(.horizontal, 8).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(model.planFirst ? Color.appAccent.opacity(hover ? 0.2 : 0.13) : Color.primary.opacity(hover ? 0.1 : 0.05)))
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hover = $0 }
        .help(model.planFirst ? "Plan mode: on" : "Plan mode: off")
    }
}

extension View {
    /// The box around every field that sends text to Claude.
    func promptBox(focused: Bool, dropping: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return padding(12)
            .background(.background, in: shape)
            .overlay(shape.strokeBorder(dropping ? Color.appAccent : (focused ? Color.appAccent.opacity(0.6) : Color.primary.opacity(0.1)),
                                        style: StrokeStyle(lineWidth: dropping || focused ? 1.5 : 1, dash: dropping ? [5] : [])))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }

    /// For the fields that send text to Claude: ⇧↩ starts a new line, ↩ alone keeps doing what it did.
    func shiftReturnNewline() -> some View {
        onKeyPress(keys: [.return], phases: [.down, .repeat]) { press in
            guard press.modifiers.contains(.shift), !press.modifiers.contains(.command),
                  let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return .ignored }
            editor.insertNewlineIgnoringFieldEditor(nil)       // at the cursor, replacing any selection; undoable
            return .handled
        }
    }
}
