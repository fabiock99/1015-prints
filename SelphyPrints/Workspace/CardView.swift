import SelphyCore
import SwiftUI

/// A card as it will lie on the table. Drawn at once from the small pictures, then replaced by exact dots, the same
/// that get printed. Without print profile: corrected numbers look wrong on a screen, only the colour tab can show them.
struct CardView: View {
    let model: ProjectModel
    let card: Card
    /// For small cards in a list the drawing is enough: a hundred full sheets would fill the memory.
    var isLarge = true
    @State private var exact: (key: Key, image: CGImage)?

    var body: some View {
        let paper = card.orientation.paper, card = card.withoutCutMarks, key = Key(card: card, sources: card.photoIDs.map { id in model.urls[id].flatMap { url in model.photo(id).map { photo in var source = SheetRenderer.Source(url: url, photo: photo); source.setting = .plain; return source } } })
        ZStack {
            Color(card.paperColour)
            if isLarge, let exact, exact.key == key {
                Image(decorative: exact.image, scale: 1).resizable().interpolation(.high)
            } else {
                CardDraft(model: model, card: card)
            }
            // On top: switching them on or off changes nothing but these lines.
            CutMarkLayer(card: self.card)
        }
        .aspectRatio(Double(paper.width) / Double(paper.height), contentMode: .fit)
        .shadow(color: .black.opacity(0.35), radius: isLarge ? 12 : 5, y: isLarge ? 5 : 2)
        .task(id: key) {
            guard isLarge, !key.sources.isEmpty, key.sources.allSatisfy({ $0 != nil }) else { exact = nil; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let known = Dictionary(uniqueKeysWithValues: zip(card.photoIDs, key.sources.compactMap(\.self)))
            let image = await Task.detached(priority: .userInitiated) {
                try? SheetRenderer.paper(key.card) { id in
                    guard let source = known[id] else { throw ImagingError.unreadable }
                    return source
                }.cgImage()
            }.value
            if let image, !Task.isCancelled { exact = (key, image) }
        }
    }

    nonisolated private struct Key: Equatable, Sendable {
        var card: Card, sources: [SheetRenderer.Source?]
    }
}

/// The card drawn from the small pictures, with the same geometry as the print.
struct CardDraft: View {
    let model: ProjectModel
    let card: Card

    var body: some View {
        Canvas { context, size in
            let scale = size.width / Double(card.orientation.paper.width)
            for (slot, frame) in zip(card.slots, card.frames) {
                guard let id = slot.photoID, let photo = model.photo(id)?.seen(in: slot), let picture = model.sharpest(id) else { continue }
                let place = CropGeometry.place(photo: photo.info.pixels, faces: photo.faces, in: frame, slot: slot, of: card)
                var inside = context
                inside.clip(to: Path(place.target.scaled(scale)))
                var whole = place.wholePhoto(photo.info.pixels, scale: scale)
                if slot.isTurned {
                    inside.translateBy(x: whole.midX, y: whole.midY); inside.rotate(by: .degrees(90))
                    whole = CGRect(x: -whole.height / 2, y: -whole.width / 2, width: whole.height, height: whole.width)
                }
                inside.draw(Image(decorative: picture, scale: 1).interpolation(.high), in: whole)
            }
            context.withCGContext { canvas in
                canvas.translateBy(x: 0, y: size.height); canvas.scaleBy(x: scale, y: -scale)
                for caption in card.captions { card.layout(of: caption, facts: model.facts)?.draw(in: canvas, paperHeight: card.orientation.paper.height) }
            }
        }
    }
}

/// The lines that show where to cut, in the grey that is printed.
struct CutMarkLayer: View {
    let card: Card
    var body: some View {
        Canvas { context, size in
            let scale = size.width / Double(card.orientation.paper.width), grey = Double(SheetRenderer.cutMarkGrey(on: card.paperColour)) / 255
            for mark in card.cutMarks { context.fill(Path(mark.scaled(scale)), with: .color(Color(.sRGB, white: grey))) }
        }
        .allowsHitTesting(false)
    }
}

private extension Card {
    var withoutCutMarks: Card { var card = self; card.hasCutMarks = false; return card }
}

extension PixelRect {
    func scaled(_ scale: Double) -> CGRect { CGRect(x: Double(x) * scale, y: Double(y) * scale, width: Double(width) * scale, height: Double(height) * scale) }
}

extension CropGeometry.Placement {
    /// Where the whole photo would lie on the card, the hidden parts too.
    func wholePhoto(_ photo: PixelSize, scale: Double) -> CGRect {
        let seen = target.scaled(scale), growX = seen.width / Double(source.width), growY = seen.height / Double(source.height)
        return CGRect(x: seen.minX - Double(source.x) * growX, y: seen.minY - Double(source.y) * growY, width: Double(photo.width) * growX, height: Double(photo.height) * growY)
    }
}

/// The active card, large, on neutral grey. In the layout tab its photos can be moved, swapped and cropped.
struct CardStage: View {
    let model: ProjectModel
    var isEditable = false
    @State private var cropping: CropTarget?
    /// The slot a photo is being chosen for.
    @State private var picking: Int?

