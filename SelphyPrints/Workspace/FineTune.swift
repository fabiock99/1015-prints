import SelphyCore
import SwiftUI

/// A print profile of one's own: a built-in one with changes by hand. Photos keep the values, not the name,
/// so nothing about a project changes when a profile is saved anew or deleted.
struct SavedProfile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var setting: PrintSetting

    private static let key = "printProfiles"
    static var all: [SavedProfile] {
        get { UserDefaults.own.data(forKey: key).flatMap { try? JSONDecoder().decode([SavedProfile].self, from: $0) } ?? [] }
        set { UserDefaults.own.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
}

/// Small corrections for the print on top of the profile.
struct FineTuneSection: View {
    let model: ProjectModel
    @Binding var profiles: [SavedProfile]
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        let setting = model.selected?.setting ?? .plain, now = setting.adjustment
        FoldSection("Fine-Tune", info: [
            InfoNote(nil, "Every printer has its quirks. Here you even them out for the print, without editing the photo itself."),
            InfoNote("Example", "If shadows come out too blue, make them a little warmer. The preview then looks warmer, the print more neutral."),
            InfoNote("Save as Profile", "Keeps these values under a name. They then appear under “Print Profile”, in every project."),
            InfoNote("Back to 0", "Double-click a number.")
        ], key: "opensFineTune", startsOpen: true) {
            TuneRow(model: model, title: "Shadow Warmth", low: "cooler", high: "warmer", path: \.shadowWarmth)
            TuneRow(model: model, title: "Shadow Brightness", low: "darker", high: "lighter", path: \.shadowBrightness)
            TuneRow(model: model, title: "Highlight Warmth", low: "cooler", high: "warmer", path: \.lightWarmth)
            TuneRow(model: model, title: "Highlight Brightness", low: "darker", high: "lighter", path: \.lightBrightness)
            HStack(spacing: 8) {
                Button("Save as Profile…") { name = ""; isNaming = true }.disabled(now.isNone)
                Button("Reset") { model.adjust { $0 = PrintAdjustment() } }.disabled(model.chosenPhotos.allSatisfy(\.setting.adjustment.isNone))
            }
            .controlSize(.small)
            .alert("Save as Profile", isPresented: $isNaming) {
                TextField("Name", text: $name)
                Button("Save") {
                    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    // The same name means the same profile, changed.
                    if let index = profiles.firstIndex(where: { $0.name == name }) { profiles[index].setting = setting } else { profiles.append(SavedProfile(name: name, setting: setting)) }
                    SavedProfile.all = profiles
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("It appears under “Print Profile”, in every project.") }
        }
    }
}

/// The slider that is being moved. Only the slider and the preview look here: if every step went into the project, the whole
/// window would be laid out anew each time, and the preview could not keep up. The project gets the value when the mouse is let go.
@Observable
final class TuneDraft {
    private(set) var path: WritableKeyPath<PrintAdjustment, Double>?
    private(set) var value = 0.0
    func move(_ path: WritableKeyPath<PrintAdjustment, Double>, to value: Double) { self.path = path; self.value = value }
    func end() { path = nil }
    func applied(to adjustment: PrintAdjustment) -> PrintAdjustment {
        guard let path else { return adjustment }
        var changed = adjustment; changed[keyPath: path] = value
        return changed
    }
}

/// From -100 to 100, with 0 in the middle, where it catches a little. A double click on the number goes back there.
private struct TuneRow: View {
    let model: ProjectModel
    let title: String, low: String, high: String, path: WritableKeyPath<PrintAdjustment, Double>
    @State private var isHeld = false

    var body: some View {
        let value = model.tuning.applied(to: model.selected?.setting.adjustment ?? .init())[keyPath: path]
        VStack(spacing: 4) {
            LabeledContent(title) {
                Text(value == 0 ? "0" : Int((value * 100).rounded()).formatted(.number.sign(strategy: .always()))).monospacedDigit()
                    .contentShape(.rect).onTapGesture(count: 2) { keep(0) }.help("Double-click to go back to 0")
            }
            slider(value).labelsHidden().font(.caption)
        }
        // Never leave a value in the preview that the print does not get.
        .onDisappear { if model.tuning.path == path { model.tuning.end() } }
    }

    @ViewBuilder private func slider(_ value: Double) -> some View {
        let moving = Binding { value } set: { wanted in
            let value = abs(wanted) < 0.03 ? 0 : (wanted * 100).rounded() / 100
            // The keyboard moves it without holding it.
            if isHeld { model.tuning.move(path, to: value) } else { keep(value) }
        }
        let held = { (isHeld: Bool) in
            self.isHeld = isHeld
            if !isHeld, model.tuning.path == path { keep(model.tuning.value) }
        }
        // Before macOS 26 the bright part of the track starts on the left instead of in the middle.
        if #available(macOS 26, *) {
            Slider(value: moving, in: -1...1, neutralValue: 0) { Text("\(title), \(low) or \(high)") } minimumValueLabel: { Text(low) } maximumValueLabel: { Text(high) } onEditingChanged: { held($0) }
        } else {
            Slider(value: moving, in: -1...1) { Text("\(title), \(low) or \(high)") } minimumValueLabel: { Text(low) } maximumValueLabel: { Text(high) } onEditingChanged: { held($0) }
        }
    }

    private func keep(_ value: Double) {
        model.adjust { $0[keyPath: path] = value }
        model.tuning.end()
    }
}

/// Where the measured colours of the printer can be had.
struct FreeProfileLink: View {
    var body: some View { Link(destination: URL(string: AboutView.freeProfile)!) { Text("Get the Free Profile").underline() }.foregroundStyle(.secondary).pointerStyle(.link) }
}
