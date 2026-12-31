// From the first real lecture studied with qwen3.6 (2026-12-31): on a long transcript the model
// often skipped its hidden plan, so a correct solve went unrecorded, and it said "the professor
// mentioned…" about things the professor never said. These pin down the rules that stop that.
import XCTest
@testable import AhiruCore

final class LongLectureTests: XCTestCase {
    let settings = AhiruSettings()

    func turn(_ t: StudyThread, _ text: String, signal: String? = nil, lecture: Lecture? = nil,
              _ fake: FakeLLM, log: EventLog = EventLog()) async throws -> StudyThread {
        try await runTurn(thread: t, text: text, signal: signal, lecture: lecture, memories: [],
                          settings: settings, client: fake) { log.add($0) }
    }

    // MARK: 2.8 The format rules stay close to the reply

    func test_2_8_formatAndCitationRulesComeAfterTheTranscript() throws {
        let l = try Sample.lecture()
        let t = StudyThread(goal: "Why is current the same?", lectureId: l.id, origin: Origin(type: "homework"))
        let s = buildSystem(thread: t, lecture: l, memories: [], settings: settings, signal: nil)
        let lastSegment = try XCTUnwrap(s.range(of: l.segments.last!.text))
        let after = s[lastSegment.upperBound...]
        XCTAssertTrue(after.contains("<plan>"), "the plan rule is repeated after the transcript")
        XCTAssertTrue(after.contains("[s12]"), "so is the citation rule")
    }

    func test_2_8_noCitationReminderWithoutALecture() {
        let t = StudyThread(goal: "Why is current the same?", origin: Origin(type: "homework"))
        let s = buildSystem(thread: t, lecture: nil, memories: [], settings: settings, signal: nil)
        XCTAssertTrue(s.hasSuffix(formatReminder(hasLecture: false)))
        XCTAssertFalse(formatReminder(hasLecture: false).contains("[s12]"))
    }

    // MARK: 5.9 The answer check decides what counts as solving, not the plan

