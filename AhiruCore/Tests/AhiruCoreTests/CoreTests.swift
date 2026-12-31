import XCTest
@testable import AhiruCore

final class TranscriptTests: XCTestCase {
    func testSampleVTT() throws {
        let l = try Sample.lecture()
        XCTAssertEqual(l.transcript?.format, "vtt")
        XCTAssertGreaterThanOrEqual(l.segments.count, 15)
        XCTAssertEqual(l.segments[0].id, "s1")
        XCTAssertEqual(l.segments[0].start, 2)
    }

    func testOtherFormats() {
        let srt = parseTranscript("1\n00:00:01,000 --> 00:00:04,000\nHello there.\n\n2\n00:00:05,000 --> 00:00:09,500\nCurrent is a rate.\n")
        XCTAssertEqual(srt.format, "srt")
        XCTAssertEqual(srt.segments[0].start, 1)
        let br = parseTranscript("[00:00:05] First idea here.\n[00:01:10] Second idea here.\n[00:02:00] Third.")
        XCTAssertEqual(br.format, "timestamped")
        XCTAssertEqual(br.segments.last?.start, 120)
        let otter = parseTranscript("Professor  0:05\nToday we do circuits.\n\nProfessor  1:12\nCurrent is the same in series.\n")
        XCTAssertEqual(otter.format, "timestamped")
        XCTAssertEqual(otter.segments[0].start, 5)
        let plain = parseTranscript("Current is a rate. It is charge per time. Voltage is energy per charge.")
        XCTAssertEqual(plain.format, "plain")
        XCTAssertFalse(plain.hasTimes)
    }

    func testUnpunctuatedWhisperCuesStayShort() {
        var vtt = "WEBVTT\n\n"
        for i in 0..<10 { vtt += String(format: "00:00:%02d.000 --> 00:00:%02d.000\n words with no punctuation at all\n\n", i * 6, i * 6 + 6) }
        let t = parseTranscript(vtt)
        XCTAssertTrue(t.segments.allSatisfy { ($0.end ?? 0) - ($0.start ?? 0) <= 26 }, "segments should break around 20 s")
    }

    func testOnlyVerbatimQuotesCountAsTheProfessorsWords() throws {
        let l = try Sample.lecture()
        let real = "The current is the same everywhere in a series loop."
        XCTAssertNotNil(locateQuote(real, in: l.segments))
        let r = verifyReview([
            "summary": "s",
            "key_ideas": [
                ["title": "A", "explanation": "x", "quote": real, "segment_ids": ["s999"]],
                ["title": "B", "explanation": "y", "quote": "Resistors eat electrons for breakfast.", "segment_ids": ["s3"]],
            ],
            "marks": [],
            "connection": ["title": "c", "explanation": "e", "segment_ids": ["s1", "nope"]],
        ], lecture: l)
        XCTAssertEqual(r.keyIdeas[0].provenance, "lecture-quote")
        XCTAssertFalse(r.keyIdeas[0].segmentIds.contains("s999"))
        XCTAssertNil(r.keyIdeas[1].quote)
        XCTAssertEqual(r.keyIdeas[1].provenance, "lecture-cited")
        XCTAssertEqual(r.connection.segmentIds, ["s1"])
        XCTAssertEqual(r.connection.provenance, "ahiru-inferred")
    }

    func testReadsFilesWrittenByTheWebVersion() throws {
        let json = #"{"id":"l1","title":"T","course":"","kind":"captured","createdAt":"2026-11-18T20:00:00.000Z","segments":[{"id":"s1","start":null,"end":null,"text":"hi"}],"notes":"","marks":[{"id":"m1","t":1.5,"kind":"lost","text":"","createdAt":"x"}],"review":null,"audio":{"ext":"webm","startOffset":5,"bytes":10,"startedAt":"x"},"capture":{"startedAt":"x","endedAt":null}}"#
        let l = try JSONDecoder().decode(Lecture.self, from: Data(json.utf8))
        XCTAssertEqual(l.marks[0].kind, .lost)
        XCTAssertTrue(l.isCapturing)
        XCTAssertNil(l.segments[0].start)
    }
}

final class TutorTests: XCTestCase {
    func plan(_ approach: String, _ state: String = "starting", fresh: Bool = false, topic: String = "", note: String = "") -> Plan {
        Plan(student_state: state, their_words: "", belief: "", approach: approach, why: "", move: "", fresh_problem: fresh,
             topic: topic, memory_note: note, prerequisite: "", ta_question: "")
    }
    func say(_ t: inout StudyThread, _ role: String, plan: Plan? = nil, signal: String? = nil) -> Message {
        var m = Message(id: "\(role.prefix(1))\(t.messages.count)", role: role, text: "x", signal: signal)
        m.plan = plan
        t.messages.append(m)
        return m
    }
    func assistant(_ t: inout StudyThread, _ p: Plan, signal: String? = nil) -> MemoryProposal? {
        var m = say(&t, "assistant", plan: p)
        let r = postTurn(&t, assistant: &m, signal: signal)
        t.messages[t.messages.count - 1] = m
        return r
    }

