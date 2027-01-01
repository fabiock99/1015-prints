import SelphyCore
import SwiftUI

/// How far a photo or a card is on its way to paper. Nothing: it was not sent off yet.
enum PrintState: Equatable {
    case printing, waiting, printed
    var label: String { switch self { case .printing: "Printing"; case .waiting: "In queue"; case .printed: "Printed" } }
    var symbol: String { switch self { case .printing: "arrow.down.circle.fill"; case .waiting: "hourglass"; case .printed: "printer.fill" } }
}

extension AppModel {
    private func state(in project: Project, isPrinted: Bool, _ isMeant: (Card) -> Bool) -> PrintState? {
        let mine = queue.items.filter { $0.project == project.id && isMeant($0.card) }
        if mine.contains(where: { $0.id == queue.currentID }) { return .printing }
        return !mine.isEmpty ? .waiting : isPrinted ? .printed : nil
    }
    func state(of card: Card, in project: Project) -> PrintState? { state(in: project, isPrinted: project.isPrinted(card)) { $0.id == card.id } }
    func state(of photo: Photo, in project: Project) -> PrintState? { state(in: project, isPrinted: project.printCount(of: photo.id) > 0) { $0.photoIDs.contains(photo.id) } }
}

/// The state of a photo on its picture: a printer when it is printed, an hourglass while it waits.
struct StateBadge: View {
    @Environment(AppModel.self) private var app
    let model: ProjectModel
    let photo: Photo
    /// With the word beside the symbol, where there is room.
    var isLarge = false

    var body: some View {
        if let state = app.state(of: photo, in: model.project) {
            let prints = model.project.prints.filter { $0.counts && $0.photoIDs.contains(photo.id) }, isDone = state == .printed
            HStack(spacing: 4) {
                Image(systemName: state.symbol).symbolEffect(.pulse, isActive: state == .printing)
                if isLarge { Text(state.label) }
                if isDone, prints.count > 1 { Text("\(prints.count) ×").monospacedDigit() }
            }
            .font(.caption2.weight(.medium)).foregroundStyle(isDone ? .black : .white)
            .padding(.horizontal, isLarge ? 7 : 5).padding(.vertical, 4)
            .background(isDone ? AnyShapeStyle(.white) : AnyShapeStyle(.black.opacity(0.75)), in: .capsule)
            .overlay { if !isDone { Capsule().strokeBorder(.white.opacity(0.7), lineWidth: 1) } }
            .help(isDone ? prints.last.map(explained) ?? state.label : state.label)
        }
    }

    private func explained(_ last: PrintRecord) -> String {
        (last.outcome == .byHand && last.layout == nil ? "Marked as printed by hand on " : "Printed on ") + last.date.formatted(date: .abbreviated, time: .shortened) + (last.layout.map { ", \($0.label)" } ?? "") + (last.isTest == true ? " (Test)" : "")
    }
}

/// Something is wrong with the photo: so far only that its file is missing.
struct MissingBadge: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.black)
            .padding(5).background(.yellow, in: .circle).help("File missing")
    }
}

/// The small picture of a photo in its own proportions.
struct PhotoPicture: View {
    let model: ProjectModel
    let photo: Photo

    var body: some View {
        ZStack {
            if let picture = model.pictures[photo.id] {
                Image(decorative: picture, scale: 1).resizable().interpolation(.high)
                    .opacity(model.missing.contains(photo.id) ? 0.35 : 1)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .aspectRatio(Double(photo.info.pixels.width) / Double(photo.info.pixels.height), contentMode: .fit)
    }
}
