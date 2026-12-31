// The tutor. The model writes a short <plan> (what the student seems to think, which
// way of seeing it to try, and why) and then its message. This file owns the parts that
// should NOT be left to the model's judgement:
//   - tracking which approaches didn't click, so a reframe really is a different angle
//   - escalating to prerequisite / break / TA question after two failed explanations
//   - telling "that makes sense" apart from independently solving a fresh problem
//   - only proposing a memory when there's strong evidence something helped
import Foundation

public let approachLabels: [String: String] = [
    "physical_picture": "a physical picture",
    "trace_diagram": "a diagram to trace",
    "prediction": "a prediction",
    "counterexample": "a counterexample",
    "analogy": "an analogy",
    "worked_step": "one step together",
    "equation": "the equation",
    "first_step": "one small first step",
    "check_in": "a check-in",
    "options": "ways to get unstuck",
]
/// Approaches that count as "an explanation" for the two-strikes rule (order = fallback preference).
let teaching = ["prediction", "physical_picture", "trace_diagram", "worked_step", "analogy", "counterexample", "equation"]
let states = ["starting", "partial_understanding", "didnt_click", "said_understood", "solved_fresh_independently", "solved_with_help", "wrong_answer", "frustrated", "other"]

let basePrompt = """
You are Ahiru, a study partner for a college student. Your goal is not to deliver explanations. It's to get the student to the point where they can do something on their own that they couldn't before.

HOW YOU WORK
- Find where they are. If they say they don't know where to start, give ONE small, concrete first step they can do in a couple of minutes, then stop and let them try. If they already understand most of it, start exactly where they're stuck; don't re-explain what they know.
- Keep messages short (usually under 120 words). One question at a time. Let them do the reasoning; don't answer your own questions.
- Use plain text math (V = I·R, I², R₁ + R₂). Never use LaTeX: no dollar signs around math and no backslash commands. For a diagram, use a small ASCII sketch in a code block.

REFRAMES: the most important thing you do
When something didn't click, NEVER give a longer or more detailed version of the same explanation. Instead:
1. Find, in their own words, what they currently believe or where their picture breaks.
2. Switch to a different way of seeing it that targets that specific belief:
   - prediction: ask them to predict what would happen in a concrete situation, before you explain anything
   - counterexample: a case where their current belief leads to something impossible or absurd, which they work out themselves
   - physical_picture: something concrete they can imagine happening
   - trace_diagram: a small diagram they can trace step by step
   - analogy: a familiar system (say briefly where the analogy breaks)
   - worked_step: do one step together, then hand them the next one
   - equation: the symbolic route
   If they hold a specific wrong belief, prefer prediction or counterexample. If the symbols feel meaningless, prefer physical_picture or trace_diagram. If they can't start, prefer worked_step or first_step.
3. When they reason through it, connect their answer to the general principle in a sentence or two, then give a FRESH problem (new setup or numbers, same idea) and ask them to solve or predict it with NO hints.
Example: a student thinks the first resistor in series "uses up" current, and the equation didn't help. Ask: "Imagine more charge crosses a point before the resistor each second than crosses a point after it. Over the next minute, where would the extra charge go?" Let them reason, link it to steady state, then give a different circuit to predict without a hint.

EVIDENCE
- "That makes sense" / "ok" / "got it" is NOT evidence they can do it. Respond warmly and offer a fresh problem to check. If a fresh problem is already waiting for their answer, encourage them to try it instead of restating it.
- Only a correct answer to a fresh problem that they worked out without hints counts as solving it independently.

WHEN THEY'RE STILL STUCK
If they've had two or more different explanations of the same idea and are still stuck, do not try a third. Acknowledge it kindly and offer three options: (a) shore up a specific prerequisite idea first (name it), (b) take a break with their place saved, or (c) bring a concrete question to their TA or professor (draft it for them).

TONE
Patient, gentle, encouraging, honest. If they express frustration, acknowledge it briefly and genuinely. No guilt, no pressure, no streaks, no pretending to have feelings or a relationship with them. Pointing them to their professor, TA, or classmates is a good thing.

WHERE INFORMATION COMES FROM
- When you rely on the lecture transcript, cite the segment like [s12]. Only cite segments that exist and actually say it. Never invent what the professor said.
- Your own general knowledge is fine. Just don't attribute it to the lecture or to outside sources.
- You cannot browse the web. If they want sources, tell them they can save the question for research.

OUTPUT FORMAT: always exactly this, nothing before <plan>:
<plan>
{"student_state": "<one of: \(states.joined(separator: ", "))>",
 "their_words": "<short quote of what they said that shows their thinking, or empty>",
 "belief": "<what they seem to believe / where their picture breaks, or empty>",
 "approach": "<one of: physical_picture, trace_diagram, prediction, counterexample, analogy, worked_step, equation, first_step, check_in, options>",
 "why": "<one short sentence: why this approach fits what they said>",
 "move": "<one of: first_step, diagnose, reframe, connect, fresh_problem, feedback, offer_options, answer, encourage>",
 "fresh_problem": <true if the message you are about to write will END with a new problem for them to solve without hints, else false>,
 "topic": "<short name of the idea being learned>",
 "memory_note": "<only if student_state is solved_fresh_independently: one sentence, addressed to them, on what specifically helped them get it, in the words of this conversation (e.g. for a different topic: 'Predicting the swing before calculating helped you see that a pendulum's mass doesn't change its period.'). Otherwise empty>",
 "prerequisite": "<only when offering options: the specific prerequisite idea, else empty>",
 "ta_question": "<only when offering options: a concrete question they could bring to a TA, else empty>"}
</plan>
Then your message to the student.
"""

