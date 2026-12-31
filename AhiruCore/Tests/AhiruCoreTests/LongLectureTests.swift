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
}
