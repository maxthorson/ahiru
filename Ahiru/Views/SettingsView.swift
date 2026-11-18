// Settings (⌘,): who you are, which local model thinks, transcription, and your data.
import AhiruCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var draft = AhiruSettings()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                TextField("What should Ahiru call you?", text: $draft.name, prompt: Text("optional"))
            }
            Section("Where Ahiru thinks") {
                Text("On this Mac, with Ollama. Free, private, works offline. Nothing leaves your computer.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Model", selection: $draft.ollamaModel) {
                    ForEach(Array(Set([draft.ollamaModel] + (app.llmStatus?.models ?? []))).sorted(), id: \.self) { Text($0).tag($0) }
                }
                TextField("Ollama address", text: $draft.ollamaUrl)
                if let s = app.llmStatus {
                    Label(s.ok ? "Ready" : s.message + (s.hint.isEmpty ? "" : " " + s.hint), systemImage: s.ok ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(s.ok ? .green : .orange)
                }
                Text("Using Claude in the cloud with your own API key, for laptops that can’t run a local model, is planned for a later version. It will always be an explicit opt-in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Transcribing recordings") {
                Label(app.whisper.message, systemImage: app.whisper.ok ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(app.whisper.ok ? .green : .orange)
            }
            Section("Your data") {
                Text("Recordings, transcripts, notes, study sessions and memories are plain files in \(app.store.root.path). Back it up, inspect it, or delete it like any folder.")
                    .font(.callout)
                Button("Show in Finder") { app.revealData() }
            }
        }
        .formStyle(.grouped)
        .padding(.bottom, 8)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Save") { app.saveSettings(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft == app.settings)
            }
            .padding(12)
        }
        .onAppear {
            if !loaded { draft = app.settings; loaded = true }
            Task { await app.refreshStatus() }
        }
    }
}