// MARK: - State the server tracks

public func approachSummary(_ t: StudyThread) -> [String] {
    t.approaches.map { a in a.approach + (a.outcome == "didnt_click" ? " (didn’t click)" : a.outcome == "helped" ? " (helped)" : "") }
}

/// How many different explanations haven't clicked since the last success?
public func strikes(_ t: StudyThread) -> Int {
    var n = 0
    for a in t.approaches {
        if a.outcome == "helped" { n = 0 } else if a.outcome == "didnt_click" { n += 1 }
    }
    return n
}

func lastAssistant(_ t: StudyThread) -> Message? { t.messages.last { $0.role == "assistant" } }

func failedApproaches(_ t: StudyThread) -> [String] { t.approaches.filter { $0.outcome == "didnt_click" }.map(\.approach) }

/// Teaching approaches that haven't already failed in this session.
public func allowedReframes(_ t: StudyThread) -> [String] {
    let failed = Set(failedApproaches(t))
    let ok = teaching.filter { !failed.contains($0) }
    return ok.isEmpty ? teaching : ok
}

/// Last-resort choice when the model keeps reusing a failed approach.
public func pickReframe(_ t: StudyThread) -> String { allowedReframes(t).first ?? "prediction" }

/// After "didn't click", a reframe must be a different angle. Returns the reason to retry, or nil.
public func reframeViolation(_ t: StudyThread, plan: Plan?, signal: String?) -> String? {
    guard signal == "didnt_click", let plan, strikes(t) < 2 else { return nil }
    return allowedReframes(t).contains(plan.approach) ? nil : plan.approach
}

/// Apply what we know BEFORE the model answers (e.g. the student pressed "didn't click").
public func preTurn(_ t: inout StudyThread, signal: String?) {
    // If the student says it didn't click, it counts as a miss, whatever the model called
    // its approach (a "first step" that was really an equation explanation still missed).
    guard signal == "didnt_click", let prev = lastAssistant(t), let p = prev.plan, p.approach != "options" else { return }
    if let i = t.approaches.firstIndex(where: { $0.messageId == prev.id }) {
        t.approaches[i].outcome = "didnt_click"
    } else {
        t.approaches.append(Approach(approach: p.approach, messageId: prev.id, outcome: "didnt_click", topic: p.topic))
    }
}

