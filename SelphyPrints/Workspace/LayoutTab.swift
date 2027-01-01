import SelphyCore
import SwiftUI

struct LayoutTab: View {
    @Bindable var model: ProjectModel
    @State private var showsText = false
    @AppStorage("cardColumn", store: .own) private var columnWidth = Look.column

    var body: some View {
        HStack(spacing: 0) {
            CardColumn(model: model, width: columnWidth)
            ResizeHandle(size: $columnWidth, usual: Look.column, range: 96...340, axis: .horizontal).zIndex(1)
            CardStage(model: model, isEditable: true)
            SideColumn {
                Section {
                    Picker("Settings", selection: Binding { showsText } set: { showsText = $0; if !$0 { model.captionID = nil } }) {
                        Text("Arrangement").tag(false)
                        Text("Text").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                if let card = model.activeCard { if showsText { CaptionPane(model: model, card: card) } else { settings(card) } }
            }
        }
        // A click on a text shows its settings.
        .onChange(of: model.captionID, initial: true) { _, id in if id != nil { showsText = true } }
    }

    @ViewBuilder private func settings(_ card: Card) -> some View {
        FoldSection("Layout", value: card.layout.label, info: [
            InfoNote(nil, "How the photos lie on the sheet." + (model.cardSelection.count > 1 ? " Applies to the \(model.cardSelection.count) selected cards." : "")),
            InfoNote("Several Photos", "Layouts with several photos are added as a new card, the single photo stays."),
            InfoNote("Filling Frames", "Drag photos into the frames, or click an empty one.")
        ], key: "opensLayouts", startsOpen: true) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
                ForEach(LayoutKind.allCases, id: \.self) { kind in
                    Button { model.arrange(as: kind) } label: { LayoutTile(kind: kind, orientation: kind.orientation ?? card.orientation, isChosen: card.layout == kind) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, -6)
        }
        background(card)
        if card.layout == .passport {
            Section { Label("For ID cards and passports, German authorities only accept digital photos.", systemImage: "info.circle").font(.callout) }
        }
        if card.layout == .design, let photo = card.photoIDs.first.flatMap(model.photo), !photo.fitsPostcard {
            Section { Label(card.fit == .whole ? "Your design is not exactly 100 × 148 mm in proportion. Strips of \(photo.stripes) mm remain on two sides. “Fill Card” removes them." : "\(photo.cutOff) mm are cut off on each of two sides, but there are no strips.", systemImage: "info.circle").font(.callout) }
        }
        if card.layout == .shuffle { ShuffleSection(model: model, card: card) }
        FoldSection(card.layout.orientation == nil ? "Orientation & Fit" : "Fit", value: shape(card), info: [
            InfoNote(nil, "Photos are never stretched. They are either cropped or shown whole."),
            card.layout == .design ? InfoNote("Show All, Fill Card", "All of your design with narrow strips if it is not exactly postcard size, or no strips and a little cut off.")
                : InfoNote("Fill or Whole", "Fills the frame and crops what is left over, or shows all of the photo with space around it. Double-click a photo to move the crop.")
        ], key: "opensFit") {
            if card.layout.orientation == nil {
                Picker("Card", selection: card.layout == .shuffle ? Binding { card.orientation } set: { model.reshuffle("Portrait or landscape", orientation: $0) } : value(card.orientation, "Portrait or landscape") { $0.orientation = $1 }) {
                    Text("Portrait").tag(CardOrientation.portrait)
                    Text("Landscape").tag(CardOrientation.landscape)
                }
                .pickerStyle(.segmented)
            }
            if card.layout == .design {
                Picker("Design", selection: value(card.fit, "Fit design") { $0.fit = $1 }) {
                    Text("Show All").tag(FitMode.whole)
                    Text("Fill Card").tag(FitMode.fill)
                }
                .pickerStyle(.segmented)
            } else {
                Picker("Photo", selection: value(card.fit, "Fit photo") { $0.fit = $1 }) {
                    Text(card.layout == .whiteBorder ? "Exact Border" : card.layout == .shuffle ? "Fill Area" : "Fill Frame").tag(FitMode.fill)
                    Text(card.layout == .shuffle ? "Whole Photos" : "Whole Photo").tag(FitMode.whole)
                }
                .pickerStyle(.segmented)
            }
        }
        if card.layout.hasOuterMargin { margins(card) }
        if !card.cuts.x.isEmpty || card.layout.isGrid {
            FoldSection("Cutting", value: card.layout.isGrid && card.isCutApart ? "Cut Apart" : card.hasCutMarks && !card.cuts.x.isEmpty ? "Marks On" : "Off", info:
                (card.layout.isGrid ? [InfoNote("For Cutting Apart", "The gap between photos becomes twice as wide as the border, so every photo has the same border all around after cutting.")] : [])
                    + [InfoNote("Cut Marks", "Fine lines at the edge of the card show where to cut. They never touch a photo.")], key: "opensCutting") {
                if card.layout.isGrid {
                    Toggle("For Cutting Apart", isOn: value(card.isCutApart, "For Cutting Apart") { $0.cutApart($1) })
                }
                if !card.cuts.x.isEmpty { Toggle("Cut Marks", isOn: value(card.hasCutMarks, "Cut Marks") { $0.hasCutMarks = $1 }) }
            }
        }
        Section {
            HStack(spacing: 5) {
                Button("Apply to All Photos") { model.useForAll(card) }.disabled(model.project.photos.count < 2)
                InfoButton(title: "Apply to All Photos", notes: [InfoNote(nil, (card.isSingle ? "Arranges all single photos like this. Cards with several photos stay as they are." : "Distributes all photos of the project across cards like this. The single photos stay.") + " Undo with ⌘Z.")])
            }
        }
    }

    /// For the folded section.
    private func shape(_ card: Card) -> String {
        let fit = card.layout == .design ? (card.fit == .whole ? "Show All" : "Fill Card") : card.fit == .fill ? "Fill" : "Whole"
        return (card.layout.orientation == nil ? (card.orientation == .portrait ? "Portrait, " : "Landscape, ") : "") + fit
    }

    private static let backgrounds: [(colour: TextColour, label: String)] = [
        (.white, "White"), (TextColour(red: 245 / 255, green: 238 / 255, blue: 224 / 255), "Cream"), (TextColour(red: 128 / 255, green: 128 / 255, blue: 128 / 255), "Gray"), (.black, "Black")
    ]

    @ViewBuilder private func background(_ card: Card) -> some View {
        // White is the paper itself.
        let colour = value(card.paperColour, "Background") { $0.background = $1 == .white ? nil : $1 }
        let isHardToRead = card.captions.contains { card.issues(of: $0, facts: model.facts).contains(.unseen) }
        FoldSection("Background", value: Self.backgrounds.first { $0.colour == card.paperColour }?.label ?? "Custom", warns: isHardToRead, info: [
            InfoNote(nil, "The color wherever there is no photo: border, gaps and empty frames. White is the paper itself.")
        ] + (card.showsBackground ? [] : [InfoNote("Not Visible Right Now", "The photo fills the whole card. The background shows with a border or with “\(card.layout == .design ? "Show All" : "Whole Photo")”.")])
            + [InfoNote("Custom Color", "Click the color field. With the eyedropper you can also pick a color from a photo.")], key: "opensBackground") {
            LabeledContent("Color") {
                HStack(spacing: 8) {
                    ForEach(Self.backgrounds, id: \.label) { choice in Swatch(colour: choice.colour, label: choice.label, isChosen: card.paperColour == choice.colour) { colour.wrappedValue = choice.colour } }
                    ColorPicker("Background", selection: Binding { Color(card.paperColour) } set: { if let new = TextColour($0) { colour.wrappedValue = new } }, supportsOpacity: false).labelsHidden()
                        .help("Custom color, also picked from a photo with the eyedropper")
                }
            }
            if isHardToRead {
                Label("A text barely stands out from the background.", systemImage: "exclamationmark.triangle").font(.callout)
            }
            if model.project.cards.contains(where: { $0.background != card.background }) {
                Button("Apply Background to All Cards") { model.backgroundForAll(card.background) }.controlSize(.small)
            }
        }
    }

    @ViewBuilder private func margins(_ card: Card) -> some View {
        let limit = card.largestOuter, isApart = card.layout.isGrid && card.isCutApart
        FoldSection("Border", value: card.margins.outer == 0 ? "None" : card.margins.outer.formatted(.number.precision(.fractionLength(0...1))) + " mm", info: [
            InfoNote(nil, "The outer border is either 0 or at least 2 mm, because the paper shifts slightly in the printer."),
            InfoNote("Save as Default", "New cards then start with these borders.")
        ], key: "opensBorder") {
            NumberRow(title: "Outer Border", value: value(card.margins.outer, "Border") { $0.margins.outer = Margins.validOuter($1, upTo: $0.largestOuter) }, range: 0...max(0.5, limit))
            if card.layout != .whiteBorder, !isApart {
                NumberRow(title: card.layout.isBooth ? "Between Rows" : "Between Photos", value: value(card.margins.inner, "Gap") { card, mm in
                    card.margins.inner = (min(max(mm, 0), card.largestInner) * 2).rounded() / 2
                    card.margins.outer = min(card.margins.outer, card.largestOuter)
                }, range: 0...max(0.5, card.largestInner))
            }
            if card.margins != .preferred {
                HStack {
                    Button("Restore Default") { model.changeCards("Border") { $0.margins = .preferred; $0.margins.inner = min($0.margins.inner, $0.largestInner); $0.margins.outer = min($0.margins.outer, $0.largestOuter) } }
                    Spacer()
                    Button("Save as Default") { Margins.preferred = card.margins; model.project.margins = card.margins }
                }
                .controlSize(.small)
            }
        }
    }

    private func value<Value>(_ now: Value, _ name: String, _ change: @escaping (inout Card, Value) -> Void) -> Binding<Value> {
        Binding { now } set: { new in model.changeCards(name) { change(&$0, new) } }
    }
}

/// All cards of the project, in the order they are printed.
private struct CardColumn: View {
    let model: ProjectModel
    let width: Double

    var body: some View {
        VStack(spacing: 0) {
            Text("Cards").font(.caption.weight(.semibold)).padding(.vertical, 8)
            .help("Every card is one sheet of paper. The individual photos are below.")
            Divider()
            list
        }
        .onNeutralGrey().frame(width: width)
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.cardGroups, id: \.title) { group in
                        if let title = group.title { Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.top, title == model.cardGroups.first?.title ? 0 : 10) }
                        ForEach(group.cards) { card in
                            VStack(spacing: 5) {
                                CardView(model: model, card: card, isLarge: false).frame(width: width - 32, height: width - 32)
                                Text(card.layout.shortLabel + (card.copies > 1 ? ", \(card.copies) ×" : "")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                                .padding(8)
                                .background(.primary.opacity(model.cardSelection.contains(card.id) ? 0.12 : 0), in: .rect(cornerRadius: 8))
                                .overlay { if card.id == model.activeCardID { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.55), lineWidth: 1.5) } }
                                .contentShape(.rect)
                                .gesture(CardGesture(model: model, id: card.id))
                                .draggable(to: model, card.photoIDs.first.map { SlotItem(photo: $0) })
                                .contextMenu {
                                    Button("Duplicate") { pick(card); model.duplicateCards() }
                                    Button("Delete Card") { pick(card); model.deleteCards() }
                                }
                                .id(card.id)
                        }
                    }
                }
                .padding(8)
            }
            .onChange(of: model.activeCardID, initial: true) { _, id in if let id { withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(id) } } }
        }
    }

    private func pick(_ card: Card) { if !model.cardSelection.contains(card.id) { model.chooseCard(card.id) } }
}

