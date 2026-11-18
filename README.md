# Ahiru v0.1

A local-first study partner. Capture the moments that lose you (or hook you) in class, get a short review afterward that's grounded in what the professor actually said, and get unstuck with **reframes**: when something doesn't click, Ahiru changes *how you can think about it* rather than repeating itself louder.

## Run it

You need **Node 22.5+** and **[Ollama](https://ollama.com)** with a chat model. On a 48 GB M-series Mac, `qwen3.6` works well (you already have it).

```bash
ollama serve            # or just open the Ollama app
```

```bash
cd ~/Projects/ahiru && npm start
```

Open **http://localhost:4747**. No `npm install` is needed for local mode. Your data goes to `~/Ahiru/`. Set `AHIRU_DATA=/some/folder` to put it elsewhere.

To use Claude instead of a local model (see "Cloud mode" below), run `npm install` once first.

## Try it in 5 minutes

1. **Home → Try the sample lecture.** This is a *simulated* lecture on series circuits (see "What's simulated"). It comes with notes and three marked moments, as if a student had captured them in class.
2. **Make my review.** Ahiru reads the transcript, notes, and marks with your local model (about 15 s on your Mac). Every quote labeled *From the lecture* has been checked word-for-word against the transcript in code. *Ahiru's summary* and *Ahiru inferred* mark Ahiru's own words.
3. **Study this** on the first marked moment. Answer honestly. Then press **That didn't click** (or <kbd>⌥D</kbd>) and see the angle change. Expand "New angle" to see what Ahiru thinks you believe and why it picked that approach.
4. Say "makes sense" and watch the **This session** panel: that counts as *said it made sense*, not as solving anything. Solve the fresh problem Ahiru gives you, and it will offer to remember what helped (**What helps me**).
5. **Your own material:** Home → *Import a transcript* (.vtt/.srt/timestamped/plain text), or *Class starting?* → take notes and mark moments live with <kbd>⌃1</kbd> (lost me) and <kbd>⌃2</kbd> (question / rabbit hole). Or skip classes entirely: type your homework into *Stuck on something?*

## What's in v0.1

| Area | What works |
|---|---|
| In class | Clock, your own notes (autosaved), one-keystroke marks with an optional few-word note, optional audio recording with a red bar that's always visible and a one-click stop. Audio uploads every 5 s, so a crash loses seconds. |
| After class | Attach a transcript (or transcribe the recording locally, see below). A 3-minute review: key ideas with verified quotes and jump-to-time, each marked moment shown next to what the professor was saying, a first step for each, and one connection labeled as Ahiru's inference. |
| Studying | Starts from a mark, a key idea, a saved question, or plain homework. Reframes are **enforced in code**: after "didn't click", a plan that reuses a failed approach is discarded before you see it and regenerated. After two failed explanations, Ahiru offers a prerequisite (as a side trip), a break (your place is saved), or a drafted TA question. Rabbit holes open as side trips with **Return to where you were**. |
| Evidence | "Makes sense" → *said it made sense*. A correct answer only counts as *solved on your own* if Ahiru's previous message actually posed a fresh problem. The server checks this rather than trusting the model. |
| Memory | Proposed only after a fresh independent solve, and saved only when you click. You can edit, turn off, or delete each one, or add your own. Only memories that are switched on go into the prompt. |
| Provenance | Lecture citations in chat open the exact transcript text. Citations to segments that don't exist are stripped. Every message shows which model wrote it and whether it ran locally or in the cloud. |
| Control | Everything is plain JSON and audio files in `~/Ahiru`. Delete a recording or a whole class from its page. The server only listens on 127.0.0.1 and rejects requests from other origins. |

## What's simulated or not built yet

- **Simulated:** the sample lecture transcript was written for the demo. It isn't a real professor or recording. Its notes and marks are pre-filled. The app labels it as a sample. Everything Ahiru generates *from* it is real output from your model.
- **Not built yet:** web research with checked sources (questions are saved to a research queue, and the UI says so), transcription without whisper installed, iPad recording, meetings.
- **Untested:** cloud mode. I had no API key to test with, so the code path compiles against the official SDK but hasn't made a real request.

## Turn on local transcription (optional, free, private)

Recordings are saved either way. To turn them into transcripts on your Mac:

```bash
brew install whisper-cpp
```

```bash
mkdir -p ~/Ahiru/models && curl -L -o ~/Ahiru/models/ggml-large-v3-turbo.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin
```

That model is about 1.6 GB. Restart Ahiru, and a class with a recording shows **Transcribe my recording on this Mac**. Timestamps are aligned to the class clock, so your marks line up.

## Cloud mode (optional)

Settings → *Claude, in the cloud*. You need your own Anthropic API key, and you have to check a box confirming what gets sent. While it's on, transcripts, notes, marks, messages, and memories go to Anthropic, billed to your key. The nav pill turns amber, and each message is labeled "cloud". Requests enable Anthropic's server-side refusal fallback (`fallbacks: "default"`), so a falsely flagged study question gets retried on another model rather than failing. Model and price options are in Settings. Using an existing *subscription* (not an API key) isn't supported, because providers don't officially allow third-party apps to use it.

## How it's built

No framework and no build step. Each file has one job and a header comment explaining it.

```
server/
  index.js       HTTP server + routes (one file, tiny router)
  store.js       JSON-file storage in ~/Ahiru
  transcript.js  VTT/SRT/timestamped/plain parsing; quote verification
  llm.js         Ollama (local, default) and Anthropic (cloud, opt-in)
  review.js      after-class review + provenance checks
  tutor.js       tutor prompt, reframe/escalation policy, evidence, memory proposals
  transcribe.js  whisper.cpp integration
  sample/        the simulated demo lecture
public/
  index.html, app.css
  js/app.js      router, recording bar, status pill
  js/ui.js       escaping templates, markdown, fetch helper
  js/recorder.js chunked MediaRecorder upload
  js/views/*.js  one file per screen
test/            node --test (npm test)
```

**The tutor protocol.** The model writes a short `<plan>` JSON first: your state, your words, what it thinks you believe, the approach it's choosing, and why. Then it writes the message. The plan is never shown raw. The server uses it for policy (strikes, escalation, evidence, memory), and the UI shows a readable "New angle" note. The message streams to you. I chose this text protocol because with thinking turned off, this local model ignores JSON schemas. With thinking on, it follows them but takes 35–45 s per turn.

## Keyboard

| Where | Keys |
|---|---|
| Class | <kbd>⌃1</kbd> lost me · <kbd>⌃2</kbd> question/rabbit hole (⌥ works too) · <kbd>↵</kbd> save note · <kbd>Esc</kbd> skip |
| Study | <kbd>↵</kbd> send · <kbd>⇧↵</kbd> newline · <kbd>⌥D</kbd> that didn't click |
| Home | <kbd>⌘↵</kbd> start studying |
