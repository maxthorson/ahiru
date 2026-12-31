// Everything you saved to come back to: moments marked in class, questions for a TA,
// and questions to research later.
import AhiruCore
import AppKit
import SwiftUI

struct QuestionsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let marks = app.lectures.flatMap { l in l.marks.filter { $0.done != true }.map { (l, $0) } }
        let ta = app.questions.filter { $0.kind == "ta" && !$0.done }
        let research = app.questions.filter { $0.kind == "research" && !$0.done }
        let done = app.questions.filter(\.done)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Questions").brandTitle(.largeTitle)

                Text("From class").sectionTitle()
                if marks.isEmpty { Text("No open moments from class.").foregroundStyle(Brand.inkSecondary) }
                ForEach(marks, id: \.1.id) { l, m in
                    HStack(alignment: .firstTextBaseline) {
                        MarkTag(kind: m.kind)
                        Text(m.text.isEmpty ? "(no note)" : m.text)
                        Text("\(l.title) at \(formatTime(m.t))").font(.caption).foregroundStyle(Brand.inkSecondary)
                        Spacer()
                        Button("Open class") { app.route = .lecture(l.id) }.buttonStyle(.textLink).font(.caption)
                        Button("Study this") {
                            app.startThread(goal: m.text.isEmpty ? "Something confused me in lecture" : m.text,
                                            title: m.text.isEmpty ? "Lost at \(formatTime(m.t))" : m.text, lectureId: l.id,
                                            origin: Origin(type: "mark", markId: m.id, t: m.t),
                                            firstMessage: "At \(formatTime(m.t)) in lecture \(m.kind == .lost ? "I got lost" : "I had a question")\(m.text.isEmpty ? "." : ": “\(m.text)”")")
                        }
                    }
                    Divider()
                }

                Text("For my TA or professor").sectionTitle()
                if ta.isEmpty { Text("When you’re stuck after a couple of tries, Ahiru can draft a question to bring to office hours.").foregroundStyle(Brand.inkSecondary) }
                ForEach(ta) { q in row(q, copy: true) }

                Text("To research").sectionTitle()
                Text("Research with real, checked, linked sources isn’t built yet; it’s planned next. Until then these are saved here, and studying one uses Ahiru’s own knowledge, not outside sources.")
                    .font(.caption).foregroundStyle(Brand.inkSecondary)
                if research.isEmpty { Text("Nothing saved for research.").foregroundStyle(Brand.inkSecondary) }
                ForEach(research) { q in row(q, copy: false) }

                if !done.isEmpty {
                    DisclosureGroup("Done (\(done.count))") { ForEach(done) { q in row(q, copy: false) } }.padding(.top, 10)
                }
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .navigationTitle("Questions")
    }

    private func row(_ q: SavedQuestion, copy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(q.text).textSelection(.enabled)
            HStack {
                Text([app.lecture(q.lectureId)?.title, relativeDate(q.createdAt)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Brand.inkSecondary)
                Spacer()
                if copy {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(q.text, forType: .string)
                        app.flash("Copied")
                    }
                } else {
                    Button("Study this") { app.startThread(goal: q.text, lectureId: q.lectureId, origin: Origin(type: "question", questionId: q.id), firstMessage: q.text) }
                }
                if let tid = q.threadId, app.thread(tid) != nil { Button("Session") { app.route = .thread(tid) }.buttonStyle(.textLink) }
                Button(q.done ? "Reopen" : "Done") { app.toggleQuestionDone(q.id) }.buttonStyle(.textLink)
                Button("Delete", role: .destructive) { app.deleteQuestion(q.id) }.buttonStyle(.textLink)
            }
            .font(.caption)
            Divider().padding(.top, 4)
        }
    }
}
