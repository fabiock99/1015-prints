import SelphyCore
import SwiftUI

/// Moves and enlarges a photo in its frame. What is cut off stays visible, darkened.
struct CropEditor: View {
    let model: ProjectModel
    let card: Card
    let slot: Int
    let done: () -> Void
    @State private var start: Crop?
    @State private var startZoom: Double?

    var body: some View {
        GeometryReader { space in
            let scale = space.size.width / Double(card.orientation.paper.width), frame = card.frames[slot]
            if let id = card.slots[slot].photoID, let photo = model.photo(id)?.seen(in: card.slots[slot]), let picture = model.sharpest(id) {
                let crop = card.crop(of: slot, photo: photo)
                let place = CropGeometry.place(photo: photo.info.pixels, in: frame, crop: crop, fit: .fill)
                let whole = place.wholePhoto(photo.info.pixels, scale: scale), seen = frame.scaled(scale)
                ZStack(alignment: .topLeading) {
                    // The rest of the card steps back.
                    Color.black.opacity(0.55).frame(width: space.size.width, height: space.size.height)
                    SlotPicture(picture: picture, size: whole.size, isTurned: card.slots[slot].isTurned).opacity(0.4)
                        .offset(x: whole.minX, y: whole.minY)
                    SlotPicture(picture: picture, size: whole.size, isTurned: card.slots[slot].isTurned)
                        .offset(x: whole.minX - seen.minX, y: whole.minY - seen.minY)
                        .frame(width: seen.width, height: seen.height, alignment: .topLeading).clipped()
                        .overlay { Thirds() }
                        .border(.white, width: 1.5)
                        .offset(x: seen.minX, y: seen.minY)
                }
                // A little beyond the card, but never over the controls or the columns beside it.
                .contentShape(Rectangle().inset(by: -12))
                .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
                    let from = start ?? crop
                    start = from
                    set(Crop(zoom: from.zoom, centerX: from.centerX - drag.translation.width / whole.width, centerY: from.centerY - drag.translation.height / whole.height), photo: photo)
                }.onEnded { _ in start = nil })
                .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                    let from = startZoom ?? crop.zoom
                    startZoom = from
                    set(Crop(zoom: from * pinch.magnification, centerX: crop.centerX, centerY: crop.centerY), photo: photo)
                }.onEnded { _ in startZoom = nil })
                .simultaneousGesture(TapGesture(count: 2).onEnded(done))
            }
        }
    }

    private func set(_ crop: Crop, photo: Photo) {
        model.change("Crop") { $0.setCrop(crop.kept(inside: photo.info.pixels, frame: card.frames[slot]), card: card.id, slot: slot) }
    }
}

/// A photo as it lies in its slot, turned or not. `size`: as it is seen.
private struct SlotPicture: View {
    let picture: CGImage, size: CGSize, isTurned: Bool
    var body: some View {
        Image(decorative: picture, scale: 1).resizable().interpolation(.high)
            .frame(width: isTurned ? size.height : size.width, height: isTurned ? size.width : size.height)
            .rotationEffect(.degrees(isTurned ? 90 : 0))
            .frame(width: size.width, height: size.height)
    }
}

private struct Thirds: View {
    var body: some View {
        GeometryReader { space in
            Path { path in
                for part in [1.0 / 3, 2.0 / 3] {
                    path.move(to: CGPoint(x: space.size.width * part, y: 0)); path.addLine(to: CGPoint(x: space.size.width * part, y: space.size.height))
                    path.move(to: CGPoint(x: 0, y: space.size.height * part)); path.addLine(to: CGPoint(x: space.size.width, y: space.size.height * part))
                }
            }
            .stroke(.white.opacity(0.4), lineWidth: 0.7)
        }
        .allowsHitTesting(false)
    }
}

/// Below the card while cropping.
struct CropControls: View {
    let model: ProjectModel
    let card: Card
    let slot: Int
    let done: () -> Void

    var body: some View {
        if card.slots.indices.contains(slot), let id = card.slots[slot].photoID, let photo = model.photo(id)?.seen(in: card.slots[slot]) {
            let crop = card.crop(of: slot, photo: photo)
            HStack(spacing: 12) {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: Binding { crop.zoom } set: { zoom in
                    model.change("Crop") { $0.setCrop(Crop(zoom: zoom, centerX: crop.centerX, centerY: crop.centerY).kept(inside: photo.info.pixels, frame: card.frames[slot]), card: card.id, slot: slot) }
                }, in: 1...Crop.largestZoom).frame(width: 220)
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                Button("Automatic") { model.change("Reset crop") { $0.setCrop(nil, card: card.id, slot: slot) } }.disabled(card.slots[slot].crop == nil)
                    .help("Back to the automatic crop, which keeps faces in the picture")
                Button("Done", action: done).keyboardShortcut(.defaultAction)
                Button("", action: done).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0).accessibilityHidden(true)
            }
        }
    }
}

extension Card {
    /// The crop in use, chosen by hand or by the app.
    func crop(of slot: Int, photo: Photo) -> Crop {
        slots[slot].crop ?? AutoCrop.crop(photo: photo.info.pixels, faces: photo.faces ?? [], frame: frames[slot])
    }
}

extension Crop {
    /// Never past the edge of the photo, so that dragging back answers at once.
    func kept(inside photo: PixelSize, frame: PixelRect) -> Crop {
        let zoom = min(max(1, zoom), Self.largestZoom)
        let scale = max(Double(frame.width) / Double(photo.width), Double(frame.height) / Double(photo.height)) * zoom
        let halfX = min(0.5, Double(frame.width) / scale / Double(photo.width) / 2), halfY = min(0.5, Double(frame.height) / scale / Double(photo.height) / 2)
        return Crop(zoom: zoom, centerX: min(max(centerX, halfX), 1 - halfX), centerY: min(max(centerY, halfY), 1 - halfY))
    }
}