    struct CropTarget: Equatable { var card: UUID, slot: Int }

    var body: some View {
        Group {
            if let card = model.activeCard {
                VStack(spacing: 18) {
                    CardView(model: model, card: card)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PhotoDrag.space)) } action: { model.stage = (card.id, $0) }
                        .overlay {
                            if isEditable {
                                if let cropping, cropping.card == card.id, card.slots.indices.contains(cropping.slot) {
                                    CropEditor(model: model, card: card, slot: cropping.slot) { self.cropping = nil }
                                } else {
                                    SlotLayer(model: model, card: card, picking: $picking) { cropping = CropTarget(card: card.id, slot: $0) }
                                    if card.layout == .shuffle { DividerLayer(model: model, card: card) }
                                    CaptionLayer(model: model, card: card)
                                }
                            }
                        }
                        .popover(isPresented: Binding { picking != nil } set: { if !$0 { picking = nil } }, attachmentAnchor: .rect(.bounds), arrowEdge: .trailing) {
                            PhotoPicker(model: model, card: card, slot: $picking)
                        }
                        .id(card.id)
                        .padding(.horizontal, 36).padding(.top, 36)
                    if isEditable, let cropping, cropping.card == card.id {
                        // Above the photo, whose hidden parts may reach down here.
                        CropControls(model: model, card: card, slot: cropping.slot) { self.cropping = nil }
                            .padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: .capsule).zIndex(2)
                    } else {
                        Text(isEditable ? hint(card) : " ").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 14)
            } else if let photo = model.selected {
                ContentUnavailableView {
                    Label("This photo is not on any card", systemImage: "rectangle.dashed")
                } actions: { Button("Create Card") { model.addCard(for: photo) } }
            } else {
                ContentUnavailableView("No Photo Selected", systemImage: "photo", description: Text("Choose a photo in the filmstrip below."))
            }
        }
        .clipped()
        .onNeutralGrey()
        .onChange(of: model.activeCardID) { cropping = nil; picking = nil }
        .onChange(of: model.activeCard?.layout) { cropping = nil; picking = nil }
        .task(id: model.activeCard?.photoIDs) { await model.sharpen(model.activeCard?.photoIDs ?? []) }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.environment["SELPHY_CROP"] != nil, let card = model.activeCard { cropping = CropTarget(card: card.id, slot: 0) } }
        .onAppear { if let slot = ProcessInfo.processInfo.environment["SELPHY_PICK"].flatMap(Int.init) { picking = slot } }
        #endif
    }

    private func hint(_ card: Card) -> String {
        if model.caption != nil { return "Drag the text, hold ⌘ to turn off snapping. Double-click to edit" }
        if card.slots.contains(where: { $0.photoID == nil }) { return "Drag a photo into an empty frame or click the plus" }
        if card.layout == .shuffle { return card.fit == .fill ? "Drag photos to swap, drag lines to resize, double-click to crop" : "Drag photos to swap them" }
        let crop = card.fit == .fill ? "Double-click to crop" : ""
        guard card.slots.count > 1 else { return crop.isEmpty ? " " : crop }
        return "Drag other photos onto a frame" + (crop.isEmpty ? "" : ". " + crop)
    }
}

/// The frames of a card as something to click, drag and drop on. On the screen only.
private struct SlotLayer: View {
    let model: ProjectModel
    let card: Card
    @Binding var picking: Int?
    let crop: (Int) -> Void
    @State private var hovered: Int?

