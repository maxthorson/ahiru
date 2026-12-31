// A study session. What matters most here:
//   - "That didn't click" is always one click (or ⌘D) away, and Ahiru shows which new
//     angle it chose and why, based on what you said
//   - rabbit holes open as side trips with a way back to exactly where you were
//   - progress separates "I said it made sense" from "I solved a fresh one myself"
import AhiruCore
import SwiftUI

struct ThreadView: View {
    @Environment(AppModel.self) private var app
    let threadId: String

    @State private var draft = ""
    @State private var cited: Segment?
    @State private var prompt: PromptKind?
    @State private var promptText = ""
    @FocusState private var composerFocused: Bool
    @State private var confirmDelete = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum PromptKind: Identifiable {
        case rabbitHole(fromMessage: String?), research, ta(String)
        var id: String { switch self { case .rabbitHole: "r"; case .research: "q"; case .ta: "ta" } }
    }

    var body: some View {
        if let t = app.thread(threadId) {
            let lecture = app.lecture(t.lectureId)
            let stream = app.streaming[threadId]
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if let p = app.thread(t.parentId) {
                        HStack {
                            Text("Side trip from ") + Text(p.title).bold()
                            Spacer()
                            Button("← Return to where you were") { app.route = .thread(p.id) }
                        }
                        .padding(10)
                        .tintedSurface(Brand.bill, radius: 0)
                        .accessibilityElement(children: .contain)
                    }
                    if t.status == "paused" && stream == nil {
                        Text("You took a break here. Welcome back. Pick up whenever you’re ready.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10).tintedSurface(Brand.question, radius: 0)
                    }
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                Text(t.title).brandTitle(.title2).padding(.bottom, 4)
                                let lastA = t.messages.lastIndex { $0.role == "assistant" }
                                ForEach(Array(t.messages.enumerated()), id: \.element.id) { i, m in
                                    if m.role == "user" {
                                        UserBubble(text: m.text, signal: m.signal) { id in cited = lecture?.segment(id: id) }
                                    } else {
                                        assistantBubble(m, thread: t, isLast: i == lastA && stream == nil)
                                    }
                                }
                                if let s = stream {
                                    UserBubble(text: s.userText, signal: s.signal)
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack {
                                            AhiruByline(s.checkingAnswer ? "Ahiru · checking your answer…"
                                                 : s.retrying && s.signal == "didnt_click" ? "Ahiru · finding a genuinely different angle…" : "Ahiru · thinking…")
                                            Spacer()
                                            Button("Stop") { app.cancel(ModelJob.turn(threadId)) }
                                                .buttonStyle(.textLink).font(.caption)
                                                .keyboardShortcut(".", modifiers: .command)
                                                .help("Stop this reply (⌘.). Your message is kept.")
                                        }
                                        if let p = s.plan { WhyNote(plan: p) }
                                        if s.text.isEmpty { ProgressView().controlSize(.small) } else { MarkdownText(text: s.text) }
                                        ModelWaitBanner(job: ModelJob.turn(threadId))
                                    }
                                    .bubble()
                                } else if let f = app.failedTurns[threadId] {
                                    // The message that didn't get an answer stays visible with a way to continue.
                                    UserBubble(text: f.text, signal: f.signal)
                                    ModelFailureCard(failure: f, retry: { app.retryTurn(threadId) }, edit: {
                                        draft = app.takeBackFailedTurn(threadId)
                                        composerFocused = true
                                    })
                                }
                                Color.clear.frame(height: 1).id("bottom")
                            }
                            .padding(24)
                            .frame(maxWidth: 780, alignment: .leading)
                        }
                        .onChange(of: app.failedTurns[threadId] != nil) { proxy.scrollTo("bottom", anchor: .bottom) }
                        .onChange(of: t.messages.count) {
                            withAnimation(Motion.travel(reduceMotion: reduceMotion)) { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                        .onChange(of: stream?.text.count ?? -1) { proxy.scrollTo("bottom", anchor: .bottom) }
                        .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                    if let seg = cited {
                        citationPanel(seg).transition(.arrive(from: .bottom, reduceMotion: reduceMotion))
                    }
                    composer(t)
                }
                .animation(Motion.standard(reduceMotion: reduceMotion), value: cited?.id)
                Divider()
                ProgressPanel(thread: t, lecture: lecture, onDelete: { confirmDelete = true })
                    .frame(width: 250)
            }
            .navigationTitle(t.title)
            .sheet(item: $prompt) { kind in promptSheet(kind, thread: t) }
            .confirmationDialog("Delete this session?", isPresented: $confirmDelete) {
                Button("Delete session", role: .destructive) { app.deleteThread(threadId) }
            } message: { Text("The conversation and its progress are deleted. Anything you saved to Questions or What helps me stays. This can’t be undone.") }
        }
    }

    // MARK: messages

    @ViewBuilder
    private func assistantBubble(_ m: Message, thread t: StudyThread, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AhiruByline("Ahiru · \(m.provider ?? "")")
            if let p = m.plan { WhyNote(plan: p) }
            MarkdownText(text: m.text) { id in cited = app.lecture(t.lectureId)?.segment(id: id) }
            if isLast, let p = m.plan, p.move == "offer_options" { optionsRow(m, plan: p, thread: t) }
            if let prop = m.memoryProposal { MemoryProposalCard(threadId: t.id, messageId: m.id, proposal: prop) }
            ForEach((t.sideTrips ?? []).filter { $0.fromMessageId == m.id }, id: \.threadId) { trip in
                Button("↳ Side trip: \(trip.title)") { app.route = .thread(trip.threadId) }.buttonStyle(.textLink)
            }
            HStack(spacing: 14) {
                Button("Rabbit hole from here…") { promptText = ""; prompt = .rabbitHole(fromMessage: m.id) }
                Button("Save a question for research…") { promptText = ""; prompt = .research }
            }
            .buttonStyle(.textLink).font(.caption)
        }
        .bubble()
    }

    private func optionsRow(_ m: Message, plan p: Plan, thread t: StudyThread) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !p.prerequisite.isEmpty {
                Button("Shore up: \(p.prerequisite)") {
                    app.startThread(goal: p.prerequisite, title: "Prerequisite: \(p.prerequisite)", lectureId: t.lectureId,
                                    origin: Origin(type: "prerequisite"), parentId: t.id, branchFrom: m.id,
                                    firstMessage: "Before going back to “\(t.title)”, I want to shore up: \(p.prerequisite).")
                }
            }
            Button("Take a break (save my place)") {
                app.pause(t.id, note: "Paused on: \(p.topic.isEmpty ? t.title : p.topic). Your place is saved.")
            }
            Button("Save a TA question…") { promptText = p.ta_question; prompt = .ta(m.id) }
        }
        .buttonStyle(.bordered)
    }

    private func citationPanel(_ s: Segment) -> some View {
        HStack(alignment: .top) {
            LectureQuote(text: s.text, time: s.start)
            Button { cited = nil } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(Brand.inkSecondary)
                .accessibilityLabel("Close quote")
                .help("Close")
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
    }

    // MARK: composer

    private func composer(_ t: StudyThread) -> some View {
        let busy = app.streaming[threadId] != nil
        let hasReply = t.messages.contains { $0.role == "assistant" }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button { didntClick() } label: { Label("That didn’t click", systemImage: "arrow.triangle.2.circlepath") }
                    .keyboardShortcut("d", modifiers: .command)
                    .disabled(busy || !hasReply)
                    .help("Ahiru will try a genuinely different angle (⌘D). Type what you’re thinking first if you can.")
                Text("⌘D").font(.caption.monospaced()).foregroundStyle(Brand.inkSecondary)
                Spacer()
            }
            HStack(alignment: .bottom) {
                TextField(t.messages.isEmpty ? "What are you working on? “I don’t know where to start” is fine." : "Your answer, your thinking, or where it stopped making sense…",
                          text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...8)
                    .padding(8)
                    .inputSurface()
                    .focused($composerFocused)
                    .onSubmit(send)
                    .accessibilityLabel("Your reply")
                Button("Send", action: send)
                    .buttonStyle(.prominent)
                    .controlSize(.large) // as tall as the field beside it
                    .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text(busy ? "Ahiru is answering. You can keep typing; send when it’s done." : "↩ send · ⌥↩ new line")
                .font(.caption).foregroundStyle(Brand.inkSecondary)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(Brand.page)
        .onAppear { composerFocused = true }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, app.streaming[threadId] == nil else { return } // keep the draft while Ahiru answers
        draft = ""
        app.send(threadId, text: text)
    }

    private func didntClick() {
        guard app.streaming[threadId] == nil else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        app.send(threadId, text: text, signal: "didnt_click")
    }

    // MARK: small prompts

    private func promptSheet(_ kind: PromptKind, thread t: StudyThread) -> some View {
        let (title, help, action): (String, String, String) = switch kind {
        case .rabbitHole: ("Go down a rabbit hole", "It opens as a side trip. You can come back here any time.", "Open side trip")
        case .research: ("Save a question for research", "Research with real, checked sources is coming in a later version. For now this saves it to Questions.", "Save")
        case .ta: ("Question for your TA or professor", "Edit it so it sounds like you. It’s saved to Questions → For my TA.", "Save")
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).brandTitle(.title3)
            Text(help).font(.callout).foregroundStyle(Brand.inkSecondary)
            TextField("", text: $promptText, axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder)
                .accessibilityLabel(title)
            HStack {
                Spacer()
                Button("Cancel") { prompt = nil }.keyboardShortcut(.cancelAction)
                Button(action) {
                    let text = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
                    prompt = nil
                    guard !text.isEmpty else { return }
                    switch kind {
                    case .rabbitHole(let from):
                        app.startThread(goal: text, title: text, lectureId: t.lectureId, origin: Origin(type: "rabbit_hole"),
                                        parentId: t.id, branchFrom: from, firstMessage: text)
                    case .research: app.saveQuestion(text, kind: "research", threadId: t.id, lectureId: t.lectureId)
                    case .ta: app.saveQuestion(text, kind: "ta", threadId: t.id, lectureId: t.lectureId)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .brandPage()
    }
}

// MARK: - Pieces

/// Who is talking, with the duck beside the name.
struct AhiruByline: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 6) {
            Duck(height: 18)
                .frame(width: 26, height: 26)
                .background(Brand.perch, in: Circle()) // a white duck needs something to sit against
            Text(text).font(.caption.weight(.semibold)).foregroundStyle(Brand.ahiru)
        }
    }
}

