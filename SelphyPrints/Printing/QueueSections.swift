import AppKit
import SelphyCore
import SelphyPrinting
import SwiftUI

/// The waiting cards, to be sorted by dragging.
struct QueueSection: View {
    let queue: PrintQueue
    /// Cards from other projects say where they come from.
    let open: UUID
    @State private var dragged: (id: UUID, way: Double)?
    private let height = 40.0

    var body: some View {
        if queue.isActive {
            Section {
                VStack(spacing: 0) {
                    ForEach(Array(queue.items.enumerated()), id: \.element.id) { index, item in
                        let isMoving = dragged?.id == item.id
                        row(item)
                            .frame(height: height)
                            .background(.primary.opacity(isMoving ? 0.12 : 0), in: .rect(cornerRadius: 6))
                            .contentShape(.rect)
                            .offset(y: isMoving ? dragged?.way ?? 0 : 0).zIndex(isMoving ? 1 : 0)
                            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global).onChanged { if item.id != queue.currentID { dragged = (id: item.id, way: Double($0.translation.height)) } }.onEnded { drag in
                                if item.id != queue.currentID { queue.move(item.id, to: index + Int((drag.translation.height / height).rounded())) }
                                dragged = nil
                            })
                            .contextMenu {
                                Button("Print Next") { queue.move(item.id, to: 0) }.disabled(item.id == queue.currentID)
                                Button("Remove from Queue") { queue.remove(item.id) }
                            }
                    }
                }
            } header: {
                HStack(spacing: 5) { Text("Queue, \(counted(queue.sheetsLeft, "Sheet", "Sheets"))"); InfoButton(title: "Queue", notes: [InfoNote(nil, "Drag to change the order. The sheet in the printer always gets finished first.")]) }
            }
        }
    }

    private func row(_ item: PrintQueue.Item) -> some View {
        let isCurrent = item.id == queue.currentID
        return HStack(spacing: 8) {
            Image(systemName: isCurrent ? "printer.fill" : "line.3.horizontal").foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).lineLimit(1)
                Text(item.isMeasuring == true ? "Shows how the paper sits" : item.card.layout.label + (item.project == open ? "" : ", " + (item.projectName ?? "Quick Print"))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            CopiesControl(copies: item.left, least: 1) { queue.setCopies(item.done + $0, of: item.id) }
            Button("Remove from Queue", systemImage: "xmark") { queue.remove(item.id) }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                .help(isCurrent ? "This sheet will be finished, further copies will not" : "Remove from Queue")
        }
    }
}

/// How often something is printed.
struct CopiesControl: View {
    let copies: Int
    var least = 1
    let change: (Int) -> Void
    var body: some View {
        HStack(spacing: 5) {
            Button("Fewer", systemImage: "minus") { change(copies - 1) }.disabled(copies <= least)
            Text("\(copies) ×").monospacedDigit().frame(minWidth: 24)
            Button("More", systemImage: "plus") { change(copies + 1) }.disabled(copies >= 50)
        }
        .labelStyle(.iconOnly).buttonStyle(StepButtonStyle()).font(.callout)
    }
}

private struct StepButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.imageScale(.small).frame(width: 18, height: 18)
            .background(.primary.opacity(configuration.isPressed ? 0.25 : 0.1), in: .circle).opacity(isEnabled ? 1 : 0.35).contentShape(.circle)
    }
}

/// A number with minus and plus.
struct CountControl: View {
    let count: Int, range: ClosedRange<Int>
    let change: (Int) -> Void
    var body: some View {
        HStack(spacing: 5) {
            Button("Fewer", systemImage: "minus") { change(count - 1) }.disabled(count <= range.lowerBound)
            Text("\(count)").monospacedDigit().frame(minWidth: 20)
            Button("More", systemImage: "plus") { change(count + 1) }.disabled(count >= range.upperBound)
        }
        .labelStyle(.iconOnly).buttonStyle(StepButtonStyle())
    }
}

/// A section that is folded away until its title is clicked. The whole line opens it, not only the small arrow.
/// Explanations never stand below it, they are behind the (i) next to the title.
struct FoldSection<Content: View>: View {
    let title: String
    /// What is set inside, readable while it is folded away.
    let value: String?
    /// The value is something to look after.
    let warns: Bool
    let info: [InfoNote], source: InfoSource?
    /// Remembered under this name.
    @AppStorage private var isOpen: Bool
    private let content: Content

    init(_ title: String, value: String? = nil, warns: Bool = false, info: [InfoNote] = [], source: InfoSource? = nil, key: String, startsOpen: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title; self.value = value; self.warns = warns; self.info = info; self.source = source; self.content = content()
        _isOpen = AppStorage(wrappedValue: startsOpen, key, store: .own)
    }

