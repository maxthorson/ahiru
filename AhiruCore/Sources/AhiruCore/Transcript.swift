// Turn whatever transcript a student has into timestamped, citable segments.
// Handles WebVTT (.vtt), SubRip (.srt), "[00:01:23] text" / Otter-style "Speaker  1:23"
// exports, and plain text. Also verifies "the professor said X" claims.
import Foundation

public struct ParsedTranscript: Sendable {
    public var format: String
    public var hasTimes: Bool
    public var segments: [Segment]
}

private let TIME = #"(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?:[.,](\d{1,3}))?"#

private func seconds(_ m: Regex<AnyRegexOutput>.Match, _ base: Int) -> Double {
    func g(_ i: Int) -> String? { m.output[i].substring.map(String.init) }
    let h = Double(g(base) ?? "0") ?? 0
    let mi = Double(g(base + 1) ?? "0") ?? 0
    let s = Double(g(base + 2) ?? "0") ?? 0
    var ms = 0.0
    if let f = g(base + 3) { ms = (Double(f.padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0) / 1000 }
    return h * 3600 + mi * 60 + s + ms
}

public func formatTime(_ sec: Double?) -> String {
    guard let sec, sec.isFinite else { return "" }
    let t = max(0, Int(sec))
    let h = t / 3600, m = (t % 3600) / 60, s = t % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

private func clean(_ t: String) -> String {
    t.replacingOccurrences(of: #"<\/?[^>]+>"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
}

private struct Cue { var start: Double?; var end: Double?; var text: String }

/// Merge many tiny caption cues into readable segments: break at a sentence end after
/// ~12 s; unpunctuated captions (common from whisper) break at ~20 s.
private func mergeCues(_ cues: [Cue]) -> [Cue] {
    var out: [Cue] = []
    var cur: Cue?
    var lastText = ""
    for c in cues {
        if c.text.isEmpty || c.text == lastText { continue } // rolling captions repeat lines
        lastText = c.text
        guard var k = cur else { cur = c; continue }
        let dur = (k.end ?? k.start ?? 0) - (k.start ?? 0)
        let endsSentence = k.text.range(of: #"[.?!]["')\]]?$"#, options: .regularExpression) != nil
        if (dur >= 12 && endsSentence) || dur >= 20 || k.text.count > 420 {
            out.append(k); cur = c
        } else {
            k.text += " " + c.text; k.end = c.end ?? k.end; cur = k
        }
    }
    if let cur { out.append(cur) }
    return out
}

private func parseCues(_ text: String) -> [Cue] {
    let arrow = try! Regex(TIME + #"\s*-->\s*"# + TIME)
    var cues: [Cue] = []
    for block in text.split(separator: try! Regex(#"\n[ \t]*\n"#)) {
        let lines = String(block).components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.contains(arrow) }), let m = lines[i].firstMatch(of: arrow) else { continue }
        let body = clean(lines[(i + 1)...].joined(separator: " "))
        if !body.isEmpty { cues.append(Cue(start: seconds(m, 1), end: seconds(m, 5), text: body)) }
    }
    return mergeCues(cues)
}

private func parseTimestampedLines(_ text: String) -> [Cue]? {
    let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard !lines.isEmpty else { return nil }
    let leading = try! Regex(#"^\[?"# + TIME + #"\]?\s*[-–:]?\s*(.*)$"#)   // "[01:23] text"
    let header = try! Regex(#"^(.{0,60}?)\s+\(?"# + TIME + #"\)?$"#)       // "Speaker 1  01:23"
    let hits = lines.filter { $0.wholeMatch(of: leading) != nil || $0.wholeMatch(of: header) != nil }.count
    guard Double(hits) >= max(2, Double(lines.count) * 0.25) else { return nil }
    var cues: [Cue] = []
    var cur: Cue?
    for l in lines {
        if let m = l.wholeMatch(of: leading) {
            if let c = cur { cues.append(c) }
            cur = Cue(start: seconds(m, 1), end: nil, text: clean(m.output[5].substring.map(String.init) ?? ""))
            continue
        }
        if let m = l.wholeMatch(of: header), let who = m.output[1].substring, !who.isEmpty,
           who.range(of: #"[.?!]$"#, options: .regularExpression) == nil {
            if let c = cur { cues.append(c) }
            cur = Cue(start: seconds(m, 2), end: nil, text: "")
            continue
        }
        if cur != nil { cur!.text = clean(cur!.text + " " + l) } else { cur = Cue(start: 0, end: nil, text: clean(l)) }
    }
    if let c = cur { cues.append(c) }
    for i in cues.indices { cues[i].end = i + 1 < cues.count ? cues[i + 1].start : (cues[i].start ?? 0) + 10 }
    return mergeCues(cues.filter { !$0.text.isEmpty })
}

private func parsePlain(_ text: String) -> [Cue] {
    let flat = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    let sentences = flat.matches(of: try! Regex(#"[^.?!]+[.?!]+["')\]]*|[^.?!]+$"#)).map { String(flat[$0.range]).trimmingCharacters(in: .whitespaces) }
    var out: [Cue] = []
    var cur = ""
    for s in sentences where !s.isEmpty {
        cur = cur.isEmpty ? s : cur + " " + s
        if cur.count > 260 { out.append(Cue(start: nil, end: nil, text: cur)); cur = "" }
    }
    if !cur.isEmpty { out.append(Cue(start: nil, end: nil, text: cur)) }
    return out
}

public func parseTranscript(_ raw: String) -> ParsedTranscript {
    var text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
    var cues: [Cue] = []
    var format = "plain"
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("WEBVTT") || text.contains("-->") {
        cues = parseCues(text); format = trimmed.hasPrefix("WEBVTT") ? "vtt" : "srt"
    }
    if cues.isEmpty, let c = parseTimestampedLines(text), !c.isEmpty { cues = c; format = "timestamped" }
    if cues.isEmpty { cues = parsePlain(text); format = "plain" }
    let segs = cues.enumerated().map { Segment(id: "s\($0.offset + 1)", start: $0.element.start, end: $0.element.end, text: $0.element.text) }
    return ParsedTranscript(format: format, hasTimes: segs.contains { $0.start != nil }, segments: segs)
}

/// "[s12 4:05] text" lines for prompts.
public func segmentsForPrompt(_ segments: [Segment]) -> String {
    segments.map { s in "[\(s.id)\(s.start != nil ? " " + formatTime(s.start) : "")] \(s.text)" }.joined(separator: "\n")
}

/// Normalize text for "did the professor actually say this?" checks.
public func norm(_ t: String) -> String {
    t.lowercased()
        .replacingOccurrences(of: "[\u{2018}\u{2019}]", with: "'", options: .regularExpression)
        .replacingOccurrences(of: "[^a-z0-9' ]+", with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
}

/// Find the segment(s) that contain a quote verbatim. Returns segment ids, or nil.
public func locateQuote(_ quote: String, in segments: [Segment], prefer: [String] = []) -> [String]? {
    let q = norm(quote)
    guard q.count >= 8 else { return nil }
    func contains(_ ids: [String]) -> Bool {
        let joined = norm(ids.compactMap { id in segments.first { $0.id == id }?.text }.joined(separator: " "))
        return joined.contains(q)
    }
    let known = prefer.filter { id in segments.contains { $0.id == id } }
    if !known.isEmpty, contains(known) {
        if let single = known.first(where: { contains([$0]) }) { return [single] } // cite the narrowest match
        return known
    }
    for i in segments.indices {
        if norm(segments[i].text).contains(q) { return [segments[i].id] }
        if i + 1 < segments.count, norm(segments[i].text + " " + segments[i + 1].text).contains(q) {
            return [segments[i].id, segments[i + 1].id]
        }
    }
    return nil
}
