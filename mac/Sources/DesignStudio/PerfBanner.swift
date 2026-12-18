import SwiftUI

/// Shown over a design that runs slowly in the preview: lighten the preview, or ask Claude to make the design faster.
struct PerfBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let r = model.perfBanner {
            HStack(spacing: 10) {
                Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 14, weight: .semibold)).foregroundStyle(.orange)
                Text(model.perfLite ? "Lighter preview on" : r.fps < 3 ? "Barely runs" : "Runs slowly · about \(Int(r.fps.rounded())) fps")
                    .font(.system(size: 12.5, weight: .medium))
                if model.perfLite {
                    Button("Turn Off") { model.perfLite = false }.buttonStyle(.plain).foregroundStyle(Color.appAccent).font(.system(size: 12.5, weight: .semibold))
                } else {
                    Button("Lighten Preview") { model.perfLite = true }.buttonStyle(.plain).foregroundStyle(Color.appAccent).font(.system(size: 12.5, weight: .semibold))
                        .help("Caps the preview at 30 fps and turns off blur behind panels. The design itself stays as it is.")
                }
                Button { model.optimize() } label: { Label("Optimize", systemImage: "wand.and.sparkles") }
                    .buttonStyle(.plain).foregroundStyle(Color.appAccent).font(.system(size: 12.5, weight: .semibold))
                    .help("Claude makes the design faster right away")
                Button { model.perfDismissed.insert(model.selectedID ?? "") } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 14).frame(height: 34)
            .background {
                // Opaque: glass over a busy page left the blue buttons unreadable.
                Capsule().fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14)))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            }
            .padding(.top, 10)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}

/// Stands in for the preview while a design is optimized, or when it is too heavy to open without asking.
/// In place of the canvas while the design is presented in another window.
struct PresentingHold: View {
    let id: String
    @State private var state = PresentingState.shared

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "play.rectangle.on.rectangle").font(.system(size: 28)).foregroundStyle(.tertiary)
            Text("Presenting in another window").font(.system(size: 15, weight: .semibold))
            Text("The design here is paused until you close it.").font(.system(size: 12.5)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Show Window") { state.front(id) }.buttonStyle(.borderedProminent)
                Button("Stop Presenting") { state.stopAll(id) }
            }
            .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DotGrid())
    }
}

struct OptimizeHold: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let working = model.isOptimizingHere
        VStack(spacing: 12) {
            Image(systemName: "wand.and.sparkles").font(.system(size: 28)).foregroundStyle(.orange)
            Text(working ? "Optimizing design" : "Performance issue detected")
                .font(.system(size: 15, weight: .semibold)).shimmer(working)
            Text(working ? "The preview will open once optimization is complete." : "Optimization is recommended before opening.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
            if !working {
                HStack(spacing: 10) {
                    Button { model.optimize() } label: { Label("Optimize", systemImage: "wand.and.sparkles") }
                        .buttonStyle(.borderedProminent)
                    Button("Open Without Optimizing") { model.openHeavyAnyway() }
                }
                .padding(.top, 4)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DotGrid())
    }
}