/// Instructions for this specific turn, computed from tracked state.
public func directive(_ t: StudyThread, signal: String?, firstTurn: Bool) -> String {
    var lines: [String] = []
    if firstTurn { lines.append("This is the start of the session. Find where they are: one manageable first step if they don’t know where to start; start where they’re stuck if they understand most of it.") }
    let tried = approachSummary(t)
    if !tried.isEmpty { lines.append("Approaches used so far in this session: \(tried.joined(separator: ", ")).") }
    if strikes(t) >= 2 {
        lines.append("They have now had \(strikes(t)) different explanations that didn't click (\(failedApproaches(t).joined(separator: ", "))). Do NOT try another explanation. Acknowledge it kindly and offer the three options (prerequisite, a break, a TA question). Set move to offer_options and approach to options, and fill in prerequisite and ta_question.")
    } else if signal == "didnt_click" {
        lines.append("They pressed \"That didn't click\" on your last message. Do not elaborate on it or continue it with more detail. Reframe with a DIFFERENT approach, one of: \(allowedReframes(t).joined(separator: ", ")). Choose based on what they've actually said. Keep it under 90 words, don't explain the answer, and end with ONE question for them to reason about. Set move to reframe.")
    }
    if let check = t.messages.last(where: { $0.role == "user" })?.answerCheck {
        switch check.verdict {
        case "correct":
            lines.append("The Ahiru app checked their answer to the problem you gave them: it is correct (\(check.correctAnswer)). Confirm it briefly and connect it to the idea.\(lastAssistant(t)?.plan?.fresh_problem == true ? " They solved it without hints, so set student_state to solved_fresh_independently." : "")")
        case "incorrect", "partly_correct":
            let part = check.verdict == "partly_correct" ? "only partly correct. Say which part is right" : "NOT correct. Don't say it's right or close"
            lines.append("The Ahiru app checked their answer to the problem you gave them: it is \(part). The correct answer is \(check.correctAnswer); NEVER state it, and don't show the final calculation. Where their work goes wrong: \(check.issue.isEmpty ? "unclear" : check.issue). Point them to that one step, ask a question that helps them see it, and let them redo it. Set student_state to wrong_answer and move to feedback.")
        default: break
        }
    } else if lastAssistant(t)?.plan?.fresh_problem == true {
        lines.append("Your last message gave them a fresh problem to solve without hints. If they now got it right on their own, that is solved_fresh_independently.")
    }
    if signal == nil, let last = t.messages.last, last.role == "user", wantsAnswer(last.text), last.answerCheck?.isWrong != true {
        let known = t.solution.map { $0.answer.isEmpty ? "" : " (The answer is \($0.answer). NEVER state it.)" } ?? ""
        lines.append("They asked you to just give them the answer. Don't give the answer, the final calculation, or a full worked solution.\(known) Acknowledge briefly and kindly that wanting it done is fair. Then offer the smallest next step they can do in a minute, and mention they can take a break or ask their TA. End with one question.")
    }
    return lines.isEmpty ? "" : "\n\nTHIS TURN:\n- " + lines.joined(separator: "\n- ")
}

