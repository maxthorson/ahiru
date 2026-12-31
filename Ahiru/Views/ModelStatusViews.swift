// What you see while the local model works, when it seems stuck, and when it fails.
// Shared by study sessions and reviews so both behave the same way.
import AhiruCore
import SwiftUI

/// Appears only if the model goes quiet: first "taking longer than usual" with Stop, then,
/// after a couple of minutes, a button that restarts Ollama and tries again.
struct ModelWaitBanner: View {
    @Environment(AppModel.self) private var app
    let job: String
    /// Called when the banner changes (say, from "taking longer" to "seems stuck"), so the
    /// screen can bring it into view.
    var onChange: (ModelWait) -> Void = { _ in }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let quiet = context.date.timeIntervalSince(app.lastActivity[job] ?? context.date)
            let phase = ModelWait.phase(quiet: quiet, restarting: app.restart == .restarting)
            // A stack, not a Group: onChange has to stay attached while its contents change.
            VStack(alignment: .leading, spacing: 0) { content(phase) }
                .onChange(of: phase) { onChange(phase) }
        }
    }

    @ViewBuilder
    private func content(_ phase: ModelWait) -> some View {
        switch phase {
        case .working:
            EmptyView()
        case .slow:
            HStack(spacing: 8) {
                Text("Taking longer than usual…").font(.caption).foregroundStyle(.secondary)
                Button("Stop") { app.cancel(job) }.buttonStyle(.link).font(.caption)
            }
        case .stuck:
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("The local model seems stuck.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text("Restarting Ollama usually fixes it. Ahiru will try again with the same message. Nothing you wrote is lost.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Restart Ollama") { app.restartOllama() }.buttonStyle(.borderedProminent)
                    Button("Stop") { app.cancel(job) }
                }
            }
            .padding(10)
            .tintedSurface(.orange, radius: Radius.small)
        case .restarting:
            RestartingRow()
        }
    }
}

struct RestartingRow: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Restarting Ollama… Ahiru will try again when it’s ready.").font(.caption).foregroundStyle(.secondary)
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
        // A restart retries this by itself, so there's nothing to decide until it's done.
        let restarting = failure.offerRestart && app.restart == .restarting
        VStack(alignment: .leading, spacing: 8) {
            if restarting {
                RestartingRow()
            } else {
                Label {
                    Text(failure.message).foregroundStyle(failure.offerRestart ? .primary : .secondary)
                } icon: {
                    Image(systemName: failure.offerRestart ? "exclamationmark.triangle.fill" : "stop.circle")
                        .foregroundStyle(failure.offerRestart ? .orange : .secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                if case .failed(let why) = app.restart {
                    Text("Restart didn’t work: \(why)").font(.caption).foregroundStyle(.red)
                }
                // One row when it fits, otherwise two, so no label is ever cut off.
                ViewThatFits(in: .horizontal) {
                    HStack { mainButton; otherButtons }
                    VStack(alignment: .leading, spacing: 8) { mainButton; HStack { otherButtons } }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tintedSurface(failure.offerRestart && !restarting ? .orange : .gray, radius: Radius.small)
    }

    @ViewBuilder
    private var mainButton: some View {
        if failure.offerRestart {
            Button("Restart Ollama and try again") { app.restartOllama() }.buttonStyle(.borderedProminent).fixedSize()
        } else {
            Button("Try again", action: retry).buttonStyle(.borderedProminent).fixedSize()
        }
    }

    @ViewBuilder
    private var otherButtons: some View {
        if failure.offerRestart { Button("Try again", action: retry).fixedSize() }
        if let edit { Button("Edit message", action: edit).buttonStyle(.link).fixedSize() }
    }
}
