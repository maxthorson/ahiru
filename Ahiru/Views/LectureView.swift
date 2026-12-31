// After class: a short review where every claim says where it came from.
//   From the lecture  = verbatim transcript text (checked in code)
//   Ahiru's summary   = Ahiru's own words about what the lecture said
//   Ahiru inferred    = a connection the professor did not make
import AhiruCore
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct LectureView: View {
    @Environment(AppModel.self) private var app
    let lectureId: String

    @State private var highlighted: String?
    @State private var showTranscript = false
    @State private var scrollTarget: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player: AVAudioPlayer?
    @State private var attachSheet = false
    @State private var showImporter = false
    @State private var notes = ""
    @State private var notesTask: Task<Void, Never>?
    @State private var confirmDelete = false
    @State private var confirmDeleteAudio = false

    var body: some View {
        if let l = app.lecture(lectureId) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.title).font(.largeTitle.bold())
                            Text([l.course, relativeDate(l.createdAt)].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
                        }
                        if l.kind == "sample" {
                            Card(tint: .orange) {
                                Text("**Sample lecture (simulated).** The transcript was written for this demo; it isn’t a real professor or recording. The notes and marked moments are pre-filled as if a student had made them in class. Everything Ahiru generates from it below is real output from your model.")
                                    .font(.callout)
                            }
                        }
                        if !l.hasTranscript { transcriptPanel(l) }
                        if l.hasTranscript { reviewSection(l, proxy, jump: { jump($0, l, proxy) }) }
                        marksSection(l, jump: { jump($0, l, proxy) })
                        if let c = l.review?.connection, !c.explanation.isEmpty { connectionCard(c, l) }

                        Text("Your notes").sectionTitle()
                        TextEditor(text: $notes)
                            .frame(minHeight: 100)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(.separator))
                            .accessibilityLabel("Your notes")
                            .onChange(of: notes) { _, new in
                                guard new != l.notes else { return }
                                notesTask?.cancel()
                                notesTask = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { app.setNotes(lectureId, new) } }
                            }

                        if l.hasTranscript { transcriptList(l, proxy) }
                        dataSection(l)
                    }
                    .padding(24)
                    .frame(maxWidth: 860, alignment: .leading)
                }
            }
            .navigationTitle(l.title)
            .onAppear { notes = l.notes }
            .onDisappear { player?.stop() }
            .sheet(isPresented: $attachSheet) { PasteTranscriptSheet(lectureId: lectureId) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "vtt") ?? .text, UTType(filenameExtension: "srt") ?? .text]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) { app.attachTranscript(lectureId, text: text, source: url.lastPathComponent) }
            }
        }
    }

    // MARK: transcript missing

    private func transcriptPanel(_ l: Lecture) -> some View {
        Card {
            Text("Add the transcript").font(.title3.bold())
            if l.transcriptStatus == "transcribing" {
                HStack { ProgressView().controlSize(.small); Text("Transcribing on this Mac… a full lecture takes a few minutes. You can keep using Ahiru.") }
            } else {
                if l.transcriptStatus == "error", let e = l.transcriptError {
                    Label("Transcription failed: \(e)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if l.audio != nil {
                    if app.whisper.ok {
                        HStack {
                            Button("Transcribe my recording on this Mac") { Task { await app.transcribeRecording(lectureId) } }
                                .buttonStyle(.borderedProminent)
                            Text("Free and private (whisper.cpp).").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Your recording is saved. \(app.whisper.message) You can attach a transcript from elsewhere, or set up local transcription (README → “Turn on local transcription”).")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No recording for this class. Attach a transcript from your class platform if you have one. Your marks and notes are already saved.")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Attach a file…") { showImporter = true }
                    Button("Paste a transcript…") { attachSheet = true }
                }
                Text("Marks line up with the transcript by time since you pressed “Start class”. A transcript from a different recorder may be slightly off.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: review

    @ViewBuilder
    private func reviewSection(_ l: Lecture, _ proxy: ScrollViewProxy, jump: @escaping (String) -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Your review").sectionTitle()
            Spacer()
            if let r = l.review {
                Text("made by \(r.provider ?? "your model")").font(.caption).foregroundStyle(.secondary)
                Button("Redo") { app.makeReview(lectureId) }.buttonStyle(.link).font(.caption)
                    .disabled(app.reviewing.contains(lectureId))
            }
        }
        if let f = app.reviewErrors[lectureId], !app.reviewing.contains(lectureId) {
            // A failed Redo keeps the previous review visible below.
            ModelFailureCard(failure: FailedTurn(text: "", signal: nil,
                                                 message: "Ahiru couldn’t finish the review. \(f.message)", offerRestart: f.offerRestart),
                             retry: { app.makeReview(lectureId) })
        }
        if app.reviewing.contains(lectureId) {
            Card {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Reading the lecture on this Mac… usually under a minute.")
                    Spacer()
                    Button("Stop") { app.cancel(ModelJob.review(lectureId)) }.buttonStyle(.link).font(.caption)
                }
                ModelWaitBanner(job: ModelJob.review(lectureId)) { phase in
                    guard phase == .stuck else { return }
                    withAnimation(Motion.travel(reduceMotion: reduceMotion)) { proxy.scrollTo("review-wait") }
                }
                .id("review-wait")
            }
        } else if let r = l.review {
            HStack(alignment: .firstTextBaseline) { Text(r.summary).font(.title3); ProvenanceBadge(.ahiru) }
            Text("Key ideas").font(.headline).padding(.top, 4)
            ForEach(Array(r.keyIdeas.enumerated()), id: \.offset) { _, k in
                Card {
                    Text(k.title).font(.headline)
                    HStack(alignment: .firstTextBaseline) { Text(k.explanation); ProvenanceBadge(.ahiru) }
                    if let q = k.quote {
                        LectureQuote(text: q, time: k.segmentIds.first.flatMap { l.segment(id: $0)?.start }) { k.segmentIds.first.map(jump) }
                    } else if !k.segmentIds.isEmpty {
                        Text("Based on the lecture around \(k.segmentIds.compactMap { l.segment(id: $0)?.start }.map(formatTime).joined(separator: ", ")). Ahiru’s quote didn’t match the transcript word for word, so it isn’t shown as a quote.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Ahiru couldn’t point to where the lecture says this. Treat it with care.").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Study this") {
                        app.startThread(goal: "\(k.title): \(k.explanation)", title: k.title, lectureId: lectureId,
                                        origin: Origin(type: "idea", segmentIds: k.segmentIds),
                                        firstMessage: "I want to make sure I really get this idea from lecture: “\(k.title)”. Check whether I understand it.")
                    }
                }
            }
        } else if app.reviewErrors[lectureId] == nil {
            Card {
                Text("Ahiru will read the transcript, your notes, and your marked moments, and give you a 3-minute review.")
                HStack {
                    Button("Make my review") { app.makeReview(lectureId) }.buttonStyle(.borderedProminent)
                    Text("Runs on \(app.settings.ollamaModel) on this Mac. Usually under a minute.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func marksSection(_ l: Lecture, jump: @escaping (String) -> Void) -> some View {
        Text("Moments you marked").sectionTitle()
        if l.marks.isEmpty { Text("No marked moments for this class.").foregroundStyle(.secondary) }
        ForEach(l.marks) { m in
            let seg = l.segment(at: m.t)
            let rv = l.review?.marks.first { $0.markId == m.id }
            Card {
                HStack(alignment: .firstTextBaseline) {
                    if let seg {
                        Button(formatTime(m.t)) { jump(seg.id) }
                            .buttonStyle(.link).monospacedDigit().bold()
                            .help("Show this moment in the transcript")
                    } else {
                        Text(formatTime(m.t)).monospacedDigit().foregroundStyle(.secondary).bold()
                    }
                    MarkTag(kind: m.kind)
                    Text(m.text.isEmpty ? "(no note)" : m.text).bold()
                    ProvenanceBadge(.you)
                }
                if let seg { LectureQuote(text: seg.text, time: seg.start) { jump(seg.id) } }
                if let rv {
                    HStack(alignment: .firstTextBaseline) { Text(rv.context); ProvenanceBadge(.ahiru) }
                    (Text("A first step: ").bold() + Text(rv.firstStep))
                }
                HStack {
                    Button("Study this") {
                        app.startThread(goal: m.text.isEmpty ? "Something confused me in lecture" : m.text,
                                        title: m.text.isEmpty ? "Lost at \(formatTime(m.t))" : m.text, lectureId: lectureId,
                                        origin: Origin(type: "mark", markId: m.id, t: m.t),
                                        firstMessage: l.studyMessage(for: m))
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Save for research") { app.saveQuestion(m.text.isEmpty ? "Lecture moment at \(formatTime(m.t))" : m.text, kind: "research", lectureId: lectureId) }
                    Button(m.done == true ? "Reopen" : "Mark done") { app.toggleMarkDone(lectureId, markId: m.id) }.buttonStyle(.link)
                }
            }
            .opacity(m.done == true ? 0.6 : 1)
        }
    }

    private func connectionCard(_ c: Connection, _ l: Lecture) -> some View {
        Card(tint: .orange) {
            Text("A connection you might have missed").font(.headline)
            ProvenanceBadge(.inferred)
            Text(c.title).bold()
            Text(c.explanation)
            if !c.segmentIds.isEmpty {
                Text("Builds on the lecture at \(c.segmentIds.compactMap { l.segment(id: $0)?.start }.map(formatTime).joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Follow this rabbit hole") {
                    app.startThread(goal: "\(c.title): \(c.explanation)", title: c.title, lectureId: lectureId, origin: Origin(type: "connection"),
                                    firstMessage: "Ahiru suggested a connection: “\(c.title): \(c.explanation)” I want to follow this. Where should I start?")
                }
                Text("It opens as its own session; this review stays here.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: transcript & audio

    private func transcriptList(_ l: Lecture, _ proxy: ScrollViewProxy) -> some View {
        DisclosureGroup(isExpanded: $showTranscript) {
            VStack(alignment: .leading, spacing: 2) {
                if l.audio != nil, player == nil, !canPlay(l) {
                    Text("This recording’s format can’t be played inside Ahiru.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(l.segments) { s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button(s.start.map(formatTime) ?? "·") { play(from: s, l) }
                            .buttonStyle(.link).monospacedDigit().frame(width: 52, alignment: .trailing)
                            .help(l.audio != nil ? "Play from here" : "")
                        Text(s.text).textSelection(.enabled)
                    }
                    .padding(4)
                    .background(highlighted == s.id ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                    .animation(Motion.standard(reduceMotion: reduceMotion), value: highlighted)
                    .id(s.id)
                }
            }
            .padding(.top, 6)
            // Runs when the transcript appears (just expanded) or the target changes, so the rows
            // exist before scrolling: no timing tricks needed.
            .task(id: scrollTarget) {
                guard let target = scrollTarget else { return }
                withAnimation(Motion.travel(reduceMotion: reduceMotion)) { proxy.scrollTo(target, anchor: .center) }
                scrollTarget = nil
            }
        } label: {
            HStack {
                Text("Transcript").font(.title3.weight(.semibold))
                Text("\(l.segments.count) segments · \(l.transcript?.source ?? "")").font(.caption).foregroundStyle(.secondary)
                if player?.isPlaying == true { Button("Pause audio") { player?.pause() }.buttonStyle(.link).font(.caption) }
            }
        }
    }

    private func jump(_ id: String, _ l: Lecture, _ proxy: ScrollViewProxy) {
        showTranscript = true
        highlighted = id
        scrollTarget = id // the transcript scrolls once it's on screen (see transcriptList)
        if let s = l.segment(id: id) { play(from: s, l) }
    }

    private func canPlay(_ l: Lecture) -> Bool { ["caf", "m4a", "mp4", "wav", "aiff", "mp3"].contains(l.audio?.ext ?? "") }

    private func play(from s: Segment, _ l: Lecture) {
        guard let a = l.audio, canPlay(l), let start = s.start else { return }
        if player == nil, let url = app.store.audioURL(l) { player = try? AVAudioPlayer(contentsOf: url) }
        guard let player else { return }
        player.currentTime = max(0, start - a.startOffset)
        player.play()
    }

    private func dataSection(_ l: Lecture) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().padding(.top, 20)
            Text("Your data").font(.headline)
            Text("This class lives in your Ahiru folder on this Mac.").font(.caption).foregroundStyle(.secondary)
            HStack {
                if l.audio != nil { Button("Delete recording…") { confirmDeleteAudio = true } }
                Button("Delete this class…", role: .destructive) { confirmDelete = true }
            }
        }
        .confirmationDialog("Delete this recording?", isPresented: $confirmDeleteAudio) {
            Button("Delete recording", role: .destructive) { player?.stop(); player = nil; app.deleteRecording(lectureId) }
        } message: { Text("The transcript, notes and marks stay. This can’t be undone.") }
        .confirmationDialog("Delete this class?", isPresented: $confirmDelete) {
            Button("Delete class", role: .destructive) { player?.stop(); app.deleteLecture(lectureId) }
        } message: { Text("Transcript, notes, marked moments and recording are deleted. Study sessions you started from it are kept. This can’t be undone.") }
    }
}
