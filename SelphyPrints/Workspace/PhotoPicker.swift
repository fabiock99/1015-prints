import SelphyCore
import SwiftUI

/// All photos of the project, to choose one for a slot. Goes on to the next empty slot by itself.
struct PhotoPicker: View {
    let model: ProjectModel
    let card: Card
    @Binding var slot: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Photo for frame \((slot ?? 0) + 1) of \(card.slots.count)").font(.headline)
                Spacer()
                Button("Done") { slot = nil }.controlSize(.small)
            }
            .padding(12)
            Divider()
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 8), count: 4), spacing: 8) {
                    ForEach(model.project.photos) { photo in
                        Button { choose(photo.id) } label: { cell(photo) }.buttonStyle(.plain).help(photo.name)
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 384, height: 400)
    }

    private func cell(_ photo: Photo) -> some View {
        let uses = card.slots.count { $0.photoID == photo.id }, isHere = slot.map { card.slots.indices.contains($0) && card.slots[$0].photoID == photo.id } ?? false
        return PhotoPicture(model: model, photo: photo)
            .frame(width: 76, height: 76)
            .padding(4)
            .background(.primary.opacity(uses > 0 ? 0.1 : 0), in: .rect(cornerRadius: 8))
            .overlay { if isHere { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.7), lineWidth: 2) } }
            .overlay(alignment: .topTrailing) {
                if uses > 0 {
                    Text(uses > 1 ? "\(uses) ×" : "on card").font(.caption2.weight(.medium)).foregroundStyle(.black)
                        .padding(.horizontal, 5).padding(.vertical, 2).background(.white, in: .capsule).padding(3)
                }
            }
            .contentShape(.rect)
    }

    private func choose(_ photo: UUID) {
        guard let now = slot else { return }
        model.fill(card: card.id, slot: now, with: photo)
        // An empty slot was being filled: on to the next. Closed when the card is full.
        slot = model.project.cards.first { $0.id == card.id }?.emptySlot(after: now)
    }
}
