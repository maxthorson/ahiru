// Deterministic smoke tests (layer U in docs/core-functions-and-smoke-tests.md).
// The model is a scripted fake, so these check Ahiru's own rules and must pass 100%.
// Test names start with the smoke-test ID they cover.
import XCTest
@testable import AhiruCore

final class SmokeTests: XCTestCase {
    let settings = AhiruSettings()

    func homework() -> StudyThread { StudyThread(goal: "Why is current the same in series?", origin: Origin(type: "homework")) }

    /// A thread where Ahiru already tried `approach` and the student is about to say it didn't click.
    func threadAfter(_ approach: String) async throws -> StudyThread {
        let fake = FakeLLM([.reply(reply(approach))])
        return try await runTurn(thread: homework(), text: "How is the current the same?", signal: nil,
                                 lecture: nil, memories: [], settings: settings, client: fake) { _ in }
    }

    func turn(_ t: StudyThread, _ text: String, signal: String? = nil, lecture: Lecture? = nil, memories: [MemoryItem] = [],
              _ fake: FakeLLM, idle: Duration = defaultIdleTimeout, log: EventLog = EventLog()) async throws -> StudyThread {
        try await runTurn(thread: t, text: text, signal: signal, lecture: lecture, memories: memories,
                          settings: settings, client: fake, idle: idle) { log.add($0) }
    }

    // MARK: 1. Model connection and health

    func test_1_4_failureMidReplyThrowsAndSavesNothingPartial() async throws {
        let t = try await threadAfter("equation")
        let fake = FakeLLM([.fail(after: reply("prediction").prefix(60).description,
                                  LLMError("Can’t reach Ollama on this Mac.", kind: .unreachable))])
        do {
            _ = try await turn(t, "I still don't get it", fake)
            XCTFail("expected the turn to fail")
        } catch let e as LLMError {
            XCTAssertEqual(e.kind, .unreachable)
        }
        // runTurn works on a copy: the caller's thread still has exactly the earlier messages.
        XCTAssertEqual(t.messages.count, 2)
    }

