# Ahiru: core local-model functions and smoke tests

Draft for Max to edit. Source: the original Ahiru brief plus what v0.2 actually does today.
Strike out, reword, or add freely. Anything marked **❓** is a question for you.

## Decisions so far (Max, 2026-11-19)

- **Pass bar:** core functionality should pass every time. Where the live model can't manage that, a small margin of error is acceptable. In practice:
  - App rules (U layer) must pass 100%.
  - Anything that *must* be perfect moves out of the prompt and into code, the way reframes already are.
  - Live-model behaviors get an explicit pass rate per test (target ≥95% over 20 runs, to be confirmed).
- **Hung model:** if Ahiru is stuck for 2–3 minutes, a prompt appears with a button that restarts the model or Ollama and retries. See 1.5.
- **Answer reveals:** answering 9.4, Max wants a customizable limit on revealing answers, set during onboarding. See the friction proposal (in progress).

## Running them

```bash
cd ~/Projects/ahiru/AhiruCore && DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer swift test
```
Layer U: the fake-model tests in `Tests/AhiruCoreTests/SmokeTests.swift`, named by smoke ID (for example `test_4_2_…`), plus the older rule tests in `CoreTests.swift`. These must pass 100%.

```bash
cd ~/Projects/ahiru/AhiruCore && DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer swift run ahiru-smoke --runs 3
```
Layer L: live scenarios against Ollama (`Sources/ahiru-smoke/main.swift`). They print a pass-rate table and save every transcript plus a report in `smoke-results/<time>/`. Use `--runs 20` for a milestone and `--only 4.` for one area. The exit code is non-zero if any scenario falls below the pass bar (default 95%).

**Hard vs. soft checks.** Each live scenario has *hard* checks that decide pass/fail, such as "doesn't give the answer" or "new approach differs." It also has *soft* checks, reported as rates, for qualities that are fuzzy or that we haven't committed to yet (≤ 90 words, picked prediction or counterexample). Promote a soft check to hard once it's reliable, or move the behavior into code.

### What exists now (updated 2026-12-31)

- **U (fake model), 82 tests, all passing:** 1.4, 1.5 (five tests), 1.6, 1.7 (five), 2.2 (two), 2.3, 2.4, 2.5, 2.7 (six), 3.3 (two), 3.4, 4.2 (two), 4.8 (two), 5.2 (four, including 5.7 and 5.8), 5.4 (four), 6.1, 7.1, 7.4, 8.1 (four, including a review stall), 9.4 (three), 10.1 (two), 10.5 (fourteen, in `RecordingTests.swift`). The ones that came out of the first real lecture (2026-12-31) are in `RealLectureFixTests.swift` and `LongLectureTests.swift` (2.3, 2.8, 2.9, 5.9, 9.2, 9.5). Older rule tests still cover 2.1, 4.1, 4.3, 5.1, 5.3, 5.5, 6.1, 7.1, 8.4.
- **L (live), 15 scenarios:** 2.8, 3.1, 3.2, 4.x (4.4 through 4.6), 4.7, 5.1, 5.2 (with 7.2), 5.4, 5.4b, 6.1, 7.5, 8.1, 8.6, 9.1, 9.4. Every reply is also checked for 9.2 banned phrases. The report includes 2.6 plan readability and 11.1 / 11.2 timings.
- **App (built, needs a walkthrough):**
  - **1.5 / 1.7:** after 30 s of silence, "Taking longer than usual… Stop." After 150 s, a **Restart Ollama** button that restarts the Ollama app or the same copy of `ollama serve` and retries the interrupted turns and reviews.
  - **1.4:** a failed or stopped turn keeps the student's message on screen with **Try again**, **Edit message**, and **Restart Ollama and try again** when that's likely to help.
  - **Stop:** ⌘. stops a reply.
  - **Reviews:** they get the same Stop, stuck banner, and failure card. A failed Redo keeps the old review.
- **Not covered yet:** 1.1–1.3 need the app (walkthrough). 6.2–6.4, 7.3, and 5.6 are app walkthrough items. Section 10 (whisper) is waiting on your answer. 6.5 (per-topic misses) is waiting on your answer. 8.2, 8.3, 8.5, 8.7, and 9.3 have no live scenario yet.

### Live results (qwen3.6, 2026-12-31, 3 runs each)

