// In class: a clock, your own notes, and one-keystroke marks. Designed to take a
// couple of seconds of attention so you can go back to listening.
import AhiruCore
import SwiftUI

struct CaptureView: View {
    @Environment(AppModel.self) private var app
    let lectureId: String

    @State private var notes = ""
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?
    @State private var pendingMark: Mark?
    @State private var quickText = ""
    @FocusState private var focus: Field?
    /// The clock is a display number, bigger than any text style, but it still grows with text size.
    @ScaledMetric(relativeTo: .largeTitle) private var clockSize: CGFloat = 34
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    enum Field { case notes, quick }

    var body: some View {
        if let l = app.lecture(lectureId) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading) {
                        Text(l.title).brandTitle(.title)
                        if !l.course.isEmpty { Text(l.course).foregroundStyle(Brand.inkSecondary) }
                    }
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(formatTime(app.elapsed(l)))
                            .font(.system(size: clockSize, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Brand.inkSecondary)
                            .accessibilityLabel("Time since class started")
                    }
                }

                HStack(spacing: 10) {
                    Button { mark(.lost) } label: {
                        Label("Lost me here", systemImage: "exclamationmark.bubble").padding(.vertical, 6).padding(.horizontal, 4)
                    }
                    .keyboardShortcut("1", modifiers: .control)
                    .buttonStyle(.prominent)
                    .help("⌃1")
                    Text("⌃1").font(.caption.monospaced()).foregroundStyle(Brand.inkSecondary).padding(.trailing, 6)
                    Button { mark(.question) } label: {
                        Label("Question / rabbit hole", systemImage: "questionmark.circle").padding(.vertical, 6).padding(.horizontal, 4)
                    }
                    .keyboardShortcut("2", modifiers: .control)
                    .buttonStyle(.prominent(Brand.question, label: Brand.onQuestion))
                    .help("⌃2")
                    Text("⌃2").font(.caption.monospaced()).foregroundStyle(Brand.inkSecondary)
                    Spacer()
                    recordControl(l)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                if let m = pendingMark {
                    HStack {
                        Text("\(m.kind == .lost ? "Lost at" : "Question at") \(formatTime(m.t)):").bold()
                        TextField("A few words, or press Return to skip", text: $quickText)
                            .textFieldStyle(.roundedBorder)
                            .focused($focus, equals: .quick)
                            .onSubmit { finishQuick(save: true) }
                            .onExitCommand { finishQuick(save: false) }
                        Text("↩ save · esc skip").font(.caption).foregroundStyle(Brand.inkSecondary)
                    }
                    .padding(8)
                    .tintedSurface(m.kind == .lost ? Brand.bill : Brand.question, radius: Radius.small)
                    .transition(.arrive(from: .top, reduceMotion: reduceMotion))
                    .zIndex(-1) // slides out from behind the mark buttons, not over them
                }

                TextEditor(text: $notes)
                    .font(.title3) // 15 pt on the Mac, a little bigger than body for glancing in class; scales with text size
                    .focused($focus, equals: .notes)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .inputSurface()
                    .frame(minHeight: 120, maxHeight: .infinity)
                    .accessibilityLabel("Your notes")
                    .onChange(of: notes) { _, new in
                        guard loaded else { return }
                        saveTask?.cancel()
                        saveTask = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { app.setNotes(lectureId, new) } }
                    }
                Text("Your notes. Ahiru never edits these. Saved automatically, on this Mac.").font(.caption).foregroundStyle(Brand.inkSecondary)

                if !l.marks.isEmpty {
                    Text("Moments you marked").font(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(l.marks) { m in
                                HStack {
                                    Text(formatTime(m.t)).monospacedDigit().foregroundStyle(Brand.inkSecondary)
                                    MarkTag(kind: m.kind)
                                    Text(m.text.isEmpty ? "(no note)" : m.text).foregroundStyle(m.text.isEmpty ? Brand.inkSecondary : Brand.ink)
                                    Spacer()
                                    Button("Remove") {
                                        if pendingMark?.id == m.id { pendingMark = nil; quickText = ""; focus = .notes }
                                        app.deleteMark(lectureId, markId: m.id)
                                    }.buttonStyle(.textLink).font(.caption)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                }

                HStack {
                    Spacer()
                    Button("End class → review") {
                        saveTask?.cancel()
                        app.setNotes(lectureId, notes)
                        app.endClass(lectureId)
                    }
                    .buttonStyle(.prominent)
                    .controlSize(.large)
                }
            }
            .padding(24)
            // This page doesn't scroll, and without a scroll view macOS gives the toolbar its own
            // gray strip. An empty one behind the page makes it match the other screens.
            .background { ScrollView { Color.clear.frame(height: 1) }.accessibilityHidden(true) }
            .animation(Motion.standard(reduceMotion: reduceMotion), value: pendingMark?.id)
            .navigationTitle("In class")
            .onAppear {
                notes = l.notes
                DispatchQueue.main.async { loaded = true; focus = .notes }
            }
            .onDisappear {
                saveTask?.cancel()
                if loaded { app.setNotes(lectureId, notes) }
            }
        }
    }

    @ViewBuilder private func recordControl(_ l: Lecture) -> some View {
        if app.recorder.lectureId == lectureId {
            Button { app.stopRecording() } label: { Label("Stop recording", systemImage: "stop.circle.fill") }
                .tint(.red)
        } else if app.recorder.isRecording {
            Text("Recording another class").font(.caption).foregroundStyle(Brand.inkSecondary)
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                Button { Task { await app.startRecording(lectureId) } } label: { Label("Record audio", systemImage: "mic") }
                    .buttonStyle(.bordered)
                    .help("Only record where your professor and school allow it")
                Text(l.audio != nil ? "Recording again replaces the saved audio" : "Only where recording is permitted")
                    .font(.caption).foregroundStyle(Brand.inkSecondary)
            }
        }
    }

    /// Mark the moment instantly, then open a tiny note field. Typing goes straight into it.
    private func mark(_ kind: MarkKind) {
        if pendingMark != nil { finishQuick(save: true) }
        guard let m = app.addMark(lectureId, kind: kind) else { return }
        pendingMark = m
        quickText = ""
        focus = .quick
        DispatchQueue.main.async { focus = .quick } // the field appears in this same update
    }

    private func finishQuick(save: Bool) {
        if let m = pendingMark, save, !quickText.trimmingCharacters(in: .whitespaces).isEmpty {
            app.setMarkText(lectureId, markId: m.id, text: quickText.trimmingCharacters(in: .whitespaces))
        }
        pendingMark = nil
        quickText = ""
        focus = .notes
    }
}
