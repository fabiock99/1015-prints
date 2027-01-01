import SelphyCore
import SelphyPrinting
import SwiftUI

/// What the printer is doing, below every screen, with exactly the buttons that make sense now.
struct QueueBar: View {
    let app: AppModel
    @State private var asksToStop = false

    var body: some View {
        let queue = app.queue
        HStack(spacing: 14) {
            if queue.isTest, !AppModel.isShowcase { Text("Test").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2).background(.primary.opacity(0.15), in: .capsule).help("Nothing is printed. Finished sheets are saved to a folder.") }
            if queue.isActive {
                state(queue).frame(maxWidth: .infinity, alignment: .leading)
                actions(queue)
            } else if let done = app.finishedSheets {
                Label("Done: \(counted(done, "sheet", "sheets")) printed", systemImage: "checkmark.circle").frame(maxWidth: .infinity, alignment: .leading)
                Button("OK") { app.finishedSheets = nil }
            }
        }
        .buttonStyle(SideButtonStyle())
        .padding(.horizontal, 16).frame(height: 50)
        .confirmationDialog("Cancel printing?", isPresented: $asksToStop) {
            if queue.sheetsLeft > 1 { Button("Finish This Sheet, Discard the Rest") { queue.discardWaiting() } }
            Button("Cancel Now", role: .destructive) { queue.cancelAll() }
            Button("Continue Printing", role: .cancel) {}
        } message: { Text("“Cancel Now” wastes the sheet in the printer.") }
    }

    @ViewBuilder private func state(_ queue: PrintQueue) -> some View {
        let number = min(queue.sheetsDone + 1, queue.sheetsTotal), left = queue.sheetsLeft
        switch queue.phase {
        case .printing, .preparing, .idle:
            TimelineView(.periodic(from: .now, by: 0.5)) { time in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(queue.isPausing ? "Pausing after sheet \(number)" : queue.phase == .preparing ? "Preparing sheet \(number) of \(queue.sheetsTotal)" : "Printing sheet \(number) of \(queue.sheetsTotal)")
                        Text(rest(queue.secondsLeft(at: time.date))).font(.caption).foregroundStyle(.secondary)
                    }
                    .monospacedDigit().fixedSize()
                    ProgressView(value: (Double(queue.sheetsDone) + queue.progress(at: time.date)) / Double(max(1, queue.sheetsTotal))).frame(maxWidth: 360)
                }
            }
        case .waiting(let what): message(what.label, what.help(sheets: left))
        case .halted(.byHand): message("Paused", "\(counted(left, "sheet", "sheets")) left")
        case .halted(.restarted): message("\(counted(left, "sheet is", "sheets are")) still waiting", "From your last print.")
        case .halted(.unconfirmed): message("Did the last sheet come out right?", "The printer did not confirm it.")
        case .halted(.failed(let why)): message("Printing Stopped", why)
        }
    }

    private func message(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(title).fontWeight(.medium); Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
    }

    @ViewBuilder private func actions(_ queue: PrintQueue) -> some View {
        switch queue.phase {
        case .printing, .preparing, .idle:
            if queue.isPausing { Button("Keep Going") { queue.resume() } } else { Button("Pause", systemImage: "pause.fill") { queue.pause() }.help("Pauses once this sheet is finished") }
            Button("Cancel…") { asksToStop = true }
        case .waiting(let what):
            // The real printer notices by itself.
            if queue.isTest, what == .noPaper || what == .noRibbon { Button("Inserted (Test)") { Task { await app.printer.supplied() } } }
            Button("Cancel…") { asksToStop = true }
        case .halted(.byHand), .halted(.restarted):
            Button("Continue Printing", systemImage: "play.fill") { queue.resume() }
            discard(queue)
        case .halted(.unconfirmed):
            Button("Yes, It’s Printed") { queue.answer(.cameOut) }
            Button("No, Print Again") { queue.answer(.again) }
            Button("Skip") { queue.answer(.skip) }
        case .halted(.failed):
            Button("Try Again") { queue.answer(.again) }
            Button("Skip") { queue.answer(.skip) }
            discard(queue)
        }
    }

    private func discard(_ queue: PrintQueue) -> some View { Button("Discard") { queue.discardWaiting() }.help("Removes all waiting sheets from the queue") }

    private func rest(_ seconds: Double) -> String { seconds < 55 ? "less than 1 minute" : "about \(Int((seconds / 60).rounded(.up))) min left" }
}
