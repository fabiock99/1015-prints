import CoreGraphics
import Foundation
import Observation
import SelphyCore

/// The open project: what is chosen in it, where its files are, and its small pictures.
@Observable
final class ProjectModel {
    var project: Project { didSet { if project != oldValue { saveSoon() } } }
    private(set) var selection: Set<UUID> = []
    private(set) var pictures: [UUID: CGImage] = [:]
    private(set) var urls: [UUID: URL] = [:]
    /// Looked for and not found.
    private(set) var missing: Set<UUID> = []
    /// Photos still to be read.
    private(set) var reading = 0
    var showsOnlyOpen = false
    /// A slider of “Fine-Tune” that is just being moved.
    let tuning = TuneDraft()
    /// Files printed in other projects, and in which.
    var printedElsewhere: [String: String] = [:]

    @ObservationIgnored var report: (String) -> Void = { _ in }
    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private let thumbnails: ThumbnailCache
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var anchor: UUID?

    init(project: Project, store: ProjectStore, thumbnails: ThumbnailCache) {
        self.project = project; self.store = store; self.thumbnails = thumbnails
        if let selected = project.selected ?? project.photos.first?.id { choose(selected) }
        Task { await findFiles() }
    }

    // MARK: Saving

    private func saveSoon() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    func saveNow() {
        saving?.cancel()
        var state = project
        state.modified = .now
        store.save(state) { error in
            Task { @MainActor [weak self] in self?.report("The project could not be saved: \(error.localizedDescription)") }
        }
    }

    // MARK: Undo

    /// The window's undo manager, so that text fields and cards share one history.
    @ObservationIgnored weak var undo: UndoManager?
    @ObservationIgnored private var lastChange: (name: String, time: ContinuousClock.Instant)?

    /// A change to photos or cards that can be taken back. A slider that is being dragged makes one step, not a hundred.
    func change(_ name: String, _ body: (inout Project) -> Void) {
        let before = project
        body(&project)
        project.sortCards()
        guard project != before else { return }
        let now = ContinuousClock.now
        if let last = lastChange, last.name == name, last.time.duration(to: now) < .seconds(1) { lastChange = (name, now); return }
        lastChange = (name, now)
        remember(before, name)
    }

    private func remember(_ state: Project, _ name: String) {
        undo?.registerUndo(withTarget: self) { model in
            let current = model.project
            model.lastChange = nil
            // Prints happened: they are never undone.
            model.project.photos = state.photos; model.project.cards = state.cards; model.project.crops = state.crops; model.project.background = state.background
            model.keepSelectionValid()
            model.remember(current, name)
            Task { await model.findFiles() }
        }
        undo?.setActionName(name)
    }

    // MARK: Choosing

    /// The chosen cards: what a layout is applied to, and what gets printed. Photos and cards are always chosen together.
    private(set) var cardSelection: Set<UUID> = []
    private(set) var activeCardID: UUID?

    var visiblePhotos: [Photo] { showsOnlyOpen ? project.photos.filter { project.printCount(of: $0.id) == 0 } : project.photos }
    var selected: Photo? { project.photos.first { $0.id == project.selected } }
    var activeCard: Card? { project.cards.first { $0.id == activeCardID } }
    /// Single photos and layouts under a heading each; without one when there is only one kind.
    var cardGroups: [(title: String?, cards: [Card])] {
        let single = project.cards.filter(\.isSingle), layouts = project.cards.filter { !$0.isSingle }
        return single.isEmpty || layouts.isEmpty ? [(nil, project.cards)] : [("Single Photos", single), ("Layouts", layouts)]
    }
    var chosenCards: [Card] { project.cards.filter { cardSelection.contains($0.id) } }
    var chosenPhotos: [Photo] { project.photos.filter { selection.contains($0.id) } }
    var sheetsToPrint: Int { chosenCards.reduce(0) { $0 + $1.copies } }

    func photo(_ id: UUID) -> Photo? { project.photos.first { $0.id == id } }

