import SelphyCore
import SelphyPrinting
import SwiftUI

struct SettingsView: View {
    let app: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings(app: app) }
            Tab("Printer", systemImage: "printer") { PrinterSettings(app: app) }
        }
        .frame(width: 480)
        .navigationTitle("Settings")
        .alert("Note", isPresented: Binding(get: { app.problem != nil && app.open == nil }, set: { if !$0 { app.problem = nil } })) {} message: { Text(app.problem ?? "") }
    }
}

private struct GeneralSettings: View {
    let app: AppModel
    @AppStorage(Look.appearanceKey) private var appearance = Appearance.system
    @AppStorage(Look.surroundKey) private var surround = Look.surround
    @AppStorage(Updates.automaticKey) private var checks = true

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.label).tag($0) } }
            Section {
                Slider(value: $surround, in: 0.05...0.95) { Text("Gray behind photos") } minimumValueLabel: { Text("dark") } maximumValueLabel: { Text("light") }
                RoundedRectangle(cornerRadius: 8).fill(Color(.sRGB, red: surround, green: surround, blue: surround)).frame(height: 54)
                Button("Restore Default") { surround = Look.surround }.disabled(surround == Look.surround)
            } footer: { Text("Always neutral, so that colors on screen are not distorted.").foregroundStyle(.secondary) }
            Section {
                LabeledContent("Printer color profile") { Text(app.printerProfile?.name ?? "Missing").lineLimit(1).truncationMode(.middle) }
                Button(app.printerProfile == nil ? "Choose Profile…" : "Choose Another…") { app.choosePrinterProfile() }
                if app.printerProfile == nil { FreeProfileLink() }
            } footer: { Text("For the print preview and print profiles in the Color tab.").foregroundStyle(.secondary) }
            Section {
                Toggle("Check for updates", isOn: $checks)
            } footer: { Text("Asks 1015.fabiojock.com once a day for the newest version number. Nothing about your photos or projects is sent.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

private struct PrinterSettings: View {
    let app: AppModel
    private var queue: PrintQueue { app.queue }
    @State private var seconds = AppModel.testSeconds

    var body: some View {
        Form {
            Section {
                LabeledContent("Printing", value: queue.isTest ? "for testing only" : "on the SELPHY")
                if queue.isTest {
                    Stepper("One sheet takes \(counted(Int(seconds), "second", "seconds"))", value: $seconds, in: 1...90, step: seconds < 10 ? 1 : 5).onChange(of: seconds) { AppModel.testSeconds = seconds }
                }
                RealPrinterButton(app: app)
            } footer: { Text(queue.isTest ? "In test mode every finished sheet is saved as an image in a folder. No paper is used." : "Every sheet uses paper and ink.").foregroundStyle(.secondary) }
            PaperPosition(app: app)
            Section {
                LabeledContent("Sheets left, about") { CountControl(count: queue.ribbon, range: 0...queue.ribbonSize) { queue.setRibbon(left: $0, of: queue.ribbonSize) } }
                Picker("A new ink cassette lasts for", selection: Binding { queue.ribbonSize } set: { queue.setRibbon(left: min(queue.ribbon, $0), of: $0) }) {
                    ForEach(PrintQueue.ribbons, id: \.self) { Text("\($0) sheets").tag($0) }
                }
            } header: { Text("Ink Cassette, Estimated") } footer: { Text("Just a guide. The printer tells you when the ink really runs out.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

/// Every printer lays the paper a little differently. A printed sheet shows how, and four numbers put it right.
private struct PaperPosition: View {
    let app: AppModel
    private enum Side: CaseIterable, Hashable { case left, right, top, bottom
        var label: String { switch self { case .left: "Left"; case .right: "Right"; case .top: "Top"; case .bottom: "Bottom" } }
    }
    @State private var read = Dictionary(uniqueKeysWithValues: Side.allCases.map { ($0, MeasureSheet.frame) })

    var body: some View {
        let shift = app.paperShift
        Section {
            stepper("Horizontal", shift.x, "to the right", "to the left") { app.paperShift = PaperShift(x: $0, y: shift.y) }
            stepper("Vertical", shift.y, "down", "up") { app.paperShift = PaperShift(x: shift.x, y: $0) }
            HStack {
                Button(app.queue.isTest ? "Print Test Chart (Test)" : "Print Test Chart") { app.printMeasuringSheet() }.disabled(app.queue.items.contains { $0.isMeasuring == true })
                Spacer()
                Button("No Correction") { app.paperShift = .none }.disabled(shift == .none)
            }
        } header: { Text("Paper Position") } footer: { Text("Moves the picture on the paper.").foregroundStyle(.secondary) }
        Section {
            HStack(spacing: 14) {
                ForEach(Side.allCases, id: \.self) { side in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(side.label).font(.caption).foregroundStyle(.secondary)
                        TextField(side.label, value: Binding { read[side] ?? MeasureSheet.frame } set: { read[side] = min(max($0, 0), 9) }, format: .number.precision(.fractionLength(0...1)))
                            .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    }
                }
                Button("Apply") {
                    app.paperShift = app.measuredShift.corrected(left: read[.left]!, right: read[.right]!, top: read[.top]!, bottom: read[.bottom]!)
                }
                .fixedSize().padding(.top, 16)
            }
        } header: { Text("Read from the Test Chart, in mm") } footer: {
            Text("No two sheets sit exactly alike; up to about 1 mm is normal. Correct only when two test charts show the same.").foregroundStyle(.secondary)
        }
    }

    private func stepper(_ title: String, _ value: Double, _ plus: String, _ minus: String, change: @escaping (Double) -> Void) -> some View {
        LabeledContent(title) {
            Stepper(value: Binding { value } set: { change($0) }, in: -PaperShift.limit...PaperShift.limit, step: 0.1) {
                Text(value == 0 ? "0 mm" : abs(value).formatted(.number.precision(.fractionLength(1))) + " mm " + (value > 0 ? plus : minus)).monospacedDigit()
            }
        }
    }
}
