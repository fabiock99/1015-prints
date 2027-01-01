import SelphyCore
import SwiftUI

/// All photos in one row, below every tab but „Bilder“.
struct Filmstrip: View {
    let model: ProjectModel
    let height: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Photos in Project").font(.caption.weight(.semibold)).padding(.leading, 15).padding(.top, 7)
            strip
        }
        .onNeutralGrey().fixedSize(horizontal: false, vertical: true)
    }

    private var strip: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(model.visiblePhotos) { photo in
                        PhotoPicture(model: model, photo: photo)
                            .frame(height: height)
                            .clipShape(.rect(cornerRadius: 4))
                            .overlay(alignment: .topTrailing) { StateBadge(model: model, photo: photo).padding(3) }
                            .overlay(alignment: .topLeading) { if model.missing.contains(photo.id) { MissingBadge().scaleEffect(0.8).padding(1) } }
                            .padding(3)
                            .overlay { if model.selection.contains(photo.id) { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(photo.id == model.project.selected ? 1 : 0.5), lineWidth: 2) } }
                            .contentShape(.rect)
                            .gesture(ChooseGesture(model: model, id: photo.id, isFilmstrip: true))
                            .draggable(to: model, SlotItem(photo: photo.id))
                            .contextMenu { Button("Remove from Project") { model.remove([photo.id]) } }
                            .help(photo.name)
                            .id(photo.id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: height + 18)
            .onChange(of: model.project.selected) { _, id in if let id { withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(id) } } }
        }
    }
}

/// A click chooses, with Cmd adds, with Shift takes everything in between.
struct ChooseGesture: Gesture {
    let model: ProjectModel
    let id: UUID
    var isFilmstrip = false
    var body: some Gesture {
        TapGesture().modifiers(.shift).onEnded { model.choose(id, through: true) }
            .exclusively(before: TapGesture().modifiers(.command).onEnded { model.choose(id, adding: true) })
            .exclusively(before: TapGesture().onEnded { if isFilmstrip { model.chooseInFilmstrip(id) } else { model.choose(id) } })
    }
}
