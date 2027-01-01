import SelphyCore
import SwiftUI

struct PhotosTab: View {
    @Bindable var model: ProjectModel
    @AppStorage(Look.tileKey) private var tile = Look.tile
    @AppStorage("photosAsList", store: .own) private var isList = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Picker("Show", selection: $model.showsOnlyOpen) {
                    Text("All").tag(false)
                    Text("Not printed yet").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if !model.missing.isEmpty {
                    Label("\(counted(model.missing.count, "file is missing", "files are missing"))", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                    Button("Locate Folder…") { if let folder = chooseFolder(prompt: "Search Here") { model.search(folder) } }
                }
                Spacer()
                Text(model.selection.count > 1 ? "\(model.selection.count) selected" : "").foregroundStyle(.secondary)
                Button("Remove", systemImage: "trash") { model.removeChosen() }
                    .buttonStyle(SideButtonStyle()).keyboardShortcut(.delete, modifiers: []).disabled(model.selection.isEmpty)
                    .help("Removes the selected photos from the project. The files stay where they are. (Delete key)")
                if !isList {
                    Image(systemName: "photo").imageScale(.small).foregroundStyle(.secondary)
                    Slider(value: $tile, in: 120...360).frame(width: 120).controlSize(.small).help("Photo size")
                    Image(systemName: "photo").imageScale(.large).foregroundStyle(.secondary)
                }
                ListSwitch(isList: $isList)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            ScrollViewReader { scroll in
            ScrollView {
                if isList {
                    LazyVStack(spacing: 0) { ForEach(model.visiblePhotos) { PhotoRow(model: model, photo: $0); Divider().padding(.leading, 76) } }.padding(.horizontal, 10).padding(.vertical, 6)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tile, maximum: tile * 1.5), spacing: 18)], spacing: 22) {
                        ForEach(model.visiblePhotos) { PhotoCell(model: model, photo: $0, side: tile) }
                    }
                    .padding(22)
                }
            }
            // The arrow keys may lead out of sight.
            .onChange(of: model.project.selected, initial: true) { _, id in if let id { scroll.scrollTo(id) } }
            }
            .overlay { if model.visiblePhotos.isEmpty { ContentUnavailableView("Everything Printed", systemImage: "printer.fill", description: Text("There are no unprinted photos left in this project.")) } }
            .onNeutralGrey()
        }
    }
}

/// The same photo as one line, as in the Finder's list.
private struct PhotoRow: View {
    @Environment(AppModel.self) private var app
    let model: ProjectModel
    let photo: Photo

    var body: some View {
        let isMissing = model.missing.contains(photo.id), state = app.state(of: photo, in: model.project)
        HStack(spacing: 14) {
            PhotoPicture(model: model, photo: photo).frame(width: 52, height: 46)
            Text(photo.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(photo.info.pixels.width) × \(photo.info.pixels.height)".replacingOccurrences(of: ".", with: "")).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).frame(width: 110, alignment: .leading)
            Text(photo.info.colour.label ?? "").foregroundStyle(.secondary).lineLimit(1).frame(width: 150, alignment: .leading).help(photo.info.colour.explanation)
            Group {
                if isMissing { Label("File missing", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor) }
                else if let state { Label(state.label, systemImage: state.symbol) }
                else if let other = model.printedElsewhere[photo.path] { Text("Printed in “\(other)”") }
                else { Text("Not printed") }
            }
            .foregroundStyle(.secondary).lineLimit(1).frame(width: 210, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.primary.opacity(model.selection.contains(photo.id) ? 0.12 : 0), in: .rect(cornerRadius: 8))
        .modifier(PhotoActions(model: model, photo: photo))
    }
}

/// What a click, a double click and a right click do, on a tile as well as in the list.
private struct PhotoActions: ViewModifier {
    let model: ProjectModel
    let photo: Photo

    func body(content: Content) -> some View {
        let isMissing = model.missing.contains(photo.id), isChosen = model.selection.contains(photo.id)
        content
        .contentShape(.rect)
        .gesture(TapGesture(count: 2).onEnded { model.choose(photo.id); model.project.tab = .layout })
        .simultaneousGesture(ChooseGesture(model: model, id: photo.id))
        .contextMenu {
            Button("Show in Finder") { if let url = model.urls[photo.id] { NSWorkspace.shared.activateFileViewerSelecting([url]) } }.disabled(isMissing)
            Divider()
            if isMissing { Button("Locate…") { if let url = choosePhotos()?.first { model.replace(photo.id, with: url) } } }
            if model.project.printCount(of: photo.id) > 0 {
                Button("Mark as Not Printed") { if !isChosen { model.choose(photo.id) }; model.markPrinted(false) }
            } else {
                Button("Mark as Printed") { if !isChosen { model.choose(photo.id) }; model.markPrinted(true) }
            }
            Button("Remove from Project") { if !isChosen { model.choose(photo.id) }; model.removeChosen() }
        }
    }
}

private struct PhotoCell: View {
    let model: ProjectModel
    let photo: Photo
    let side: Double
    @State private var isHovered = false

    var body: some View {
        let isMissing = model.missing.contains(photo.id), isChosen = model.selection.contains(photo.id)
        VStack(spacing: 8) {
            PhotoPicture(model: model, photo: photo)
                .overlay(alignment: .topTrailing) { StateBadge(model: model, photo: photo, isLarge: true).padding(6) }
                .overlay { if isMissing { missing } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(height: side)
            VStack(spacing: 2) {
                Text(photo.name).font(.callout).lineLimit(1).truncationMode(.middle)
                Text([photo.info.colour.label, model.printedElsewhere[photo.path].map { "printed in “\($0)”" }].compactMap(\.self).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(photo.info.colour.explanation)
            }
        }
        .padding(10)
        .background(.primary.opacity(isChosen ? 0.12 : 0), in: .rect(cornerRadius: 10))
        .overlay { if photo.id == model.project.selected { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.55), lineWidth: 1.5) } }
        .modifier(PhotoActions(model: model, photo: photo))
        // Above the gestures of the picture: a click here must not choose it.
        .overlay(alignment: .topLeading) {
            if isHovered || photo.id == model.project.selected {
                Button("Remove from Project", systemImage: "xmark") { model.remove([photo.id]) }
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.caption.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(.black.opacity(0.65), in: .circle).contentShape(.circle)
                    .padding(5).help("Remove from project. The file stays where it is.")
            }
        }
        .onHover { isHovered = $0 }
    }

    private var missing: some View {
        VStack(spacing: 6) {
            Label("File missing", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.caption.weight(.medium))
            Button("Locate…") {
                if let url = choosePhotos()?.first { model.replace(photo.id, with: url) }
            }
            .controlSize(.small)
        }
        .fixedSize()
        .padding(8).background(.regularMaterial, in: .rect(cornerRadius: 10))
    }
}
