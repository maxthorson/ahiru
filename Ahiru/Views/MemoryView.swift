// "What helps me": the learner memory, fully in the student's hands.
import AhiruCore
import SwiftUI

struct MemoryView: View {
    @Environment(AppModel.self) private var app
    @State private var newText = ""
    @State private var toDelete: MemoryItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("What helps me").brandTitle(.largeTitle)
                Text("Notes about what has helped you learn. Ahiru reads the ones that are **on** at the start of each study session and treats them as hints worth trying, not rules. Ahiru only suggests one after you’ve solved a fresh problem on your own, and nothing is saved unless you choose to save it.")
                    .foregroundStyle(Brand.inkSecondary)
                Card {
                    Text("Add your own").font(.headline)
                    TextField("e.g. Drawing the circuit and tracing it with my finger helps more than equations at first.", text: $newText, axis: .vertical)
                        .lineLimit(2...4).textFieldStyle(.roundedBorder)
                    Button("Add") {
                        app.addMemory(MemoryItem(text: newText.trimmingCharacters(in: .whitespacesAndNewlines), evidence: "student", source: "student"))
                        newText = ""
                    }
                    .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if app.memory.isEmpty {
                    HStack(spacing: 14) {
                        Duck(height: 56)
                        Text("Nothing yet. When you crack a fresh problem on your own, Ahiru will ask if you want to remember what helped.")
                            .foregroundStyle(Brand.inkSecondary)
                    }
                    .padding(.top, 6)
                }
                ForEach(app.memory) { m in MemoryRow(item: m, onDelete: { toDelete = m }) }
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .navigationTitle("What helps me")
        .confirmationDialog("Delete this memory?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            Button("Delete", role: .destructive) { if let m = toDelete { app.deleteMemory(m.id) }; toDelete = nil }
        } message: { Text("Ahiru will stop using it. This can’t be undone.") }
    }
}

struct MemoryRow: View {
    @Environment(AppModel.self) private var app
    let item: MemoryItem
    let onDelete: () -> Void
    @State private var text = ""

    var body: some View {
        Card {
            TextField("Memory", text: $text, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .font(.body)
                .onSubmit { app.updateMemory(item.id, text: text) }
                .accessibilityLabel("Memory text")
                .opacity(item.enabled ? 1 : 0.75) // fade the memory, not the switch that turns it back on
            HStack {
                Tag(text: item.evidence == "solved_fresh" ? "You solved a fresh problem after this" : "You wrote this",
                    color: item.evidence == "solved_fresh" ? Brand.you : Brand.inkSecondary)
                    .fixedSize()
                if let topic = item.topic, !topic.isEmpty { Text(topic).font(.caption).foregroundStyle(Brand.inkSecondary) }
                Text(relativeDate(item.createdAt) + (item.edited == true ? " · edited" : "")).font(.caption).foregroundStyle(Brand.inkSecondary)
                if let tid = item.threadId, app.thread(tid) != nil { Button("Open session") { app.route = .thread(tid) }.buttonStyle(.textLink).font(.caption) }
                Spacer()
            }
            .lineLimit(1)
            .opacity(item.enabled ? 1 : 0.75)
            HStack {
                Toggle("Ahiru uses this", isOn: Binding(get: { item.enabled }, set: { app.updateMemory(item.id, enabled: $0) }))
                    .toggleStyle(.switch).controlSize(.small).font(.caption)
                    .fixedSize()
                Spacer()
                if text != item.text { Button("Save edit") { app.updateMemory(item.id, text: text) }.font(.caption) }
                Button("Delete…", role: .destructive, action: onDelete).buttonStyle(.textLink).font(.caption)
            }
        }
        .onAppear { text = item.text }
        .onChange(of: item.text) { _, new in text = new }
    }
}
