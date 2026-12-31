import AhiruCore
import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @State private var stuck = ""
    @State private var stuckLecture: String? = nil
    @State private var classTitle = ""
    @State private var classCourse = ""
    @State private var showImporter = false
    @State private var pasteSheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let s = app.llmStatus, !s.ok {
                    Card(tint: Brand.bill) {
                        Text(s.message).bold()
                        if !s.hint.isEmpty { Text(s.hint).font(.callout).textSelection(.enabled) }
                    }
                }
                if let live = app.lectures.first(where: \.isCapturing) {
                    Card(tint: .red) {
                        HStack {
                            Text("Class in progress: ").bold() + Text(live.title)
                            Spacer()
                            Button("Back to class") { app.route = .lecture(live.id) }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    BrandLockup()
                        .padding(.leading, 18)
                        .offset(y: 4) // feet just over the card's edge
                        .zIndex(1)
                    Card {
                        Text("Stuck on something?").brandTitle(.title2)
                        Text("Paste the problem or just say where you are. “I don’t even know where to start” is a perfectly good first message.")
                            .foregroundStyle(Brand.inkSecondary)
                        TextEditor(text: $stuck)
                            .font(.body)
                            .frame(minHeight: 70, maxHeight: 140)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .inputSurface()
                            .accessibilityLabel("What are you stuck on?")
                        HStack {
                            Picker("Use a class for context", selection: $stuckLecture) {
                                Text("Not tied to a class").tag(String?.none)
                                ForEach(app.lectures.filter(\.hasTranscript)) { l in Text("Use “\(l.title)”").tag(String?.some(l.id)) }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 280)
                            Spacer()
                            Button("Start studying") { startStudying() }
                                .keyboardShortcut(.return, modifiers: .command)
                                .buttonStyle(.prominent)
                                .disabled(stuck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    Card(fillHeight: true) {
                        Text("Class starting?").brandTitle(.title3)
                        Text("Take your own notes and mark confusing moments with a keystroke. Recording is optional.")
                            .foregroundStyle(Brand.inkSecondary).fixedSize(horizontal: false, vertical: true)
                        TextField("What’s today’s class? (e.g. Series circuits)", text: $classTitle)
                            .onSubmit(startClass)
                        TextField("Course (optional)", text: $classCourse)
                            .onSubmit(startClass)
                        Button("Start class", action: startClass)
                            .disabled(classTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Card(fillHeight: true) {
                        Text("Have a transcript?").brandTitle(.title3)
                        Text("Bring in a .vtt, .srt or text transcript (Zoom, Panopto, Teams, Otter, Voice Memos), and Ahiru builds your review.")
                            .foregroundStyle(Brand.inkSecondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Import a file…") { showImporter = true }
                            Button("Paste a transcript…") { pasteSheet = true }
                        }
                        Button("Try the sample lecture") { app.loadSample() }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                let open = app.threads.filter { !$0.messages.isEmpty }.prefix(6)
                if !open.isEmpty {
                    Text("Pick up where you left off").sectionTitle()
                    VStack(spacing: 2) {
                    ForEach(Array(open)) { t in
                        Button { app.route = .thread(t.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(t.title).bold().lineLimit(1)
                                    if t.parentId != nil { Tag(text: "side trip") }
                                    if t.status == "paused" { Tag(text: "on a break", color: Brand.question) }
                                    Spacer()
                                    Text(relativeDate(t.updatedAt)).font(.caption).foregroundStyle(Brand.inkSecondary)
                                }
                                if let note = t.pausedNote { Text(note).font(.caption).foregroundStyle(Brand.inkSecondary) }
                            }
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                    }
                    .padding(.horizontal, -8) // rows pad themselves; keep text aligned with the cards
                }
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .navigationTitle("Home")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "vtt") ?? .text, UTType(filenameExtension: "srt") ?? .text]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return app.show(AhiruError("Couldn’t read that file as text.")) }
            let title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
            app.importTranscript(title: title, course: "", text: text, source: url.lastPathComponent)
        }
        .sheet(isPresented: $pasteSheet) { PasteTranscriptSheet() }
    }

    private func startStudying() {
        let goal = stuck.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty else { return }
        app.startThread(goal: goal, lectureId: stuckLecture, origin: Origin(type: "homework"), firstMessage: goal)
        stuck = ""
    }

    private func startClass() {
        guard !classTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        app.startClass(title: classTitle, course: classCourse)
        classTitle = ""; classCourse = ""
    }
}

struct PasteTranscriptSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var lectureId: String? = nil
    @State private var title = ""
    @State private var course = ""
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(lectureId == nil ? "Paste a transcript" : "Attach a transcript").brandTitle(.title2)
            Text("WebVTT, SRT, timestamped text, or plain text. It stays on this Mac. Only use transcripts you’re allowed to have.")
                .font(.callout).foregroundStyle(Brand.inkSecondary)
            if lectureId == nil {
                TextField("Class title", text: $title)
                TextField("Course (optional)", text: $course)
            }
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 260)
                .scrollContentBackground(.hidden)
                .padding(6)
                .inputSurface()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(lectureId == nil ? "Import" : "Attach") {
                    if let lectureId { app.attachTranscript(lectureId, text: text, source: "pasted") } else {
                        app.importTranscript(title: title, course: course, text: text, source: "pasted")
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (lectureId == nil && title.isEmpty))
            }
        }
        .padding(20)
        .frame(width: 620)
        .brandPage()
    }
}
