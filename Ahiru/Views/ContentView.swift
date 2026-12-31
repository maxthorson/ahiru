import AhiruCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } detail: {
            Group {
                switch app.route ?? .home {
                case .home: HomeView()
                case .questions: QuestionsView()
                case .memory: MemoryView()
                case .lecture(let id):
                    if let l = app.lecture(id) {
                        if l.isCapturing { CaptureView(lectureId: id).id(id) } else { LectureView(lectureId: id).id(id) }
                    } else { ContentUnavailableView("Class not found", systemImage: "questionmark") }
                case .thread(let id):
                    if app.thread(id) != nil { ThreadView(threadId: id).id(id) } else { ContentUnavailableView("Session not found", systemImage: "questionmark") }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .brandPage()
            .toolbarBackground(Brand.page, for: .windowToolbar)
        }
        .overlay(alignment: .top) {
            // Top of the window: the bottom is where you type, and a toast shouldn't cover Send.
            if let n = app.notice {
                HStack(spacing: 12) {
                    Text(n.text)
                    if n.undo != nil {
                        Button("Undo") { app.undoNotice() }
                            .buttonStyle(.textLink)
                            .fontWeight(.semibold)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .floatingSurface(in: Capsule())
                .padding(.top, 12)
                .transition(.arrive(from: .top, reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: app.notice)
        .toolbar {
            if app.recorder.isRecording {
                ToolbarItem(placement: .primaryAction) {
                    Button { app.stopRecording() } label: { Label("Stop recording", systemImage: "stop.circle.fill") }
                        .tint(.red)
                        .help("Stop recording")
                }
            }
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let openQuestions = app.lectures.flatMap { $0.marks.filter { $0.done != true } }.count + app.questions.filter { !$0.done }.count
        List(selection: $app.route) {
            Section {
                Label("Home", systemImage: "house").tag(Route.home)
                Label("Questions", systemImage: "questionmark.bubble").tag(Route.questions)
                    .badge(openQuestions)
                Label("What helps me", systemImage: "lightbulb").tag(Route.memory)
            }
            if !app.lectures.isEmpty {
                Section("Classes") {
                    ForEach(app.lectures) { l in
                        HStack {
                            Label { Text(l.title) } icon: {
                                if l.isCapturing { Image(systemName: "record.circle").foregroundStyle(.red) } else { Image(systemName: "book.closed") }
                            }
                            if l.kind == "sample" { Tag(text: "sample", color: Brand.lost) }
                        }
                        .tag(Route.lecture(l.id))
                    }
                }
            }
            let sessions = app.threads.filter { !$0.messages.isEmpty || app.streaming[$0.id] != nil }
            if !sessions.isEmpty {
                Section("Study sessions") {
                    ForEach(sessions) { t in
                        Label(t.title, systemImage: t.parentId != nil ? "arrow.turn.down.right" : t.status == "paused" ? "pause.circle" : "bubble.left.and.text.bubble.right")
                            .lineLimit(1)
                            .tag(Route.thread(t.id))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 6) {
                Circle().fill(app.llmStatus?.ok == true ? Brand.you : Brand.bill).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(app.llmStatus?.ok == true ? "Local · \(app.settings.ollamaModel)" : (app.llmStatus?.message ?? "Checking model…"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(10)
            .accessibilityElement(children: .combine)
            .help(app.llmStatus?.hint ?? "Ahiru is using a model on this Mac. Nothing leaves your computer.")
        }
    }
}
