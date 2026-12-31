// Data saved in ~/Ahiru as plain JSON. Field names match the files on disk,
// so you can open them in any editor and see exactly what Ahiru keeps.
import Foundation

public struct Segment: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var start: Double?
    public var end: Double?
    public var text: String
    public init(id: String, start: Double?, end: Double?, text: String) {
        self.id = id; self.start = start; self.end = end; self.text = text
    }
}

public enum MarkKind: String, Codable, Sendable { case lost, question }

public struct Mark: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var t: Double
    public var kind: MarkKind
    public var text: String
    public var createdAt: String
    public var done: Bool?
    public init(id: String = newId("m"), t: Double, kind: MarkKind, text: String = "", createdAt: String = nowISO()) {
        self.id = id; self.t = t; self.kind = kind; self.text = text; self.createdAt = createdAt
    }
}

public struct KeyIdea: Codable, Hashable, Sendable {
    public var title: String
    public var explanation: String
    /// Only set when the quote was found word-for-word in the transcript.
    public var quote: String?
    public var unverifiedQuote: String?
    public var segmentIds: [String]
    /// "lecture-quote" | "lecture-cited" | "ahiru"
    public var provenance: String
}

public struct MarkReview: Codable, Hashable, Sendable {
    public var markId: String
    public var context: String
    public var firstStep: String
}

public struct Connection: Codable, Hashable, Sendable {
    public var title: String
    public var explanation: String
    public var segmentIds: [String]
    public var provenance: String
}

public struct Review: Codable, Hashable, Sendable {
    public var summary: String
    public var keyIdeas: [KeyIdea]
    public var marks: [MarkReview]
    public var connection: Connection
    public var provider: String?
    public var local: Bool?
    public var createdAt: String?
}

public struct AudioInfo: Codable, Hashable, Sendable {
    public var ext: String
    /// The file's name in the audio folder. Older recordings don't have one: they're "<class id>.<ext>".
    public var file: String?
    /// Seconds after "Start class" when the recording began (aligns transcript to marks).
    public var startOffset: Double
    public var bytes: Int?
    public var startedAt: String?
    public var endedAt: String?
    public init(ext: String, file: String? = nil, startOffset: Double, startedAt: String = nowISO()) {
        self.ext = ext; self.file = file; self.startOffset = startOffset; self.startedAt = startedAt
    }
}

extension AudioInfo {
    func fileName(_ lectureId: String) -> String { file ?? "\(lectureId).\(ext)" }
}

public struct TranscriptInfo: Codable, Hashable, Sendable {
    public var format: String
    public var hasTimes: Bool
    public var source: String
    public var attachedAt: String
}

public struct CaptureInfo: Codable, Hashable, Sendable {
    public var startedAt: String
    public var endedAt: String?
    public init(startedAt: String, endedAt: String? = nil) { self.startedAt = startedAt; self.endedAt = endedAt }
}

public struct Lecture: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var course: String
    /// "sample" | "imported" | "captured"
    public var kind: String
    public var createdAt: String
    public var updatedAt: String?
    public var segments: [Segment]
    public var notes: String
    public var marks: [Mark]
    public var review: Review?
    public var audio: AudioInfo?
    public var transcript: TranscriptInfo?
    /// "none" | "transcribing" | "ready" | "error"
    public var transcriptStatus: String?
    public var transcriptError: String?
    public var capture: CaptureInfo?

    public init(title: String, course: String, kind: String) {
        id = newId("l"); self.title = title.isEmpty ? "Untitled class" : title; self.course = course
        self.kind = kind; createdAt = nowISO(); segments = []; notes = ""; marks = []
    }

    public var isCapturing: Bool { capture != nil && capture?.endedAt == nil }
    public var hasTranscript: Bool { !segments.isEmpty }

    /// The transcript segment that was playing at class time t.
    public func segment(at t: Double) -> Segment? {
        var best: Segment?
        for s in segments {
            guard let start = s.start else { continue }
            if start <= t { best = s } else { break }
        }
        return best
    }
    public func segment(id: String) -> Segment? { segments.first { $0.id == id } }
}

