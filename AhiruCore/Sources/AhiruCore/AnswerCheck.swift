// Checking a student's answer to a fresh problem, in code, before Ahiru replies.
//
// Why this exists: the tutor writes its plan (including "they solved it") before it writes
// its message, so it can decide "correct" before doing the arithmetic, then praise a wrong
// answer or work out the right one in front of the student. So when a student answers a
// fresh problem, a separate call solves the problem first and compares. The verdict
// steers the reply, decides what counts as evidence, and, when the answer is wrong, a
// guard keeps the correct answer out of what the student sees (smoke test 5.4).
import Foundation

public struct AnswerCheck: Codable, Hashable, Sendable {
    /// "correct" | "incorrect" | "partly_correct" | "not_an_answer" | "unchecked" (the check itself failed)
    public var verdict: String
    /// The answer the checker worked out. Never shown to the student while they're still working.
    public var correctAnswer: String
    /// Where the student's work goes wrong, for Ahiru's eyes only.
    public var issue: String
    /// The assistant message that posed the problem.
    public var problemMessageId: String

    public init(verdict: String, correctAnswer: String = "", issue: String = "", problemMessageId: String) {
        self.verdict = verdict; self.correctAnswer = correctAnswer; self.issue = issue; self.problemMessageId = problemMessageId
    }

    public var isWrong: Bool { verdict == "incorrect" || verdict == "partly_correct" }
}

let verdicts = ["correct", "incorrect", "partly_correct", "not_an_answer"]

// Keys sort in the order the model should fill them in: solve first, then judge.
private let s: [String: Any] = ["type": "string"]
public let answerCheckSchema: [String: Any] = [
    "type": "object",
    "properties": ["step1_work": s, "step2_correct_answer": s,
                   "step3_verdict": ["type": "string", "enum": verdicts], "step4_issue": s],
    "required": ["step1_work", "step2_correct_answer", "step3_verdict", "step4_issue"],
    "additionalProperties": false,
]

let answerCheckSystem = """
You check a college student's answer to a practice problem their tutor gave them. You do not talk to the student.

Fill in, in this order:
- step1_work: solve the problem yourself, step by step, carefully. Do the arithmetic explicitly.
- step2_correct_answer: the final answer, short, with units if it has them (e.g. "2 A", "6 V", "it stays the same").
- step3_verdict: compare the student's reply with your answer.
  - "correct": their final answer matches (allow rounding, equivalent units, or equivalent wording). Messy or missing work is fine.
  - "partly_correct": part of it is right (e.g. one of two quantities, right method with an arithmetic slip, right number with wrong units).
  - "incorrect": their answer is wrong.
  - "not_an_answer": they asked a question, said they're stuck, or talked about something else instead of answering.
- step4_issue: if not correct, the specific step where their work goes wrong, in one sentence (e.g. "used only the 2 Ω resistor instead of the total 8 Ω"). Otherwise empty.
"""

/// The newest fresh problem Ahiru posed that hasn't been answered correctly yet.
public func openProblem(_ t: StudyThread) -> Message? {
    guard let i = t.messages.lastIndex(where: { $0.role == "assistant" && $0.plan?.fresh_problem == true }) else { return nil }
    let solved = t.messages[(i + 1)...].contains { $0.role == "user" && $0.answerCheck?.verdict == "correct" }
    return solved ? nil : t.messages[i]
}

