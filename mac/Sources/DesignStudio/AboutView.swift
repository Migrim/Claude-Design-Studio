import SwiftUI

/// The About window (Design Studio ▸ About Design Studio): logo, version, the author's GitHub account and the repository.
struct AboutView: View {
    private let account = "Migrim"
    private let repo = "https://github.com/Migrim/Claude-Design-Studio"
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 18) {
            BrandLogo(cell: 2.6)
                .padding(.top, 8)
            Text(appVersionLabel)
                .font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
            Text("Design with Claude: prototypes, decks, documents, motion and 3D, on your Mac.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            Button { openURL(URL(string: "https://github.com/\(account)")!) } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: "https://github.com/\(account).png?size=120")) { img in
                        img.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "person.fill").foregroundStyle(.tertiary)
                    }
                    .frame(width: 40, height: 40).background(Color.primary.opacity(0.06)).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account).font(.system(size: 13.5, weight: .semibold))
                        Text("github.com/\(account)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .padding(12)
                .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Open the GitHub profile")

            HStack(spacing: 10) {
                Button { openURL(URL(string: repo)!) } label: { Label("View on GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                Button { openURL(URL(string: repo + "/releases")!) } label: { Label("Releases", systemImage: "shippingbox") }
                Button { openURL(URL(string: repo + "/issues/new/choose")!) } label: { Label("Report an Issue", systemImage: "exclamationmark.bubble") }
            }
            .controlSize(.small)

            Text("© \(String(Calendar.current.component(.year, from: Date()))) One-Auth").font(.system(size: 11)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 28).padding(.vertical, 22)
        .frame(width: 400)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