// MARK: - Study sessions

public struct Plan: Codable, Hashable, Sendable {
    public var student_state: String
    public var their_words: String
    public var belief: String
    public var approach: String
    public var why: String
    public var move: String
    public var fresh_problem: Bool
    public var topic: String
    public var memory_note: String
    public var prerequisite: String
    public var ta_question: String
}

public struct MemoryProposal: Codable, Hashable, Sendable {
    public var text: String
    public var approach: String?
    public var topic: String
    public var evidence: String
    public var threadId: String
    /// "pending" | "saved" | "dismissed"
    public var status: String
}

public struct Message: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// "user" | "assistant"
    public var role: String
    public var text: String
    public var signal: String?
    public var at: String
    public var plan: Plan?
    public var refs: [String]?
    public var provider: String?
    public var local: Bool?
    public var memoryProposal: MemoryProposal?
    /// On a student's reply to a fresh problem: what the answer check found.
    public var answerCheck: AnswerCheck?
    public init(id: String, role: String, text: String, signal: String? = nil, at: String = nowISO()) {
        self.id = id; self.role = role; self.text = text; self.signal = signal; self.at = at
    }
}

public struct Approach: Codable, Hashable, Sendable {
    public var approach: String
    public var messageId: String
    /// "pending" | "didnt_click" | "helped"
    public var outcome: String
    public var topic: String?
}

public struct Evidence: Codable, Hashable, Sendable {
    /// "said_understood" | "solved_with_help" | "solved_fresh"
    public var kind: String
    public var at: String
    public var messageId: String
    public var topic: String?
}

public struct SideTrip: Codable, Hashable, Sendable {
    public var threadId: String
    public var title: String
    public var fromMessageId: String?
    public init(threadId: String, title: String, fromMessageId: String?) { self.threadId = threadId; self.title = title; self.fromMessageId = fromMessageId }
}

public struct Origin: Codable, Hashable, Sendable {
    /// "homework" | "mark" | "idea" | "connection" | "rabbit_hole" | "prerequisite" | "question"
    public var type: String
    public var markId: String?
    public var t: Double?
    public var segmentIds: [String]?
    public var questionId: String?
    public init(type: String, markId: String? = nil, t: Double? = nil, segmentIds: [String]? = nil, questionId: String? = nil) {
        self.type = type; self.markId = markId; self.t = t; self.segmentIds = segmentIds; self.questionId = questionId
    }
}

public struct StudyThread: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var goal: String
    public var lectureId: String?
    public var parentId: String?
    public var branchFromMessageId: String?
    public var origin: Origin
    /// "active" | "paused"
    public var status: String
    public var pausedNote: String?
    public var createdAt: String
    public var updatedAt: String?
    public var messages: [Message]
    public var approaches: [Approach]
    public var evidence: [Evidence]
    public var sideTrips: [SideTrip]?
    /// The session problem's answer, worked out once when the student first asks for it (never shown by itself).
    public var solution: ProblemSolution?

    public init(goal: String, title: String? = nil, lectureId: String? = nil, parentId: String? = nil, branchFromMessageId: String? = nil, origin: Origin) {
        id = newId("t")
        let base = (title?.isEmpty == false ? title! : (goal.isEmpty ? "Study session" : goal))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        self.title = Self.shorten(base, to: 70)
        self.goal = goal; self.lectureId = lectureId; self.parentId = parentId
        self.branchFromMessageId = branchFromMessageId; self.origin = origin
        status = "active"; createdAt = nowISO(); messages = []; approaches = []; evidence = []
    }

    /// Cut at a word boundary and add an ellipsis, so titles never end mid-word.
    static func shorten(_ s: String, to n: Int) -> String {
        guard s.count > n else { return s }
        let cut = s.prefix(n)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }
}

