import AhiruCore
import SwiftUI

@main
struct AhiruApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup("Ahiru") {
            ContentView()
                .environment(app)
                .frame(minWidth: 900, minHeight: 600)
                .alert("Something went wrong", isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
                    Button("OK") { app.errorMessage = nil }
                } message: { Text(app.errorMessage ?? "") }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Go") {
                Button("Home") { app.route = .home }.keyboardShortcut("1", modifiers: .command)
                Button("Questions") { app.route = .questions }.keyboardShortcut("2", modifiers: .command)
                Button("What helps me") { app.route = .memory }.keyboardShortcut("3", modifiers: .command)
                Divider()
                Button("Try the sample lecture") { app.loadSample() }
            }
        }

        // Always-visible recording indicator with a one-click stop, from any app.
        MenuBarExtra(isInserted: Binding(get: { app.recorder.isRecording }, set: { _ in })) {
            Text("Recording: \(app.lecture(app.recorder.lectureId)?.title ?? "class")")
            Button("Stop recording") { app.stopRecording() }
            Button("Show class") {
                if let id = app.recorder.lectureId { app.route = .lecture(id) }
                NSApp.activate()
            }
        } label: {
            Label("Ahiru is recording", systemImage: "record.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.red)
        }

        Settings {
            SettingsView().environment(app).frame(width: 520, height: 640)
        }
    }
}