    var body: some View {
        GeometryReader { space in
            let scale = space.size.width / Double(card.orientation.paper.width)
            ForEach(Array(zip(card.slots, card.frames).enumerated()), id: \.offset) { index, pair in
                let (slot, frame) = pair, rect = frame.scaled(scale)
                SlotFace(isEmpty: slot.photoID == nil, ink: Color(card.paperColour.readable), isTarget: model.dropTarget == index || picking == index, isHovered: hovered == index && card.slots.count > 1, isPinned: card.layout == .shuffle ? slot.isPinned : nil, pin: { model.pin(card: card.id, slot: index) }) { picking = index }
                    .contentShape(.rect)
                    .onHover { hovered = $0 ? index : (hovered == index ? nil : hovered) }
                    .onTapGesture(count: 2) { if slot.photoID != nil, card.fit == .fill { crop(index) } }
                    .simultaneousGesture(TapGesture().onEnded { if let id = slot.photoID { model.project.selected = id }; model.captionID = nil })
                    .contextMenu {
                        if !card.isSingle { Button(slot.photoID == nil ? "Choose Photo…" : "Choose Another Photo…") { picking = index } }
                        if slot.photoID != nil {
                            Button("Edit Crop") { crop(index) }.disabled(card.fit == .whole)
                            if card.layout == .shuffle { Button(slot.isPinned ? "Unpin" : "Pin When Shuffling") { model.pin(card: card.id, slot: index) } }
                            if card.emptySlot(after: index) != nil { Button("Fill Empty Frames with This Photo") { model.fillEmpty(card: card.id, from: index) } }
                            if card.slots.count > 1 { Divider(); Button("Clear Frame") { model.fill(card: card.id, slot: index, with: nil) } }
                        }
                        if card.layout == .shuffle, card.slots.count > 1 { Button("Remove Frame") { model.changeCard(card.id, "Remove Frame") { $0.removeField(index) } } }
                    }
                    .draggable(to: model, card.slots.count > 1 ? slot.photoID.map { SlotItem(photo: $0, card: card.id, slot: index) } : nil)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
    }
}

private struct SlotFace: View {
    let isEmpty: Bool
    /// Seen well on the background of the card.
    let ink: Color
    let isTarget: Bool, isHovered: Bool
    /// nil: this layout has no pins.
    var isPinned: Bool?
    var pin: () -> Void = {}
    let pick: () -> Void
    var body: some View {
        ZStack {
            if isEmpty {
                // A real button: a click anywhere in the field opens the choice of photos.
                Button(action: pick) {
                    ZStack {
                        // See-through: a caption may lie here.
                        Rectangle().fill(ink.opacity(isHovered ? 0.14 : 0.08))
                        Rectangle().strokeBorder(ink.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        Image(systemName: "plus").font(.title2.weight(.medium)).foregroundStyle(ink.opacity(isHovered ? 0.8 : 0.5))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else { Color.clear }
            Group {
                if isTarget { Rectangle().fill(.white.opacity(0.35)); Rectangle().strokeBorder(.black.opacity(0.8), lineWidth: 3) } else if isHovered { Rectangle().strokeBorder(.white.opacity(0.8), lineWidth: 2) }
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            if isHovered, !isEmpty {
                Button("Choose another photo", systemImage: "arrow.triangle.2.circlepath", action: pick).labelStyle(.iconOnly).buttonStyle(.plain)
                    .font(.callout.weight(.semibold)).foregroundStyle(.black).padding(6).background(.white, in: .circle).shadow(radius: 2).padding(6)
                    .help("Choose another photo")
            }
        }
        .overlay(alignment: .topLeading) {
            if let isPinned, !isEmpty, isPinned || isHovered {
                Button(isPinned ? "Unpin" : "Pin When Shuffling", systemImage: isPinned ? "pin.fill" : "pin", action: pin).labelStyle(.iconOnly).buttonStyle(.plain)
                    .font(.callout.weight(.semibold)).foregroundStyle(.black).padding(6).background(.white, in: .circle).shadow(radius: 2).padding(6)
                    .help(isPinned ? "Unpin" : "Keep in this place when shuffling")
            }
        }
        .help(isEmpty ? "Choose a photo, or drag one here from the filmstrip" : "")
    }
}

/// The column with settings at the right of a tab.
struct SideColumn<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 0) {
            Divider()
            Form { content }.formStyle(.grouped).buttonStyle(SideButtonStyle()).scrollContentBackground(.hidden).frame(width: 316)
        }
    }
}

/// The neutral tint of the window would make the writing on buttons look switched off.
struct SideButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var size
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(size == .small ? .callout : .body)
            .foregroundStyle(.primary)
            .padding(.horizontal, size == .small ? 9 : 11).padding(.vertical, size == .small ? 3 : 4)
            .background(.primary.opacity(configuration.isPressed ? 0.22 : 0.1), in: .capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.capsule)
    }
}
