// What you see while the local model works, when it seems stuck, and when it fails.
// Shared by study sessions and reviews so both behave the same way.
import AhiruCore
import SwiftUI

/// Appears only if the model goes quiet: first "taking longer than usual" with Stop, then,
/// after a couple of minutes, a button that restarts Ollama and tries again.
struct ModelWaitBanner: View {
    @Environment(AppModel.self) private var app
    let job: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let quiet = context.date.timeIntervalSince(app.lastActivity[job] ?? context.date)
            if app.restart == .restarting {
                restartingRow
            } else if quiet >= StallTiming.offerRestart {
                VStack(alignment: .leading, spacing: 6) {
                    Label("The local model seems stuck.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Restarting Ollama usually fixes it. Ahiru will try again with the same message. Nothing you wrote is lost.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Restart Ollama") { app.restartOllama() }.buttonStyle(.borderedProminent)
                        Button("Stop") { app.cancel(job) }
                    }
                }
                .padding(10)
                .tintedSurface(.orange, radius: Radius.small)
            } else if quiet >= StallTiming.slow {
                HStack(spacing: 8) {
                    Text("Taking longer than usual…").font(.caption).foregroundStyle(.secondary)
                    Button("Stop") { app.cancel(job) }.buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    private var restartingRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Restarting Ollama…").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A turn or review that didn't finish: what happened and how to continue.
struct ModelFailureCard: View {
    @Environment(AppModel.self) private var app
    let failure: FailedTurn
    let retry: () -> Void
    var edit: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(failure.message, systemImage: failure.offerRestart ? "exclamationmark.triangle.fill" : "stop.circle")
                .foregroundStyle(failure.offerRestart ? .orange : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .failed(let why) = app.restart {
                Text("Restart didn’t work: \(why)").font(.caption).foregroundStyle(.red)
            }
            HStack {
                if failure.offerRestart {
                    Button("Restart Ollama and try again") { app.restartOllama() }
                        .buttonStyle(.borderedProminent)
                        .disabled(app.restart == .restarting)
                    Button("Try again", action: retry)
                } else {
                    Button("Try again", action: retry).buttonStyle(.borderedProminent)
                }
                if let edit { Button("Edit message", action: edit).buttonStyle(.link) }
                if app.restart == .restarting {
                    ProgressView().controlSize(.small)
                    Text("Restarting Ollama…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tintedSurface(failure.offerRestart ? .orange : .gray, radius: Radius.small)
    }
}
