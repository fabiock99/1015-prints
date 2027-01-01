import SelphyCore
import SwiftUI

/// Settings that only concern how the app looks.
enum Look {
    static let marginsKey = "margins"
    static let surroundKey = "surround", appearanceKey = "appearance", tileKey = "tileSize"
    static let surround = 0.17
    static let tile = 190.0
    /// The column of cards and the filmstrip, until they are drawn wider.
    static let column = 116.0, filmstrip = 62.0
}

extension UserDefaults {
    /// Trying things out never touches the user's own standards.
    /// UserDefaults is safe to use from any thread, it is only not marked as such.
    nonisolated(unsafe) static let own = ProcessInfo.processInfo.environment["SELPHY_DATA_DIR"] == nil ? .standard : UserDefaults(suiteName: "com.fabiojock.SelphyPrints.trial")!
}

extension Margins {
    /// The user's own standard, else 4 mm and 2 mm.
    static var preferred: Margins {
        get { UserDefaults.own.data(forKey: Look.marginsKey).flatMap { try? JSONDecoder().decode(Margins.self, from: $0) } ?? .standard }
        set { UserDefaults.own.set(try? JSONEncoder().encode(newValue), forKey: Look.marginsKey) }
    }
}

enum Appearance: String, CaseIterable {
    case system, light, dark
    var label: String { switch self { case .system: "Same as macOS"; case .light: "Light"; case .dark: "Dark" } }
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

/// A line between two parts of the window that can be moved. A double click brings the usual size back.
struct ResizeHandle: View {
    @Binding var size: Double
    let usual: Double, range: ClosedRange<Double>
    /// The way it moves.
    let axis: Axis
    /// The part lies behind the line and grows when it is pulled back.
    var isReversed = false
    @State private var start: Double?
    @State private var isHovered = false

    var body: some View {
        let isAcross = axis == .horizontal
        Rectangle().fill(.primary.opacity(isHovered || start != nil ? 0.45 : 0.12))
            .frame(width: isAcross ? 1 : nil, height: isAcross ? nil : 1)
            .overlay {
                // Easier to catch than a line of one point.
                Color.clear.frame(width: isAcross ? 11 : nil, height: isAcross ? nil : 11).contentShape(.rect)
                    .pointerStyle(isAcross ? .columnResize : .rowResize)
                    .onHover { isHovered = $0 }
                    .onTapGesture(count: 2) { size = usual }
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { drag in
                        let from = start ?? size, way = isAcross ? drag.translation.width : drag.translation.height
                        start = from
                        size = min(max(from + (isReversed ? -way : way), range.lowerBound), range.upperBound).rounded()
                    }.onEnded { _ in start = nil })
            }
            .help("Drag to resize, double-click to reset")
    }
}

/// Tiles or a list, as in the Finder.
struct ListSwitch: View {
    @Binding var isList: Bool
    var body: some View {
        Picker("View", selection: $isList) {
            Image(systemName: "square.grid.2x2").help("Grid").accessibilityLabel("Grid").tag(false)
            Image(systemName: "list.bullet").help("List").accessibilityLabel("List").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

extension View {
    /// Behind photos there is only neutral grey (R = G = B); the writing on it follows its brightness.
    func onNeutralGrey() -> some View { modifier(NeutralGrey()) }
}

/// The window itself: macOS would tint it with the colours of the desktop picture.
struct NeutralWindow: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        let grey = environment.colorScheme == .dark ? 0.135 : 0.955
        return Color(.sRGB, red: grey, green: grey, blue: grey)
    }
}

private struct NeutralGrey: ViewModifier {
    @AppStorage(Look.surroundKey) private var brightness = Look.surround
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.sRGB, red: brightness, green: brightness, blue: brightness))
            .environment(\.colorScheme, brightness < 0.55 ? .dark : .light)
    }
}

extension PhotoColour {
    /// For the small label; nil when there is nothing to tell.
    var label: String? {
        switch self { case .sRGB: nil; case .missing: "No profile"; case .other(let name): name }
    }
    var explanation: String {
        switch self {
        case .sRGB: "sRGB, no conversion needed"
        case .missing: "No profile, treated as sRGB"
        case .other(let name): "\(name), converted automatically when printing"
        }
    }
    /// The same as `whatHappens`, for the folded section.
    func inShort(with setting: PrintSetting) -> String {
        if setting != .plain { return "Adjusted" }
        if case .other = self { return "To sRGB" }
        return "None"
    }

    /// The one sentence of the colour tab: everything that happens to the numbers.
    func whatHappens(with setting: PrintSetting) -> String {
        let name = switch self { case .sRGB: "sRGB"; case .missing: "No profile, treated as sRGB"; case .other(let name): name }
        let adjustment = setting.adjustment, isPlain = adjustment.isNone
        let start = switch (setting.profile, self) {
        case (.neutral, .sRGB): "Stays sRGB." + (isPlain ? " No change." : "")
        case (.neutral, .missing): "No profile, treated as sRGB." + (isPlain ? " No change." : "")
        case (.neutral, .other): "\(name) → sRGB" + (isPlain ? ", no other change." : ".")
        case (.brightTones, _): "\(name) → colors for the SELPHY. Bright tones fully adjusted, shadows only by a fifth."
        case (.full, _): "\(name) → colors for the SELPHY. All tones adjusted."
        }
        func part(_ tones: String, _ warmth: Double, _ brightness: Double) -> String? {
            let changes = [(warmth, "warmer", "cooler"), (brightness, "lighter", "darker")].compactMap { value, up, down in value == 0 ? nil : "\(Int((abs(value) * 100).rounded())) \(value > 0 ? up : down)" }
            return changes.isEmpty ? nil : tones + " " + changes.joined(separator: " and ")
        }
        let parts = [part("shadows", adjustment.shadowWarmth, adjustment.shadowBrightness), part("highlights", adjustment.lightWarmth, adjustment.lightBrightness)].compactMap(\.self)
        return parts.isEmpty ? start : start + " Fine-tuned: " + parts.joined(separator: ", ") + "."
    }
}

extension LayoutKind {
    var label: String {
        switch self {
        case .borderless: "Borderless"
        case .whiteBorder: "With Border"
        case .design: "Finished Design"
        case .grid1x2: "Grid 1 × 2"
        case .grid2x2: "Grid 2 × 2"
        case .grid2x4: "Grid 2 × 4"
        case .booth2x4: "Photo Booth 2 × 4"
        case .booth2x3: "Photo Booth 2 × 3"
        case .polaroidSquare: "Polaroid"
        case .polaroidTall: "Tall Polaroid"
        case .passport: "Passport"
        case .shuffle: "Shuffle"
        }
    }
}

extension LayoutKind {
    /// For the small tiles.
    var shortLabel: String {
        switch self { case .design: "Design"; case .grid1x2: "1 × 2"; case .grid2x2: "2 × 2"; case .grid2x4: "2 × 4"; case .polaroidTall: "Tall Pola"; case .booth2x4: "Booth 4"; case .booth2x3: "Booth 3"; default: label }
    }
}

extension WorkTab {
    var label: String { switch self { case .photos: "Photos"; case .layout: "Layout"; case .colour: "Color"; case .printing: "Print" } }
    var symbol: String { switch self { case .photos: "photo.on.rectangle"; case .layout: "rectangle.split.2x2"; case .colour: "circle.lefthalf.filled"; case .printing: "printer" } }
}

func counted(_ count: Int, _ one: String, _ many: String) -> String { "\(count) \(count == 1 ? one : many)" }
