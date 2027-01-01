import SelphyCore
import SelphyPrinting
import SwiftUI

/// The only place for anything that concerns colour. Preparing the photo (print profile) and showing the print
/// (simulation) are two separate things: the simulation always shows the real printer.
struct ColourTab: View {
    @Environment(AppModel.self) private var app
    let model: ProjectModel
    @AppStorage("simulationStrength", store: .own) private var strength = PrinterProfile.usualStrength
    @State private var findings = Findings()
    @State private var profiles = SavedProfile.all

    var body: some View {
        HStack(spacing: 0) {
            ColourStage(model: model, printer: app.printerProfile, strength: strength, findings: findings) { app.choosePrinterProfile() }
            SideColumn {
                let chosen = Set(model.chosenPhotos.map(\.setting)), own = profiles.first { chosen == [$0.setting] }
                FoldSection("Print Profile", value: own?.name ?? inUse(chosen), info: profileInfo, source: .farbenwerk, key: "showsProfiles") {
                    ForEach(PrintProfile.allCases, id: \.self) { profile in
                        let isBase = own == nil && Set(chosen.map(\.profile)) == [profile], isTuned = isBase && chosen != [PrintSetting(profile)]
                        // Always one line: the sliders below would slip away from under the mouse.
                        Button { model.setPrinting(PrintSetting(profile)) } label: { row(profile.label + (isTuned ? ", fine-tuned" : ""), isChosen: isBase) }
                            .buttonStyle(.plain).disabled(profile != .neutral && app.printerProfile == nil)
                    }
                    ForEach(profiles) { saved in
                        Button { model.setPrinting(saved.setting) } label: { row(saved.name, isChosen: own?.id == saved.id) }
                            .buttonStyle(.plain).disabled(saved.setting.profile != .neutral && app.printerProfile == nil).help("Your own, based on \(saved.setting.profile.label)")
                            .contextMenu { Button("Delete Profile", systemImage: "trash") { profiles.removeAll { $0.id == saved.id }; SavedProfile.all = profiles } }
                    }
                }
                FineTuneSection(model: model, profiles: $profiles)
                if chosen.count == 1, let setting = chosen.first, model.project.photos.count > 1 {
                    Section {
                        // A collage may mix profiles, so it has to be said when only one of its photos is meant.
                        if let card = model.activeCard, isPartOf(card) { Button("Apply to Whole Card") { model.setPrinting(setting, for: Set(card.photoIDs)) }.disabled(card.photoIDs.compactMap(model.photo).allSatisfy { $0.setting == setting }) }
                        Button("Apply to All Photos") { model.setPrinting(setting, for: Set(model.project.photos.map(\.id))) }.disabled(model.project.photos.allSatisfy { $0.setting == setting })
                    }
                }
                if let photo = model.selected { FoldSection("Color Changes", value: photo.info.colour.inShort(with: photo.setting), key: "opensChanges") { Text(photo.info.colour.whatHappens(with: photo.setting)) } }
                AnalysisSection(findings: findings, hasProfile: app.printerProfile != nil)
                PrinterMenuSection(app: app)
                if app.printerProfile == nil {
                    Section {
                        Label("The printer profile for preview and correction is missing.", systemImage: "exclamationmark.triangle")
                        Button("Choose Profile…") { app.choosePrinterProfile() }
                        FreeProfileLink()
                    }
                } else {
                    FoldSection("Match Print Preview", value: strength.formatted(.percent.precision(.fractionLength(0))), info: [
                        InfoNote(nil, "Hold a real print next to the screen and move the slider until both look alike. It only changes this preview, never the print."),
                        InfoNote("100 %", "Exactly the printer that farbenwerk measured. Beside our own test prints that looked far too strong, so the preview starts at \(PrinterProfile.usualStrength.formatted(.percent)).")
                    ], source: .farbenwerk, key: "opensStrength") {
                        VStack(spacing: 4) {
                            LabeledContent("Strength", value: strength.formatted(.percent.precision(.fractionLength(0))))
                            Slider(value: $strength, in: 0...1, step: 0.05) { Text("Strength") } minimumValueLabel: { Text("mild") } maximumValueLabel: { Text("strong") }.labelsHidden().font(.caption)
                        }
                        if strength != PrinterProfile.usualStrength { Button("Back to \(PrinterProfile.usualStrength.formatted(.percent))") { strength = PrinterProfile.usualStrength } }
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await app.readPrinterMenu()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var profileInfo: [InfoNote] {
        [InfoNote(nil, "Prepares your photo for printing. The original is not changed." + scope)]
            + PrintProfile.allCases.map { InfoNote($0.label, $0.explanation) }
            + [InfoNote("Your Own", "Saved under “Fine-Tune”. Right-click one to delete it."),
               InfoNote("Where This Comes From", "The two corrections are calculated with a color profile measured on a CP1500 by farbenwerk.")]
    }

    /// For the folded section: what holds for the chosen photos.
    private func inUse(_ chosen: Set<PrintSetting>) -> String {
        guard let setting = chosen.first else { return "" }
        return chosen.count > 1 ? "Mixed" : setting.profile.shortLabel + (setting.adjustment.isNone ? "" : ", tuned")
    }

    private func isPartOf(_ card: Card) -> Bool { !Set(card.photoIDs).isSubset(of: model.selection) }
    private var scope: String {
        if model.selection.count > 1 { return " Applies to the \(model.selection.count) selected photos." }
        guard let card = model.activeCard, isPartOf(card), let photo = model.selected else { return "" }
        return " Applies only to “\(photo.name)”."
    }

    private func row(_ title: String, isChosen: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").foregroundStyle(isChosen ? .primary : .secondary)
            Text(title).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

/// What is set at the printer. The app can read it, not change it.
private struct PrinterMenuSection: View {
    let app: AppModel

    var body: some View {
        let menu = app.printerMenu
        FoldSection("On the SELPHY", value: menu?.optimizes.map { "Optimize \($0 ? "On" : "Off")" } ?? unknown, warns: menu?.optimizes == true, info: [
            InfoNote(nil, "Read from your printer over Wi-Fi. The app cannot change it, only you can, in the menu of the SELPHY."),
            InfoNote("Image Optimize", "When it is on, the printer changes your colors on top. Set it to “Off”, so that the print matches the preview."),
            InfoNote("Finish", "The surface of the print, glossy to satin.")
        ], key: "opensPrinterMenu") {
            LabeledContent("Image Optimize") {
                switch menu?.optimizes {
                case true?: Label("On", systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon)
                case false?: Text("Off")
                case nil: Text(unknown)
                }
            }
            LabeledContent("Finish", value: menu?.finish?.label ?? unknown)
        }
    }

    private var unknown: String { app.menuRead == nil ? "Checking…" : app.printerMenu == nil ? "Not reachable" : "Unknown" }
}

private extension PrinterMenu.Finish {
    var label: String { switch self { case .glossy: "Glossy"; case .semiGloss: "Semi-gloss"; case .satin: "Satin" } }
}

/// How the card is looked at. Always visible as buttons, never in a menu.
private enum ColourLook: String, CaseIterable {
    case original, preview, both, slider
    var label: String { switch self { case .original: "Original"; case .preview: "Print Preview"; case .both: "Side by Side"; case .slider: "Before / After" } }
}

/// The card as it is, and as it will come out of the printer.
private struct ColourStage: View {
    let model: ProjectModel
    let printer: PrinterProfile?
    let strength: Double
    let findings: Findings
    let choose: () -> Void
    @AppStorage("colourLook", store: .own) private var look = ColourLook.preview
    @State private var original: Picture?
    @State private var preview: Picture?
    /// What the preview should show by now, while another one is still being made.
    @State private var waiting: Key?
    @State private var isWorking = false
    @State private var cache = PhotoCache()
    @State private var split = 0.5
    @State private var pageWidth = 1.0

    private struct Picture { var key: Key, image: CGImage }
    nonisolated private struct Key: Equatable, Sendable {
        var card: Card, sources: [UUID: SheetRenderer.Source], printer: PrinterProfile?, strength: Double
        /// Of the original: what it is measured against.
        var measure: PrinterProfile?
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $look) { ForEach(ColourLook.allCases, id: \.self) { Text($0.label).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 14)
            if let card = model.activeCard {
                content(card).padding(.horizontal, 36).padding(.vertical, 18)
                    .task(id: key(card, isOriginal: true)) { await renderOriginal(key(card, isOriginal: true)) }
                    .onChange(of: key(card, isOriginal: false), initial: true) { _, wanted in keepUp(with: wanted) }
            } else { ContentUnavailableView("No Photo Selected", systemImage: "photo") }
        }
        .onNeutralGrey()
        .task(id: model.activeCard?.photoIDs) { await model.sharpen(model.activeCard?.photoIDs ?? []) }
    }

    @ViewBuilder private func content(_ card: Card) -> some View {
        let before = original?.key == key(card, isOriginal: true) ? original?.image : nil
        // While a new one is made the last one of this card stays: no flicker when comparing profiles.
        let after = preview?.key.card == card && printer != nil ? preview?.image : nil
        if look != .original, printer == nil {
            ContentUnavailableView {
                Label("No Print Preview", systemImage: "eyedropper")
            } description: { Text("This needs the measured color profile of the printer. Without it the preview would only be a guess.") } actions: { Button("Choose Profile…", action: choose); FreeProfileLink() }
        } else {
            switch look {
            case .original: titled("Original") { page(card, before) }
            case .preview: titled("How it comes out of the printer") { page(card, after) }
            case .both:
                HStack(spacing: 28) {
                    titled("Original") { page(card, before) }
                    titled("How it comes out of the printer") { page(card, after) }
                }
            case .slider:
                titled("Original on the left, print on the right") {
                    page(card, after).overlay {
                        GeometryReader { space in
                            let x = space.size.width * split
                            page(card, before).mask(alignment: .leading) { Rectangle().frame(width: x) }
                            Rectangle().fill(.white).frame(width: 2).shadow(radius: 2).overlay {
                                Image(systemName: "arrow.left.and.right").font(.callout.weight(.semibold)).foregroundStyle(.black).padding(8).background(.white, in: .circle).shadow(radius: 2)
                            }
                            .position(x: x, y: space.size.height / 2)
                        }
                        .contentShape(.rect)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { drag in split = min(max(drag.location.x / max(1, pageWidth), 0), 1) })
                        .onGeometryChange(for: Double.self) { $0.size.width } action: { pageWidth = $0 }
                        // It lies over both pages and would keep the mouse from them.
                        .overlay { ColourProbe(findings: findings) }
                    }
                }
            }
        }
    }

    private func titled(_ title: String, @ViewBuilder _ page: () -> some View) -> some View {
        VStack(spacing: 12) { page().frame(maxWidth: .infinity, maxHeight: .infinity); Text(title).font(.callout).foregroundStyle(.secondary) }
    }

    private func page(_ card: Card, _ image: CGImage?) -> some View {
        let paper = card.orientation.paper
        return ZStack {
            Color(card.paperColour)
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) } else { CardDraft(model: model, card: card).overlay { CutMarkLayer(card: card) }.overlay { ProgressView().controlSize(.small) } }
            // The marks belong to the picture they were found in.
            if image != nil, original?.key == key(card, isOriginal: true) { MarkLayer(findings: findings) }
        }
        .aspectRatio(Double(paper.width) / Double(paper.height), contentMode: .fit)
        .overlay { ColourProbe(findings: findings) }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
    }

    private func key(_ card: Card, isOriginal: Bool) -> Key {
        let known = card.photoIDs.compactMap { id in
            model.urls[id].flatMap { url in model.photo(id).map { photo in
                var source = SheetRenderer.Source(url: url, photo: photo)
                if isOriginal { source.setting = .plain } else if model.selection.contains(id) { source.setting.adjustment = model.tuning.applied(to: source.setting.adjustment) }
                return (id, source)
            } }
        }
        return Key(card: card, sources: Dictionary(known) { a, _ in a }, printer: isOriginal ? nil : printer, strength: isOriginal ? 0 : strength, measure: isOriginal ? printer : nil)
    }

    private func isReady(_ key: Key) -> Bool { Set(key.card.photoIDs).isSubset(of: key.sources.keys) }

    private func renderOriginal(_ key: Key) async {
        guard isReady(key) else { return }
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        let found = await Task.detached(priority: .userInitiated) { () -> (CGImage, PrintAnalysis)? in
            // The original keeps colours that sRGB cannot hold.
            var places: [PixelRect] = []
            guard let paper = try? SheetRenderer.paper(key.card, space: .displayP3, placed: { places.append($0) }, photo: { id in guard let source = key.sources[id] else { throw ImagingError.unreadable }; return source }),
                  let image = try? paper.cgImage(), let analysis = try? PrintAnalysis(paper, photos: places, printer: key.measure) else { return nil }
            return (image, analysis)
        }.value
        guard let found, !Task.isCancelled else { return }
        original = Picture(key: key, image: found.0)
        findings.before = Findings.Dots(found.0); findings.analysis = found.1
    }

    /// While a slider moves, every picture that gets finished is shown, and the next one is made for where the slider is by then.
    /// Nothing that was begun is thrown away, or the preview would stand still until the mouse is let go.
    private func keepUp(with wanted: Key) {
        waiting = wanted
        guard !isWorking else { return }
        isWorking = true
        Task {
            while let next = waiting {
                // Another card: perhaps one is only passing by with the arrow keys.
                if preview?.key.card != next.card {
                    try? await Task.sleep(for: .milliseconds(80))
                    if waiting != next { continue }
                }
                waiting = nil
                guard isReady(next), let printer = next.printer else { continue }
                let cache = cache
                let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    // The preview starts from the very numbers the printer gets.
                    guard let sheet = try? SheetRenderer.paper(next.card, printer: printer, cache: cache, photo: { id in guard let source = next.sources[id] else { throw ImagingError.unreadable }; return source }) else { return nil }
                    return try? printer.simulation(of: sheet, strength: next.strength)
                }.value
                guard let image, waiting == nil || waiting?.card == next.card else { continue }
                preview = Picture(key: next, image: image)
                // Copied out for the mouse, which is busy as long as a slider moves.
                if waiting == nil { findings.after = Findings.Dots(image) }
            }
            isWorking = false
        }
    }
}

extension InfoSource {
    static let farbenwerk = InfoSource(label: "The Free Profile by farbenwerk", address: AboutView.freeProfile)
}

extension PrintProfile {
    var label: String {
        switch self {
        case .neutral: "Neutral (sRGB)"
        case .brightTones: "Bright Tones Optimized"
        case .full: "Fully Corrected"
        }
    }
    /// Short enough to stand next to “Print Profile”.
    var shortLabel: String {
        switch self {
        case .neutral: "Neutral"
        case .brightTones: "Bright Tones"
        case .full: "Corrected"
        }
    }
    var explanation: String {
        switch self {
        case .neutral: "Nothing is changed. Default."
        case .brightTones: "Skin and bright tones closer to the original, shadows almost as in Neutral. Not yet tested on paper."
        case .full: "All tones follow the measured profile. Shadows can turn out yellowish."
        }
    }
}