    var body: some View {
        Section {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Text(title).lineLimit(1).fixedSize()
                    Spacer(minLength: info.isEmpty ? 4 : 28)
                    if let value, !isOpen {
                        if warns { Image(systemName: "exclamationmark.triangle.fill") }
                        Text(value).foregroundStyle(warns ? .primary : .secondary).lineLimit(1).truncationMode(.tail)
                    }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                // Up to the edges of the line, not only the writing.
                .padding(10).contentShape(.rect).padding(-10)
            }
            .buttonStyle(.plain)
            // Lies on top of the line, right behind the title, and takes its own clicks.
            .overlay(alignment: .leading) {
                if !info.isEmpty { HStack(spacing: 5) { Text(title).lineLimit(1).fixedSize().hidden(); InfoButton(title: title, notes: info, source: source) } }
            }
            if isOpen { content }
        }
    }
}

/// One paragraph behind an (i).
struct InfoNote {
    var title: String?
    var text: String
    init(_ title: String? = nil, _ text: String) { self.title = title; self.text = text }
}

/// Where the numbers come from, as a link.
struct InfoSource { var label: String, address: String }

/// The small (i): what something means and where it comes from, only for those who ask.
struct InfoButton: View {
    let title: String, notes: [InfoNote]
    var source: InfoSource?
    @State private var isShown = false

    var body: some View {
        Button("About \(title)", systemImage: "info.circle") { isShown.toggle() }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).padding(4).contentShape(.rect)
            .popover(isPresented: $isShown, arrowEdge: .leading) {
                VStack(alignment: .leading, spacing: 11) {
                    Text(title).font(.headline)
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        VStack(alignment: .leading, spacing: 2) {
                            if let title = note.title { Text(title).fontWeight(.medium) }
                            Text(note.text).foregroundStyle(.secondary)
                        }
                    }
                    if let source, let url = URL(string: source.address) { Link(destination: url) { Text(source.label).underline() }.foregroundStyle(.primary).pointerStyle(.link) }
                }
                .font(.callout).fixedSize(horizontal: false, vertical: true).frame(width: 290, alignment: .leading).padding(16)
            }
    }
}

/// How much was printed. Only to look at: nothing is asked or stopped because of it.
struct PrintedSection: View {
    let queue: PrintQueue
    let project: Project

    var body: some View {
        FoldSection("Already Printed", key: "showsPrinted") {
            LabeledContent("This project", value: counted(project.printedSheets, "sheet", "sheets"))
            LabeledContent("In total", value: counted(queue.printedTotal, "sheet", "sheets"))
            LabeledContent("Since ink change", value: "\(queue.printedSinceRibbon) of about \(queue.ribbonSize)")
            Button("Ink Cassette Changed") { queue.ribbonChanged() }.disabled(queue.printedSinceRibbon == 0).help("Starts counting from zero again")
        }
    }
}

/// The step from test mode to paper is asked for once more, the way back is not.
struct RealPrinterButton: View {
    let app: AppModel
    @State private var asks = false

    var body: some View {
        Group {
            if app.queue.isTest { Button("Start Printing for Real…") { asks = true } } else { Button("Back to Test Mode") { app.printForReal(false) } }
        }
        .disabled(app.queue.isActive).help(app.queue.isActive ? "Only when the queue is empty" : "")
        .alert("Start printing for real?", isPresented: $asks) {
            Button("Print for Real") { app.printForReal(true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("From then on, every click on “Print” uses paper and ink. The “printed” marks from test mode are removed.") }
    }
}

/// Lets things go wrong on purpose, as long as nothing is really printed.
struct TestSection: View {
    let app: AppModel

    var body: some View {
        FoldSection("Test Mode", info: [InfoNote(nil, "Nothing is printed. Every finished sheet is saved as an image in a folder.")], key: "showsTest") {
            Button("Show Finished Sheets") {
                try? FileManager.default.createDirectory(at: app.printer.folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(app.printer.folder)
            }
            Menu("Try a Problem") {
                fault("Out of paper", .noPaper)
                fault("Out of ink", .noRibbon)
                fault("Error", .failure)
                fault("Canceled at the printer", .cancelledAtPrinter)
                fault("Not confirmed", .unconfirmed)
            }
            .help("Happens halfway through the current sheet, or the next one")
            RealPrinterButton(app: app)
        }
    }

    private func fault(_ title: String, _ fault: SimulatedPrinter.Fault) -> some View { Button(title) { Task { await app.printer.provoke(fault) } } }
}
