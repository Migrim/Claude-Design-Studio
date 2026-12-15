import SwiftUI
import UniformTypeIdentifiers


// MARK: - Home

let brandBanner = #"""
░███████                         ░██                           ░██████      ░██                      ░██ ░██           
░██   ░██                                                     ░██   ░██     ░██                      ░██               
░██    ░██  ░███████   ░███████  ░██ ░████████ ░████████     ░██         ░████████ ░██    ░██  ░████████ ░██ ░███████  
░██    ░██ ░██    ░██ ░██        ░██░██    ░██ ░██    ░██     ░████████     ░██    ░██    ░██ ░██    ░██ ░██░██    ░██ 
░██    ░██ ░█████████  ░███████  ░██░██    ░██ ░██    ░██            ░██    ░██    ░██    ░██ ░██    ░██ ░██░██    ░██ 
░██   ░██  ░██               ░██ ░██░██   ░███ ░██    ░██     ░██   ░██     ░██    ░██   ░███ ░██   ░███ ░██░██    ░██ 
░███████    ░███████   ░███████  ░██ ░█████░██ ░██    ░██      ░██████       ░████  ░█████░██  ░█████░██ ░██ ░███████  
                                           ░██                                                                         
                                     ░███████                                                                          
"""#

/// The banner drawn as solid blocks, as on one-auth.net/design-studio: █ is the letter, ░ its shadow.
struct BrandLogo: View {
    var cell: CGFloat               // width of one character; a row is 1.9 times as tall
    var row: Int? = nil             // one row only (the welcome screen brings them in one by one)

    static let rows = brandBanner.components(separatedBy: "\n").map(Array.init)
    private static let columns = 118

    var body: some View {
        let shown = row.map { [Self.rows[$0]] } ?? Self.rows
        let height = cell * 1.9
        Canvas { g, _ in
            // One path per shade, so touching blocks never add up to a darker seam.
            for (mark, opacity) in [(Character("░"), 0.38), (Character("█"), 1.0)] {
                var path = Path()
                for (y, line) in shown.enumerated() {
                    for (x, c) in line.enumerated() where c == mark {
                        path.addRect(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * height, width: cell + 0.1, height: height + 0.4))
                    }
                }
                g.fill(path, with: .color(.primary.opacity(opacity)))
            }
        }
        .frame(width: cell * CGFloat(Self.columns), height: height * CGFloat(shown.count))
        .drawingGroup()   // drawn once, then only moved while the layout animates
    }
}

@MainActor @Observable
final class TypedPlaceholder {
    var text = ""
    var opacity = 1.0
}

struct HomeView: View {
    @Environment(AppModel.self) var model
    @AppStorage("usageSidebar") private var usageSidebar = false
    /// The example the prompt box is typing out right now, and its opacity (it fades out before the next one).
    /// A separate object, read only by the placeholder text itself, so typing it out doesn't redraw the whole page.
    @State private var typed = TypedPlaceholder()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        // Not scrollable: centred in the window. If the window is too short, the logo steps aside so everything else still fits.
        // A plain height check, not ViewThatFits: that re-measured both layouts on every frame of the usage panel's slide.
        GeometryReader { geo in
            content(banner: geo.size.height >= 560)
                .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Home")
        .checksClaudeSignIn()
        .task(id: model.newType.rawValue + (model.newPreset?.rawValue ?? "")) {
            await typeExamples(model.newPreset?.examples ?? model.newType.examples, placeholder: model.newPreset?.placeholder ?? model.newType.placeholder)
        }
        .inspector(isPresented: $usageSidebar) {
            UsageSidebar()
                .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
        }
    }
}

extension HomeView {
    /// Shows example requests in the prompt box: types one out quickly, holds it, fades it out, types the next.
    /// Pauses while the person is typing. With Reduce Motion, examples just cross-fade.
    func typeExamples(_ examples: [String], placeholder: String) async {
        var order = examples.shuffled()
        if let i = order.firstIndex(of: placeholder) { order.swapAt(0, i) }   // start with the familiar one
        typed.text = order.first ?? ""
        typed.opacity = 1
        var k = 0
        func sleep(_ ms: Int) async -> Bool { (try? await Task.sleep(for: .milliseconds(ms))) != nil }
        while !Task.isCancelled {
            guard await sleep(4500) else { return }                 // let the full example sit
            while !model.homeDraft.isEmpty { guard await sleep(400) else { return } }
            k = (k + 1) % max(order.count, 1)
            let next = order[k]
            withMotion(.easeOut(duration: 0.2)) { typed.opacity = 0 }
            guard await sleep(250) else { return }
            if reduceMotion {
                typed.text = next
                withMotion(.easeIn(duration: 0.2)) { typed.opacity = 1 }
                continue
            }
            typed.text = ""
            typed.opacity = 1
            for ch in next {                                        // even, quick rhythm
                typed.text.append(ch)
                guard await sleep(24) else { return }
            }
        }
    }

    @ViewBuilder
    func content(banner: Bool) -> some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 36) {
            if banner {
                BrandLogo(cell: 5.2)
                    .accessibilityElement()
                    .accessibilityLabel("Design Studio")
            }
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What do you want to design?")
                        .font(.system(size: 28, weight: .semibold))
                        .tracking(-0.4)
                    Text("Describe a screen, page, deck or component. Add screenshots as references.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }
                ComposerView(text: $model.homeDraft,
                             placeholder: model.newPreset?.placeholder ?? model.newType.placeholder,
                             minLines: 3, onSend: model.createFromHome,
                             animatedPlaceholder: typed)
            }
            VStack(spacing: 12) {
                UsageSection()
                ClaudeSignInWarning()
            }
        }
        .frame(maxWidth: 760, alignment: .leading)
        .padding(.horizontal, 40)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
    }
}

struct SectionHeader: View {
    var title: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            trailing
        }
    }
}