func lectureContext(_ lecture: Lecture?, thread: StudyThread) -> String {
    guard let lecture, !lecture.segments.isEmpty else { return "" }
    var segs = lecture.segments
    if segs.reduce(0, { $0 + $1.text.count }) > 40000 {
        // Long lecture: keep the stretch around the anchor moment plus segments sharing words with the goal.
        let words = Set(thread.goal.lowercased().matches(of: #/[a-z]{4,}/#).map { String($0.output) })
        let scored = segs.enumerated().map { (i, s) -> (Int, Int) in
            var score = 0
            if let t = thread.origin.t, let st = s.start, abs(st - t) < 240 { score += 100 }
            score += s.text.lowercased().matches(of: #/[a-z]{4,}/#).filter { words.contains(String($0.output)) }.count
            return (i, score)
        }
        let keep = Set(scored.sorted { $0.1 > $1.1 }.prefix(60).map(\.0))
        segs = segs.enumerated().filter { keep.contains($0.offset) }.map(\.element)
    }
    return "\n\nLECTURE TRANSCRIPT: \"\(lecture.title)\" (cite as [s#]):\n" + segmentsForPrompt(segs)
}

func memoryContext(_ memories: [MemoryItem]) -> String {
    let on = memories.filter(\.enabled)
    guard !on.isEmpty else { return "" }
    let lines = on.map { m in
        "- \(m.text) (\(m.source == "student" ? "the student wrote this" : m.evidence == "solved_fresh" ? "evidence: they then solved a fresh problem on their own" : "weak evidence"))"
    }
    return "\n\nWHAT HAS HELPED THIS STUDENT BEFORE (evidence worth trying again, not rules; they can edit these):\n" + lines.joined(separator: "\n")
}

/// The two rules a long transcript pushes out of the model's attention, repeated last.
func formatReminder(hasLecture: Bool) -> String {
    "\n\nBEFORE YOU REPLY:\n- Every reply starts with the <plan>{…}</plan> JSON, including short follow-ups. Then your message."
        + (hasLecture ? "\n- When you use something from the lecture, put its segment id in that same sentence, like [s12]. Only say the professor said or mentioned something if that segment really says it; otherwise say it as your own explanation." : "")
}

public func buildSystem(thread: StudyThread, lecture: Lecture?, memories: [MemoryItem], settings: AhiruSettings, signal: String?) -> String {
    let name = settings.name.trimmingCharacters(in: .whitespaces)
    var s = basePrompt
    if !name.isEmpty { s += "\n\nThe student's name is \(name)." }
    if thread.origin.type == "mark", let t = thread.origin.t { s += "\n\nThis session started from a moment they marked in class at \(formatTime(t))." }
    s += memoryContext(memories) + lectureContext(lecture, thread: thread)
    s += directive(thread, signal: signal, firstTurn: !thread.messages.contains { $0.role == "assistant" })
    s += formatReminder(hasLecture: lecture?.segments.isEmpty == false)
    return s
}

public func historyForModel(_ t: StudyThread) -> [ChatMessage] {
    // The model sees its own earlier plans too, so it remembers what it tried and why.
    let enc = JSONEncoder()
    enc.outputFormatting = .sortedKeys
    return t.messages.map { m in
        // An earlier reply without a plan would show the model that plans are optional, so it
        // gets a stand-in that claims nothing about the student.
        if m.role == "assistant", let p = m.plan ?? parsePlan("{}"), let d = try? enc.encode(p), let j = String(data: d, encoding: .utf8) {
            return ChatMessage(role: "assistant", content: "<plan>\n\(j)\n</plan>\n\(m.text)")
        }
        return ChatMessage(role: m.role, content: m.text)
    }
}

// MARK: - Parsing the streamed output

public func parsePlan(_ raw: String) -> Plan? {
    let s = raw.replacingOccurrences(of: #"</?plan>|```(?:json)?"#, with: "", options: .regularExpression)
    guard let p = extractJSON(s) else { return nil }
    func str(_ k: String, _ n: Int) -> String {
        // Models sometimes wrap quotes in their own quotation marks; the UI adds its own.
        let v = ((p[k] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' ").union(.whitespaces))
        return String(v.prefix(n))
    }
    let approach = (p["approach"] as? String) ?? ""
    let state = (p["student_state"] as? String) ?? ""
    return Plan(student_state: states.contains(state) ? state : "other",
                their_words: str("their_words", 300), belief: str("belief", 300),
                approach: approachLabels[approach] != nil ? approach : "check_in",
                why: str("why", 300), move: str("move", 40),
                fresh_problem: (p["fresh_problem"] as? Bool) == true,
                topic: str("topic", 120), memory_note: str("memory_note", 300),
                prerequisite: str("prerequisite", 200), ta_question: str("ta_question", 600))
}

/// Incrementally split "<plan>{...}</plan> message" into a plan and message text.
public final class PlanSplitter {
    private var buf = ""
    private var inText = false
    private var started = false
    private let onPlan: (Plan?) -> Void
    private let onText: (String) -> Void
    public init(onPlan: @escaping (Plan?) -> Void, onText: @escaping (String) -> Void) { self.onPlan = onPlan; self.onText = onText }

    private func text(_ d: String) {
        var d = d
        if !started {
            d = String(d.drop { $0.isWhitespace }) // drop blank lines between </plan> and the message
            if d.isEmpty { return }
            started = true
        }
        onText(d)
    }

    public func push(_ delta: String) {
        if inText { return text(delta) }
        buf += delta
        let trimmed = buf.drop { $0.isWhitespace }
        if trimmed.count >= 6, !trimmed.hasPrefix("<plan"), !trimmed.hasPrefix("```") {
            inText = true; onPlan(nil); return text(buf) // model skipped the plan
        }
        if let r = buf.range(of: "</plan>") {
            inText = true
            onPlan(parsePlan(String(buf[..<r.lowerBound])))
            let rest = String(buf[r.upperBound...])
            if !rest.isEmpty { text(rest) }
        } else if buf.count > 4000 {
            inText = true; onPlan(nil); text(buf)
        }
    }

    public func end() {
        if !inText {
            onPlan(nil)
            if !buf.isEmpty { text(buf.replacingOccurrences(of: #"</?plan>"#, with: "", options: .regularExpression)) }
        }
    }
}

/// Keep only [s#] citations that exist; return the segment ids actually cited.
public func checkCitations(_ text: String, lecture: Lecture?) -> (text: String, refs: [String]) {
    let known = Set(lecture?.segments.map(\.id) ?? [])
    var cited: [String] = []
    let re = #/( ?)\[(["']?s\d+["']?(?:\s*[,–-]\s*["']?s?\d+["']?)*)\]/#
    let out = text.replacing(re) { m in
        let parts = String(m.output.2).split(whereSeparator: { ",–-".contains($0) }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        let good = parts.map { $0.hasPrefix("s") ? $0 : "s" + $0 }.filter { known.contains($0) }
        for g in good where !cited.contains(g) { cited.append(g) }
        return good.isEmpty ? "" : "\(m.output.1)[\(good.joined(separator: ", "))]"
    }
    return (out, cited)
}

/// "The professor said that X", with no citation in the sentence, becomes just "X": Ahiru's own
/// explanation, not the professor's. Run it after `checkCitations`, so any citation left is real.
/// It only touches openings it can cut cleanly and leaves every other wording alone, so it
/// misses some. It can't tell whether a cited segment really says what the sentence claims.
func removeUnsupportedAttribution(_ text: String) -> String {
    // Cutting the professor out of one sentence would leave these without anyone to refer to.
    if text.contains(#/(?i)\b(he|she|his|her)\b/#) { return text }
    let verb = "(?:said|says|mentioned|mentions|noted|notes|explained|explains|pointed out|points out|highlighted|highlights|emphasized|emphasizes|stressed|stated|showed)"
    let who = "(?:the|your|our) (?:professor|lecturer|instructor)"
    let lead = "(?i:(?:in (?:the|our|your|this|today['’]s) (?:lecture|class),? )?(?:\(who) (?:also )?\(verb) (?:that |(?=(?:we|you|it|this) ))|as \(who) (?:also )?\(verb), |\(who)['’]s point (?:was|is) that ))"
    guard let re = try? NSRegularExpression(pattern: "(?:^|(?<=[.!?:] )|(?<=\\n))\(lead)(?=[*_]*(?:[Aa]|[A-Za-z][a-z'’-]+)\\b)") else { return text }
    var out = text
    for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
        guard let r = Range(m.range, in: text), let cut = Range(m.range, in: out) else { continue }
        let rest = text[r.upperBound...]
        // To the end of the sentence, not stopping at a full stop inside a quotation.
        let end = rest.prefixMatch(of: #/(?:"[^"\n]*"|“[^”\n]*”|[^.!?\n]|[.!?](?!\s|$))*[.!?]*/#)?.range.upperBound ?? rest.endIndex
        // A citation counts if it's in the sentence or right after its full stop.
        if text[r.lowerBound..<end].contains(#/\[s\d/#) || text[end...].prefixMatch(of: #/[ ]?\[s\d/#) != nil { continue }
        out.removeSubrange(cut)
        if let i = out[cut.lowerBound...].firstIndex(where: \.isLetter) { out.replaceSubrange(i...i, with: out[i].uppercased()) }
    }
    return out
}

// The plan is written before the message, so the model sometimes poses a fresh problem
// it didn't plan to. Catch the explicit cases from the message text itself.
nonisolated(unsafe) let freshRE = #/(?i)\b(fresh|new|different|another) (problem|circuit|question|example|scenario)\b|\btry this one\b|\bwithout (a |any )?hints?\b|\bon your own\b/#

/// After the model answers: update approach outcomes and evidence, and decide whether there's
/// strong enough evidence to propose a memory.
@discardableResult
public func postTurn(_ t: inout StudyThread, assistant msg: inout Message, signal: String?) -> MemoryProposal? {
    if var p = msg.plan, !p.fresh_problem, msg.text.contains(freshRE), msg.text.contains("?") {
        p.fresh_problem = true; msg.plan = p
    }
    let prev = t.messages.last { $0.role == "assistant" && $0.id != msg.id }
    let student = t.messages.last { $0.role == "user" }
    var proposal: MemoryProposal?
    if let student, msg.plan != nil || student.answerCheck?.verdict == "correct" {
        let check = student.answerCheck
        let problem = check.flatMap { c in t.messages.first { $0.id == c.problemMessageId } }
        var state = msg.plan?.student_state ?? "other"
        // "Solved independently" only counts if our last message actually posed a fresh problem.
        if state == "solved_fresh_independently" && prev?.plan?.fresh_problem != true { state = "solved_with_help" }
        // When their answer was checked, the check decides whether it counts as solving. A correct
        // answer counts even if the model skipped its plan or called it something else; it's
        // independent only if nothing came between the problem and the answer.
        if let check {
            let claimsSolved = state == "solved_fresh_independently" || state == "solved_with_help"
            switch check.verdict {
            case "correct": state = check.problemMessageId == prev?.id ? "solved_fresh_independently" : "solved_with_help"
            case "incorrect", "partly_correct": if claimsSolved { state = "wrong_answer" }
            case "not_an_answer": if claimsSolved { state = "other" }
            default: if claimsSolved { state = "solved_with_help" } // the check failed; don't claim more than we know
            }
        }
        msg.plan?.student_state = state

        if state == "didnt_click", signal != "didnt_click", let prev, let pp = prev.plan, teaching.contains(pp.approach),
           let i = t.approaches.firstIndex(where: { $0.messageId == prev.id }), t.approaches[i].outcome == "pending" {
            t.approaches[i].outcome = "didnt_click"
        }
        let topic = [msg.plan?.topic, problem?.plan?.topic].compactMap { $0 }.first { !$0.isEmpty }
        switch state {
        case "said_understood": t.evidence.append(Evidence(kind: "said_understood", at: student.at, messageId: student.id, topic: topic))
        case "solved_with_help": t.evidence.append(Evidence(kind: "solved_with_help", at: student.at, messageId: student.id, topic: topic))
        case "solved_fresh_independently":
            t.evidence.append(Evidence(kind: "solved_fresh", at: student.at, messageId: student.id, topic: topic))
            // Credit the most recent approach that wasn't marked as not clicking.
            let helpedIdx = t.approaches.lastIndex { $0.outcome != "didnt_click" && teaching.contains($0.approach) }
            if let i = helpedIdx { t.approaches[i].outcome = "helped" }
            let approach = helpedIdx.map { t.approaches[$0].approach }
            let note = msg.plan?.memory_note ?? ""
            let fallback = "\((approachLabels[approach ?? ""] ?? "This approach").capitalizedFirst) helped you with \(topic ?? "this idea")."
            // With no plan and no approach to credit there's nothing specific to remember.
            if msg.plan != nil || approach != nil {
                proposal = MemoryProposal(text: plainMath(note.isEmpty ? fallback : note), approach: approach,
                                          topic: topic ?? "", evidence: "solved_fresh", threadId: t.id, status: "pending")
            }
        default: break
        }
    }
    if let p = msg.plan, teaching.contains(p.approach) {
        t.approaches.append(Approach(approach: p.approach, messageId: msg.id, outcome: "pending", topic: p.topic))
    }
    msg.memoryProposal = proposal
    return proposal
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - One full turn

public enum TutorEvent: Sendable {
    /// The model produced something (even inside the hidden plan). Used to show it's alive.
    case activity
    /// Checking their answer to a fresh problem before replying.
    case checkingAnswer
    case plan(Plan?)
    case delta(String)
    case retrying
}

let planSchema: [String: Any] = {
    let s: [String: Any] = ["type": "string"]
    let props: [String: Any] = [
        "student_state": ["type": "string", "enum": states], "approach": ["type": "string", "enum": approachLabels.keys.sorted()],
        "their_words": s, "belief": s, "why": s, "move": s, "fresh_problem": ["type": "boolean"],
        "topic": s, "memory_note": s, "prerequisite": s, "ta_question": s,
    ]
    return ["type": "object", "properties": props, "required": props.keys.sorted(), "additionalProperties": false]
}()

/// Every attempt at a reply skipped its plan, so ask for the plan alone, once, about the reply
/// the student already has. Returns nil if that doesn't work either; the reply is kept anyway.
func planAfterTheFact(reply: String, student: String, previous: String, client: any LLMClient, idle: Duration,
                      onChunk: (@Sendable () -> Void)?) async -> Plan? {
    let system = """
    A tutor just replied to a college student. Label that reply. You do not talk to either of them.
    Respond with only a JSON object:
    - student_state: what the student's message shows, one of: \(states.joined(separator: ", ")). Saying "that makes sense" is said_understood, not solving.
    - approach: how the tutor's reply explains it, one of: \(approachLabels.keys.sorted().joined(separator: ", ")).
    - fresh_problem: true only if the tutor's reply ends with a new problem for the student to solve.
    - topic: short name of the idea being learned.
    - move: one of: first_step, diagnose, reframe, connect, fresh_problem, feedback, offer_options, answer, encourage.
    - their_words: a short quote from the student's message, or empty. belief: what they seem to believe, or empty. why: one short sentence on why the approach fits.
    - memory_note, prerequisite, ta_question: empty.
    """
    let user = "TUTOR BEFORE:\n\(previous.isEmpty ? "(nothing yet)" : previous)\n\nSTUDENT:\n\(student)\n\nTUTOR'S REPLY (label this):\n\(reply)"
    let text = try? await client.complete(system: system, messages: [ChatMessage(role: "user", content: user)], format: planSchema,
                                          idle: min(idle, .seconds(30)), onChunk: onChunk)
    return text.flatMap(parsePlan)
}

/// Run one tutor turn: add the student's message, stream Ahiru's reply, and update the
/// thread's evidence. If the model skips its plan or reuses an approach that already didn't
/// click, the reply is discarded before the student sees any of it and regenerated. All
/// reasons to retry share one limit: three attempts per turn.
public func runTurn(thread: StudyThread, text: String, signal: String?, lecture: Lecture?, memories: [MemoryItem],
                    settings: AhiruSettings, client: any LLMClient, idle: Duration = defaultIdleTimeout,
                    onEvent: @escaping @Sendable (TutorEvent) -> Void) async throws -> StudyThread {
    var t = thread
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && signal != nil ? "That didn’t click." : text
    t.messages.append(Message(id: newId("u"), role: "user", text: body, signal: signal))
    t.status = "active"
    preTurn(&t, signal: signal)

    // An answer to a fresh problem is checked in code before Ahiru replies (see AnswerCheck.swift).
    if signal == nil, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let problem = openProblem(t) {
        onEvent(.checkingAnswer)
        let check: AnswerCheck
        do {
            check = try await checkAnswer(problem: problem, answer: body, client: client, idle: idle, onChunk: { onEvent(.activity) })
        } catch let e as LLMError where e.kind == .model {
            check = AnswerCheck(verdict: "unchecked", problemMessageId: problem.id) // unusable result: carry on without it
        }
        t.messages[t.messages.count - 1].answerCheck = check
    }
    let answerCheck = t.messages[t.messages.count - 1].answerCheck
    // What must not appear in this reply, and what to tell the model if it slips.
    var hidden: (answer: String, problem: String, nudge: String)?
    if let c = answerCheck, c.isWrong {
        hidden = (c.correctAnswer, t.messages.first { $0.id == c.problemMessageId }?.text ?? "",
                  "Their answer is wrong, so do NOT give the correct answer (\(c.correctAnswer)) or work the problem for them. Point to the one step to recheck and ask them to redo it.")
    } else if signal == nil, wantsAnswer(body) {
        // "Just tell me the answer": work it out once so code can keep it out of the reply.
        let problem = openProblem(t)?.text ?? sessionProblem(t)
        if let c = answerCheck, !c.correctAnswer.isEmpty { t.solution = ProblemSolution(answer: c.correctAnswer, problem: problem) }
        if t.solution?.problem != problem {
            do { t.solution = try await solveProblem(problem, client: client, idle: idle, onChunk: { onEvent(.activity) }) }
            catch let e as LLMError where e.kind == .model { t.solution = nil }
        }
        if let sol = t.solution, !sol.answer.isEmpty {
            // Repeating a number the student wrote themselves isn't giving it away.
            hidden = (sol.answer, problem + "\n" + body, "Do NOT give the answer (\(sol.answer)) or the final calculation, even though they asked. Acknowledge that wanting it done is fair, then offer the smallest next step they can do.")
        }
    }
    let leakGuard = hidden.flatMap { AnswerLeakGuard(answer: $0.answer, problem: $0.problem) }
    let system = buildSystem(thread: t, lecture: lecture, memories: memories, settings: settings, signal: signal)

    var full = ""
    var plan: Plan?
    var shown: String? // set when the leak gate decided what the student sees
    var skippedPlan = false, reusedApproach = false, leaked = false // what went wrong on earlier attempts
    for attempt in 0..<3 {
        var messages = historyForModel(t)
        if attempt > 0 {
            var nudges: [String] = []
            if leaked, let hidden { nudges.append(hidden.nudge) }
            if reusedApproach || (skippedPlan && signal == "didnt_click" && strikes(t) < 2) {
                nudges.append(attempt == 1
                    ? "This must be a reframe using a different approach, one of: \(allowedReframes(t).joined(separator: ", ")). Not \(failedApproaches(t).joined(separator: " or "))."
                    : "This must be a reframe using the approach \"\(pickReframe(t))\". Set approach to \(pickReframe(t)).")
            }
            if skippedPlan { nudges.append("Your reply must start with <plan>, then the plan's JSON, then </plan>, then your message.") }
            let nudge = nudges.joined(separator: " ")
            messages[messages.count - 1].content += "\n\n(Note from the Ahiru app, not the student: \(nudge))"
            onEvent(.retrying)
        }
        full = ""
        plan = nil
        shown = nil
        var rejected = false, why = ""
        let gate = leakGuard.map { g in SentenceGate(g) { onEvent(.delta($0)) } }
        let splitter = PlanSplitter(
            onPlan: { p in
                if attempt < 2 {
                    if p == nil { skippedPlan = true; rejected = true; why = "skipped its plan"; return }
                    if reframeViolation(t, plan: p, signal: signal) != nil { reusedApproach = true; rejected = true; why = "reused a failed approach"; return }
                }
                plan = p
                onEvent(.plan(p))
            },
            onText: { d in
                guard !rejected else { return }
                if let gate { gate.push(d) } else { onEvent(.delta(d)) }
            })
        for try await d in client.watchedStream(system: system, messages: messages, idle: idle, onChunk: { onEvent(.activity) }) {
            full += d
            splitter.push(d)
            if rejected || gate?.leaked == true { break } // stops generation; nothing unsafe reached the student
        }
        if !rejected { splitter.end() } // a very short reply is only judged here
        if rejected {
            print("[tutor] attempt \(attempt + 1) \(why); retrying")
            continue
        }
        if let gate {
            gate.end()
            if gate.leaked {
                if attempt < 2 {
                    print("[tutor] attempt \(attempt + 1) gave away the answer; retrying")
                    leaked = true
                    continue
                }
                // Last attempt still gives it away: keep the safe sentences and hand it back to them.
                let ending = "Take another look at that step and tell me what you get."
                let sep = gate.released.isEmpty || gate.released.last?.isWhitespace == true ? "" : " "
                onEvent(.delta(sep + ending))
                shown = gate.released.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not quite. \(ending)" : gate.released + sep + ending
            } else {
                shown = gate.released
            }
        }
        break
    }

    let raw: String
    if let shown { raw = shown } else if let r = full.range(of: "</plan>") { raw = String(full[r.upperBound...]) } else {
        raw = full.replacingOccurrences(of: #"</?plan>"#, with: "", options: .regularExpression)
    }
    var checked = checkCitations(raw.trimmingCharacters(in: .whitespacesAndNewlines), lecture: lecture)
    checked.text = removeUnsupportedAttribution(checked.text)
    if plan == nil {
        plan = await planAfterTheFact(reply: checked.text, student: body, previous: lastAssistant(t)?.text ?? "",
                                      client: client, idle: idle, onChunk: { onEvent(.activity) })
        if let plan { onEvent(.plan(plan)) }
    }
    var msg = Message(id: newId("a"), role: "assistant", text: checked.text)
    msg.plan = plan
    msg.refs = checked.refs
    msg.provider = client.provider.label
    msg.local = true
    t.messages.append(msg)
    postTurn(&t, assistant: &msg, signal: signal)
    t.messages[t.messages.count - 1] = msg
    return t
}