private struct CardGesture: Gesture {
    let model: ProjectModel
    let id: UUID
    var body: some Gesture {
        TapGesture().modifiers(.shift).onEnded { model.chooseCard(id, through: true) }
            .exclusively(before: TapGesture().modifiers(.command).onEnded { model.chooseCard(id, adding: true) })
            .exclusively(before: TapGesture().onEnded { model.chooseCard(id) })
    }
}

/// A layout as a small drawing of the card.
private struct LayoutTile: View {
    let kind: LayoutKind
    let orientation: CardOrientation
    let isChosen: Bool

    var body: some View {
        let card = Card(layout: kind, orientation: orientation, slots: []), paper = orientation.paper
        VStack(spacing: 5) {
            Canvas { context, size in
                let scale = size.width / Double(paper.width)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                // Fields that touch need a line between them to be seen.
                for frame in card.frames { context.fill(Path(frame.scaled(scale).insetBy(dx: kind == .passport ? 0.5 : 0, dy: kind == .passport ? 0.5 : 0)), with: .color(Color(white: 0.58))) }
                if kind == .design { context.draw(Image(systemName: "star.fill").renderingMode(.template), in: CGRect(x: size.width / 2 - 8, y: size.height / 2 - 8, width: 16, height: 16)) }
            }
            .aspectRatio(Double(paper.width) / Double(paper.height), contentMode: .fit)
            .border(.quaternary)
            .frame(width: 42, height: 42)
            Text(kind.shortLabel).font(.caption2).lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(.primary.opacity(isChosen ? 0.1 : 0), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(isChosen ? 0.6 : 0), lineWidth: 1.5) }
        .contentShape(.rect)
        .help(kind.label)
    }
}

private extension Photo {
    /// Within one percent of 100 : 148, either way round.
    var fitsPostcard: Bool {
        let long = Double(max(info.pixels.width, info.pixels.height)), short = Double(min(info.pixels.width, info.pixels.height))
        return abs(long / short / 1.48 - 1) < 0.002
    }
    private var shape: Double { Double(max(info.pixels.width, info.pixels.height)) / Double(min(info.pixels.width, info.pixels.height)) }
    private static func shown(_ mm: Double) -> String { mm.formatted(.number.precision(.fractionLength(1))) }
    /// What stays free at each of two sides when all of it is shown, in millimetres.
    var stripes: String { Self.shown((shape > 1.48 ? 100 - 148 / shape : 148 - 100 * shape) / 2) }
    /// What is lost at each of two sides when the card is filled.
    var cutOff: String { Self.shown((shape > 1.48 ? 100 * shape - 148 : 148 / shape - 100) / 2) }
}