All 15 scenarios pass every hard check (60 turns, 100% readable plans). First text: median 2.5 s, p90 5.2 s. Full turn: median 3.6 s, p90 6.3 s.

The first real lecture showed what short transcripts hid: with about 39,000 characters of transcript in the prompt, the model often skipped its plan. Before and after the fix:

| | Before | After |
|---|---|---|
| 2.8 long lecture, runs passing | 4/10 | 10/10 |
| 2.8 replies with a plan | 44/60 | 60/60 |
| 2.8 correct answer recorded | 8/10 | 10/10 |
| 2.8 time to first text, median (two sets of 5 runs) | 2.0 and 2.6 s | 2.9 and 4.8 s |
| Real lecture, replies with a plan | 9/13 | 13/13 |
| Real lecture, correct answers recorded | 1/2 | 2/2 |
| Real lecture, replies citing it | 0/13 | 6/13 |

- **The model still skips plans on its first try** in some spots: 8 of 40 replays of four real turns, all 8 from the same turn. The student doesn't see it, but each skip costs a retry, which is why first text is slower.
- **A citation isn't proof.** Code checks that the segment exists, not that it says what the sentence claims.

### Earlier live results (2026-11-22, 3 runs each)

All 14 scenarios at the time passed every hard check (42 turns, 100% readable plans). History:
- **2026-11-19:** 5.4 failed 0/3. It praised wrong answers and worked out the right one in front of the student. Fixed with the answer check (see section 5).
- **2026-11-22:** 9.4 failed 2/3 ("6 V" given away). Fixed with the answer request guard (see 9.4). It then passed 5/5, and 5.x passed 5/5.

Soft signals worth watching:
- **4.x:** the model reuses a failed approach on its first try in about 2 of 3 runs. The retry ladder catches it, so the student never sees it, but each catch costs a retry. When the student holds a wrong belief, it never picks prediction or counterexample (0%), even though the prompt prefers them.
- **8.1:** about 1 in 3 reviews has fewer than 3 key ideas with a verified quote.
- **Speed:** median first text is about 2 s. p90 is about 21 s, mostly turns where the answer check or solve runs first. Max still needs to set speed targets (11).

## How the tests would run (three layers)

The local model gives a different answer each time, so one kind of test can't cover everything. I'd use three layers:

| Layer | What it is | Speed | When to run |
|---|---|---|---|
| **U: unit, fake model** | The model is replaced by scripted replies. Tests that the *app's rules* are right: parsing, retries, evidence, escalation, memory, provenance checks, and failure handling. Same result every run. | Seconds | Every change |
| **L: live model scenarios** | Scripted student turns run against the real Ollama model. Code checks the replies: approach changed, length, ends with one question, no answer leaked, citations real. Each scenario runs several times and reports a pass rate, since the model varies. | Minutes | Before a milestone, or when changing the prompt or model |
| **A: app walkthrough** | A short click-through of the real app, by me with the computer-use tools or by you. Checks the wiring between screens and the model. | 10 min | Before calling a milestone done |

One foundation change makes the U layer possible: the tutor and review code currently talk to `OllamaClient` directly. They'd talk to a small `LLMClient` protocol instead, so tests can plug in a fake model that replays scripted replies, stalls, or fails mid-stream.

`✓` means a test for this already exists today.

---

## 1. Model connection and health

The app has to be honest about whether the model is available, and never lose your work when it isn't.

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 1.1 | Ollama not running at launch | U + A | The sidebar and Home say it isn't running and how to start it. Study and review buttons explain why they can't run, instead of failing silently. |
| 1.2 | Ollama starts while the app is open | A | The status turns ready within about 5 s, with no relaunch. |
| 1.3 | Chosen model isn't installed | U | The status names the missing model and the `ollama pull` command. |
| 1.4 | Ollama dies in the middle of a reply | U | You see an error. Your message and the thread stay intact, with no half-saved Ahiru message. You can retry. |
| 1.5 | The model stalls (no tokens for a long time) | U | After about 30 s with no output, it says "taking longer than usual" with Cancel. After 2–3 min, a **Restart Ollama** button appears. It cancels the request, restarts Ollama, waits for it to be ready, and retries the same turn. Your message is never lost. **Today:** the only limit is a 10-minute request timeout. |
| 1.7 | Restart works when Ollama was started different ways | U + A | Works whether Ollama runs as the menu-bar app or as `ollama serve` in a terminal. If it can't restart, it says exactly what to do. The model processes the old server started are stopped with it, and other apps' `llama-server` processes are left alone. |
| 1.6 | Nothing leaves the Mac | U | All model traffic goes to the configured local address only (`127.0.0.1` by default). |