// MARK: - Memory and questions

public struct MemoryItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var approach: String?
    public var topic: String?
    /// "solved_fresh" (Ahiru saw you solve a fresh problem) | "student" (you wrote it)
    public var evidence: String
    /// "ahiru" | "student"
    public var source: String
    public var threadId: String?
    public var enabled: Bool
    public var createdAt: String
    public var updatedAt: String
    public var edited: Bool?
    public init(text: String, approach: String? = nil, topic: String? = nil, evidence: String, source: String, threadId: String? = nil) {
        id = newId("k"); self.text = text; self.approach = approach; self.topic = topic
        self.evidence = evidence; self.source = source; self.threadId = threadId
        enabled = true; createdAt = nowISO(); updatedAt = createdAt
    }
}

public struct SavedQuestion: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var text: String
    /// "research" | "ta"
    public var kind: String
    public var threadId: String?
    public var lectureId: String?
    public var done: Bool
    public var createdAt: String
    public init(text: String, kind: String, threadId: String? = nil, lectureId: String? = nil) {
        id = newId("q"); self.text = text; self.kind = kind; self.threadId = threadId
        self.lectureId = lectureId; done = false; createdAt = nowISO()
    }
}

public struct AhiruSettings: Codable, Hashable, Sendable {
    public var name: String = ""
    public var provider: String = "ollama"
    public var ollamaUrl: String = "http://127.0.0.1:11434"
    public var ollamaModel: String = "qwen3.6:latest"
    public var anthropicModel: String = "claude-opus-5-5"
    public var cloudConsent: Bool = false
    public var whisperModel: String = ""
    public init() {}
    public init(from decoder: Decoder) throws {
        // Tolerate missing keys so older/newer settings files still load.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AhiruSettings()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? d.provider
        ollamaUrl = try c.decodeIfPresent(String.self, forKey: .ollamaUrl) ?? d.ollamaUrl
        ollamaModel = try c.decodeIfPresent(String.self, forKey: .ollamaModel) ?? d.ollamaModel
        anthropicModel = try c.decodeIfPresent(String.self, forKey: .anthropicModel) ?? d.anthropicModel
        cloudConsent = try c.decodeIfPresent(Bool.self, forKey: .cloudConsent) ?? d.cloudConsent
        whisperModel = try c.decodeIfPresent(String.self, forKey: .whisperModel) ?? d.whisperModel
    }
}

// MARK: - Helpers

public func newId(_ prefix: String = "") -> String {
    var bytes = [UInt8](repeating: 0, count: 5)
    for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
    return prefix + bytes.map { String(format: "%02x", $0) }.joined()
}

nonisolated(unsafe) private let isoFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()
public func nowISO() -> String { isoString(Date()) }
public func isoString(_ d: Date) -> String { isoFormatter.string(from: d) }
public func parseISO(_ s: String?) -> Date? {
    guard let s else { return nil }
    return isoFormatter.date(from: s) ?? ISO8601DateFormatter().date(from: s)
}

extension Lecture {
    /// Where a recording sits on the class clock: seconds from "Start class" to the first audio.
    /// 0 when there's no class running to line up with.
    public func recordingOffset(audioStartedAt: Date) -> Double {
        guard isCapturing, let began = parseISO(capture?.startedAt) else { return 0 }
        return max(0, audioStartedAt.timeIntervalSince(began))
    }

    /// The student's first message when they choose to study a moment they marked. The segment
    /// id becomes a link to that part of the lecture.
    public func studyMessage(for mark: Mark) -> String {
        let what = mark.kind == .lost ? "I got lost" : "I had a question"
        let note = mark.text.isEmpty ? "." : ": “\(mark.text)”."
        let link = segment(at: mark.t).map { " Here’s that moment: [\($0.id)]" } ?? ""
        return "At \(formatTime(mark.t)) in lecture \(what)\(note)\(link)"
    }
}
