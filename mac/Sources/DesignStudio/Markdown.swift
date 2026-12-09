import SwiftUI

/// Claude's replies and notes as Markdown, like Claude Code shows them: paragraphs, headings, lists, quotes and
/// code blocks, with inline bold, italics, `code` and links.
struct MarkdownText: View {
    let text: String
    var size: CGFloat = 13

    enum Block: Hashable {
        case paragraph(String)
        case heading(Int, String)
        case bullet(String, indent: Int, number: String?)
        case quote(String)
        case code(String)
        case rule
    }

    var body: some View {
        let blocks = Self.blocks(text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in view(b) }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(_ b: Block) -> some View {
        switch b {
        case .paragraph(let t):
            Text(Self.inline(t)).font(.system(size: size)).fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let t):
            Text(Self.inline(t)).font(.system(size: size + (level <= 1 ? 3 : level == 2 ? 1.5 : 0.5), weight: .semibold))
                .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        case .bullet(let t, let indent, let number):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number.map { $0 + "." } ?? "•").font(.system(size: size).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(minWidth: 10, alignment: .trailing)
                Text(Self.inline(t)).font(.system(size: size)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 14)
        case .quote(let t):
            Text(Self.inline(t)).font(.system(size: size)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 9)
                .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 2) }
        case .code(let c):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(c).font(.system(size: size - 1.5, design: .monospaced)).padding(8)
            }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .rule:
            Divider()
        }
    }

    /// Parsing is repeated on every redraw of the chat, so results are kept.
    private final class Cached<T> { let value: T; init(_ value: T) { self.value = value } }
    private static let blockCache: NSCache<NSString, Cached<[Block]>> = { let c = NSCache<NSString, Cached<[Block]>>(); c.countLimit = 500; return c }()
    private static let inlineCache: NSCache<NSString, Cached<AttributedString>> = { let c = NSCache<NSString, Cached<AttributedString>>(); c.countLimit = 3000; return c }()

    private static func blocks(_ text: String) -> [Block] {
        if let c = blockCache.object(forKey: text as NSString) { return c.value }
        let out = parse(text)
        blockCache.setObject(Cached(out), forKey: text as NSString)
        return out
    }

    static func inline(_ s: String) -> AttributedString {
        if let c = inlineCache.object(forKey: s as NSString) { return c.value }
        let out = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        inlineCache.setObject(Cached(out), forKey: s as NSString)
        return out
    }

    static func parse(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var code: [String]? = nil
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
        }
        for raw in text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code!.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if line == "---" || line == "***" { flush(); out.append(.rule); continue }
            if let h = line.firstIndex(where: { $0 != "#" }), line.hasPrefix("#"), line[h] == " " {
                flush(); out.append(.heading(line.distance(from: line.startIndex, to: h), String(line[h...]).trimmingCharacters(in: .whitespaces))); continue
            }
            let indent = raw.prefix { $0 == " " }.count / 2
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush(); out.append(.bullet(String(line.dropFirst(2)), indent: indent, number: nil)); continue
            }
            if let dot = line.firstIndex(of: "."), dot > line.startIndex, line[..<dot].allSatisfy(\.isNumber),
               line.index(after: dot) < line.endIndex, line[line.index(after: dot)] == " " {
                flush(); out.append(.bullet(String(line[line.index(dot, offsetBy: 2)...]), indent: indent, number: String(line[..<dot]))); continue
            }
            if line.hasPrefix(">") { flush(); out.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))); continue }
            para.append(line)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }
}
