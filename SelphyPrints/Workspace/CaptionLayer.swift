import AppKit
import SelphyCore
import SwiftUI

/// The captions of a card as something to click and drag. On the screen only.
struct CaptionLayer: View {
    let model: ProjectModel
    let card: Card
    @State private var start: CGPoint?
    @State private var guides = Guides()
    @State private var hovered: UUID?

    private struct Guides { var x: Double?, y: Double? }
    private static let space = "captions"

    var body: some View {
        GeometryReader { space in
            let scale = space.size.width / Double(card.orientation.paper.width)
            ZStack(alignment: .topLeading) {
                if let x = guides.x { Rectangle().fill(Color(white: 0.5)).frame(width: 1, height: space.size.height).offset(x: x * scale) }
                if let y = guides.y { Rectangle().fill(Color(white: 0.5)).frame(width: space.size.width, height: 1).offset(y: y * scale) }
                ForEach(card.captions) { caption in face(caption, scale: scale) }
            }
            .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
        }
        .coordinateSpace(.named(Self.space))
    }

    private func face(_ caption: Caption, scale: Double) -> some View {
        let set = card.layout(of: caption, facts: model.facts), isChosen = model.captionID == caption.id
        // Nothing to print yet: a sample shows where it will be.
        let box = (set ?? CaptionLayout(caption, text: "Text", paper: card.orientation.paper)).box
        let rect = CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale).insetBy(dx: -5, dy: -3)
        return ZStack {
            if set == nil {
                Rectangle().fill(.white.opacity(0.75))
                Text("Text").font(.system(size: max(9, min(rect.height * 0.55, 40)))).foregroundStyle(Color(white: 0.45)).fixedSize()
            }
            if isChosen || hovered == caption.id || set == nil {
                Rectangle().strokeBorder(.white.opacity(0.9), lineWidth: 1)
                Rectangle().strokeBorder(.black.opacity(isChosen ? 1 : 0.55), style: StrokeStyle(lineWidth: isChosen ? 1.5 : 1, dash: [4, 3]))
            }
        }
        .contentShape(.rect)
        .onHover { hovered = $0 ? caption.id : (hovered == caption.id ? nil : hovered) }
        .onTapGesture(count: 2) { model.captionID = caption.id; model.wantsToWrite = true }
        .simultaneousGesture(TapGesture().onEnded { model.captionID = caption.id })
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space)).onChanged { drag in
            let from = start ?? CGPoint(x: caption.x, y: caption.y)
            start = from; model.captionID = caption.id
            move(caption, box: box, from: from, by: drag.translation, scale: scale)
        }.onEnded { _ in start = nil; guides = Guides() })
        .contextMenu {
            Button("Edit Text") { model.captionID = caption.id; model.wantsToWrite = true }
            Button("Delete Text") { model.captionID = caption.id; model.removeCaption() }
        }
        .frame(width: rect.width, height: rect.height)
        .offset(x: rect.minX, y: rect.minY)
    }

    /// Catches on the middle of the card and of the photos, on their edges and in the middle of the white around them. Not with Cmd.
    private func move(_ caption: Caption, box: CGRect, from: CGPoint, by way: CGSize, scale: Double) {
        let paper = card.orientation.paper, width = Double(paper.width), height = Double(paper.height), reach = 6 / scale
        var x = from.x * width + way.width / scale, y = from.y * height + way.height / scale
        guides = Guides()
        if !NSEvent.modifierFlags.contains(.command) {
            let columns: [Double] = switch caption.style.alignment {
            case .left: card.frames.map { Double($0.x) }
            case .right: card.frames.map { Double($0.maxX) }
            case .center: card.frames.map { Double($0.x + $0.maxX) / 2 } + [width / 2]
            }
            let whites = card.frames.indices.map { card.placeForCaption(at: $0) }.filter { !$0.isOnPhoto }.map { $0.y * height }
            let top = Double(card.frames.map(\.y).min() ?? 0) / 2, bottom = (Double(card.frames.map(\.maxY).max() ?? paper.height) + height) / 2
            let rows = whites + card.frames.map { Double($0.y + $0.maxY) / 2 } + [height / 2] + (top > 0 ? [top] : []) + (bottom < height ? [bottom] : [])
            func nearest(_ all: [Double], _ value: Double) -> Double? { all.min { abs($0 - value) < abs($1 - value) }.flatMap { abs($0 - value) < reach ? $0 : nil } }
            if let caught = nearest(columns, x) { x = caught; guides.x = caught }
            if let caught = nearest(rows, y) { y = caught; guides.y = caught }
        }
        model.moveCaption(x: min(max(x / width, 0), 1), y: min(max(y / height, 0), 1))
    }
}
