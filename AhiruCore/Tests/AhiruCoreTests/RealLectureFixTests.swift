// Regressions from the first real class (2026-12-31): recorded by microphone, then
// reviewed and studied. The IDs match docs/core-functions-and-smoke-tests.md.
import XCTest
@testable import AhiruCore

final class RealLectureFixTests: XCTestCase {
    // MARK: 1.7 restarting Ollama

    let ps = """
        1     0 /sbin/launchd
      400     1 /opt/homebrew/bin/ollama serve
      401   400 /opt/homebrew/Cellar/ollama/0.30.10/libexec/lib/ollama/llama-server --model /m/blobs/sha256-1 --port 50001
      402   400 /opt/homebrew/bin/ollama runner --model /m/blobs/sha256-2
      500     1 /Applications/ClipVault.app/Contents/MacOS/ClipVault
      501   500 /Users/x/clipvault/bin/llama-server --model /Users/x/clip.gguf
      502     1 /opt/homebrew/bin/llama-server --model /Users/x/other.gguf
      600     1 tail -f ollama serve
      601     1 /bin/zsh -c /opt/homebrew/bin/ollama serve
      602     1 vim llama-server notes
    """

    func test_1_7_restartFindsTheServerAndItsOwnRunners() {
        let found = OllamaProcesses(in: parseProcessList(ps))
        XCTAssertEqual(found.servers.map(\.pid), [400])
        XCTAssertEqual(found.runners.map(\.pid), [401, 402])
    }

    func test_1_7_anotherAppsLlamaServerIsNeverTouched() {
        let pids = OllamaProcesses(in: parseProcessList(ps))
        XCTAssertFalse(pids.runners.isEmpty)
        XCTAssertTrue(Set(pids.runners.map(\.pid)).isDisjoint(with: [501, 502, 602]))
    }

    func test_1_7_aRunnerWhoseServerDiedIsStillFinishedOff() {
        let found = OllamaProcesses(in: parseProcessList(ps))
        // The server is gone, its runner now belongs to launchd, and 402's number went to someone else.
        let later = parseProcessList("""
          401     1 /opt/homebrew/Cellar/ollama/0.30.10/libexec/lib/ollama/llama-server --model /m/blobs/sha256-1 --port 50001
          402     1 /usr/bin/something-else
          502     1 /opt/homebrew/bin/llama-server --model /Users/x/other.gguf
        """)
        XCTAssertEqual(found.remaining(in: later).map(\.pid), [401])
    }

    func test_1_7_aRunnerStartedWhileStoppingIsAlsoStopped() {
        let found = OllamaProcesses(in: parseProcessList("400 1 /opt/homebrew/bin/ollama serve"))
        let later = parseProcessList("400 1 /opt/homebrew/bin/ollama serve\n410 400 /opt/x/llama-server --model /m")
        XCTAssertEqual(Set(found.remaining(in: later).map(\.pid)), [400, 410])
    }

    func test_1_7_aStrayOllamaRunnerIsStoppedWithoutItsServer() {
        let found = OllamaProcesses(in: parseProcessList("77 1 /opt/homebrew/bin/ollama runner --model /m"))
        XCTAssertEqual(found.runners.map(\.pid), [77])
    }

    /// A Mac can have two copies of Ollama, and one may not run the student's model.
    func test_1_7_restartUsesTheCopyThatWasRunning() {
        let other = "/usr/local/bin/ollama", brew = "/opt/homebrew/bin/ollama"
        func binary(_ command: String) -> String? { OllamaProcesses(in: parseProcessList("400 1 \(command)")).serverBinary }
        XCTAssertEqual(binary("\(other) serve"), other)
        XCTAssertEqual(binary("\(brew) serve"), brew)
        XCTAssertNil(binary("ollama serve"), "no path to go by")
        XCTAssertNil(binary("/usr/bin/true"))
    }

    // MARK: 1.5 what a wait or an interruption says

    func test_1_5_waitPhases() {
        XCTAssertEqual(ModelWait.phase(quiet: 5, restarting: false), .working)
        XCTAssertEqual(ModelWait.phase(quiet: 30, restarting: false), .slow)
        XCTAssertEqual(ModelWait.phase(quiet: 150, restarting: false), .stuck)
        XCTAssertEqual(ModelWait.phase(quiet: 150, restarting: true), .restarting)
    }

    func test_1_5_aRestartIsNotReportedAsTheStudentStoppingIt() {
        let restart = Interruption(CancellationError(), restarting: true)
        XCTAssertFalse(restart.message.isEmpty)
        XCTAssertFalse(restart.message.contains("You stopped"))
        XCTAssertTrue(restart.offerRestart, "so it's retried, and offered again if the restart fails")
    }

    func test_1_5_stopAndOtherFailuresKeepTheirMessages() {
        XCTAssertEqual(Interruption(CancellationError(), restarting: false).message, "You stopped this reply.")
        XCTAssertFalse(Interruption(CancellationError(), restarting: false).offerRestart)
        let gone = Interruption(LLMError("Can’t reach Ollama.", kind: .unreachable), restarting: false)
        XCTAssertEqual(gone.message, "Can’t reach Ollama.")
        XCTAssertTrue(gone.offerRestart)
        XCTAssertTrue(Interruption(LLMError("Quiet.", kind: .stalled), restarting: false).offerRestart)
        XCTAssertFalse(Interruption(LLMError("Bad.", kind: .model), restarting: false).offerRestart)
    }

    // MARK: 10.1 the recording lines up with the class clock