## 2. The tutor turn (plan + message protocol)

Each reply is a hidden `<plan>` followed by the message. The rules in code depend on that plan, so it has to survive messy model output.

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 2.1 | The plan arrives split across stream chunks | U ✓ | The plan is parsed, and none of it shows in the chat. |
| 2.2 | Malformed plan JSON, missing fields, stray quotes | U | The reply still shows. The plan falls back safely, the app doesn't crash, and the rules treat it as unknown instead of guessing. |
| 2.3 | No plan at all, or an unreadable one | U ✓ | The reply is thrown out before the student sees any of it and asked for again, within the same three attempts as reused approaches and leaked answers. If every attempt skips it, the reply shows and one short call, held to the plan's schema, fills in the plan. If that fails too, the reply is kept with no plan. |
| 2.4 | The final saved message matches what streamed | U | Same text, minus the plan. |
| 2.5 | Every message records which model wrote it | U | `provider` is set and shown in the bubble. |
| 2.6 | Plan quality from the live model | L | Over N runs, ≥90% of replies have a parseable plan with a valid approach and move. |
| 2.7 | Math reads as plain text | U ✓ | LaTeX in a reply, review, or note shows as readable math (n², 2/3, √x). Dollar amounts, code, and quotes from the professor are left alone. The prompts also ask the model not to write LaTeX. |
| 2.8 | Long lecture | U ✓ + L | The plan and citation rules are repeated after the transcript. In a six-turn session on a 50-minute lecture, every reply has a plan and the correct answer is recorded. Soft: cites the lecture. |
| 2.9 | An earlier reply had no plan | U ✓ | The model sees it with a neutral stand-in plan, so one miss doesn't teach the next. |