    func choose(_ id: UUID, adding: Bool = false, through: Bool = false) {
        let shown = visiblePhotos.map(\.id)
        if through, let anchor, let from = shown.firstIndex(of: anchor), let to = shown.firstIndex(of: id) {
            selection = Set(shown[min(from, to)...max(from, to)])
        } else if adding, selection.contains(id), selection.count > 1 {
            selection.remove(id)
            project.selected = shown.first(where: selection.contains)
            followPhotos()
            return
        } else if adding {
            selection.insert(id); anchor = id
        } else {
            selection = [id]; anchor = id
        }
        project.selected = id
        followPhotos()
    }

    private func followPhotos() {
        // A photo stands for the card it has to itself. Sheets with several photos are chosen as cards.
        cardSelection = Set(selection.compactMap { project.card(with: $0)?.id })
        if let selected = project.selected { activeCardID = project.card(with: selected)?.id }
    }

    func chooseCard(_ id: UUID, adding: Bool = false, through: Bool = false) {
        let all = project.cards.map(\.id)
        if through, let active = activeCardID, let from = all.firstIndex(of: active), let to = all.firstIndex(of: id) {
            cardSelection = Set(all[min(from, to)...max(from, to)])
        } else if adding {
            if cardSelection.contains(id), cardSelection.count > 1 { cardSelection.remove(id) } else { cardSelection.insert(id) }
        } else {
            cardSelection = [id]
        }
        activeCardID = cardSelection.contains(id) ? id : all.first(where: cardSelection.contains)
        followCards()
    }

    private func followCards() {
        selection = Set(chosenCards.flatMap(\.photoIDs))
        if let card = activeCard, let first = card.photoIDs.first, !card.photoIDs.contains(project.selected ?? UUID()) { project.selected = first }
        anchor = project.selected
    }

    /// For printing: one card on or off, the others stay as they are. Nothing chosen is fine here.
    func toggleForPrinting(_ id: UUID) {
        if cardSelection.contains(id) { cardSelection.remove(id) } else { cardSelection.insert(id); activeCardID = id }
        followCards()
    }

    /// Outside the print tab something is always chosen, or settings would change nothing.
    func leavePrinting() {
        guard cardSelection.isEmpty, let card = activeCardID ?? project.cards.first?.id else { return }
        chooseCard(card)
    }

    func chooseForPrinting(_ wanted: (Card) -> Bool) {
        cardSelection = Set(project.cards.filter(wanted).map(\.id))
        followCards()
    }

    /// A click in the filmstrip. In the print tab it switches the photo's cards on or off, so that a carefully made choice is not lost.
    func chooseInFilmstrip(_ id: UUID) {
        guard project.tab == .printing else { choose(id); return }
        if let card = project.card(with: id) { toggleForPrinting(card.id) }
    }

    func chooseAll() {
        if project.tab == .printing { chooseForPrinting { _ in true }; return }
        selection = Set(visiblePhotos.map(\.id))
        followPhotos()
    }

    /// Up and down in the column of cards.
    func stepCard(_ by: Int) {
        let all = project.cards.map(\.id)
        guard !all.isEmpty else { return }
        let now = activeCardID.flatMap(all.firstIndex) ?? (by > 0 ? -1 : all.count)
        chooseCard(all[min(max(0, now + by), all.count - 1)])
    }

    func step(_ by: Int) {
        guard project.tab != .printing else { return }
        let shown = visiblePhotos.map(\.id)
        guard !shown.isEmpty else { return }
        let now = project.selected.flatMap(shown.firstIndex) ?? (by > 0 ? -1 : shown.count)
        choose(shown[min(max(0, now + by), shown.count - 1)])
    }

    /// After photos or cards went away.
    private func keepSelectionValid() {
        let photos = Set(project.photos.map(\.id)), cards = Set(project.cards.map(\.id))
        selection.formIntersection(photos)
        if let id = project.selected, !photos.contains(id) { project.selected = nil }
        cardSelection.formIntersection(cards)
        if let active = activeCardID, cardSelection.contains(active) { followCards() } else if selection.isEmpty, let first = project.selected ?? project.photos.first?.id { choose(first) } else { followPhotos() }
    }