    func test_10_1_offsetIsWhenAudioReallyStarted() {
        var l = Lecture(title: "T", course: "", kind: "captured")
        l.capture = CaptureInfo(startedAt: "2026-12-31T08:00:00.000Z", endedAt: nil)
        let audio = parseISO("2026-12-31T08:00:06.800Z")!
        XCTAssertEqual(l.recordingOffset(audioStartedAt: audio), 6.8, accuracy: 0.001)
        XCTAssertEqual(l.recordingOffset(audioStartedAt: parseISO("2026-12-31T07:59:59.000Z")!), 0)
    }

    func test_10_1_recordingAfterClassHasNoOffset() {
        var l = Lecture(title: "T", course: "", kind: "captured")
        l.capture = CaptureInfo(startedAt: "2026-12-31T08:00:00.000Z", endedAt: "2026-12-31T09:00:00.000Z")
        XCTAssertEqual(l.recordingOffset(audioStartedAt: parseISO("2026-12-31T10:00:00.000Z")!), 0)
    }

    // MARK: 3.3 the first message from a mark

    func test_3_3_firstMessageFromAMarkReadsAsASentence() throws {
        var l = try Sample.lecture()
        let seg = l.segments[2]
        let m = Mark(t: (seg.start ?? 0) + 0.5, kind: .lost)
        l.marks = [m]
        let text = l.studyMessage(for: m)
        XCTAssertTrue(text.hasPrefix("At \(formatTime(m.t)) in lecture I got lost."), text)
        XCTAssertTrue(text.contains("[\(seg.id)]"), text)
        XCTAssertFalse(text.contains("saying ["), text)
        var q = Mark(t: m.t, kind: .question)
        q.text = "why?"
        XCTAssertTrue(l.studyMessage(for: q).contains("I had a question: “why?”"))
    }

    // MARK: 2.7 readable math

    func check(_ input: String, _ expected: String, line: UInt = #line) { XCTAssertEqual(plainMath(input), expected, line: line) }

    func test_2_7_mathFromTheRealSessionReadsPlainly() {
        check("a list of $n$ items", "a list of n items")
        check("Total ops $\\approx 5n$.", "Total ops ≈ 5n.")
        check("exactly $10 \\cdot n^2 + 500 \\cdot n + 1$ operations", "exactly 10 · n² + 500 · n + 1 operations")
        check("- $f(n) = 2n$\n- $g(n) = 50n^2$", "- f(n) = 2n\n- g(n) = 50n²")
        check("roughly $n^2/2$ pairs", "roughly n²/2 pairs")
        check("**$n$** ($n$, $n^2$, etc.)", "**n** (n, n², etc.)")
    }

    func test_2_7_commonLatex() {
        check("$\\frac{V}{R}$", "V/R")
        check("$\\frac{a+b}{2n}$", "(a+b)/(2n)")
        check("$\\frac{1}{\\frac{1}{R_1} + \\frac{1}{R_2}}$", "1/(1/R₁ + 1/R₂)")
        check("$\\sqrt{x}$ and $\\sqrt{x+1}$", "√x and √(x+1)")
        check("$x^{10} + x^{n+1}$", "x¹⁰ + xⁿ⁺¹")
        check("$2^{\\log n}$", "2^(log n)")
        check("$x_{max}$ and $v_i$", "x_max and vᵢ")
        check("$\\text{speed} \\le 3 \\times 10^8 \\, \\mathrm{m/s}$", "speed ≤ 3 × 10⁸ m/s")
        check("$\\Theta(n \\log n)$", "Θ(n log n)")
        check("$\\left( \\frac{x}{2} \\right)$", "( x/2 )")
        check("$\\frac{1}{2}mv^2$", "(1/2)mv²")
        check("$n\\log n$", "n log n")
        check("$90^\\circ$", "90°")
        check("$x \\in \\{1, 2\\}$, $x \\to \\infty$", "x ∈ {1, 2}, x → ∞")
    }

    func test_2_7_otherDelimiters() {
        check("so \\(n^2\\) wins", "so n² wins")
        check("$$\nE = mc^2\n$$", "E = mc²")
        check("\\[ I = \\frac{V}{R} \\]", "I = V/R")
    }

    func test_2_7_moneyAndCodeAreLeftAlone() {
        for s in ["It costs $5 and then $10 more.", "Between $5-$10 a month", "Pay $5, or $1,000 a year",
                  "I have $20 and you have 5$ left", "A \\$5 fee", "Set $HOME and $PATH$ first",
                  "Run `echo $n$` now", "```sh\necho $x^2$ \\frac{a}{b}\n```", "```\nstill $n$ streaming",
                  "one $n open", "cite [s12] and I = V/R"] { check(s, s) }
        check("Costs $5 for $n$ items", "Costs $5 for n items")
        check("`$n$` means $n$", "`$n$` means n")
    }

    func test_2_7_modelIsToldToWritePlainMath() {
        XCTAssertTrue(basePrompt.contains("LaTeX"))
        XCTAssertTrue(reviewSystem.contains("LaTeX"))
    }

    func test_2_7_reviewsReadPlainlyButQuotesStayVerbatim() throws {
        let l = try Sample.lecture()
        let quote = "The current is the same everywhere in a series loop."
        let r = verifyReview(["summary": "About $n^2$.",
                              "key_ideas": [["title": "$O(n)$", "explanation": "$2n$ steps", "quote": quote, "segment_ids": []] as [String: Any]],
                              "marks": [], "connection": ["title": "$x$", "explanation": "$\\approx 3$", "segment_ids": []] as [String: Any]], lecture: l)
        XCTAssertEqual(r.summary, "About n².")
        XCTAssertEqual(r.keyIdeas[0].title, "O(n)")
        XCTAssertEqual(r.keyIdeas[0].explanation, "2n steps")
        XCTAssertEqual(r.keyIdeas[0].quote, quote)
        XCTAssertEqual(r.connection.explanation, "≈ 3")
    }
}