struct UserBubble: View {
    let text: String
    let signal: String?
    var onCite: (String) -> Void = { _ in }
    var body: some View {
        HStack {
            Spacer(minLength: 80)
            VStack(alignment: .trailing, spacing: 4) {
                if signal == "didnt_click" { Tag(text: "didn’t click", color: Brand.lost) }
                MarkdownText(text: text, onCite: onCite)
            }
            .padding(12)
            .tintedSurface(Brand.bill, strength: 0.25)
        }
    }
}

/// "New angle: a prediction", expandable to show what Ahiru thinks you believe and why it chose this.
struct WhyNote: View {
    let plan: Plan
    var body: some View {
        let isReframe = plan.move == "reframe"
        if (isReframe || plan.move == "first_step" || plan.move == "offer_options"), let label = approachLabels[plan.approach] {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 3) {
                    if !plan.their_words.isEmpty { Text("You said: “\(plan.their_words)”") }
                    if !plan.belief.isEmpty { Text("Ahiru’s read: \(plan.belief)") }
                    if !plan.why.isEmpty { Text("Why this angle: \(plan.why)") }
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            } label: {
                Text("\(isReframe ? "New angle" : "Approach"): \(label)").font(.caption.weight(.semibold)).foregroundStyle(Brand.ahiru)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .tintedSurface(Brand.ahiru, radius: Radius.small, strength: 0.08)
        }
    }
}

