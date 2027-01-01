import SelphyCore
import SwiftUI

/// A photo on its way to a slot: from the filmstrip, the column of cards, or another slot.
struct SlotItem: Equatable {
    var photo: UUID
    var card: UUID?
    var slot: Int?
}

/// Dragging inside the window, done by the app itself: everything happens in the coordinates of the workspace.
struct PhotoDrag: Equatable {
    var item: SlotItem
    var place: CGPoint
    nonisolated static let space = "workspace"
}

extension View {
    /// Lets a photo be dragged onto a slot of the active card.
    @ViewBuilder func draggable(to model: ProjectModel, _ item: SlotItem?) -> some View {
        if let item {
            simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(PhotoDrag.space))
                .onChanged { model.drag = PhotoDrag(item: item, place: $0.location) }
                .onEnded { model.drag = PhotoDrag(item: item, place: $0.location); model.finishDrag() })
        } else { self }
    }
}

/// The small picture below the pointer.
struct DraggedPicture: View {
    let model: ProjectModel
    var body: some View {
        if let drag = model.drag, let photo = model.photo(drag.item.photo) {
            PhotoPicture(model: model, photo: photo)
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
                .opacity(model.dropTarget == nil ? 0.7 : 0.95)
                .position(drag.place)
                .allowsHitTesting(false)
        }
    }
}
