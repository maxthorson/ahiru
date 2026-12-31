// Small shared pieces: provenance labels, cards, tags, and safe markdown with
// tappable lecture citations.
import AhiruCore
import SwiftUI

/// Where a piece of information came from. Shown next to every claim.
enum Provenance {
    case lecture, ahiru, inferred, you
    var label: String {
        switch self {
        case .lecture: "From the lecture"
        case .ahiru: "Ahiru’s summary"
        case .inferred: "Ahiru inferred, not from the lecture"
        case .you: "You wrote"
        }
    }
    var color: Color {
        switch self {
        case .lecture: .blue
        case .ahiru: .purple
        case .inferred: .orange
        case .you: .green
        }
    }
}

struct ProvenanceBadge: View {
    let kind: Provenance
    init(_ kind: Provenance) { self.kind = kind }
    var body: some View { Chip(text: kind.label, color: kind.color, font: .caption2.weight(.semibold)) }
}

struct Tag: View {
    let text: String
    var color: Color = .secondary
    var body: some View { Chip(text: text, color: color, font: .caption.weight(.semibold)) }
}

/// A small labeled capsule. With Increase Contrast the text turns primary and the capsule gets
/// a colored edge, so the label stays readable on any tint.
private struct Chip: View {
    let text: String
    let color: Color
    let font: Font
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let high = contrast == .increased
        Text(text)
            .font(font)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(color.opacity(high ? 0.2 : 0.15), in: Capsule())
            .overlay { if high { Capsule().strokeBorder(color) } }
            // Pure orange/green text on a pale tint is too faint in light mode; leaning toward
            // the primary text color fixes that (and brightens it in dark mode).
            .foregroundStyle(high ? AnyShapeStyle(.primary) : AnyShapeStyle(color.mix(with: .primary, by: 0.35)))
    }
}

struct MarkTag: View {
    let kind: MarkKind
    var body: some View { Tag(text: kind == .lost ? "lost me here" : "question", color: kind == .lost ? .orange : .teal) }
}

struct Card<Content: View>: View {
    var tint: Color? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(CardBackground(tint: tint))
    }
}

private struct CardBackground: ViewModifier {
    let tint: Color?
    func body(content: Content) -> some View {
        if let tint {
            content.tintedSurface(tint, strength: 0.10)
        } else {
            content.plainSurface()
        }
    }
}

/// What the professor said, verbatim, with its time.
struct LectureQuote: View {
    let text: String
    let time: Double?
    var onJump: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(.blue).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text("“\(text)”").textSelection(.enabled)
                HStack(spacing: 6) {
                    ProvenanceBadge(.lecture)
                    if let onJump {
                        Button(time.map(formatTime) ?? "transcript", action: onJump).buttonStyle(.link).font(.caption.monospacedDigit())
                    } else if let time { Text(formatTime(time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
        }
        .padding(8)
        .tintedSurface(.blue, radius: Radius.small, strength: 0.07)
    }
}

/// Minimal, safe markdown: **bold**, *italic*, `code`, ```blocks```, LaTeX math as plain text,
/// and [s12] lecture citations rendered as links that call `onCite`.
struct MarkdownText: View {
    let text: String
    var onCite: (String) -> Void = { _ in }

    private enum Block { case prose(String), code(String) }

    private var blocks: [Block] {
        var out: [Block] = []
        let parts = plainMath(text).components(separatedBy: "```")
        for (i, p) in parts.enumerated() {
            if i % 2 == 1 {
                // Drop an optional language tag on the first line.
                var code = p
                if let nl = code.firstIndex(of: "\n"), !code[..<nl].contains(" ") { code = String(code[code.index(after: nl)...]) }
                out.append(.code(code.trimmingCharacters(in: .newlines)))
            } else if !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(.prose(p.trimmingCharacters(in: .newlines)))
            }
        }
        return out
    }

    private func attributed(_ s: String) -> AttributedString {
        let linked = s.replacingOccurrences(of: #"\[(s\d+(?:,\s*s\d+)*)\]"#, with: "§$1§", options: .regularExpression)
            .replacing(#/§([^§]+)§/#) { m in
                String(m.output.1).split(separator: ",").map { id in
                    "[lecture ↗](ahiru-cite://\(id.trimmingCharacters(in: .whitespaces)))"
                }.joined(separator: " ")
            }
        return (try? AttributedString(markdown: linked, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let c):
                    Text(c)
                        .font(.system(.body, design: .monospaced))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                case .prose(let p):
                    Text(attributed(p)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "ahiru-cite", let id = url.host() { onCite(id); return .handled }
            return .systemAction
        })
    }
}

extension View {
    func sectionTitle() -> some View { font(.title3.weight(.semibold)).padding(.top, 8) }
}

func relativeDate(_ iso: String?) -> String {
    guard let d = parseISO(iso) else { return "" }
    if Calendar.current.isDateInToday(d) { return "today " + d.formatted(date: .omitted, time: .shortened) }
    return d.formatted(.dateTime.month(.abbreviated).day())
}
