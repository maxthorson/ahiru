// After-class review: key ideas grounded in what the professor actually said, the
// student's marks lined up with the transcript, and one connection clearly labeled as
// Ahiru's inference. Quotes are checked against the transcript in code; anything that
// can't be found verbatim is relabeled, never shown as the professor's words.
import Foundation

private func obj(_ props: [String: Any]) -> [String: Any] {
    ["type": "object", "properties": props, "required": Array(props.keys).sorted(), "additionalProperties": false]
}
private let str: [String: Any] = ["type": "string"]
private let ids: [String: Any] = ["type": "array", "items": ["type": "string"]]

public let reviewSchema: [String: Any] = obj([
    "summary": str,
    "key_ideas": ["type": "array", "items": obj(["title": str, "explanation": str, "quote": str, "segment_ids": ids])],
    "marks": ["type": "array", "items": obj(["mark_id": str, "context": str, "first_step": str])],
    "connection": obj(["title": str, "explanation": str, "segment_ids": ids]),
])

let reviewSystem = """
You are Ahiru, helping a college student review a lecture they just attended. You are given the lecture transcript as numbered segments like "[s12 4:05] text", the student's own notes, and moments they marked during class.

Write a SHORT review the student will actually read in 3 minutes:
- summary: 1-2 plain sentences on what the lecture was about.
- key_ideas: the 3 to 5 ideas that matter most. For each: a short title; a 1-3 sentence explanation in your own words; "quote": a short EXACT quote (copied word for word, 6-25 words) from the transcript where the professor says it; "segment_ids": the segment id(s) that contain that quote. Never paraphrase inside "quote".
- marks: for EACH student mark, "mark_id" (as given), "context": one or two sentences on what the professor was saying at that moment (based on the transcript near that time), and "first_step": one small, concrete thing the student could think about or try to start untangling it. Do not fully answer their question; leave the thinking to them.
- connection: ONE interesting link the student might have missed: between two parts of this lecture that the professor didn't explicitly connect, or to an everyday phenomenon, a device, or a nearby topic. It must be something NEW: do not restate an analogy, example, or link the professor already made. Make it short and intriguing enough to be worth a rabbit hole. This is your inference, not something the professor said. "segment_ids" lists the parts of the lecture it builds on.

Write any math as plain text (n², V/R, 3 × 10⁸), never LaTeX: no dollar signs around math and no backslash commands.

Be accurate. Never attribute to the professor anything that is not in the transcript.
"""

public func generateReview(for lecture: Lecture, client: any LLMClient, idle: Duration = defaultIdleTimeout,
                           onChunk: (@Sendable () -> Void)? = nil) async throws -> Review {
    let marks = lecture.marks.map { m in
        "- \(m.id) at \(formatTime(m.t)) (\(m.kind == .lost ? "got lost" : "question")): \(m.text.isEmpty ? "(no note)" : m.text)"
    }
    let user = """
    LECTURE: \(lecture.title)\(lecture.course.isEmpty ? "" : " (\(lecture.course))")

    TRANSCRIPT:
    \(segmentsForPrompt(lecture.segments))

    STUDENT'S NOTES:
    \(lecture.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "(none)" : lecture.notes)

    STUDENT'S MARKS:
    \(marks.isEmpty ? "(none)" : marks.joined(separator: "\n"))
    """
    let data = try await client.json(system: reviewSystem, user: user, schema: reviewSchema, idle: idle, onChunk: onChunk) { d in
        guard let ideas = d["key_ideas"] as? [Any], !ideas.isEmpty else { return "missing key_ideas" }
        guard let c = d["connection"] as? [String: Any], c["explanation"] is String else { return "missing connection" }
        return nil
    }
    var review = verifyReview(data, lecture: lecture)
    review.provider = client.provider.label
    review.local = true
    review.createdAt = nowISO()
    return review
}

/// Check every "the professor said X" claim against the transcript.
public func verifyReview(_ d: [String: Any], lecture: Lecture) -> Review {
    let segs = lecture.segments
    let known = Set(segs.map(\.id))
    let s = { (v: Any?) in (v as? String) ?? "" }
    let prose = { (v: Any?) in plainMath(s(v)) } // for Ahiru's own words; quotes stay exactly as given
    let idList = { (v: Any?) in ((v as? [Any]) ?? []).compactMap { $0 as? String }.filter { known.contains($0) } }

    let ideas: [KeyIdea] = ((d["key_ideas"] as? [[String: Any]]) ?? []).prefix(6).map { k in
        let cited = idList(k["segment_ids"])
        let quote = s(k["quote"])
        let found = quote.isEmpty ? nil : locateQuote(quote, in: segs, prefer: cited)
        return KeyIdea(title: prose(k["title"]), explanation: prose(k["explanation"]),
                       quote: found != nil ? quote : nil,
                       unverifiedQuote: found == nil && !quote.isEmpty ? quote : nil,
                       segmentIds: found ?? cited,
                       provenance: found != nil ? "lecture-quote" : (cited.isEmpty ? "ahiru" : "lecture-cited"))
    }
    let markIds = Set(lecture.marks.map(\.id))
    let marks: [MarkReview] = ((d["marks"] as? [[String: Any]]) ?? []).compactMap { m in
        let id = s(m["mark_id"])
        return markIds.contains(id) ? MarkReview(markId: id, context: prose(m["context"]), firstStep: prose(m["first_step"])) : nil
    }
    let c = (d["connection"] as? [String: Any]) ?? [:]
    return Review(summary: prose(d["summary"]), keyIdeas: ideas, marks: marks,
                  connection: Connection(title: prose(c["title"]), explanation: prose(c["explanation"]), segmentIds: idList(c["segment_ids"]), provenance: "ahiru-inferred"))
}