struct MemoryProposalCard: View {
    @Environment(AppModel.self) private var app
    let threadId: String
    let messageId: String
    let proposal: MemoryProposal
    @State private var text = ""

    var body: some View {
        switch proposal.status {
        case "pending":
            VStack(alignment: .leading, spacing: 6) {
                (Text("Remember what helped? ").bold() + Text("You solved a fresh problem on your own, so this is good evidence.").foregroundStyle(Brand.inkSecondary))
                    .font(.callout)
                TextField("", text: $text, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("What helped, in your words")
                HStack {
                    Button("Save to What helps me") {
                        app.addMemory(MemoryItem(text: text, approach: proposal.approach, topic: proposal.topic, evidence: "solved_fresh", source: "ahiru", threadId: threadId))
                        app.setProposal(threadId, messageId: messageId, status: "saved")
                    }
                    .buttonStyle(.prominent)
                    Button("Not now") { app.setProposal(threadId, messageId: messageId, status: "dismissed") }.buttonStyle(.textLink)
                }
                Text("Ahiru uses saved notes as hints next time. You can edit, turn off, or delete them any time.")
                    .font(.caption).foregroundStyle(Brand.inkSecondary)
            }
            .padding(10)
            .tintedSurface(Brand.you)
            .onAppear { text = proposal.text }
        case "saved":
            Button("Saved to What helps me") { app.route = .memory }.buttonStyle(.textLink).font(.caption)
        default:
            EmptyView()
        }
    }
}

struct ProgressPanel: View {
    @Environment(AppModel.self) private var app
    let thread: StudyThread
    let lecture: Lecture?
    let onDelete: () -> Void

