import AppKit
import SelphyCore
import SwiftUI

/// The settings of the captions, in the side column of the layout tab.
struct CaptionPane: View {
    @Bindable var model: ProjectModel
    let card: Card
    @State private var isNaming = false
    @State private var name = ""
    @State private var styles = SavedStyle.all

    var body: some View {
        FoldSection("Texts", value: "\(card.captions.count)", info: [
            InfoNote(nil, "The text goes on the border or on the photo. You can move it freely afterwards." + (model.cardSelection.count > 1 ? " Applies to the \(model.cardSelection.count) selected cards." : ""))
        ], key: "opensTexts", startsOpen: true) {
            ForEach(card.captions) { caption in
                Button { model.captionID = caption.id } label: {
                    HStack {
                        Text(caption.text.isEmpty ? "New text" : caption.text.replacingOccurrences(of: "\n", with: " ")).lineLimit(1)
                            .foregroundStyle(caption.text.isEmpty ? .secondary : .primary)
                        Spacer()
                        if caption.id == model.captionID { Image(systemName: "checkmark").foregroundStyle(.secondary) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Button("Add Text", systemImage: "plus") { model.addCaption() }
        }
        // Whoever wants to write needs the field.
        .onChange(of: model.wantsToWrite, initial: true) { _, wants in if wants { UserDefaults.own.set(true, forKey: "opensContent") } }
        if let caption = model.caption {
            writing(caption)
            look(caption)
            saved(caption)
            others(caption)
        }
    }

    @ViewBuilder private func writing(_ caption: Caption) -> some View {
        let issues = card.issues(of: caption, facts: model.facts)
        FoldSection("Content", value: issues.isEmpty ? caption.text.replacingOccurrences(of: "\n", with: " ") : "Check", warns: !issues.isEmpty, info:
            [InfoNote(nil, "Placeholders are filled in for every photo on its own, so one text works for all cards.")] + Caption.Placeholder.allCases.map { InfoNote($0.label, $0.help + ".") },
            key: "opensContent", startsOpen: true) {
            CaptionField(text: Binding { caption.text } set: { text in model.changeCaption("Text") { $0.text = text } }, wantsFocus: $model.wantsToWrite)
                .id(caption.id)
                .frame(height: 62)
            HStack(spacing: 6) {
                ForEach(Caption.Placeholder.allCases, id: \.self) { placeholder in
                    Button(placeholder.label) { CaptionField.insert(placeholder.rawValue) }.help(placeholder.help)
                }
            }
            .controlSize(.small)
            ForEach(issues, id: \.self) { Label($0.label, systemImage: "exclamationmark.triangle").font(.callout) }
            Button("Delete Text", role: .destructive) { model.removeCaption() }.controlSize(.small)
        }
    }

    @ViewBuilder private func look(_ caption: Caption) -> some View {
        let style = caption.style
        FoldSection("Look", value: (NSFont(name: style.font, size: 12)?.familyName ?? style.font) + ", " + style.size.formatted(.number.precision(.fractionLength(0...1))) + " pt", key: "opensLook") {
            FontRows(font: style.font) { font in model.changeCaption("Font") { $0.style.font = font } }
            NumberRow(title: "Size", unit: "pt", value: Binding { style.size } set: { size in model.changeCaption("Font size") { $0.style.size = (min(max(size, CaptionStyle.sizes.lowerBound), CaptionStyle.sizes.upperBound) * 2).rounded() / 2 } }, range: 5...72)
            NumberRow(title: "Tracking", unit: "‰", value: Binding { style.tracking } set: { tracking in model.changeCaption("Tracking") { $0.style.tracking = (min(max(tracking, CaptionStyle.trackings.lowerBound), CaptionStyle.trackings.upperBound) / 5).rounded() * 5 } }, range: -100...500)
            LabeledContent("Color") {
                HStack(spacing: 8) {
                    ForEach([TextColour.black, .white], id: \.self) { colour in
                        Swatch(colour: colour, label: colour == .black ? "Black" : "White", isChosen: style.colour == colour) { model.changeCaption("Text color") { $0.style.colour = colour } }
                    }
                    ColorPicker("Color", selection: Binding { Color(style.colour) } set: { new in if let colour = TextColour(new) { model.changeCaption("Text color") { $0.style.colour = colour } } }, supportsOpacity: false).labelsHidden()
                }
            }
            Picker("Alignment", selection: Binding { style.alignment } set: { model.alignCaption($0) }) {
                ForEach(TextAlignment.allCases, id: \.self) { Image(systemName: $0.symbol).accessibilityLabel($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private func saved(_ caption: Caption) -> some View {
        FoldSection("My Styles", value: styles.first { $0.style == caption.style }?.name, info: [InfoNote(nil, "A style remembers font, size, tracking, color and alignment. It is there in every project.")], key: "opensStyles") {
            ForEach(styles) { saved in
                HStack {
                    Button { model.styleCaption(saved.style) } label: {
                        HStack(spacing: 8) {
                            Text("Aa").font(.custom(saved.style.font, fixedSize: 17)).frame(width: 30)
                            Text(saved.name).lineLimit(1)
                            Spacer()
                            if saved.style == caption.style { Image(systemName: "checkmark").foregroundStyle(.secondary) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Button("Delete Style", systemImage: "trash") { styles.removeAll { $0.id == saved.id }; SavedStyle.all = styles }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Delete Style")
                }
            }
            Button("Save as Style…") { name = ""; isNaming = true }
        }
        .alert("Save as Style", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, let style = model.caption?.style else { return }
                // The same name: the style is replaced.
                if let index = styles.firstIndex(where: { $0.name == name }) { styles[index].style = style } else { styles.append(SavedStyle(name: name, style: style)) }
                SavedStyle.all = styles
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private func others(_ caption: Caption) -> some View {
        FoldSection("Use Elsewhere", info: (card.layout.slotCount > 1 && card.layout != .passport ? [InfoNote("Repeat for Every Photo", "Puts the text in the same place on every photo of this card that has none yet.")] : []) + [
            InfoNote("Add Text to All Cards", "All cards in the project get this text in the same place."),
            InfoNote("Apply Style to All Texts", "All texts in the project will look like this one, their content stays."),
            InfoNote("Changed Your Mind?", "Undo with ⌘Z.")
        ], key: "opensElsewhere") {
            if card.layout.slotCount > 1, card.layout != .passport {
                Button("Repeat for Every Photo on the Card") { model.repeatCaption() }.disabled(card.slotsWithoutCaption.isEmpty)
                    .help("Puts the text in the same place on every photo that has none yet")
            }
            Button("Add Text to All Cards") { model.captionToAllCards() }.disabled(model.project.cards.count < 2)
                .help("All cards in the project get this text in the same place")
            Button("Apply Style to All Texts") { model.styleAllCaptions() }.disabled(model.project.cards.reduce(0) { $0 + $1.captions.count } < 2)
                .help("All texts in the project will look like this one, their content stays")
        }
    }
}

/// A colour to click on.
struct Swatch: View {
    let colour: TextColour, label: String, isChosen: Bool
    let choose: () -> Void
    var body: some View {
        Button(action: choose) {
            Circle().fill(Color(colour)).strokeBorder(.gray, lineWidth: 1).frame(width: 20, height: 20)
                .overlay { if isChosen { Circle().strokeBorder(.primary, lineWidth: 1.5).padding(-3) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A number with its field and slider.
struct NumberRow: View {
    let title: String
    var unit = "mm"
    let value: Binding<Double>
    let range: ClosedRange<Double>
    var body: some View {
        VStack(spacing: 4) {
            LabeledContent(title) {
                HStack(spacing: 6) {
                    TextField(title, value: value, format: .number.precision(.fractionLength(0...1))).labelsHidden().multilineTextAlignment(.trailing).frame(width: 46)
                    Text(unit).foregroundStyle(.secondary).frame(minWidth: 22, alignment: .leading)
                }
            }
            Slider(value: Binding { min(max(value.wrappedValue, range.lowerBound), range.upperBound) } set: { value.wrappedValue = $0 }, in: range).labelsHidden()
        }
    }
}

// MARK: Fonts

/// Family and cut of a font.
private struct FontRows: View {
    let font: String
    let change: (String) -> Void
    @State private var isChoosing = false

    private struct Member: Hashable { var id: String, name: String, weight: Int, isItalic: Bool }

    private static func members(_ family: String) -> [Member] {
        (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { entry in
            guard entry.count > 3, let id = entry[0] as? String, let name = entry[1] as? String, let weight = entry[2] as? Int, let traits = entry[3] as? UInt else { return nil }
            return Member(id: id, name: name, weight: weight, isItalic: NSFontTraitMask(rawValue: traits).contains(.italicFontMask))
        }
    }

    var body: some View {
        let family = NSFont(name: font, size: 12)?.familyName, members = family.map(Self.members) ?? []
        LabeledContent("Font") {
            Button { isChoosing = true } label: {
                HStack { Text(family ?? font).lineLimit(1); Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary) }
            }
            .popover(isPresented: $isChoosing, arrowEdge: .leading) {
                FontChooser(current: family) { new in
                    let now = members.first { $0.id == font }, all = Self.members(new)
                    // As close as possible to the cut in use.
                    if let best = all.min(by: { distance($0, now) < distance($1, now) }) { change(best.id) }
                }
            }
        }
        if members.count > 1 {
            Picker("Typeface", selection: Binding(get: { font }, set: { change($0) })) { ForEach(members, id: \.id) { Text($0.name).tag($0.id) } }
        }
    }

    private func distance(_ member: Member, _ now: Member?) -> Int { abs(member.weight - (now?.weight ?? 5)) + (member.isItalic == (now?.isItalic ?? false) ? 0 : 20) }
}

/// All installed fonts, each written in itself.
private struct FontChooser: View {
    let current: String?
    let choose: (String) -> Void
    @State private var search = ""
    @FocusState private var isSearching: Bool

    private static let families: [(name: String, isReadable: Bool)] = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.map { name in
        let font = NSFont(name: name, size: 12) ?? NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: 12)
        // Fonts of signs, or without Latin letters, could not write their own name.
        let isReadable = font.map { !$0.fontDescriptor.symbolicTraits.contains(NSFontDescriptor.SymbolicTraits(rawValue: 15 << 28)) && $0.coveredCharacterSet.isSuperset(of: CharacterSet(charactersIn: "aegR")) } ?? false
        return (name, isReadable)
    }

    var body: some View {
        let shown = search.isEmpty ? Self.families : Self.families.filter { $0.name.localizedCaseInsensitiveContains(search) }
        VStack(spacing: 0) {
            TextField("Search fonts", text: $search, prompt: Text("Search fonts")).textFieldStyle(.roundedBorder).multilineTextAlignment(.leading).labelsHidden().focused($isSearching).padding(10)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown, id: \.name) { family in
                            Button { choose(family.name) } label: {
                                HStack {
                                    Text(family.name).font(family.isReadable ? .custom(family.name, fixedSize: 16) : .body).lineLimit(1)
                                    Spacer()
                                    if family.name == current { Image(systemName: "checkmark").foregroundStyle(.secondary) }
                                }
                                .frame(height: 28).padding(.horizontal, 12)
                                .background(.primary.opacity(family.name == current ? 0.1 : 0))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain).accessibilityLabel(family.name).id(family.name)
                        }
                    }
                }
                .onAppear { if let current { scroll.scrollTo(current, anchor: .center) } }
            }
            if shown.isEmpty { Text("No fonts found").foregroundStyle(.secondary).padding(20) }
        }
        .frame(width: 280, height: 380)
        .onAppear { isSearching = true }
    }
}

// MARK: Writing

/// A field for several lines. The project remembers every step, so the field keeps no history of its own: Cmd+Z would
/// otherwise go through two of them.
struct CaptionField: NSViewRepresentable {
    @Binding var text: String
    @Binding var wantsFocus: Bool
    private static weak var current: NSTextView?

    /// At the insertion point of the field on the screen.
    static func insert(_ placeholder: String) {
        guard let view = current else { return }
        view.insertText(placeholder, replacementRange: view.selectedRange())
        view.window?.makeFirstResponder(view)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView(), view = scroll.documentView as! NSTextView
        view.delegate = context.coordinator
        view.allowsUndo = false; view.isRichText = false; view.font = .systemFont(ofSize: 13)
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false; view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false; view.isContinuousSpellCheckingEnabled = false
        view.insertionPointColor = .labelColor
        view.drawsBackground = false; view.textContainerInset = NSSize(width: 0, height: 4)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.borderType = .noBorder
        view.string = text
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        view.setAccessibilityLabel("Text")
        Self.current = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.field = self
        guard let view = scroll.documentView as? NSTextView else { return }
        Self.current = view
        if view.string != text, !view.hasMarkedText() { view.string = text }
        if wantsFocus { Task { view.window?.makeFirstResponder(view); wantsFocus = false } }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var field: CaptionField
        init(_ field: CaptionField) { self.field = field }
        func textDidChange(_ notification: Notification) { if let view = notification.object as? NSTextView { field.text = view.string } }
        /// Esc leaves the field.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            view.window?.makeFirstResponder(nil)
            return true
        }
    }
}

// MARK: Styles and names

struct SavedStyle: Codable, Identifiable {
    var id = UUID()
    var name: String
    var style: CaptionStyle

    private static func read<Value: Decodable>(_ key: String) -> Value? { UserDefaults.own.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } }
    static var all: [SavedStyle] {
        get { read("captionStyles") ?? [] }
        set { UserDefaults.own.set(try? JSONEncoder().encode(newValue), forKey: "captionStyles") }
    }
    /// What the next new caption starts with.
    static var last: CaptionStyle {
        get { read("captionStyle") ?? .standard }
        set { UserDefaults.own.set(try? JSONEncoder().encode(newValue), forKey: "captionStyle") }
    }
}

extension Color {
    init(_ colour: TextColour) { self.init(.sRGB, red: colour.red, green: colour.green, blue: colour.blue) }
}

extension TextColour {
    /// The nearest colour in sRGB, in the 256 steps that are printed.
    init?(_ colour: Color) {
        guard let found = NSColor(colour).usingColorSpace(.sRGB) else { return nil }
        func step(_ value: CGFloat) -> Double { (Double(min(max(value, 0), 1)) * 255.0).rounded() / 255.0 }
        self.init(red: step(found.redComponent), green: step(found.greenComponent), blue: step(found.blueComponent))
    }
}

extension SelphyCore.TextAlignment {
    var label: String { switch self { case .left: "Left"; case .center: "Center"; case .right: "Right" } }
    var symbol: String { switch self { case .left: "text.alignleft"; case .center: "text.aligncenter"; case .right: "text.alignright" } }
}

private extension Caption.Placeholder {
    var label: String { switch self { case .date: "Date"; case .place: "Place"; case .name: "File Name" } }
    var help: String {
        switch self {
        case .date: "Date taken of the photo next to the text"
        case .place: "Place of the photo next to the text, if it is stored in the photo"
        case .name: "File name of the photo next to the text, without extension"
        }
    }
}

private extension CaptionIssue {
    var label: String {
        switch self {
        case .fontMissing: "This font is not installed. A substitute will be printed."
        case .noDate: "This photo has no date taken. The spot stays empty."
        case .noPlace: "This photo has no place. The spot stays empty."
        case .small: "Very small, hard to read in print."
        case .thin: "Very thin font, lines may disappear in print."
        case .unseen: "The text barely stands out from the background."
        case .offPaper: "The text runs off the card."
        case .nearEdge: "Very close to the edge. The paper shifts by up to about 1 mm, so the text could be cut off."
        case .nearCut: "The card will be cut here."
        }
    }
}