    func testSplitterSeparatesPlanAcrossChunks() {
        var got: Plan?
        var text = ""
        let s = PlanSplitter(onPlan: { got = $0 }, onText: { text += $0 })
        let full = "<plan>\n{\"student_state\":\"didnt_click\",\"approach\":\"prediction\",\"fresh_problem\":false}\n</plan>\nImagine more charge..."
        var i = full.startIndex
        while i < full.endIndex {
            let j = full.index(i, offsetBy: 7, limitedBy: full.endIndex) ?? full.endIndex
            s.push(String(full[i..<j])); i = j
        }
        s.end()
        XCTAssertEqual(got?.approach, "prediction")
        XCTAssertEqual(text, "Imagine more charge...")

        var text2 = ""
        let s2 = PlanSplitter(onPlan: { XCTAssertNil($0) }, onText: { text2 += $0 })
        s2.push("Sure! Here is a hint."); s2.end()
        XCTAssertEqual(text2, "Sure! Here is a hint.")
    }

    func testTwoMissesTriggerOptions() {
        var t = StudyThread(goal: "g", origin: Origin(type: "homework"))
        _ = say(&t, "user")
        _ = assistant(&t, plan("equation"))
        _ = say(&t, "user", signal: "didnt_click")
        preTurn(&t, signal: "didnt_click")
        XCTAssertEqual(strikes(t), 1)
        XCTAssertTrue(directive(t, signal: "didnt_click", firstTurn: false).contains("Reframe"))
        _ = assistant(&t, plan("analogy", "didnt_click"), signal: "didnt_click")
        _ = say(&t, "user", signal: "didnt_click")
        preTurn(&t, signal: "didnt_click")
        XCTAssertEqual(strikes(t), 2)
        XCTAssertTrue(directive(t, signal: "didnt_click", firstTurn: false).contains("offer the three options"))
    }

    func testDidntClickOnAFirstStepStillCountsAsAMiss() {
        var t = StudyThread(goal: "g", origin: Origin(type: "homework"))
        _ = say(&t, "user")
        _ = assistant(&t, plan("first_step"))
        _ = say(&t, "user", signal: "didnt_click")
        preTurn(&t, signal: "didnt_click")
        XCTAssertEqual(strikes(t), 1)
        _ = assistant(&t, plan("physical_picture"), signal: "didnt_click")
        _ = say(&t, "user", signal: "didnt_click")
        preTurn(&t, signal: "didnt_click")
        XCTAssertEqual(strikes(t), 2, "two misses in a row should offer prerequisite / break / TA")
    }

    func testTitlesNeverEndMidWord() {
        let t = StudyThread(goal: "Homework: why does a capacitor block DC but let AC through? I don't even know where to start.", origin: Origin(type: "homework"))
        XCTAssertTrue(t.title.hasSuffix("…"))
        XCTAssertLessThanOrEqual(t.title.count, 71)
        XCTAssertFalse(t.title.contains("know wh…"))
    }

    func testMakesSenseIsWeakAndFreshSolveProposesMemory() {
        var t = StudyThread(goal: "g", origin: Origin(type: "homework"))
        _ = say(&t, "user")
        _ = assistant(&t, plan("prediction"))
        _ = say(&t, "user")
        // Claims an independent solve, but no fresh problem was posed: downgraded.
        XCTAssertNil(assistant(&t, plan("check_in", "solved_fresh_independently", fresh: true, topic: "series current")))
        XCTAssertEqual(t.messages.last?.plan?.student_state, "solved_with_help")
        _ = say(&t, "user")
        XCTAssertNil(assistant(&t, plan("check_in", "said_understood", fresh: true)))
        _ = say(&t, "user")
        let p = assistant(&t, plan("check_in", "solved_fresh_independently", topic: "series current", note: "Predicting where charge would pile up helped you."))
        XCTAssertEqual(p?.evidence, "solved_fresh")
        XCTAssertEqual(p?.approach, "prediction")
        XCTAssertEqual(t.evidence.map(\.kind), ["solved_with_help", "said_understood", "solved_fresh"])
        XCTAssertEqual(t.approaches[0].outcome, "helped")
    }

    func testReframeThatReusesAFailedApproachIsRejected() {
        var t = StudyThread(goal: "g", origin: Origin(type: "homework"))
        _ = say(&t, "user")
        _ = assistant(&t, plan("counterexample"))
        _ = say(&t, "user", signal: "didnt_click")
        preTurn(&t, signal: "didnt_click")
        XCTAssertNotNil(reframeViolation(t, plan: plan("counterexample"), signal: "didnt_click"))
        XCTAssertNotNil(reframeViolation(t, plan: plan("check_in"), signal: "didnt_click"))
        XCTAssertNil(reframeViolation(t, plan: plan("prediction"), signal: "didnt_click"))
        XCTAssertNil(reframeViolation(t, plan: plan("counterexample"), signal: nil))
        XCTAssertEqual(pickReframe(t), "prediction")
    }

    func testFreshProblemDetectedFromMessageText() {
        var t = StudyThread(goal: "g", origin: Origin(type: "homework"))
        _ = say(&t, "user")
        var m = Message(id: "a1", role: "assistant", text: "Nice. Here's a new problem: what is the current through R2?")
        m.plan = plan("check_in")
        t.messages.append(m)
        postTurn(&t, assistant: &m, signal: nil)
        XCTAssertEqual(m.plan?.fresh_problem, true)
    }

    func testCitationsToMissingSegmentsAreRemoved() {
        var l = Lecture(title: "t", course: "", kind: "imported")
        l.segments = [Segment(id: "s1", start: 0, end: 1, text: "a"), Segment(id: "s2", start: 1, end: 2, text: "b")]
        let r = checkCitations("Per the lecture [s2], and also [s40].", lecture: l)
        XCTAssertEqual(r.text, "Per the lecture [s2], and also .")
        XCTAssertEqual(r.refs, ["s2"])
    }
}