    // MARK: Photos

    /// `slot`: of the active card. The photos then go there and into the next empty slots.
    func add(_ dropped: [URL], slot: Int? = nil) {
        let known = Dictionary(urls.map { ($1.standardizedFileURL, $0) }, uniquingKeysWith: { a, _ in a })
        let goal = slot.flatMap { slot in activeCardID.map { (card: $0, slot: slot) } }
        reading += 1
        Task {
            let all = await Task.detached { PhotoLocator.images(in: dropped) }.value
            let files = all.filter { known[$0.standardizedFileURL] == nil }
            reading += files.count - 1
            var refused: [String] = [], added: [UUID] = []
            // A few at a time, in the order they were dropped.
            for start in stride(from: 0, to: files.count, by: 6) {
                let part = Array(files[start..<min(start + 6, files.count)]), thumbnails = thumbnails
                let read = await withTaskGroup(of: (Int, Photo?, CGImage?).self) { group in
                    for (index, url) in part.enumerated() {
                        group.addTask { @concurrent in
                            guard var photo = try? PhotoLocator.photo(at: url) else { return (index, nil, nil) }
                            let picture = thumbnails.picture(of: photo, at: url)
                            photo.faces = picture.map(AutoCrop.faces)
                            return (index, photo, picture)
                        }
                    }
                    var all = [(Photo?, CGImage?)](repeating: (nil, nil), count: part.count)
                    for await (index, photo, picture) in group { all[index] = (photo, picture) }
                    return all
                }
                for (url, (photo, picture)) in zip(part, read) {
                    guard let photo else { refused.append(url.lastPathComponent); continue }
                    urls[photo.id] = url; pictures[photo.id] = picture
                    project.add(photo)
                    // What was just dropped is chosen: a layout, or printing, then means all of it.
                    if goal == nil { if added.isEmpty { choose(photo.id) } else { selection.insert(photo.id); followPhotos() } }
                    added.append(photo.id)
                }
                reading -= part.count
            }
            if let goal {
                let places = Dictionary(urls.map { ($1.standardizedFileURL, $0) }, uniquingKeysWith: { a, _ in a })
                var next: Int? = goal.slot
                for id in all.compactMap({ places[$0.standardizedFileURL] }) {
                    guard let slot = next else { break }
                    fill(card: goal.card, slot: slot, with: id)
                    next = project.cards.first { $0.id == goal.card }?.emptySlot(after: slot)
                }
            }
            if !refused.isEmpty {
                let names = refused.prefix(5).joined(separator: ", ") + (refused.count > 5 ? " and \(refused.count - 5) more" : "")
                report("Not added: \(names). JPEG, PNG, TIFF and HEIC are supported.")
            }
        }
    }

    func removeChosen() { remove(selection) }

    /// Only out of the project; the files stay. The other chosen photos stay chosen.
    func remove(_ gone: Set<UUID>) {
        guard !gone.isEmpty else { return }
        let shown = visiblePhotos.map(\.id), first = shown.firstIndex(where: gone.contains) ?? 0
        change("Remove from Project") { $0.remove(gone) }
        let rest = selection.subtracting(gone)
        if let next = shown.first(where: rest.contains) {
            choose(next)
            for id in rest where id != next { choose(id, adding: true) }
            return
        }
        selection = []
        let left = visiblePhotos.map(\.id)
        if left.isEmpty { cardSelection = []; activeCardID = nil } else { choose(left[min(first, left.count - 1)]) }
    }

    /// How the photos are prepared for the printer.
    func setPrinting(_ setting: PrintSetting, for photos: Set<UUID>? = nil) { changePrinting("Print Profile", of: photos ?? selection) { $0 = setting } }

    /// One slider for all chosen photos; what else is set for them stays.
    func adjust(_ change: (inout PrintAdjustment) -> Void) { changePrinting("Fine-Tune", of: selection) { change(&$0.adjustment) } }

