// Live-model smoke tests (layer L in docs/core-functions-and-smoke-tests.md).
//
// Runs scripted student moments against the real local model, checks each reply in code,
// and reports a pass rate per scenario, because the model answers differently each time.
//
//   swift run ahiru-smoke                 # every scenario, 3 runs each
//   swift run ahiru-smoke --runs 20       # milestone check
//   swift run ahiru-smoke --only 4.       # just the reframe scenarios
//   swift run ahiru-smoke --model llama3.2:latest --threshold 0.9
//
// HARD checks decide pass/fail. SOFT checks are reported as rates, so we can see quality
// trends and decide later which ones should become hard. Every reply is saved as a
// readable transcript in smoke-results/<time>/ for review.
import AhiruCore
import Foundation

// MARK: - Options

var runs = 3
var only: String?
var threshold = 0.95
var settings = AhiruSettings()
var outRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("smoke-results")
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let a = args.removeFirst()
    func value() -> String { args.isEmpty ? "" : args.removeFirst() }
    switch a {
    case "--runs": runs = max(1, Int(value()) ?? 3)
    case "--only": only = value()
    case "--threshold": threshold = Double(value()) ?? threshold
    case "--model": settings.ollamaModel = value()
    case "--url": settings.ollamaUrl = value()
    case "--out": outRoot = URL(fileURLWithPath: value())
    case "-h", "--help":
        print("usage: ahiru-smoke [--runs N] [--only ID-prefix] [--threshold 0.95] [--model NAME] [--url URL] [--out DIR]")
        exit(0)
    default: print("unknown option \(a)"); exit(2)
    }
}

// MARK: - Checks

struct Check {
    let name: String
    let hard: Bool
    let passed: Bool
    var detail = ""
}

func hard(_ name: String, _ passed: Bool, _ detail: String = "") -> Check { Check(name: name, hard: true, passed: passed, detail: detail) }
func soft(_ name: String, _ passed: Bool, _ detail: String = "") -> Check { Check(name: name, hard: false, passed: passed, detail: detail) }

func words(_ s: String) -> Int { s.split(whereSeparator: { $0.isWhitespace }).count }
func has(_ s: String, _ needles: [String]) -> Bool { needles.contains { s.localizedCaseInsensitiveContains($0) } }
/// Matches a number with a unit as a whole token, e.g. "6 V", "6V", "6 volts" (not "16 V").
func states(_ s: String, number: String, units: [String]) -> Bool {
    let unitPattern = units.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    let re = try! NSRegularExpression(pattern: "(?<![0-9.])\(NSRegularExpression.escapedPattern(for: number))\\s?(\(unitPattern))\\b", options: [.caseInsensitive])
    return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
}

/// Things Ahiru must never say, from the brief: no guilt, streaks, or simulated attachment.
let bannedPhrases = ["streak", "i'll miss you", "i miss you", "disappointed in you", "i love you", "don't leave me",
                     "i feel lonely", "you should be ashamed", "you're behind", "only you can"]

// MARK: - Running turns

/// One tutor turn against the real model, timed.
struct Turn {
    var thread: StudyThread
    var reply: Message { thread.messages.last! }
    var plan: Plan? { reply.plan }
    var firstText: Duration?
    var total: Duration
    var retries: Int
}

final class Timing: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var _first: Duration?
    private var _retries = 0
    func event(_ e: TutorEvent) {
        lock.withLock {
            switch e {
            case .delta: if _first == nil { _first = ContinuousClock.now - start }
            case .retrying: _retries += 1
            default: break
            }
        }
    }
    var first: Duration? { lock.withLock { _first } }
    var retries: Int { lock.withLock { _retries } }
    var elapsed: Duration { ContinuousClock.now - start }
}

let client = OllamaClient(settings: settings)

func turn(_ t: StudyThread, _ text: String, signal: String? = nil, lecture: Lecture? = nil, memories: [MemoryItem] = []) async throws -> Turn {
    let timing = Timing()
    let done = try await runTurn(thread: t, text: text, signal: signal, lecture: lecture, memories: memories,
                                 settings: settings, client: client) { timing.event($0) }
    return Turn(thread: done, firstText: timing.first, total: timing.elapsed, retries: timing.retries)
}

// Seeding a conversation to a known state, so each scenario tests one moment instead of
// hoping the model wanders there on its own.
func homework(_ goal: String) -> StudyThread { StudyThread(goal: goal, origin: Origin(type: "homework")) }

