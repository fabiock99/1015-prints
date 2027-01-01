import AppKit
import Observation
import SelphyCore
import SwiftUI

/// Saves cards as pictures, one after the other. Has nothing to do with printing and is never needed for it.
@Observable
final class PictureExport {
    private(set) var done = 0
    private(set) var total = 0
    /// The pictures of the last time, to be shown in the Finder.
    private(set) var saved: [URL] = []
    private(set) var failure: String?
    @ObservationIgnored private var work: Task<Void, Never>?
    var isRunning: Bool { total > 0 }

    func start(_ cards: [(card: Card, name: String)], photos: [Photo], size: PictureFile.Size, format: PictureFile.Format, in folder: URL) {
        guard !isRunning, !cards.isEmpty else { return }
        done = 0; total = cards.count; saved = []; failure = nil
        let photos = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        work = Task {
            for (card, name) in cards where !Task.isCancelled {
                do {
                    saved.append(try await Task.detached(priority: .userInitiated) {
                        let data = try PictureFile.data(of: card, size: size, as: format) { id in
                            guard let photo = photos[id], let url = PhotoLocator.url(of: photo) else { throw CocoaError(.fileNoSuchFile) }
                            return .init(url: url, photo: photo)
                        }
                        return try PictureFile.save(data, named: name, as: format, in: folder)
                    }.value)
                } catch { failure = "“\(name)” could not be saved. \(error is ImagingError ? "A photo could not be read." : error.localizedDescription)"; break }
                done += 1
            }
            total = 0
        }
    }

    /// The picture in progress is still finished.
    func stop() { work?.cancel() }
}

struct ExportSection: View {
    let export: PictureExport
    let model: ProjectModel
    @AppStorage("exportFormat", store: .own) private var format = PictureFile.Format.jpg
    @AppStorage("exportSize", store: .own) private var size = PictureFile.Size.print

    var body: some View {
        FoldSection("Save as Image", info: info, key: "showsExport") {
            let cards = model.chosenCards.filter { card in !card.photoIDs.isEmpty && !card.photoIDs.contains(where: model.missing.contains) }
            let small = Set(cards.flatMap { $0.photosTooSmall(for: size, photo: model.photo) }).count
            Group {
                Picker("Format", selection: $format) { Text("JPG").tag(PictureFile.Format.jpg); Text("PNG").tag(PictureFile.Format.png) }
                Picker("Size", selection: $size) { Text("Print Size").tag(PictureFile.Size.print); Text("Large").tag(PictureFile.Size.large) }
            }
            .pickerStyle(.segmented).disabled(export.isRunning)
            if small > 0 { Label("\(counted(small, "photo has", "photos have")) too few pixels for this size and will look softer.", systemImage: "exclamationmark.triangle").font(.callout) }
            if export.isRunning {
                HStack {
                    ProgressView(value: Double(export.done), total: Double(export.total)) { Text("\(export.done) of \(export.total) saved").monospacedDigit() }
                    Button("Stop") { export.stop() }.controlSize(.small)
                }
            } else {
                Button("Save \(counted(cards.count, "Image", "Images"))…") { save(cards) }.disabled(cards.isEmpty)
                if let failure = export.failure { Text(failure).font(.callout) }
                if !export.saved.isEmpty {
                    LabeledContent("\(counted(export.saved.count, "image", "images")) saved") { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(export.saved) }.controlSize(.small) }
                }
            }
        }
    }

    private var info: [InfoNote] {
        func size(_ size: PictureFile.Size, _ paper: String) -> String { "For prints up to \(paper) cm (\(String(size.pixels.width))×\(String(size.pixels.height)) pixels)." }
        return [InfoNote(nil, "Saves the selected cards as images, to share them or to print them elsewhere. Existing files are never replaced."),
                InfoNote("Print Size", size(.print, "10×15")), InfoNote("Large", size(.large, "20×30")),
                InfoNote("Color", "Print profiles and fine-tuning are left out. They are only right for the SELPHY.")]
    }

    private func save(_ cards: [Card]) {
        guard let folder = Self.folder() else { return }
        export.start(cards.map { ($0, name(of: $0)) }, photos: model.project.photos, size: size, format: format, in: folder)
    }

    /// "DSC_4213 Polaroid": next to the originals it is clear what is what.
    private func name(of card: Card) -> String {
        let names = card.photoIDs.compactMap(model.photo).map { ($0.name as NSString).deletingPathExtension }
        return (names.first ?? "Card") + (names.count > 1 ? " and \(names.count - 1) more" : "") + " " + card.layout.label + (size == .large ? " Large" : "")
    }

    private static func folder() -> URL? {
        #if DEBUG
        // The script for testing cannot click in the window of macOS.
        let environment = ProcessInfo.processInfo.environment
        if environment["SELPHY_DATA_DIR"] != nil, let path = environment["SELPHY_EXPORT"] { return URL(filePath: path, directoryHint: .isDirectory) }
        #endif
        return chooseFolder(prompt: "Save Here", forSaving: true)
    }
}
