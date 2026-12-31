# Ahiru v0.2 (native Mac app)

A local-first study partner for your Mac, built in SwiftUI. Capture the moments that lose you (or hook you) in class, get a short review afterward that's grounded in what the professor actually said, and get unstuck with **reframes**: when something doesn't click, Ahiru changes *how you can think about it* rather than repeating itself louder.

## Run it

You need:
- **Xcode** (this Mac has `Xcode-beta.app`).
- **[Ollama](https://ollama.com)** running a chat model. `qwen3.6` is already installed on this Mac.

```bash
ollama serve
```

Then either open `Ahiru.xcodeproj` in Xcode and press **⌘R**, or build and launch from the terminal:

```bash
cd ~/Projects/ahiru && scripts/run.sh
```

Your data goes in `~/Ahiru/`. To test with a throwaway folder instead, launch with `open --env AHIRU_DATA=/some/folder build/Build/Products/Debug/Ahiru.app`.

> `xcode-select` on this Mac points at the Command Line Tools, so `scripts/run.sh` uses Xcode-beta through `DEVELOPER_DIR`. Building inside Xcode itself needs nothing extra.

## Try it in 5 minutes

1. **Try the sample lecture** (Home). It's a *simulated* lecture on series circuits; see "What's simulated" below. It comes with notes and three marked moments, as if a student had captured them in class.
2. **Make my review.** Ahiru reads the transcript, notes, and marks with your local model (about 15–30 s). Every quote labeled **From the lecture** was found word for word in the transcript by code. **Ahiru's summary** and **Ahiru inferred** mark Ahiru's own words.
3. **Study this** on a marked moment. Answer honestly. Then press **That didn't click** (**⌘D**) and see the angle change. Expand **New angle** to see what Ahiru thinks you believe and why it picked that approach.
4. Say "makes sense" and watch the **This session** panel: that counts as *said it made sense*, not as solving anything. Solve the fresh problem Ahiru gives you, and it offers to remember what helped (**What helps me**).
5. **Your own material:**
   - **In class:** *Class starting?* lets you take notes and mark moments live with **⌃1** (lost me) and **⌃2** (question / rabbit hole).
   - **Afterward:** *Import a file…* / *Paste a transcript…* (.vtt, .srt, timestamped text, or plain text).
   - **Homework:** skip classes entirely and type the problem into *Stuck on something?*

## What's in it

| Area | What works |
|---|---|
| In class | Big clock and your own notes (autosaved). One-keystroke marks (⌃1 / ⌃2) with an optional few-word note: typing goes straight into the note, and Return or Esc puts you back in your notes. Optional recording with a red ● menu-bar item and a toolbar Stop button that stay visible from any app. macOS also shows its own mic indicator. |
| After class | Transcribe the recording on this Mac (whisper.cpp, about 1.5 s per 30 s of audio), or attach a transcript. The review has key ideas with verified quotes, each marked moment beside what the professor was saying then plus a first step, and one connection labeled as Ahiru's inference. Click a time to jump in the transcript and play the audio from there. |
| Studying | Starts from a mark, a key idea, a saved question, or plain homework. **Reframes are enforced in code**: after "didn't click", a plan that reuses a failed approach is thrown out before you see it and regenerated. After two misses, Ahiru offers a prerequisite (opened as a side trip), a break (your place is saved), or a drafted TA question. Rabbit holes open as side trips with **← Return to where you were**. |
| Evidence | "Makes sense" counts as *said it made sense*. An answer only counts as *solved on your own* if Ahiru's previous message actually posed a fresh problem; the code checks this instead of trusting the model. |
| Memory | Offered only after you solve a fresh problem on your own, and saved only when you click. Edit, turn off, or delete any memory, or add your own. Only memories that are switched on go into the prompt. |
| Provenance | Lecture citations in chat open the exact transcript text. Citations to segments that don't exist are removed, and most "the professor said that…" claims with no citation lose the attribution. Every message shows which model wrote it. |
| Control | Everything is plain JSON plus audio in `~/Ahiru` (Settings → Show in Finder). You can delete a recording or a whole class from its page. Nothing leaves your Mac. |

## What's simulated or not built yet

- **Simulated:** the sample lecture transcript was written for the demo. It isn't a real professor or recording. Its notes and marks are pre-filled. The app labels it as a sample. Everything Ahiru generates *from* it is real output from your model.
- **Not built yet:**
  - **Research:** web research with checked, linked sources. Questions are saved to a research queue, and the app says so.
  - **Cloud models:** Claude in the cloud with your own API key, which would always be an explicit opt-in. The earlier web version had this, but it was never tested, so I didn't port it.
  - **Other platforms:** the iPad app and meetings.
- **Not tested on real hardware yet:** recording from your actual microphone. The recording code is standard AVFoundation, and transcription was tested with a CAF file in the exact format the app records. The first time you press **Record audio**, macOS will ask for microphone permission.

## Turn on local transcription

It's already set up on this Mac: `brew install whisper-cpp`, plus the model at `~/Ahiru/models/ggml-large-v3-turbo.bin`. On another Mac:

```bash
brew install whisper-cpp
```

```bash
mkdir -p ~/Ahiru/models && curl -L -o ~/Ahiru/models/ggml-large-v3-turbo.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin
```

## How it's built

```
Ahiru.xcodeproj        the app project (Ahiru/ is a synchronized folder: add files, no project edits)
Ahiru/                 SwiftUI app
  AhiruApp.swift       windows, Go menu (⌘1/⌘2/⌘3), recording menu-bar item, Settings (⌘,)
  AppModel.swift       app state and every action the screens take
  Recorder.swift       AVFoundation recording (AAC in CAF, 16 kHz mono)
  Views/               one file per screen + shared components
AhiruCore/             Swift package: everything that isn't UI (shared with a future iPad app)
  Models.swift         the JSON files on disk
  Store.swift          reads/writes ~/Ahiru atomically
  Transcript.swift     VTT/SRT/timestamped/plain parsing; verbatim-quote checks
  LLM.swift            Ollama client (streaming; JSON with a strict retry)
  Review.swift         after-class review + provenance checks
  Tutor.swift          tutor prompt, reframe/escalation rules, evidence, memory proposals, one full turn
  Transcriber.swift    whisper.cpp integration
  Tests/               unit tests, plus opt-in tests against the real model
Config/Info.plist      microphone usage text; allows talking to Ollama on 127.0.0.1
```

Run the tests:

```bash
cd ~/Projects/ahiru/AhiruCore && DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer swift test
```

The unit tests include fake-model smoke tests that check Ahiru's rules without running a model.

Check the real model with the live smoke tests (needs Ollama running). They report a pass rate per scenario and save transcripts in `smoke-results/`:

```bash
cd ~/Projects/ahiru/AhiruCore && DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer swift run ahiru-smoke --runs 3
```

What each test covers, and why, is in [docs/core-functions-and-smoke-tests.md](docs/core-functions-and-smoke-tests.md).

**The tutor protocol.** The model first writes a short `<plan>` (your state, your words, what it thinks you believe, the approach it's choosing, and why), then its message. The plan feeds the rules in `Tutor.swift` (strikes, escalation, evidence, memory) and the "New angle" note you see. The app is unsandboxed because it runs whisper.cpp and ffmpeg from Homebrew and stores data in `~/Ahiru`.

## Keyboard

| Where | Keys |
|---|---|
| Anywhere | ⌘1 Home · ⌘2 Questions · ⌘3 What helps me · ⌘, Settings |
| Class | ⌃1 lost me · ⌃2 question / rabbit hole · ↩ save note · esc skip |
| Study | ↩ send · ⌥↩ new line · ⌘D that didn't click |
| Home | ⌘↩ start studying |

The earlier Node/web version (v0.1) is in git history at commit `ad51e89`. The Electron transcript-research prototype that used to be on `main` is at commit `1c092a8`.

## License

GNU AGPL v3 or later. See [LICENSE](LICENSE).