    func check(_ verdict: String, answer: String = "2 A") -> String {
        let d = ["step1_work": "I = 16 / 8 = 2 A.", "step2_correct_answer": answer, "step3_verdict": verdict, "step4_issue": ""]
        return String(data: try! JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]), encoding: .utf8)!
    }

    /// Ahiru explained with a prediction and then posed a problem whose answer is 2 A.
    func posedProblem() -> StudyThread {
        var t = StudyThread(goal: "Why is current the same in series?", origin: Origin(type: "homework"))
        t.messages.append(Message(id: "u1", role: "user", text: "Can I try one?"))
        var m = Message(id: "a1", role: "assistant", text: "Try this one on your own: 2 Ω and 6 Ω in series on 16 V. What current flows?")
        m.plan = parsePlan(#"{"student_state":"other","approach":"prediction","move":"fresh_problem","fresh_problem":true,"topic":"series current"}"#)
        t.messages.append(m)
        postTurn(&t, assistant: &m, signal: nil)
        t.messages[1] = m
        return t
    }

    /// The student answered and the check gave `verdict`; Ahiru's reply then has `plan` (or none).
    func answered(_ verdict: String, plan: String?, in thread: StudyThread? = nil) -> StudyThread {
        var t = thread ?? posedProblem()
        var u = Message(id: newId("u"), role: "user", text: "2 A")
        u.answerCheck = AnswerCheck(verdict: verdict, correctAnswer: "2 A", problemMessageId: "a1")
        t.messages.append(u)
        var m = Message(id: newId("a"), role: "assistant", text: "Let's look at that.")
        m.plan = plan.flatMap(parsePlan)
        t.messages.append(m)
        postTurn(&t, assistant: &m, signal: nil)
        t.messages[t.messages.count - 1] = m
        return t
    }

    func test_5_9_aCorrectAnswerIsRecordedWithoutAPlan() {
        let t = answered("correct", plan: nil)
        XCTAssertEqual(t.evidence.map(\.kind), ["solved_fresh"])
        XCTAssertEqual(t.evidence.first?.topic, "series current", "the topic comes from the problem")
        XCTAssertEqual(t.approaches.first?.outcome, "helped")
        XCTAssertEqual(t.messages.last?.memoryProposal?.approach, "prediction")
    }

    func test_5_9_aCorrectAnswerIsRecordedWhateverThePlanSays() {
        let t = answered("correct", plan: #"{"student_state":"partial_understanding","approach":"check_in","topic":"Ohm's law"}"#)
        XCTAssertEqual(t.evidence.map(\.kind), ["solved_fresh"])
        XCTAssertEqual(t.messages.last?.plan?.student_state, "solved_fresh_independently")
    }

    func test_5_9_correctAfterAMissIsSolvedWithHelp() {
        var t = answered("incorrect", plan: nil)
        XCTAssertTrue(t.evidence.isEmpty)
        t = answered("correct", plan: nil, in: t)
        XCTAssertEqual(t.evidence.map(\.kind), ["solved_with_help"])
        XCTAssertNil(t.messages.last?.memoryProposal)
    }

    func test_5_9_nothingIsRecordedWithoutAPlanUnlessTheCheckSaysCorrect() {
        for v in ["incorrect", "partly_correct", "not_an_answer", "unchecked"] {
            XCTAssertTrue(answered(v, plan: nil).evidence.isEmpty, v)
        }
    }

    // MARK: 2.3 A reply that skips its plan is asked for again

    func hw() -> StudyThread { StudyThread(goal: "Why is current the same in series?", origin: Origin(type: "homework")) }

    func test_2_3_aReplyWithoutAPlanIsHiddenAndAskedForAgain() async throws {
        let fake = FakeLLM([.reply("Sure! Label each resistor first."), .reply(reply("first_step", text: "What's the total resistance?"))])
        let log = EventLog()
        let t = try await turn(hw(), "Help", fake, log: log)
        XCTAssertEqual(fake.calls.count, 2)
        XCTAssertFalse(log.allDeltas.contains("Label"), "the rejected reply never reached the screen")
        XCTAssertEqual(log.retries, 1)
        XCTAssertTrue(fake.calls[1].messages.last!.content.contains("<plan>"), "the nudge says what was missing")
        XCTAssertEqual(t.messages.last?.text, "What's the total resistance?")
        XCTAssertEqual(t.messages.last?.plan?.approach, "first_step")
    }

    let bare = "Try this one on your own: 2 Ω and 6 Ω in series on 16 V. What current flows?"
    let planJSON = #"{"student_state":"partial_understanding","approach":"prediction","move":"fresh_problem","fresh_problem":true,"topic":"series current"}"#

    func test_2_3_ifNoAttemptHasAPlanTheReplyShowsAndThePlanIsAskedForSeparately() async throws {
        let fake = FakeLLM([.reply(bare), .reply(bare), .reply(bare), .reply(planJSON)])
        let log = EventLog()
        let t = try await turn(hw(), "Can I try one?", fake, log: log)
        XCTAssertEqual(fake.calls.count, 4, "three attempts and one short call, never more")
        XCTAssertTrue(fake.calls[3].hasFormat, "the last call is held to the plan's schema")
        XCTAssertTrue(fake.calls[3].messages[0].content.contains(bare))
        XCTAssertEqual(t.messages.last?.text, bare)
        XCTAssertEqual(log.shownText, bare)
        XCTAssertEqual(t.messages.last?.plan?.topic, "series current")
        XCTAssertNotNil(openProblem(t), "so their answer will be checked")
    }

    func test_2_3_ifEvenThatFailsTheReplyIsKept() async throws {
        for last in [FakeLLM.Step.reply("not JSON"), .fail(after: "", LLMError("Can’t reach Ollama on this Mac.", kind: .unreachable))] {
            let t = try await turn(hw(), "Help", FakeLLM([.reply(bare), .reply(bare), .reply(bare), last]))
            XCTAssertEqual(t.messages.last?.text, bare)
            XCTAssertNil(t.messages.last?.plan)
            XCTAssertTrue(t.evidence.isEmpty)
        }
    }

    func test_2_3_missingPlansAndReusedApproachesShareOneRetryLimit() async throws {
        var t = hw()
        t = try await turn(t, "How?", FakeLLM([.reply(reply("equation"))]))
        let fake = FakeLLM([.reply("Think of water."), .reply(reply("equation", text: "V = IR again")), .reply(reply("prediction", text: "Predict it?"))])
        let log = EventLog()
        let done = try await turn(t, "", signal: "didnt_click", fake, log: log)
        XCTAssertEqual(fake.calls.count, 3)
        XCTAssertEqual(log.allDeltas, "Predict it?", "neither rejected reply was shown")
        XCTAssertTrue(fake.calls[1].messages.last!.content.contains("one of:"), "the first nudge also asks for a different approach")
        let forced = fake.calls[2].messages.last!.content
        XCTAssertTrue(forced.contains("using the approach \"prediction\""))
        XCTAssertTrue(forced.contains("<plan>"), "and still remembers the plan was missing")
        XCTAssertEqual(done.messages.last?.plan?.approach, "prediction")
    }

    func test_2_3_theAnswerStaysHiddenWhenAPlanIsMissing() async throws {
        let leak = "So I = 16 / 8 = 2 A, see?"
        let fake = FakeLLM([.reply(check("incorrect")), .reply(leak), .reply(reply("check_in", text: "Nearly. " + leak)), .reply(leak), .reply(planJSON)])
        let log = EventLog()
        let done = try await turn(posedProblem(), "4 A", fake, log: log)
        XCTAssertFalse(log.allDeltas.contains("2 A"))
        XCTAssertFalse(done.messages.last!.text.contains("2 A"))
        XCTAssertTrue(fake.calls[2].messages.last!.content.contains("<plan>"))
        XCTAssertTrue(fake.calls[3].messages.last!.content.contains("do NOT give the correct answer"))
        XCTAssertTrue(done.evidence.isEmpty)
    }

    // MARK: 2.9 One miss doesn't teach the next

    func test_2_9_everyEarlierReplyIsShownToTheModelWithAPlan() {
        var t = posedProblem()
        t.messages.append(Message(id: "u2", role: "user", text: "Why?"))
        t.messages.append(Message(id: "a2", role: "assistant", text: "Because charge can't pile up."))
        let h = historyForModel(t).filter { $0.role == "assistant" }
        XCTAssertTrue(h.allSatisfy { $0.content.hasPrefix("<plan>\n{") })
        XCTAssertTrue(h[1].content.hasSuffix("</plan>\nBecause charge can't pile up."))
        let standIn = parsePlan(h[1].content.components(separatedBy: "</plan>")[0])
        XCTAssertEqual(standIn?.student_state, "other", "it claims nothing about the student")
        XCTAssertEqual(standIn?.fresh_problem, false)
        XCTAssertNil(t.messages.last?.plan, "the saved message is untouched")
    }

    // MARK: 9.5 Nothing is credited to the professor without a segment behind it

    func test_9_5_uncitedAttributionIsRemovedAndTheSentenceStays() {
        let cases = [
            "The professor mentioned that in a static array, checking for existence is slow. Why?":
                "In a static array, checking for existence is slow. Why?",
            "Right! The professor said we want algorithms that are efficient.": "Right! We want algorithms that are efficient.",
            "As the professor noted, quadratic time gets bad quickly.": "Quadratic time gets bad quickly.",
            "In the lecture, your professor also explained that this is linear.": "This is linear.",
            "The professor's point was that scanning is slow.": "Scanning is slow.",
        ]
        for (text, want) in cases { XCTAssertEqual(removeUnsupportedAttribution(text), want) }
    }

    func test_9_5_citedAttributionIsKept() {
        for text in ["The professor said that scanning is slow [s12].", "The professor said that scanning is slow. [s12]",
                     "As the professor noted [s12], scanning is slow.",
                     "The professor said that the rule is \"Half goes. Then half of that.\" [s12] Clear?"] {
            XCTAssertEqual(removeUnsupportedAttribution(text), text)
        }
    }

    func test_9_5_sentencesThatWouldBreakAreLeftAlone() {
        for text in ["The professor mentioned using a static array for the record.", "The professor said that he wants speed.",
                     "The professor said that scanning is slow. But he hinted at a better way.", "The professor said that n² grows fast.",
                     "Ask your professor that question.", "What do you think the professor said that made it click?",
                     "The professor calls this linear time."] {
            XCTAssertEqual(removeUnsupportedAttribution(text), text)
        }
    }

    func test_9_5_aCitationThatDoesNotExistIsNoSupport() async throws {
        let l = try Sample.lecture()
        let t = StudyThread(goal: "g", lectureId: l.id, origin: Origin(type: "homework"))
        let done = try await turn(t, "Why?", lecture: l, FakeLLM([.reply(reply("prediction", text: "The professor said that current is used up [s999]. Is it?"))]))
        XCTAssertEqual(done.messages.last?.text, "Current is used up. Is it?")
        XCTAssertEqual(done.messages.last?.refs ?? [], [])
    }

    func test_9_2_citationsInQuotesAreReadLikeAnyOther() throws {
        let l = try Sample.lecture()
        let c = checkCitations(#"Same current ["s1", "s2"], always ["s999"]."#, lecture: l)
        XCTAssertEqual(c.text, "Same current [s1, s2], always.")
        XCTAssertEqual(c.refs, ["s1", "s2"])
    }
}