    var body: some View {
        let count = { (k: String) in thread.evidence.filter { $0.kind == k }.count }
        VStack(alignment: .leading, spacing: 10) {
            Text("This session").font(.headline)
            evidenceRow(count("solved_fresh"), "fresh problem\(count("solved_fresh") == 1 ? "" : "s") solved on your own", strong: true)
            evidenceRow(count("solved_with_help"), "worked through with help")
            evidenceRow(count("said_understood"), "said it made sense")
            Text("Saying it makes sense is a good sign. Solving a new one yourself is the real test.")
                .font(.caption).foregroundStyle(Brand.inkSecondary).fixedSize(horizontal: false, vertical: true)
            let tried = approachSummary(thread)
            if !tried.isEmpty {
                Text("Angles tried").font(.subheadline.weight(.semibold)).padding(.top, 4)
                ForEach(Array(tried.enumerated()), id: \.offset) { _, a in
                    Text("• " + a.replacingOccurrences(of: "_", with: " ")).font(.callout)
                }
            }
            if let lecture {
                Divider()
                Text("Using").font(.caption).foregroundStyle(Brand.inkSecondary)
                Button(lecture.title) { app.route = .lecture(lecture.id) }.buttonStyle(.textLink)
            }
            Spacer()
            Button("Delete this session…", role: .destructive, action: onDelete)
                .buttonStyle(.textLink).font(.caption)
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func evidenceRow(_ n: Int, _ label: String, strong: Bool = false) -> some View {
        // Color only on the number: green body text is hard to read on a light background.
        HStack(alignment: .firstTextBaseline) {
            Text("\(n)").bold().monospacedDigit().frame(width: 20, alignment: .trailing)
                .foregroundStyle(strong && n > 0 ? Brand.you : Brand.ink)
            Text(label).fixedSize(horizontal: false, vertical: true)
                .fontWeight(strong && n > 0 ? .semibold : .regular)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func bubble() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .plainSurface()
    }
}