    private func changePrinting(_ name: String, of photos: Set<UUID>, _ body: (inout PrintSetting) -> Void) {
        change(name) { project in for index in project.photos.indices where photos.contains(project.photos[index].id) { body(&project.photos[index].setting) } }
    }

    /// What is on a card, by the names of its photos.
    func title(of card: Card) -> String {
        let names = card.photoIDs.compactMap(photo).map { ($0.name as NSString).deletingPathExtension }
        return names.isEmpty ? "Empty card" : names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " …" : "")
    }

    /// Ticks set or taken away by hand, for the chosen photos.
    func markPrinted(_ isPrinted: Bool) { if isPrinted { project.markPrinted(selection) } else { project.unmarkPrinted(selection) } }

    /// Looks where every file is now. Also called when a disk appears or the app comes to the front.
    func findFiles() async {
        let photos = project.photos, thumbnails = thumbnails
        guard !photos.isEmpty else { return }
        let have = Set(pictures.keys)
        await withTaskGroup(of: (UUID, URL?, Photo?, CGImage?).self) { group in
            var waiting = photos.makeIterator()
            func next() {
                guard let photo = waiting.next() else { return }
                group.addTask { @concurrent in
                    let url = PhotoLocator.url(of: photo), edited = url.flatMap { PhotoLocator.refreshed(photo, at: $0) }
                    let picture = have.contains(photo.id) && edited == nil && photo.faces != nil ? nil : thumbnails.picture(of: edited ?? photo, at: url)
                    var fresh = edited
                    if photo.faces == nil || edited != nil, let picture { fresh = fresh ?? photo; fresh?.faces = AutoCrop.faces(in: picture) }
                    return (photo.id, url, fresh, picture)
                }
            }
            for _ in 0..<6 { next() }
            for await (id, url, fresh, picture) in group {
                if urls[id] != url { urls[id] = url }
                if url == nil { missing.insert(id) } else { missing.remove(id) }
                if let picture { pictures[id] = picture }
                if let fresh, let index = project.photos.firstIndex(where: { $0.id == id }) { project.photos[index] = fresh; project.updateAspects() }
                next()
            }
        }
    }

    /// One file chosen by hand for a missing photo.
    func replace(_ id: UUID, with url: URL) {
        guard let index = project.photos.firstIndex(where: { $0.id == id }) else { return }
        guard var photo = try? PhotoLocator.photo(at: url) else { report("“\(url.lastPathComponent)” cannot be opened as a photo."); return }
        photo.id = id
        project.photos[index] = photo; project.updateAspects()
        pictures[id] = nil
        Task { await findFiles() }
    }

    /// All missing photos looked for in a folder.
    func search(_ folder: URL) {
        let lost = project.photos.filter { missing.contains($0.id) }
        Task {
            let found = await Task.detached { PhotoLocator.search(folder, for: lost) }.value
            for (id, url) in found { replace(id, with: url) }
            report(found.count == lost.count ? "Found \(counted(found.count, "missing photo", "missing photos"))."
                   : "Found \(found.count) of \(counted(lost.count, "missing photo", "missing photos")) in “\(folder.lastPathComponent)”.")
        }
    }

    // MARK: Sharper pictures for the card being worked on

    private var sharp: [UUID: CGImage] = [:]
    func sharpest(_ id: UUID) -> CGImage? { sharp[id] ?? pictures[id] }

    /// Loads larger pictures for these photos and lets go of all others.
    func sharpen(_ ids: [UUID]) async {
        sharp = sharp.filter { ids.contains($0.key) }
        let side = ids.count > 2 ? 1200 : 2400
        for id in ids where sharp[id] == nil {
            guard let url = urls[id] else { continue }
            let picture = await Task.detached { try? PhotoReader.thumbnail(of: url, longSide: side) }.value
            guard !Task.isCancelled else { return }
            sharp[id] = picture
        }
    }

    // MARK: Layout

    /// Gives the chosen cards a layout; several fields make a new card.
    func arrange(as layout: LayoutKind) {
        guard !cardSelection.isEmpty else { return }
        var fresh = Set<UUID>()
        change("Layout") { fresh = $0.arrange(cardSelection, as: layout) }
        lastChange = nil
        guard !fresh.isEmpty else { return }
        cardSelection = fresh
        activeCardID = project.cards.first { fresh.contains($0.id) && $0.photoIDs.contains(project.selected ?? UUID()) }?.id ?? project.cards.first { fresh.contains($0.id) }?.id
        followCards()
    }

    /// Changes the chosen cards.
    func changeCards(_ name: String, _ body: (inout Card) -> Void) {
        change(name) { project in
            for index in project.cards.indices where cardSelection.contains(project.cards[index].id) {
                let before = project.cards[index]
                body(&project.cards[index])
                project.cards[index].keepCaptions(from: before)
            }
        }
    }

    func changeCard(_ id: UUID, _ name: String, _ body: (inout Card) -> Void) {
        change(name) { project in if let index = project.cards.firstIndex(where: { $0.id == id }) { body(&project.cards[index]) } }
    }

    // MARK: Collages

    /// Ways to arrange the active collage, and what they were made for.
    private(set) var proposals: [Shuffle.Proposal] = []
    private(set) var proposalsKey: ProposalsKey?

    nonisolated struct ProposalsKey: Hashable, Sendable {
        var card: UUID, photos: Set<UUID>, orientation: CardOrientation, fit: FitMode, mayTurn: Bool
        init?(_ card: Card?) {
            guard let card, card.layout == .shuffle else { return nil }
            self.card = card.id; photos = Set(card.photoIDs); orientation = card.orientation; fit = card.fit; mayTurn = card.mayTurn
        }
    }

    /// New suggestions when another collage is looked at, or its photos changed. The present arrangement comes first.
    func findProposals() async {
        guard let card = activeCard, let key = ProposalsKey(card), key != proposalsKey, let tiling = card.tiling else { return }
        let now = Shuffle.Proposal(tiling: tiling, slots: card.slots), project = project
        let fresh = await Task.detached(priority: .userInitiated) { project.proposals(for: card, count: 5, seed: .random(in: 0 ... .max), avoiding: [now]) }.value
        guard !Task.isCancelled else { return }
        proposals = (card.slots.contains { $0.photoID == nil } ? [] : [now]) + fresh; proposalsKey = key
    }

    /// Something new for every chosen collage. Of the active one the others are shown to choose from.
    func mixAgain() async {
        let cards = chosenCards.filter { $0.layout == .shuffle }, project = project, seen = proposals, active = activeCardID
        let fresh = await Task.detached(priority: .userInitiated) {
            cards.map { card in
                let now = card.tiling.map { [Shuffle.Proposal(tiling: $0, slots: card.slots)] } ?? []
                return (card.id, project.proposals(for: card, count: card.id == active ? 6 : 1, seed: .random(in: 0 ... .max), avoiding: now + (card.id == active ? seen : [])))
            }
        }.value
        change("Shuffle Again") { project in
            for (id, found) in fresh { if let index = project.cards.firstIndex(where: { $0.id == id }), let first = found.first { project.cards[index] = project.cards[index].arranged(first) } }
        }
        lastChange = nil
        if let mine = fresh.first(where: { $0.0 == active }) { proposals = mine.1; proposalsKey = ProposalsKey(activeCard) }
    }

    func use(_ proposal: Shuffle.Proposal) {
        guard let id = activeCardID else { return }
        changeCard(id, "Suggestion") { $0 = $0.arranged(proposal) }
        lastChange = nil
    }

    /// Another shape of the card, or photos that may be turned, need another arrangement.
    func reshuffle(_ name: String, orientation: CardOrientation? = nil, mayTurn: Bool? = nil) {
        change(name) { project in for id in cardSelection { project.reshuffle(id, orientation: orientation, mayTurn: mayTurn) } }
        lastChange = nil
    }

    func pin(card: UUID, slot: Int) {
        changeCard(card, "Pin Photo") { $0.slots[slot].isPinned.toggle() }
        lastChange = nil
    }

    // MARK: Captions

    /// The caption being worked on. It may lie on several chosen cards: then it is changed on all of them.
    var captionID: UUID?
    /// The field for the text should take the keyboard.
    var wantsToWrite = false
    var caption: Caption? { activeCard?.captions.first { $0.id == captionID } }

    func facts(_ photo: UUID) -> CaptionFacts? { self.photo(photo)?.facts }

    func addCaption() {
        let id = UUID()
        changeCards("Add Text") { card in
            let place = card.placeForCaption(at: card.slotForCaption)
            var style = SavedStyle.last
            style.colour = place.isOnPhoto ? .white : card.paperColour.readable
            // Centred at the photo at first, whatever the last one was.
            style.alignment = .center
            card.captions.append(Caption(id: id, style: style, x: place.x, y: place.y))
        }
        captionID = id; wantsToWrite = true
    }

    func changeCaption(_ name: String, _ body: (inout Caption) -> Void) {
        guard let id = captionID else { return }
        changeCards(name) { card in if let index = card.captions.firstIndex(where: { $0.id == id }) { body(&card.captions[index]) } }
        if let style = caption?.style { SavedStyle.last = style }
    }

    /// On the active card; on the others to the same place beside their photo.
    func moveCaption(x: Double, y: Double) {
        guard var card = activeCard, let index = card.captions.firstIndex(where: { $0.id == captionID }) else { return }
        card.captions[index].x = x; card.captions[index].y = y
        let moved = card.captions[index]
        changeCards("Move Text") { other in
            guard let own = other.captions.first(where: { $0.id == moved.id }) else { return }
            other.take(moved, from: card)
            // Only the place is taken over.
            if let index = other.captions.firstIndex(where: { $0.id == moved.id }) { other.captions[index].text = own.text; other.captions[index].style = own.style }
        }
    }

    func alignCaption(_ alignment: SelphyCore.TextAlignment) {
        guard let id = captionID else { return }
        changeCards("Alignment") { $0.align(id, alignment, facts: facts) }
        if let style = caption?.style { SavedStyle.last = style }
    }

    func styleCaption(_ style: CaptionStyle) {
        guard let id = captionID else { return }
        changeCards("Style") { $0.setStyle(style, of: id, facts: facts) }
        SavedStyle.last = style
    }

    func styleAllCaptions() {
        guard let style = caption?.style else { return }
        change("Apply Style to All Texts") { project in
            for index in project.cards.indices { for caption in project.cards[index].captions { project.cards[index].setStyle(style, of: caption.id, facts: facts) } }
        }
    }

    func repeatCaption() {
        guard let id = captionID, let card = activeCardID else { return }
        change("Repeat Text") { project in if let index = project.cards.firstIndex(where: { $0.id == card }) { project.cards[index].repeatCaption(id) } }
    }

    func captionToAllCards() {
        guard let card = activeCard, let caption else { return }
        change("Add Text to All Cards") { project in for index in project.cards.indices where project.cards[index].id != card.id { project.cards[index].take(caption, from: card) } }
    }

    func removeCaption() {
        guard let id = captionID else { return }
        changeCards("Delete Text") { $0.captions.removeAll { $0.id == id } }
        captionID = nil
    }

    /// The look of this card for every photo, and for those added later. Only cards of the same kind are touched: single photos,
    /// or this sheet, from which as many are made as the photos need.
    func useForAll(_ card: Card) {
        var fresh = Set<UUID>()
        change("Apply to All") { project in
            project.margins = card.margins; project.fit = card.fit; project.background = card.background
            if card.layout.slotCount == 1 { project.layout = card.layout }
            let photos = card.photoIDs.count, strip = card.layout.stripLength ?? 0
            fresh = project.arrange(Set(project.cards.filter { $0.isSingle || $0.id == card.id }.map(\.id)), as: card.layout, perCard: card.layout == .shuffle ? photos : photos <= strip ? strip : nil)
            for index in project.cards.indices where fresh.contains(project.cards[index].id) {
                project.cards[index].margins = card.margins; project.cards[index].fit = card.fit
                project.cards[index] = project.cards[index].cutting(like: card); project.cards[index].hasCutMarks = card.hasCutMarks; project.cards[index].background = card.background
            }
        }
        lastChange = nil
        guard let first = project.cards.first(where: { fresh.contains($0.id) }) else { return }
        cardSelection = fresh; activeCardID = first.id
        followCards()
    }

    /// Every card of the project, and those that are still to come.
    func backgroundForAll(_ colour: TextColour?) {
        change("Apply Background to All Cards") { project in
            project.background = colour
            for index in project.cards.indices { project.cards[index].background = colour }
        }
    }

    func duplicateCards() {
        var fresh = Set<UUID>()
        change("Duplicate Card") { fresh = $0.duplicateCards(cardSelection) }
        cardSelection = fresh; activeCardID = project.cards.first { fresh.contains($0.id) }?.id
        followCards()
    }

    func deleteCards() {
        let old = cardSelection, place = project.cards.firstIndex { old.contains($0.id) } ?? 0
        change("Delete Card") { $0.cards.removeAll { old.contains($0.id) } }
        if project.cards.isEmpty { cardSelection = []; activeCardID = nil } else { chooseCard(project.cards[min(place, project.cards.count - 1)].id) }
    }

    /// A card for photos that lie on none.
    func addCard(for photo: Photo) {
        change("Create Card") { $0.addCard(for: photo) }
        choose(photo.id)
    }

    /// A photo chosen for a slot; nil empties it.
    func fill(card: UUID, slot: Int, with photo: UUID?) {
        change(photo == nil ? "Clear Frame" : "Place Photo") { $0.put(photo, card: card, slot: slot) }
        // Each photo is a step of its own to take back.
        lastChange = nil
        cardSelection = [card]; activeCardID = card
        followCards()
        if let photo { project.selected = photo }
    }

    /// The photo of a slot for all that are still empty.
    func fillEmpty(card: UUID, from slot: Int) {
        change("Fill Frames") { $0.fillEmpty(card: card, from: slot) }
        lastChange = nil
    }

    // MARK: Dragging

    var drag: PhotoDrag?
    /// Where the large card is on the screen, in the workspace. The fields follow from it, so they are never out of date.
    var stage: (card: UUID, place: CGRect)?

    /// The field at a point. A single photo has none: its card belongs to it.
    func slot(at place: CGPoint) -> Int? {
        guard project.tab == .layout, let card = activeCard, !card.isSingle, let stage, stage.card == card.id else { return nil }
        let scale = stage.place.width / Double(card.orientation.paper.width)
        guard stage.place.contains(place) else { return nil }
        // Let go between two fields, or on the border: the nearest one is meant.
        func distance(_ frame: PixelRect) -> Double {
            let field = frame.scaled(scale).offsetBy(dx: stage.place.minX, dy: stage.place.minY)
            return hypot(max(field.minX - place.x, 0, place.x - field.maxX), max(field.minY - place.y, 0, place.y - field.maxY))
        }
        return zip(card.slots, card.frames).map { distance($0.1) }.enumerated().min { $0.element < $1.element }?.offset
    }

    var dropTarget: Int? { drag.flatMap { drag in slot(at: drag.place).flatMap { drag.item.card == activeCardID && drag.item.slot == $0 ? nil : $0 } } }

    func finishDrag() {
        if let drag, let slot = dropTarget, let card = activeCardID { drop(drag.item, card: card, slot: slot) }
        drag = nil
    }

    /// Something dropped on a slot: another photo, or the photo of another slot.
    func drop(_ item: SlotItem, card: UUID, slot: Int) {
        if let source = item.card, source == card, let from = item.slot {
            change("Swap Photos") { $0.swapSlots(card: card, from, slot) }
        } else {
            change("Place Photo") { $0.put(item.photo, card: card, slot: slot) }
        }
        lastChange = nil
        cardSelection = [card]; activeCardID = card
        followCards()
        if photo(item.photo) != nil { project.selected = item.photo }
    }
}