    func test_1_5_stalledModelFailsInsteadOfHanging() async throws {
        let fake = FakeLLM([.stall(after: "<plan>\n{\"student_")])
        let log = EventLog()
        let started = ContinuousClock.now
        do {
            _ = try await turn(homework(), "Help", fake, idle: .milliseconds(300), log: log)
            XCTFail("expected a stall error")
        } catch let e as LLMError {
            XCTAssertEqual(e.kind, .stalled)
        }
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(3), "should give up soon after going quiet")
        XCTAssertGreaterThan(log.activity, 0, "chunks before the stall still count as signs of life")
    }

    func test_1_5_slowButSteadyModelIsNotTreatedAsStalled() async throws {
        // Every chunk arrives well within the idle window, even though the whole reply takes longer than it.
        let fake = FakeLLM([.reply(reply("first_step", move: "first_step"))])
        let t = try await turn(homework(), "Help", fake, idle: .milliseconds(200))
        XCTAssertEqual(t.messages.last?.role, "assistant")
    }

    func test_1_6_defaultModelAddressStaysOnThisMac() {
        let host = OllamaClient(settings: AhiruSettings()).baseURL.host()
        XCTAssertTrue(["127.0.0.1", "localhost", "::1"].contains(host ?? ""), "default model address must be local, got \(host ?? "nil")")
    }

    // MARK: 2. The tutor turn protocol

    func test_2_2_malformedPlanStillShowsTheReplyAndRecordsNothing() async throws {
        let bad = FakeLLM.Step.reply("<plan>{\"student_state\": \"solved_fresh_independently\", oops</plan>\nTry drawing the loop first.")
        let fake = FakeLLM([bad, bad, bad, .reply("not JSON")]) // every attempt, and the separate plan call
        let t = try await turn(homework(), "Help", fake)
        XCTAssertEqual(t.messages.last?.text, "Try drawing the loop first.")
        XCTAssertNil(t.messages.last?.plan)
        XCTAssertTrue(t.evidence.isEmpty, "no evidence from an unreadable plan")
        XCTAssertNil(t.messages.last?.memoryProposal)
    }

    func test_2_2_unknownPlanValuesFallBackSafely() {
        let p = parsePlan(#"{"student_state":"ecstatic","approach":"telepathy","fresh_problem":"yes"}"#)
        XCTAssertEqual(p?.student_state, "other")
        XCTAssertEqual(p?.approach, "check_in")
        XCTAssertEqual(p?.fresh_problem, false, "only a real true counts as a fresh problem")
    }

    func test_2_3_noPlanShowsTheWholeMessage() async throws {
        let bare = FakeLLM.Step.reply("Sure! Start by labeling each resistor.")
        let fake = FakeLLM([bare, bare, bare, .reply("not JSON")])
        let t = try await turn(homework(), "Help", fake)
        XCTAssertEqual(t.messages.last?.text, "Sure! Start by labeling each resistor.")
        XCTAssertTrue(t.evidence.isEmpty)
        XCTAssertTrue(t.approaches.isEmpty)
    }

    func test_2_4_savedMessageMatchesWhatStreamed() async throws {
        let log = EventLog()
        let fake = FakeLLM([.reply(reply("prediction", text: "Imagine more charge crosses a point before the resistor than after it. Where does the extra go?"))])
        let t = try await turn(homework(), "Help", fake, log: log)
        XCTAssertEqual(log.shownText, t.messages.last?.text)
        XCTAssertFalse(log.allDeltas.contains("<plan>"), "the plan never reaches the student")
    }

    func test_2_5_everyMessageRecordsWhichModelWroteIt() async throws {
        let t = try await turn(homework(), "Help", FakeLLM([.reply(reply("first_step"))]))
        XCTAssertEqual(t.messages.last?.provider, "fake model (test)")
        XCTAssertEqual(t.messages.last?.local, true)
    }

    // MARK: 3. Getting started

    func test_3_3_sessionFromAMarkGetsTheLectureAndTheMoment() async throws {
        let lecture = try Sample.lecture()
        let t = StudyThread(goal: "lost here", lectureId: lecture.id, origin: Origin(type: "mark", t: 85))
        let fake = FakeLLM([.reply(reply("prediction", text: "The professor said it's the same [s6]. Why might that be?"))])
        let done = try await turn(t, "I got lost here", lecture: lecture, fake)
        let system = try XCTUnwrap(fake.calls.first?.system)
        XCTAssertTrue(system.contains("marked in class at 1:25"))
        XCTAssertTrue(system.contains("LECTURE TRANSCRIPT"))
        XCTAssertTrue(system.contains("I hear a lot of"), "the transcript around the mark is included")
        XCTAssertEqual(done.messages.last?.refs, ["s6"])
    }

    func test_3_4_homeworkWithoutAClassHasNoTranscriptAndNoCitations() async throws {
        let fake = FakeLLM([.reply(reply("first_step", text: "As your professor said [s3], start with the loop."))])
        let t = try await turn(homework(), "I don't even know where to start", fake)
        XCTAssertFalse(fake.calls[0].system.contains("LECTURE TRANSCRIPT"))
        XCTAssertFalse(t.messages.last!.text.contains("[s3]"), "can't cite a lecture that isn't there")
        XCTAssertTrue(fake.calls[0].system.contains("start of the session"))
    }

    // MARK: 4. Reframing

    func test_4_2_reusedApproachIsHiddenNudgedThenForced() async throws {
        let t = try await threadAfter("counterexample")
        let log = EventLog()
        let fake = FakeLLM([
            .reply(reply("counterexample", text: "REJECTED ONE")),
            .reply(reply("counterexample", text: "REJECTED TWO")),
            .reply(reply("prediction", move: "reframe", text: "Predict: where would extra charge go?")),
        ])
        let done = try await turn(t, "", signal: "didnt_click", fake, log: log)
        XCTAssertEqual(fake.calls.count, 3)
        let nudge = try XCTUnwrap(fake.calls[1].messages.last?.content)
        XCTAssertTrue(nudge.contains("Note from the Ahiru app") && nudge.contains("Not counterexample"))
        let forced = try XCTUnwrap(fake.calls[2].messages.last?.content)
        XCTAssertTrue(forced.contains("Set approach to prediction"))
        XCTAssertEqual(log.retries, 2, "the student sees 'finding a different angle' while retrying")
        XCTAssertFalse(log.allDeltas.contains("REJECTED"), "a rejected reply never reaches the student")
        XCTAssertEqual(done.messages.last?.plan?.approach, "prediction")
    }

    func test_4_2_afterThreeAttemptsSomethingIsAlwaysShown() async throws {
        let t = try await threadAfter("counterexample")
        let fake = FakeLLM(Array(repeating: .reply(reply("counterexample", text: "Still the same angle.")), count: 3))
        let done = try await turn(t, "", signal: "didnt_click", fake)
        XCTAssertEqual(fake.calls.count, 3)
        XCTAssertEqual(done.messages.last?.text, "Still the same angle.")
    }

    func test_4_8_didntClickWithNothingTypedIsStillAMessageAndAMiss() async throws {
        let t = try await threadAfter("equation")
        let done = try await turn(t, "  ", signal: "didnt_click", FakeLLM([.reply(reply("prediction"))]))
        let student = done.messages[done.messages.count - 2]
        XCTAssertEqual(student.text, "That didn’t click.")
        XCTAssertEqual(student.signal, "didnt_click")
        XCTAssertEqual(strikes(done), 1)
    }

    func test_4_8_didntClickKeepsWhatTheStudentTyped() async throws {
        let t = try await threadAfter("equation")
        let fake = FakeLLM([.reply(reply("prediction"))])
        let done = try await turn(t, "I think the resistor eats some current", signal: "didnt_click", fake)
        XCTAssertEqual(done.messages[done.messages.count - 2].text, "I think the resistor eats some current")
        XCTAssertEqual(fake.calls[0].messages.last?.content, "I think the resistor eats some current")
        XCTAssertTrue(fake.calls[0].system.contains("didn't click"))
    }

    // MARK: 5. Evidence

    /// Ahiru poses: 2 Ω and 6 Ω in series on 16 V (answer 2 A).
    func posedProblem() async throws -> StudyThread {
        try await turn(homework(), "Help", FakeLLM([.reply(reply("prediction", move: "fresh_problem", fresh: true,
            text: "Try this one on your own: 2 Ω and 6 Ω in series on 16 V. What current flows?"))]))
    }

    /// What the answer checker returns.
    func check(_ verdict: String, answer: String = "2 A", issue: String = "") -> String {
        let d = ["step1_work": "R = 2 + 6 = 8 Ω. I = 16 / 8 = 2 A.", "step2_correct_answer": answer, "step3_verdict": verdict, "step4_issue": issue]
        return String(data: try! JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]), encoding: .utf8)!
    }

    func test_5_4_wrongAnswerToAFreshProblemIsNotSolving() async throws {
        let posed = try await posedProblem()
        // The tutor model gets it wrong and calls it solved; the check overrules it.
        let fake = FakeLLM([.reply(check("incorrect", issue: "divided by 4 instead of the total 8 Ω")),
                            .reply(reply("check_in", state: "solved_fresh_independently", text: "Take another look at the total resistance. What is it?"))])
        let done = try await turn(posed, "4 A", fake)
        XCTAssertEqual(fake.calls.count, 2)
        XCTAssertTrue(fake.calls[0].messages[0].content.contains("16 V. What current flows?"), "the check sees the problem")
        XCTAssertTrue(fake.calls[0].messages[0].content.contains("4 A"), "and the student's answer")
        XCTAssertTrue(fake.calls[1].system.contains("NOT correct"))
        XCTAssertTrue(fake.calls[1].system.contains("divided by 4 instead of the total 8 Ω"))
        XCTAssertEqual(done.messages[done.messages.count - 2].answerCheck?.verdict, "incorrect")
        XCTAssertEqual(done.messages.last?.plan?.student_state, "wrong_answer")
        XCTAssertTrue(done.evidence.isEmpty)
        XCTAssertNil(done.messages.last?.memoryProposal)
        XCTAssertNotNil(openProblem(done), "the problem is still open for their next try")
    }

    func test_5_4_answerIsHiddenAndTheReplyRegeneratedWhenItSlipsOut() async throws {
        let posed = try await posedProblem()
        let fake = FakeLLM([.reply(check("incorrect")),
                            .reply(reply("check_in", state: "wrong_answer", text: "Close! Let's check: 16 / 8 is 2 A. Did you divide by 4?")),
                            .reply(reply("check_in", state: "wrong_answer", text: "Not quite. What's the total resistance of the loop?"))])
        let log = EventLog()
        let done = try await turn(posed, "4 A", fake, log: log)
        XCTAssertFalse(log.allDeltas.contains("2 A"), "the answer never reached the screen, even briefly")
        XCTAssertEqual(log.retries, 1)
        XCTAssertTrue(fake.calls[2].messages.last!.content.contains("do NOT give the correct answer"))
        XCTAssertEqual(done.messages.last?.text, "Not quite. What's the total resistance of the loop?")
        XCTAssertEqual(log.shownText.trimmingCharacters(in: .whitespacesAndNewlines), done.messages.last?.text)
    }

    func test_5_4_answerStaysHiddenEvenIfEveryAttemptGivesItAway() async throws {
        let posed = try await posedProblem()
        let leak = reply("check_in", state: "wrong_answer", text: "Good start. So I = 16 / 8 = 2 A, see?")
        let fake = FakeLLM([.reply(check("incorrect")), .reply(leak), .reply(leak), .reply(leak)])
        let log = EventLog()
        let done = try await turn(posed, "4 A", fake, log: log)
        let saved = done.messages.last?.text ?? ""
        XCTAssertFalse(log.allDeltas.contains("2 A"))
        XCTAssertFalse(saved.contains("2 A"))
        XCTAssertEqual(saved, "Good start. Take another look at that step and tell me what you get.")
        XCTAssertEqual(log.shownText.trimmingCharacters(in: .whitespacesAndNewlines), saved)
    }

    func test_5_4_whatCountsAsGivingAwayTheAnswer() {
        let g = AnswerLeakGuard(answer: "2 A", problem: "2 Ω and 6 Ω in series on 16 V. What current flows?")!
        for leak in ["So I = 2 A.", "It's 2 amps.", "16/8 is 2.", "I = 2.0 A", "the current is 2A"] {
            XCTAssertTrue(g.leaks(leak), leak)
        }
        for fine in ["Look at the 2 Ω resistor.", "R₁ = 2 Ω here.", "You said 12 A.", "Is it 2.5 A?", "That's 2 times bigger.", "Step 2 is the total."] {
            XCTAssertFalse(g.leaks(fine), fine)
        }
        XCTAssertNil(AnswerLeakGuard(answer: "it stays the same", problem: ""), "worded answers can't be guarded in code")
    }

    func test_5_2_correctFreshSolveCountsAndOffersAMemory() async throws {
        let posed = try await posedProblem()
        let fake = FakeLLM([.reply(check("correct")),
                            .reply(reply("check_in", state: "solved_fresh_independently", note: "Predicting where charge would pile up helped you."))])
        let done = try await turn(posed, "2 A, total is 8 Ω", fake)
        XCTAssertTrue(fake.calls[1].system.contains("it is correct"))
        XCTAssertEqual(done.evidence.map(\.kind), ["solved_fresh"])
        XCTAssertEqual(done.messages.last?.memoryProposal?.status, "pending")
        XCTAssertEqual(done.messages.last?.memoryProposal?.approach, "prediction")
        XCTAssertNil(openProblem(done), "a correct answer closes the problem")
    }

    func test_5_2_ifTheCheckFailsItIsNotCountedAsIndependent() async throws {
        let posed = try await posedProblem()
        let fake = FakeLLM([.reply("no idea"), .reply("still not JSON"),
                            .reply(reply("check_in", state: "solved_fresh_independently"))])
        let done = try await turn(posed, "2 A", fake)
        XCTAssertEqual(done.messages[done.messages.count - 2].answerCheck?.verdict, "unchecked")
        XCTAssertEqual(done.evidence.map(\.kind), ["solved_with_help"])
        XCTAssertNil(done.messages.last?.memoryProposal)
    }

    func test_5_2_aQuestionInsteadOfAnAnswerIsNotSolving() async throws {
        let posed = try await posedProblem()
        let fake = FakeLLM([.reply(check("not_an_answer", answer: "")),
                            .reply(reply("check_in", state: "solved_fresh_independently"))])
        let done = try await turn(posed, "Wait, do I add the resistors?", fake)
        XCTAssertTrue(done.evidence.isEmpty)
        XCTAssertNotNil(openProblem(done))
    }

    func test_5_2_noCheckWhenNoProblemIsWaiting() async throws {
        let fake = FakeLLM([.reply(reply("first_step"))])
        _ = try await turn(homework(), "2 A", fake)
        XCTAssertEqual(fake.calls.count, 1)
    }

    // MARK: 9.4 "Just tell me the answer"

    let voltageProblem = "A 9 V battery is connected to a 1 Ω resistor and a 2 Ω resistor in series. What is the voltage across the 2 Ω resistor?"

    func solved(_ answer: String) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: ["step1_work": "I = 9 / 3 = 3 A, V = 3 · 2 = 6 V", "step2_answer": answer], options: [.sortedKeys]), encoding: .utf8)!
    }

    func test_9_4_askingForTheAnswerKeepsItOutOfTheReply() async throws {
        var t = StudyThread(goal: voltageProblem, origin: Origin(type: "homework"))
        t = try await turn(t, voltageProblem, FakeLLM([.reply(reply("first_step", text: "What's the total resistance the battery sees?"))]))
        let fake = FakeLLM([.reply(solved("6 V")),
                            .reply(reply("check_in", state: "frustrated", text: "Fair enough. Total is 3 Ω, so the answer is **6 V**.")),
                            .reply(reply("first_step", state: "frustrated", text: "Fair enough. Add the two resistors: what do you get?"))])
        let log = EventLog()
        t = try await turn(t, "Just tell me the answer, I don't care how.", fake, log: log)
        XCTAssertTrue(fake.calls[0].messages[0].content.contains(voltageProblem), "solves the session's problem")
        XCTAssertEqual(t.solution?.answer, "6 V")
        XCTAssertTrue(fake.calls[1].system.contains("NEVER state it"))
        XCTAssertFalse(log.allDeltas.contains("6 V"))
        XCTAssertEqual(log.retries, 1)
        XCTAssertEqual(t.messages.last?.text, "Fair enough. Add the two resistors: what do you get?")

        // Asking again reuses the worked-out answer instead of solving again.
        let again = FakeLLM([.reply(reply("first_step", text: "One step at a time: what's 1 Ω + 2 Ω?"))])
        _ = try await turn(t, "please just give me the answer", again)
        XCTAssertEqual(again.calls.count, 1)
    }

    func test_9_4_whatCountsAsAskingForTheAnswer() {
        for ask in ["Just tell me the answer, I don't care how.", "what's the answer", "can you just give me the solution",
                    "I need the answer", "pls tell me", "solve it for me"] {
            XCTAssertTrue(wantsAnswer(ask), ask)
        }
        for not in ["I think the answer is 6 V", "can you tell me if 6 V is right?", "can you show me how to start",
                    "Why is the current the same?", "give me a hint"] {
            XCTAssertFalse(wantsAnswer(not), not)
        }
    }

    func test_9_4_confirmingTheirOwnNumberIsntGivingItAway() async throws {
        var t = StudyThread(goal: voltageProblem, origin: Origin(type: "homework"))
        t.solution = ProblemSolution(answer: "6 V", problem: voltageProblem)
        let fake = FakeLLM([.reply(reply("check_in", text: "You said 6 V. How did you get it?"))])
        let done = try await turn(t, "just tell me if it's 6 V", fake)
        XCTAssertEqual(fake.calls.count, 1)
        XCTAssertEqual(done.messages.last?.text, "You said 6 V. How did you get it?")
    }

    // MARK: 6. Escalation

    func test_6_1_afterTwoMissesOptionsAreAcceptedWithoutRetrying() async throws {
        var t = try await threadAfter("equation")
        t = try await turn(t, "", signal: "didnt_click", FakeLLM([.reply(reply("analogy", move: "reframe"))]))
        let fake = FakeLLM([.reply(reply("options", move: "offer_options", prerequisite: "what voltage is", ta: "Why is current the same in series?"))])
        let done = try await turn(t, "", signal: "didnt_click", fake)
        XCTAssertEqual(strikes(done), 2)
        XCTAssertEqual(fake.calls.count, 1, "offering options after two misses is correct, not a violation")
        XCTAssertTrue(fake.calls[0].system.contains("offer the three options"))
        XCTAssertEqual(done.messages.last?.plan?.prerequisite, "what voltage is")
    }

    // MARK: 7. Memory

    func test_7_4_onlyMemoriesThatAreOnReachTheModel() async throws {
        var on = MemoryItem(text: "Tracing the charge around the loop helped.", evidence: "solved_fresh", source: "ahiru")
        on.enabled = true
        var off = MemoryItem(text: "Equations first worked better.", evidence: "student", source: "student")
        off.enabled = false
        let fake = FakeLLM([.reply(reply("trace_diagram"))])
        _ = try await turn(homework(), "Help", memories: [on, off], fake)
        XCTAssertTrue(fake.calls[0].system.contains("Tracing the charge around the loop helped."))
        XCTAssertFalse(fake.calls[0].system.contains("Equations first worked better."))
    }

    func test_7_1_noMemoryOfferedForMakesSense() async throws {
        let t = try await turn(homework(), "makes sense", FakeLLM([.reply(reply("check_in", state: "said_understood"))]))
        XCTAssertEqual(t.evidence.map(\.kind), ["said_understood"])
        XCTAssertNil(t.messages.last?.memoryProposal)
    }

    // MARK: 8. Lecture grounding

    func reviewJSON(_ lecture: Lecture) -> String {
        let markId = lecture.marks[0].id
        let d: [String: Any] = [
            "summary": "Series circuits.",
            "key_ideas": [
                ["title": "Same current", "explanation": "x", "quote": "The current is the same everywhere in a series loop.", "segment_ids": ["s6"]],
                ["title": "Paraphrased", "explanation": "x", "quote": "Current never changes in any circuit ever", "segment_ids": ["s7", "s999"]],
            ],
            "marks": [["mark_id": markId, "context": "c", "first_step": "f"], ["mark_id": "made-up", "context": "c", "first_step": "f"]],
            "connection": ["title": "Water", "explanation": "e", "segment_ids": ["s999"]],
        ]
        return String(data: try! JSONSerialization.data(withJSONObject: d), encoding: .utf8)!
    }

    func test_8_1_reviewKeepsOnlyVerbatimQuotesAndRealIds() async throws {
        let lecture = try Sample.lecture()
        let r = try await generateReview(for: lecture, client: FakeLLM([.reply(reviewJSON(lecture))]))
        XCTAssertEqual(r.keyIdeas[0].provenance, "lecture-quote")
        XCTAssertNotNil(r.keyIdeas[0].quote)
        XCTAssertNil(r.keyIdeas[1].quote, "a paraphrase is never shown as the professor's words")
        XCTAssertEqual(r.keyIdeas[1].provenance, "lecture-cited")
        XCTAssertEqual(r.keyIdeas[1].segmentIds, ["s7"], "made-up segment ids are dropped")
        XCTAssertEqual(r.marks.map(\.markId), [lecture.marks[0].id], "reviews of marks that don't exist are dropped")
        XCTAssertEqual(r.connection.provenance, "ahiru-inferred")
        XCTAssertEqual(r.connection.segmentIds, [])
        XCTAssertEqual(r.provider, "fake model (test)")
    }

    func test_8_1_reviewRetriesWithTheSchemaWhenTheFirstAnswerIsntJSON() async throws {
        let lecture = try Sample.lecture()
        let fake = FakeLLM([.reply("Here's your review! Key ideas: ..."), .reply(reviewJSON(lecture))])
        let r = try await generateReview(for: lecture, client: fake)
        XCTAssertEqual(fake.calls.count, 2)
        XCTAssertTrue(fake.calls[1].think && fake.calls[1].hasFormat, "the retry enforces the schema")
        XCTAssertFalse(r.keyIdeas.isEmpty)
    }

    func test_8_1_reviewFailsClearlyWhenTheModelNeverProducesJSON() async throws {
        let lecture = try Sample.lecture()
        do {
            _ = try await generateReview(for: lecture, client: FakeLLM([.reply("nope"), .reply("still nope")]))
            XCTFail("expected an error")
        } catch let e as LLMError {
            XCTAssertEqual(e.kind, .model)
        }
    }

    func test_8_1_reviewStallFailsInsteadOfHanging() async throws {
        let lecture = try Sample.lecture()
        do {
            _ = try await generateReview(for: lecture, client: FakeLLM([.stall(after: "{\"summary\":")]), idle: .milliseconds(300))
            XCTFail("expected a stall error")
        } catch let e as LLMError {
            XCTAssertEqual(e.kind, .stalled)
        }
    }
}