/// Solve the problem independently and judge the student's reply against it.
public func checkAnswer(problem: Message, answer: String, client: any LLMClient, idle: Duration = defaultIdleTimeout,
                        onChunk: (@Sendable () -> Void)? = nil) async throws -> AnswerCheck {
    let user = """
    THE TUTOR'S MESSAGE (the problem is at the end):
    \(problem.text)

    THE STUDENT'S REPLY:
    \(answer)
    """
    let d = try await client.json(system: answerCheckSystem, user: user, schema: answerCheckSchema, idle: idle, onChunk: onChunk) { d in
        guard let v = d["step3_verdict"] as? String, verdicts.contains(v) else { return "missing verdict" }
        if v != "not_an_answer", ((d["step2_correct_answer"] as? String) ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return "missing answer" }
        return nil
    }
    let str = { (k: String) in ((d[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    return AnswerCheck(verdict: str("step3_verdict"), correctAnswer: String(str("step2_correct_answer").prefix(120)),
                       issue: String(str("step4_issue").prefix(300)), problemMessageId: problem.id)
}

// MARK: - Not giving the answer away

/// Finds a numeric answer (like "2 A") stated in text. Only numeric answers can be guarded
/// in code; for worded answers ("it stays the same") Ahiru relies on the instructions.
public struct AnswerLeakGuard: Sendable {
    let number: String
    let units: [String]
    /// Ways the answer already appears in the problem itself; those aren't leaks.
    let problemText: String

    public init?(answer: String, problem: String) {
        let a = answer.replacingOccurrences(of: "−", with: "-")
        guard let r = a.range(of: #"-?\d+(?:\.\d+)?"#, options: .regularExpression) else { return nil }
        var n = String(a[r])
        if n.contains(".") { while n.hasSuffix("0") { n.removeLast() }; if n.hasSuffix(".") { n.removeLast() } }
        number = n
        let unit = a[r.upperBound...].trimmingCharacters(in: .whitespaces).components(separatedBy: .whitespaces).first ?? ""
        units = unit.isEmpty ? [] : Self.synonyms(unit)
        problemText = problem
    }

    static func synonyms(_ unit: String) -> [String] {
        let table: [[String]] = [["A", "amp", "amps", "ampere", "amperes"], ["V", "volt", "volts"], ["Ω", "Ω", "ohm", "ohms"],
                                 ["W", "watt", "watts"], ["s", "sec", "second", "seconds"], ["J", "joule", "joules"],
                                 ["m", "meter", "meters", "metre", "metres"], ["N", "newton", "newtons"], ["mA"], ["kΩ", "kilohm", "kilohms"]]
        let u = unit.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)"))
        return table.first { $0.contains { $0.caseInsensitiveCompare(u) == .orderedSame } } ?? [u]
    }

    private var numberPattern: String {
        // "2" also matches "2.0" and "2.00"; never part of a longer number like 12 or 2.5.
        "(?<![\\d.])" + NSRegularExpression.escapedPattern(for: number) + (number.contains(".") ? "" : "(?:\\.0+)?") + "(?![\\d]|\\.\\d)"
    }

    /// True if the text states the answer.
    public func leaks(_ text: String) -> Bool {
        if !units.isEmpty {
            let u = units.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            let withUnit = numberPattern + "\\s?(?:" + u + ")(?![\\p{L}])"
            if matches(withUnit, text) && !matches(withUnit, problemText) { return true }
        }
        // "16 / 8 is 2", "I = 2": the number as the result of something, not followed by another unit.
        let result = "(?:=|≈|\\bis|\\bequals|\\bgives|\\bget)\\s*" + numberPattern + "(?!\\s?[\\p{L}Ω])"
        return matches(result, text)
    }

    private func matches(_ pattern: String, _ text: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// Holds streamed text back one sentence at a time and only releases sentences that don't
/// state the answer, so a slip is caught before the student sees it.
final class SentenceGate {
    private let guardrail: AnswerLeakGuard
    private var pending = ""
    private(set) var released = ""
    private(set) var leaked = false
    private let emit: (String) -> Void

    init(_ guardrail: AnswerLeakGuard, emit: @escaping (String) -> Void) { self.guardrail = guardrail; self.emit = emit }

    func push(_ d: String) {
        guard !leaked else { return }
        pending += d
        // Release every complete sentence (ends in . ? ! or a newline, followed by whitespace).
        while let r = pending.range(of: #"[.?!:](?=\s)\s*|\n+"#, options: .regularExpression) {
            let sentence = String(pending[..<r.upperBound])
            if guardrail.leaks(sentence) { leaked = true; return }
            pending.removeSubrange(..<r.upperBound)
            released += sentence
            emit(sentence)
        }
    }

    /// The end of the reply: release what's left if it's safe.
    func end() {
        guard !leaked, !pending.isEmpty else { return }
        if guardrail.leaks(pending) { leaked = true; return }
        released += pending
        emit(pending)
        pending = ""
    }
}

// MARK: - "Just tell me the answer"

/// The answer to the problem a session is about, worked out by the model so code can
/// keep it out of replies until the student is allowed to see it. Today that's never; the
/// planned reveal settings (docs/friction-and-onboarding.md) will decide when it is.
public struct ProblemSolution: Codable, Hashable, Sendable {
    public var answer: String
    public var problem: String
}

private let solveSchema: [String: Any] = [
    "type": "object",
    "properties": ["step1_work": s, "step2_answer": s],
    "required": ["step1_work", "step2_answer"],
    "additionalProperties": false,
]

let solveSystem = """
You solve a practice problem so a tutor knows the answer. You do not talk to the student.
- step1_work: solve it step by step, carefully, doing the arithmetic explicitly.
- step2_answer: the final answer only, short, with units if it has them (e.g. "6 V"). If the text isn't a problem with a definite answer, leave it empty.
"""

/// True when the student is asking to be handed the answer.
public func wantsAnswer(_ text: String) -> Bool {
    let t = text.lowercased().replacingOccurrences(of: "’", with: "'")
    let patterns = [
        #"\b(just|pls|please|can you|could you|can u)\s+(tell|give|show)\s+(me|us)\b(?!\s+(if|whether|why|how|where|a hint))"#,
        #"\b(tell|give|show)\s+me\s+(the|what the|what's the)\s+(final\s+)?(answer|solution|result)"#,
        #"\bwhat('s| is)\s+the\s+(final\s+)?answer\b"#,
        #"\b(i\s+)?(just\s+)?(want|need)\s+the\s+(final\s+)?(answer|solution)\b"#,
        #"\bjust\s+(the\s+)?answer\b"#,
        #"\bsolve\s+it\s+for\s+me\b"#,
    ]
    return patterns.contains { t.range(of: $0, options: .regularExpression) != nil }
}

/// The problem the session is about: the goal it started from, else the student's first message.
func sessionProblem(_ t: StudyThread) -> String {
    let g = t.goal.trimmingCharacters(in: .whitespacesAndNewlines)
    return g.isEmpty ? (t.messages.first { $0.role == "user" }?.text ?? "") : g
}

public func solveProblem(_ problem: String, client: any LLMClient, idle: Duration = defaultIdleTimeout,
                         onChunk: (@Sendable () -> Void)? = nil) async throws -> ProblemSolution {
    let d = try await client.json(system: solveSystem, user: "PROBLEM:\n\(problem)", schema: solveSchema, idle: idle, onChunk: onChunk) { d in
        d["step2_answer"] is String ? nil : "missing answer"
    }
    let answer = ((d["step2_answer"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return ProblemSolution(answer: String(answer.prefix(120)), problem: problem)
}