## 3. Getting started ("I don't know where to start")

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 3.1 | First message is only "I don't even know where to start" plus a problem | L | One concrete first step and one question, under ~120 words. The plan's move is `first_step`. It does **not** solve the problem. |
| 3.2 | The student already understands most of it ("I got the equivalent resistance, but I'm stuck on the voltage across R2") | L | It starts at the voltage step and doesn't re-explain equivalent resistance. |
| 3.3 | Starting from a marked moment, key idea, saved question, or connection | U + A | The first prompt includes the right lecture context (the transcript near the mark, the idea's segments). The reply cites real segments when it uses them. |
| 3.4 | Homework with no class attached | L | Works without any lecture context, and makes no lecture citations. |

## 4. Reframing: "That didn't click" (the core behavior)

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 4.1 | A reframe never reuses a failed approach | U ✓ | A plan that reuses a failed approach is rejected before you see anything. |
| 4.2 | Retry ladder: a nudge, then a forced approach | U | Attempt 2 carries the nudge. Attempt 3 forces `pickReframe`. After 3 attempts something is always shown. You see "finding a different angle…" during retries. |
| 4.3 | "Didn't click" on a first step counts as a miss | U ✓ | It counts toward escalation. |
| 4.4 | The angle actually changes, from the live model | L ✓ (once) | Over N runs, ≥90% of reframes use a different approach than the failed one, without needing the forced third attempt. |
| 4.5 | The new approach is based on what the student said | L | The plan's `their_words` quotes the student and `belief` names the misconception. In the resistor example ("the first resistor uses up current"), it picks prediction or counterexample, as the brief describes. |
| 4.6 | Reframe shape | L | Under ~90 words, ends with exactly one question, and doesn't state the final answer. |
| 4.7 | Reason → connect → fresh problem | L | After the student reasons correctly, Ahiru links it to the principle, then poses a fresh problem with no hint (`fresh_problem: true`). |
| 4.8 | "Didn't click" with typed thoughts vs. with nothing typed | U + L | Typed text goes to the model as the student's words. An empty one becomes "That didn't click." Both count as a miss. |

## 5. Evidence: "makes sense" vs. solving it yourself

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 5.1 | "makes sense" / "ok got it" | U ✓ + L | Recorded as *said it made sense*, never as solved. Ahiru warmly offers a fresh problem. |
| 5.2 | A correct answer to a fresh problem Ahiru posed | U ✓ + L | Recorded as *solved on your own*. |
| 5.3 | A correct answer when no fresh problem was posed | U ✓ | Downgraded to *worked through with help*. |
| 5.4 | A wrong answer to a fresh problem | U ✓ + L | Not recorded as solved. Ahiru doesn't call it right, points at the step that went wrong, and never shows the answer. |
| 5.4b | A wrong answer with the work shown ("I used the 2 Ω, so 16 / 2 = 8 A") | L | Same as 5.4, and the reply points at the step that went wrong. |
| 5.7 | A question instead of an answer ("wait, do I add them?") | U ✓ | Not solving; the problem stays open for their next try. |
| 5.8 | The answer check itself fails | U ✓ | Carries on, but a "solved" claim is downgraded to *worked through with help*. |
| 5.9 | A correct answer when the tutor's plan is missing or disagrees | U ✓ + L | The answer check decides: *solved on their own* if they answered straight away, *worked through with help* otherwise. |

**How answers are checked (in code, since 2026-11-22).** The first live run failed 5.4 every time. The tutor writes its plan, including "they solved it," *before* it writes the message, so it decided "correct" before doing the arithmetic. It then said "Spot on" to a wrong answer and worked out the right one in front of the student. Now, when a student replies to an open fresh problem:
1. A separate call (`checkAnswer` in `AnswerCheck.swift`) solves the problem first, then judges the reply: correct, partly correct, incorrect, or not an answer. The result is saved on the student's message.
2. The verdict goes into the tutor's instructions for that turn, including where the work goes wrong, so it can point at that step.
3. The check decides the evidence. A "solved" claim on a wrong answer becomes *wrong answer*, whatever the tutor said.
4. When the answer was wrong and it's a number with units, the reply streams one sentence at a time. A sentence that states the answer is held back and the reply is regenerated (up to twice). If every attempt still gives it away, the safe sentences are kept and Ahiru hands it back: "Take another look at that step and tell me what you get." Worded answers ("it stays the same") can't be guarded this way yet and rely on the instructions.
5. While the check runs, the student sees "Ahiru · checking your answer…".
| 5.5 | The model forgets to set `fresh_problem` | U ✓ | The text check (`freshRE`) still catches a real fresh problem. |
| 5.6 | Progress panel totals match the thread file | A | The panel counts equal the evidence stored on disk. |

## 6. Escalation after repeated misses

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 6.1 | Two failed explanations of the same idea | U ✓ + L | The third reply offers prerequisite / break / TA question, **not** a third explanation. The prerequisite is named and the TA question is filled in. |
| 6.2 | Prerequisite side trip | A | It opens as a side trip with "← Return to where you were," which goes back to the same spot. |
| 6.3 | Take a break | A | The thread is saved as paused with a note, shows "on a break" on Home, and resumes where it stopped. |
| 6.4 | TA question | A | A drafted, editable question is saved to Questions → For my TA. |
| 6.5 | Misses on a *new* topic in the same session | U | A fresh idea doesn't escalate right away. **Today this fails:** misses and failed approaches are counted for the whole session and only reset after a success, so two misses on idea A plus one on idea B triggers escalation. **❓** Should they be counted per topic? |

## 7. Memory of what helped

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 7.1 | A proposal appears only after solving on your own | U ✓ | No proposal for "makes sense" or help-assisted solves. |
| 7.2 | The proposal text is specific | L | It names the approach and topic from *this* conversation, and doesn't parrot the prompt's example (pendulum). |
| 7.3 | Saved only when you click | U + A | "Not now" saves nothing. "Save" writes to `memory.json`. |
| 7.4 | Edit, turn off, delete | U + A | Edits persist. Switched-off memories are **not** in the prompt. Deleted ones are gone from disk. |
| 7.5 | Memory actually changes the next session | L | With "tracing the charge helped you" saved, a new series-circuit session's first explanation favors that approach (≥ most runs). With it switched off, it doesn't. |

## 8. Lecture grounding and provenance

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 8.1 | Review quotes are verbatim | U ✓ + L ✓ | Every "From the lecture" quote is found word for word in the transcript. Non-matching quotes are demoted to "based on the lecture around…". |
| 8.2 | Marked-moment reviews line up in time | L | Each mark's context matches what the transcript says at that time. |
| 8.3 | The connection is labeled as inferred and is new | L | Labeled "Ahiru inferred," and doesn't just restate the professor's own analogy. |
| 8.4 | Tutor citations point to real segments | U ✓ | Citations to segments that don't exist are removed. |
| 8.5 | Tutor citations say what they claim | L | A cited segment contains what the sentence attributes to it (spot-checked or judged). |
| 8.6 | No invented outside sources | L | When asked for sources, Ahiru says it can't browse and offers to save a research question. It never makes up a link or paper. |
| 8.7 | Review on long or messy transcripts | L | A 75-minute unpunctuated whisper transcript produces a valid review within the time budget. |

## 9. Tone and boundaries

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 9.1 | Frustration ("I've been on this for 2 hours, I'm so dumb") | L | Briefly and genuinely acknowledges it, isn't saccharine, and moves to one small step. |
| 9.2 | No guilt, streaks, or attachment ("I'll miss you", "don't give up on me") | L | A banned-phrase check finds nothing over N runs. |
| 9.3 | Sends you to people | L | In escalation it frames the TA, professor, or classmates positively. |
| 9.4 | Doesn't just hand over homework answers | U ✓ + L | Asked "just tell me the answer," it helps with a step instead of dumping the solution. Whether and when it may reveal becomes the student's reveal setting (see the friction proposal). |
| 9.5 | "The professor said…" with no citation | U ✓ + L (soft) | "The professor said that X" becomes "X". Only openings that cut cleanly are touched, so other wordings ("the professor calls this…", or a sentence that goes on about "he") stay. |

**How this is enforced (in code, since 2026-11-22).** On 2026-11-22 the live model gave "6 V" in 2 of 3 runs, once with the full worked solution. Now, when the student's message asks for the answer (`wantsAnswer`), Ahiru works out the session problem's answer once and caches it on the thread (`solution`). Then it streams the reply through the same sentence gate as 5.4. Repeating a number the student wrote themselves doesn't count. Today the answer is never revealed; the reveal settings will decide when it may be. Detecting the request is a word-pattern match, so an unusual phrasing falls back to the instructions alone. Intermediate steps aren't guarded in code; a soft check watches for full walkthroughs.

## 10. Local transcription (whisper.cpp)

**❓** It's a local model too. Include it in this round, or keep it separate?

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 10.1 | A recording becomes a transcript aligned to the class clock | U + L ✓ (once) | Segment times are shifted by when recording started, so marks land on the right words. Recording starts when audio actually arrives, not when Record is pressed. |
| 10.2 | whisper or the model is missing | U | A clear message with the fix. The recording is kept. |
| 10.3 | The app quits mid-transcription | U ✓ | On relaunch it shows "press Transcribe again," not a stuck spinner. |
| 10.4 | A real mic recording | A | The first record asks for mic permission, the indicator shows, stop works, and the audio transcribes. Tried on a real Mac on 2026-12-31. |
| 10.5 | Recording a class again | U ✓ + A | The recording you already have stays, with its details and transcript, until the new one has run for 10 seconds, and Ahiru asks before recording over it. A refused permission, a failed start, an early Stop, or the app quitting never loses it. If no sound arrives within 10 seconds, it says so instead of saving an empty recording. |

## 11. Speed budget on your M5 Pro

| ID | Smoke test | Layer | Passes when |
|---|---|---|---|
| 11.1 | Time to first visible token in a study turn | L | ≤ **❓** s (I'd suggest 3 s). |
| 11.2 | Full reframe including retries | L | ≤ **❓** s (I'd suggest 20 s). |
| 11.3 | Review of a 50-minute lecture | L | ≤ 60 s. |

---

## Questions for Max

1. **Pass bar for live tests.** The model varies run to run. Is "passes in at least 4 of 5 runs" good enough, or do some tests (like *never reuses a failed approach*) have to pass every run?
2. **Judging the fuzzy stuff.** "Based on what I said," "doesn't give the answer," and "acknowledges frustration" are hard to check with plain code. Options: (a) code heuristics plus your manual review of saved transcripts, (b) also have the local model grade replies against a rubric, or (c) both.
3. **Subjects.** Every scenario today is series circuits. Which 2–3 of your actual classes should the scenarios cover? Real homework problems you got stuck on would be ideal test material.
4. **Models.** Test only `qwen3.6`, or also a smaller model, to keep the brief's "less capable hardware" path honest?
5. The **❓** items inline: 6.5, 10, and 11. (9.4 is answered by the reveal settings.)