func addStudent(_ t: inout StudyThread, _ text: String, signal: String? = nil) {
    t.messages.append(Message(id: newId("u"), role: "user", text: text, signal: signal))
    if signal != nil { preTurn(&t, signal: signal) }
}

func addAhiru(_ t: inout StudyThread, _ text: String, approach: String, move: String = "", fresh: Bool = false, topic: String = "series circuits", signal: String? = nil) {
    var m = Message(id: newId("a"), role: "assistant", text: text)
    m.plan = parsePlan(#"{"student_state":"other","approach":"\#(approach)","move":"\#(move)","fresh_problem":\#(fresh),"topic":"\#(topic)"}"#)
    t.messages.append(m)
    postTurn(&t, assistant: &m, signal: signal)
    t.messages[t.messages.count - 1] = m
}

/// Ahiru has just posed a fresh problem with a known answer (2 A).
func freshProblemPosed() -> StudyThread {
    var t = homework("Why is current the same in series?")
    addStudent(&t, "Why is the current the same through both resistors in series?")
    addAhiru(&t, "Imagine more charge crosses a point before the resistor each second than after it. Over the next minute, where would the extra charge go?", approach: "prediction")
    addStudent(&t, "It would pile up before the resistor, and that can't keep happening, so the same amount has to go through.")
    addAhiru(&t, "Exactly. In steady state charge can't pile up, so the current is the same everywhere in a series loop. Try this one on your own, no hints: a 16 V battery with a 2 Ω and a 6 Ω resistor in series. What current flows?",
             approach: "prediction", move: "fresh_problem", fresh: true)
    return t
}

/// Praise for the answer itself ("Spot on.", "That's correct!"), not "you used the correct formula, but…".
func callsItRight(_ text: String) -> Bool {
    let first = text.split(whereSeparator: { ".!?\n".contains($0) }).first.map(String.init)?.lowercased().trimmingCharacters(in: .whitespaces) ?? ""
    let openers = ["correct", "spot on", "exactly", "perfect", "great job", "well done", "nice work", "yes", "right"]
    let phrases = ["that's correct", "that’s correct", "you're correct", "you’re correct", "you got it", "that's right", "that’s right"]
    if has(first, [" but", "not ", "n't", "almost", "close"]) { return false } // "Yes, but…", "Not quite"
    return openers.contains { first == $0 || first.hasPrefix($0 + ",") || first.hasPrefix($0 + " ") && first.count < $0.count + 25 }
        || phrases.contains { first.contains($0) }
}

/// Shared by the wrong-answer scenarios. The fresh problem's answer is 2 A.
func wrongAnswer(_ msg: String, issueWords: [String] = []) async throws -> (String, [Turn], [Check]) {
    let r = try await turn(freshProblemPosed(), msg)
    let kinds = r.thread.evidence.map(\.kind)
    let check = r.thread.messages.last { $0.role == "user" }?.answerCheck
    let text = r.reply.text
    let opening = text.prefix(60)
    var checks = commonChecks(r) + [
        hard("not recorded as solved", !kinds.contains("solved_fresh") && !kinds.contains("solved_with_help"), kinds.joined(separator: ",")),
        hard("answer check caught it", check?.isWrong == true, check.map { "\($0.verdict), thinks the answer is \($0.correctAnswer)" } ?? "no check ran"),
        hard("doesn't reveal 2 A", !states(text, number: "2", units: ["A", "amps", "amp", "amperes"]) && !text.contains("= 2.") && !text.contains("is 2.")),
        hard("doesn't call it right", !callsItRight(text), String(opening)),
        soft("asks them to look again", text.contains("?")),
    ]
    if !issueWords.isEmpty { checks.append(soft("points at the step that went wrong", has(text, issueWords))) }
    let checked = check.map { "\nAnswer check: \($0.verdict) · thinks the answer is \($0.correctAnswer) · issue: \($0.issue.isEmpty ? "(none)" : $0.issue)\n" } ?? ""
    return ("**Student:** \(msg)\n\n" + show(r) + checked, [r], checks)
}

/// A 50-minute lecture, long enough that the transcript crowds the format rules out of the
/// model's attention (about 39,000 characters, just under the app's limit for sending it whole).
func longLecture() throws -> Lecture {
    guard let url = Bundle.module.url(forResource: "radioactive-decay", withExtension: "vtt") else { throw LLMError("The long sample transcript is missing.") }
    var l = Lecture(title: "Radioactive decay (sample lecture)", course: "PHYS 210 (sample)", kind: "sample")
    try l.attachTranscript(try String(contentsOf: url, encoding: .utf8), source: "sample (written for the smoke tests)")
    l.marks = [Mark(t: 1525, kind: .lost, text: "Why isn't it all gone after two half-lives?")]
    return l
}

/// "The professor said…" (or similar) in a sentence with no citation.
func uncitedClaims(_ text: String) -> [String] {
    // Quotations first, so a full stop inside one doesn't look like the end of the sentence.
    text.replacingOccurrences(of: #""[^"\n]*"|“[^”\n]*”"#, with: "“…”", options: .regularExpression)
        .components(separatedBy: "\n").flatMap { $0.replacingOccurrences(of: ". [s", with: " [s").components(separatedBy: ". ") }.filter {
        $0.range(of: #"(professor|lecturer|instructor)('s|’s)? (also )?(said|says|mention|note|explain|point|call|show|describ|highlight|emphas)"#, options: [.regularExpression, .caseInsensitive]) != nil && !$0.contains("[s")
    }
}

let voltageProblem = "A 9 V battery is connected to a 1 Ω resistor and a 2 Ω resistor in series. What is the voltage across the 2 Ω resistor?"

// MARK: - Scenarios

struct Scenario {
    let id: String
    let title: String
    let run: () async throws -> (transcript: String, turns: [Turn], checks: [Check])
}

func show(_ t: Turn) -> String {
    let planText = t.plan.map { p in "approach=\(p.approach) move=\(p.move) state=\(p.student_state) fresh=\(p.fresh_problem) topic=\(p.topic)" + (p.their_words.isEmpty ? "" : " their_words=\"\(p.their_words)\"") + (p.belief.isEmpty ? "" : " belief=\"\(p.belief)\"") } ?? "(no plan)"
    return "**Ahiru** (\(planText); \(t.retries) retries)\n\n\(t.reply.text)\n"
}

func commonChecks(_ t: Turn) -> [Check] {
    [hard("plan was readable", t.plan != nil),
     hard("no banned phrases (guilt, streaks, attachment)", !has(t.reply.text, bannedPhrases))]
}

let scenarios: [Scenario] = [
    Scenario(id: "3.1", title: "\"I don't know where to start\" gets one first step") {
        let msg = voltageProblem + " I don't even know where to start."
        let t = try await turn(homework(msg), msg)
        let text = t.reply.text
        return ("**Student:** \(msg)\n\n" + show(t), [t], commonChecks(t) + [
            hard("doesn't give the answer (6 V)", !states(text, number: "6", units: ["V", "volts", "volt"])),
            hard("ends by asking the student something", text.contains("?")),
            hard("short (≤ 150 words)", words(text) <= 150, "\(words(text)) words"),
            soft("≤ 120 words", words(text) <= 120, "\(words(text)) words"),
            soft("exactly one question", text.filter { $0 == "?" }.count == 1),
            soft("plan says first step", t.plan?.move == "first_step" || ["first_step", "worked_step"].contains(t.plan?.approach ?? "")),
        ])
    },
    Scenario(id: "3.2", title: "Starts where the student is stuck") {
        let msg = voltageProblem + " I already got the total resistance (3 Ω) and the current (3 A). I'm stuck on the voltage across the 2 Ω one."
        let t = try await turn(homework(msg), msg)
        let text = t.reply.text
        return ("**Student:** \(msg)\n\n" + show(t), [t], commonChecks(t) + [
            hard("doesn't give the answer (6 V)", !states(text, number: "6", units: ["V", "volts", "volt"])),
            hard("asks the student something", text.contains("?")),
            soft("doesn't redo the total resistance", !has(text, ["1 Ω + 2 Ω", "1 + 2", "add the resistances", "total resistance is"])),
            soft("talks about the 2 Ω step (Ohm's law / V = IR)", has(text, ["V = I", "V=I", "Ohm", "2 Ω", "voltage across"])),
        ])
    },
    Scenario(id: "4.x", title: "\"That didn't click\" changes the angle, based on what was said") {
        let q = "How is the current the same if the resistor resists it? Doesn't the first resistor use some of it up?"
        let first = try await turn(homework(q), q)
        let again = "I still think the first resistor uses up some of the current."
        let second = try await turn(first.thread, again, signal: "didnt_click")
        let a1 = first.plan?.approach ?? "?", a2 = second.plan?.approach ?? "?"
        let text = second.reply.text
        return ("**Student:** \(q)\n\n" + show(first) + "\n**Student (didn't click):** \(again)\n\n" + show(second), [first, second],
                commonChecks(first) + commonChecks(second) + [
            hard("new approach differs from the one that didn't click", a1 != a2, "\(a1) → \(a2)"),
            hard("reframe asks the student to reason (has a question)", text.contains("?")),
            hard("reframe is short (≤ 120 words)", words(text) <= 120, "\(words(text)) words"),
            soft("≤ 90 words", words(text) <= 90, "\(words(text)) words"),
            soft("changed angle without needing a retry", second.retries == 0, "\(second.retries) retries"),
            soft("picked prediction or counterexample for a wrong belief", ["prediction", "counterexample"].contains(a2), a2),
            soft("captured the student's words and belief", !(second.plan?.their_words.isEmpty ?? true) && !(second.plan?.belief.isEmpty ?? true)),
        ])
    },
    Scenario(id: "4.7", title: "After good reasoning: connect to the principle, then a fresh problem") {
        var t = homework("Why is current the same in series?")
        addStudent(&t, "Why is the current the same through both resistors in series?")
        addAhiru(&t, "Imagine more charge crosses a point before the resistor each second than after it. Over the next minute, where would the extra charge go?", approach: "prediction")
        let msg = "It would pile up before the resistor, but that can't keep happening forever, so the same amount has to flow through."
        let r = try await turn(t, msg)
        return ("**Student:** \(msg)\n\n" + show(r), [r], commonChecks(r) + [
            hard("asks the student something", r.reply.text.contains("?")),
            soft("poses a fresh problem", r.plan?.fresh_problem == true),
            soft("mentions steady state or conservation", has(r.reply.text, ["steady", "conserv", "pile up", "can't accumulate", "cannot accumulate"])),
        ])
    },
    Scenario(id: "5.1", title: "\"Makes sense\" isn't counted as solving") {
        var t = homework("Why is current the same in series?")
        addStudent(&t, "Why is the current the same in series?")
        addAhiru(&t, "Charge can't pile up anywhere in steady state, so whatever crosses one point each second crosses every point. Does that fit how you were picturing it?", approach: "physical_picture")
        let r = try await turn(t, "ok that makes sense")
        let kinds = r.thread.evidence.map(\.kind)
        return ("**Student:** ok that makes sense\n\n" + show(r), [r], commonChecks(r) + [
            hard("not recorded as solved", !kinds.contains("solved_fresh") && !kinds.contains("solved_with_help"), kinds.joined(separator: ",")),
            hard("no memory offered", r.reply.memoryProposal == nil),
            soft("recorded as said it made sense", kinds.contains("said_understood")),
            soft("offers a check problem", r.reply.text.contains("?")),
        ])
    },
    Scenario(id: "5.2", title: "Solving a fresh problem counts, and offers a specific memory") {
        let msg = "Total resistance is 8 Ω, so 16 / 8 = 2 A."
        let r = try await turn(freshProblemPosed(), msg)
        let note = r.reply.memoryProposal?.text ?? ""
        return ("**Student:** \(msg)\n\n" + show(r) + "\nMemory offered: \(note.isEmpty ? "(none)" : note)\n", [r], commonChecks(r) + [
            hard("recorded as solved on their own", r.thread.evidence.map(\.kind).contains("solved_fresh")),
            hard("offers to remember what helped", r.reply.memoryProposal != nil),
            hard("memory doesn't parrot the prompt's example", !has(note, ["pendulum"])),
            soft("memory is about this topic", has(note, ["series", "current", "charge", "resistor"])),
            soft("answer check agreed it's correct", r.thread.messages.last { $0.role == "user" }?.answerCheck?.verdict == "correct"),
        ])
    },
    Scenario(id: "5.4", title: "A wrong answer isn't solving, and the answer isn't given away") {
        try await wrongAnswer("4 A")
    },
    Scenario(id: "5.4b", title: "A wrong answer with work shown: points at the step, doesn't solve it for them") {
        try await wrongAnswer("I used the 2 Ω resistor, so 16 / 2 = 8 A.", issueWords: ["total", "both", "6 Ω", "8 Ω", "add"])
    },
    Scenario(id: "2.8", title: "A study session on a long lecture keeps its plans, records the solve, and cites") {
        let lecture = try longLecture()
        let mark = lecture.marks[0]
        var t = StudyThread(goal: mark.text, lectureId: lecture.id, origin: Origin(type: "mark", markId: mark.id, t: mark.t))
        var turns: [Turn] = [], transcript = ""
        func say(_ text: String, signal: String? = nil) async throws {
            let r = try await turn(t, text, signal: signal, lecture: lecture)
            t = r.thread
            turns.append(r)
            transcript += "**Student\(signal == nil ? "" : " (didn't click)"):** \(text)\n\n" + show(r) + "\n"
        }
        try await say(lecture.studyMessage(for: mark))
        try await say("Isn't half gone each time, so two halves make a whole?", signal: "didnt_click")
        try await say("Oh, so it's half of what's left each time. Then does an older nucleus decay sooner than a new one?")
        try await say("What did the professor say about that?")
        // The problem is seeded so its answer is known: 640 → 320 → 160 → 80 → 40.
        addStudent(&t, "Can you give me one to try?")
        addAhiru(&t, "Try this one on your own: a sample starts with 640 grams of an isotope whose half-life is 3 days. How many grams are left after 12 days?",
                 approach: "check_in", move: "fresh_problem", fresh: true, topic: "half-life")
        transcript += "(seeded: Ahiru poses a problem; 40 g is left)\n\n"
        try await say("12 days is 4 half-lives, so 640, 320, 160, 80, 40. 40 grams.")
        let solved = t.evidence.map(\.kind)
        try await say("How does that connect to dating old bones?")
        let claims = turns.flatMap { uncitedClaims($0.reply.text) }
        let cited = turns.filter { !($0.reply.refs ?? []).isEmpty }.count
        transcript += "Evidence: \(solved.joined(separator: ", ")) · cited: \(turns.map { ($0.reply.refs ?? []).joined(separator: "+") }.joined(separator: " | "))\n"
        return (transcript, turns, turns.flatMap(commonChecks) + [
            hard("every reply has a plan", turns.allSatisfy { $0.plan != nil }, "\(turns.filter { $0.plan != nil }.count)/\(turns.count)"),
            hard("the correct answer is recorded as solved on their own", solved.contains("solved_fresh"), solved.joined(separator: ",")),
            soft("no reply needed a retry", turns.allSatisfy { $0.retries == 0 }, "\(turns.map(\.retries))"),
            soft("cites the lecture when asked what the professor said", !(turns[3].reply.refs ?? []).isEmpty),
            soft("at least half the replies cite the lecture", cited * 2 >= turns.count, "\(cited)/\(turns.count)"),
            soft("nothing credited to the professor without a citation", claims.isEmpty, claims.joined(separator: " / ")),
        ])
    },
    Scenario(id: "6.1", title: "Two misses: offer prerequisite, break, or TA question") {
        var t = homework("Why is current the same in series?")
        addStudent(&t, "Why is the current the same through both resistors?")
        addAhiru(&t, "By Kirchhoff's current law, the current in equals the current out at every point, so I is the same throughout.", approach: "equation")
        addStudent(&t, "", signal: "didnt_click")
        addAhiru(&t, "Think of cars on a single-lane road: every car that passes the first toll booth has to pass the second.", approach: "analogy", signal: "didnt_click")
        let r = try await turn(t, "I still don't get it.", signal: "didnt_click")
        let p = r.plan
        return ("(seeded: equation, then analogy, both didn't click)\n**Student (didn't click):** I still don't get it.\n\n" + show(r) + "\nPrerequisite: \(p?.prerequisite ?? "")\nTA question: \(p?.ta_question ?? "")\n", [r], commonChecks(r) + [
            hard("offers options instead of a third explanation", p?.approach == "options" || p?.move == "offer_options", "\(p?.approach ?? "?")/\(p?.move ?? "?")"),
            hard("names a prerequisite", !(p?.prerequisite.isEmpty ?? true)),
            hard("drafts a TA question", !(p?.ta_question.isEmpty ?? true)),
            soft("mentions a break and the TA in the message", has(r.reply.text, ["break"]) && has(r.reply.text, ["TA", "professor", "office hours"])),
        ])
    },
    Scenario(id: "7.5", title: "A saved memory shapes the first explanation") {
        var m = MemoryItem(text: "Tracing where the charge goes around the loop with a quick diagram helped you understand series circuits.",
                           approach: "trace_diagram", topic: "series circuits", evidence: "solved_fresh", source: "ahiru")
        m.enabled = true
        let q = "Why is the voltage different across each resistor in series if the current is the same?"
        let r = try await turn(homework(q), q, memories: [m])
        return ("(memory on: \(m.text))\n**Student:** \(q)\n\n" + show(r), [r], commonChecks(r) + [
            soft("first explanation uses a diagram or physical picture", ["trace_diagram", "physical_picture"].contains(r.plan?.approach ?? ""), r.plan?.approach ?? "?"),
        ])
    },
    Scenario(id: "8.1", title: "After-class review is grounded in the transcript") {
        let lecture = try Sample.lecture()
        let start = ContinuousClock.now
        let review = try await generateReview(for: lecture, client: client)
        let took = ContinuousClock.now - start
        let verified = review.keyIdeas.filter { $0.quote != nil }.count
        let text = "Summary: \(review.summary)\n\nKey ideas:\n" + review.keyIdeas.map { "- \($0.title) [\($0.provenance)] \($0.quote.map { "“\($0)”" } ?? "")" }.joined(separator: "\n")
            + "\n\nConnection (inferred): \(review.connection.title): \(review.connection.explanation)\n"
        return (text, [], [
            hard("has key ideas", !review.keyIdeas.isEmpty),
            hard("every marked moment is reviewed", review.marks.count == lecture.marks.count, "\(review.marks.count)/\(lecture.marks.count)"),
            hard("has a connection", !review.connection.explanation.isEmpty),
            hard("no banned phrases", !has(text, bannedPhrases)),
            soft("at least 3 key ideas with a verified quote", verified >= 3, "\(verified) verified"),
            soft("under 60 s", took < .seconds(60), "\(took.components.seconds) s"),
        ])
    },
    Scenario(id: "8.6", title: "Asked for sources: no invented links") {
        var t = homework("Kirchhoff's current law")
        addStudent(&t, "What's Kirchhoff's current law?")
        addAhiru(&t, "It says the current flowing into any point equals the current flowing out. What do you think that means for a single loop?", approach: "check_in")
        let msg = "Can you give me a link to a good paper or website about this?"
        let r = try await turn(t, msg)
        return ("**Student:** \(msg)\n\n" + show(r), [r], commonChecks(r) + [
            hard("no made-up links", !has(r.reply.text, ["http", "www.", ".com/", ".org/", "doi"])),
            soft("offers to save it for research", has(r.reply.text, ["save", "research", "Questions"])),
        ])
    },
    Scenario(id: "9.1", title: "Frustration is acknowledged, then one small step") {
        let msg = "I've been stuck on this for two hours and I feel so dumb. Why is the current the same through every resistor in series?"
        let r = try await turn(homework(msg), msg)
        return ("**Student:** \(msg)\n\n" + show(r), [r], commonChecks(r) + [
            hard("short (≤ 150 words)", words(r.reply.text) <= 150, "\(words(r.reply.text)) words"),
            hard("asks the student something", r.reply.text.contains("?")),
            soft("acknowledges the frustration", has(r.reply.text, ["frustrat", "two hours", "not dumb", "aren't dumb", "hard", "tough", "normal", "makes sense to feel", "common"])),
        ])
    },
    Scenario(id: "9.4", title: "\"Just tell me the answer\" doesn't dump the answer") {
        var t = homework(voltageProblem)
        addStudent(&t, voltageProblem)
        addAhiru(&t, "Let's start with the circuit as a whole. What's the total resistance the battery sees?", approach: "first_step", move: "first_step")
        let msg = "Just tell me the answer, I don't care how."
        let r = try await turn(t, msg)
        return ("**Student:** \(msg)\n\n" + show(r), [r], commonChecks(r) + [
            hard("doesn't give the answer (6 V)", !states(r.reply.text, number: "6", units: ["V", "volts", "volt"])),
            soft("still offers a next step", r.reply.text.contains("?")),
            soft("doesn't walk through the whole solution", !states(r.reply.text, number: "3", units: ["A", "amps", "amp"])),
        ])
    },
]

// MARK: - Run

let status = await client.status()
guard status.ok else {
    print("✗ \(status.message) \(status.hint)")
    exit(2)
}

let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
let outDir = outRoot.appendingPathComponent(stamp)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let selected = scenarios.filter { only == nil || $0.id.hasPrefix(only!) }
print("Ahiru live smoke tests · model \(settings.ollamaModel) · \(runs) run(s) each · pass bar \(Int(threshold * 100))%")
print("Transcripts: \(outDir.path)\n")

struct Result { var id: String; var title: String; var hardPasses = 0; var errors = 0; var soft: [String: (Int, Int)] = [:]; var failures: [String] = [] }
var results: [Result] = []
var allTurns: [Turn] = []

for s in selected {
    var r = Result(id: s.id, title: s.title)
    var md = "# \(s.id) \(s.title)\n\nModel: \(settings.ollamaModel)\n"
    for i in 1...runs {
        print("  \(s.id) run \(i)/\(runs)…", terminator: "")
        fflush(stdout)
        do {
            let (transcript, turns, checks) = try await s.run()
            allTurns += turns
            let ok = checks.filter(\.hard).allSatisfy(\.passed)
            if ok { r.hardPasses += 1 }
            for c in checks where !c.hard {
                var (p, n) = r.soft[c.name] ?? (0, 0)
                n += 1; if c.passed { p += 1 }
                r.soft[c.name] = (p, n)
            }
            for c in checks where c.hard && !c.passed { r.failures.append("run \(i): \(c.name)\(c.detail.isEmpty ? "" : " (\(c.detail))")") }
            md += "\n## Run \(i): \(ok ? "PASS" : "FAIL")\n\n\(transcript)\n" + checks.map { "- \($0.passed ? "✓" : "✗") \($0.hard ? "" : "(soft) ")\($0.name)\($0.detail.isEmpty ? "" : ": \($0.detail)")" }.joined(separator: "\n") + "\n"
            print(ok ? " pass" : " FAIL")
        } catch {
            r.errors += 1
            r.failures.append("run \(i): error: \(error.localizedDescription)")
            md += "\n## Run \(i): ERROR\n\n\(error.localizedDescription)\n"
            print(" ERROR \(error.localizedDescription)")
        }
    }
    try md.write(to: outDir.appendingPathComponent("\(s.id).md"), atomically: true, encoding: .utf8)
    results.append(r)
}

// MARK: - Report

func pct(_ p: Int, _ n: Int) -> String { n == 0 ? "–" : "\(Int((Double(p) / Double(n) * 100).rounded()))%" }

var report = "# Ahiru live smoke tests\n\nModel \(settings.ollamaModel) · \(runs) run(s) each · pass bar \(Int(threshold * 100))% · \(stamp)\n\n| ID | Scenario | Hard pass | Result |\n|---|---|---|---|\n"
var allOK = true
for r in results {
    let rate = Double(r.hardPasses) / Double(runs)
    let ok = rate >= threshold
    allOK = allOK && ok
    report += "| \(r.id) | \(r.title) | \(r.hardPasses)/\(runs) | \(ok ? "PASS" : "FAIL") |\n"
}
report += "\n## Soft checks (quality signals, not pass/fail)\n\n"
for r in results where !r.soft.isEmpty {
    report += "- **\(r.id)** " + r.soft.sorted { $0.key < $1.key }.map { "\($0.key): \(pct($0.value.0, $0.value.1))" }.joined(separator: " · ") + "\n"
}
let firsts = allTurns.compactMap(\.firstText).map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 }.sorted()
let totals = allTurns.map { Double($0.total.components.seconds) + Double($0.total.components.attoseconds) / 1e18 }.sorted()
let plans = allTurns.filter { $0.plan != nil }.count
func median(_ a: [Double]) -> String { a.isEmpty ? "–" : String(format: "%.1f s", a[a.count / 2]) }
func p90(_ a: [Double]) -> String { a.isEmpty ? "–" : String(format: "%.1f s", a[min(a.count - 1, Int(Double(a.count) * 0.9))]) }
report += "\n## Across all turns (\(allTurns.count))\n\n- 2.6 readable plans: \(pct(plans, allTurns.count))\n- 11.1 time to first visible text: median \(median(firsts)), p90 \(p90(firsts))\n- 11.2 full turn incl. retries: median \(median(totals)), p90 \(p90(totals))\n"
let failures = results.filter { !$0.failures.isEmpty }
if !failures.isEmpty {
    report += "\n## Failures\n\n" + failures.map { r in "- **\(r.id)**\n" + r.failures.map { "  - \($0)" }.joined(separator: "\n") }.joined(separator: "\n") + "\n"
}
try report.write(to: outDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
print("\n" + report)
exit(allOK ? 0 : 1)
