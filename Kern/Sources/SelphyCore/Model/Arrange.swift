import Foundation

/// How photos become cards when a layout is chosen.
extension Project {
    /// Gives the photos of these cards a layout. A photo always keeps the card it has to itself: a layout with several fields
    /// makes a new card beside it. Going back to a single photo, a card with several fields dissolves into those.
    /// `perCard`: how many photos a card gets; nil: as many as fit.
    /// Returns the ids of the cards that hold the photos now.
    @discardableResult
    public mutating func arrange(_ ids: Set<UUID>, as layout: LayoutKind, perCard: Int? = nil) -> Set<UUID> {
        let old = cards.filter { ids.contains($0.id) && !$0.photoIDs.isEmpty }
        guard !old.isEmpty else { return [] }
        return layout.slotCount == 1 ? single(old, as: layout) : together(old, as: layout, perCard: perCard)
    }

    private mutating func single(_ old: [Card], as layout: LayoutKind) -> Set<UUID> {
        var chosen = Set<UUID>()
        for card in old {
            if card.isSingle {
                if let index = cards.firstIndex(where: { $0.id == card.id }) { relayout(index, as: layout); chosen.insert(card.id) }
                continue
            }
            var fresh: [Card] = []
            for photo in card.photoIDs {
                if let index = cards.firstIndex(where: { $0.isSingle && $0.photoIDs == [photo] }) { relayout(index, as: layout); chosen.insert(cards[index].id); continue }
                var own = Card(layout: layout, orientation: .portrait, margins: card.margins, fit: layout == .design ? .whole : card.fit, slots: [Slot(photoID: photo, crop: crop(of: photo, in: layout))], background: card.background)
                own.orientation = bestOrientation(for: [photo], on: own)
                fresh.append(own); chosen.insert(own.id)
            }
            handOn(captionsOf: [card], to: &fresh)
            let place = cards.firstIndex { $0.id == card.id } ?? cards.count
            cards.replaceSubrange(place..<min(place + 1, cards.count), with: fresh)
        }
        return chosen
    }

    /// Another look for a photo that has its card to itself.
    private mutating func relayout(_ index: Int, as layout: LayoutKind) {
        let before = cards[index]
        guard before.layout != layout, let photo = before.photoIDs.first else { return }
        var card = before
        card.layout = layout
        // A finished design is only cropped when asked to.
        if layout == .design { card.fit = .whole } else if before.layout == .design { card.fit = .fill }
        card.orientation = bestOrientation(for: [photo], on: card)
        card.slots = [Slot(photoID: photo, crop: crop(of: photo, in: layout))]
        var fresh = [card]
        handOn(captionsOf: [before], to: &fresh)
        cards[index] = fresh[0]
    }

    private mutating func together(_ old: [Card], as layout: LayoutKind, perCard: Int?) -> Set<UUID> {
        let sheets = old.filter { !$0.isSingle }, model = sheets.first ?? old[0]
        var seen = Set<UUID>()
        let photos = old.flatMap(\.photoIDs).filter { seen.insert($0).inserted }
        let count = layout.slotCount, most = layout == .passport ? 1 : max(1, min(perCard ?? count, count))
        // Collages of similar size: thirteen photos are seven and six, not twelve and one.
        let size = layout == .shuffle ? Self.share(photos.count, most) : most
        var fresh: [Card] = []
        for start in stride(from: 0, to: photos.count, by: size) {
            let part = Array(photos[start..<min(start + size, photos.count)])
            // A card with only these photos stays the same card: its number of copies and its history belong to it.
            var card = sheets.first { $0.photoIDs == part && !fresh.map(\.id).contains($0.id) }
                ?? Card(layout: layout, orientation: .portrait, margins: model.margins, fit: model.layout == .design ? .fill : model.fit, slots: [], isCutApart: model.isCutApart, hasCutMarks: model.hasCutMarks, background: model.background).cutting(like: model)
            if card.layout == layout, card.slots.count == (layout == .shuffle ? part.count : count) { fresh.append(card); continue }
            card.layout = layout
            if layout == .shuffle {
                card.margins.outer = min(card.margins.outer, 20)
                let captions = card.captions
                card = shuffled(card, photos: part, orientation: nil, seed: .random(in: 0 ... .max))
                card.captions = captions
                fresh.append(card)
                continue
            }
            card.tiling = nil
            card.orientation = layout.orientation ?? bestOrientation(for: part, on: card)
            if layout.hasOuterMargin { card.margins.outer = min(card.margins.outer, card.largestOuter) }
            // Photos for one strip of the photo booth fill the other as well, to begin with. Every field can be changed by itself.
            let strip = layout.stripLength.flatMap { part.count <= $0 ? $0 : nil }
            card.slots = (0..<count).map { index in
                let from = layout == .passport ? 0 : strip.map { index % $0 } ?? index, id = part.indices.contains(from) ? part[from] : nil
                return Slot(photoID: id, crop: id.flatMap { crop(of: $0, in: layout) })
            }
            fresh.append(card)
        }
        handOn(captionsOf: old, to: &fresh)
        let gone = Set(sheets.map(\.id)), place = cards.firstIndex { gone.isEmpty ? $0.id == old[0].id : gone.contains($0.id) } ?? cards.count
        cards.removeAll { gone.contains($0.id) }
        cards.insert(contentsOf: fresh, at: min(place, cards.count))
        return Set(fresh.map(\.id))
    }

    /// The size of a part when a number is shared out evenly, none larger than `most`.
    private static func share(_ count: Int, _ most: Int) -> Int { let parts = (count + most - 1) / most; return (count + parts - 1) / parts }

    /// The card a photo has to itself, else the first it lies on.
    public func card(with photo: UUID) -> Card? { cards.first { $0.isSingle && $0.photoIDs == [photo] } ?? cards.first { $0.photoIDs.contains(photo) } }

    /// Until version 6 a photo lost its own card when it went into a layout with others.
    mutating func giveBackOwnCards() {
        for photo in photos where cards.contains(where: { !$0.isSingle && $0.photoIDs.contains(photo.id) }) && !cards.contains(where: { $0.isSingle && $0.photoIDs == [photo.id] }) { addCard(for: photo) }
    }

    /// The way round that cuts off the least.
    func bestOrientation(for ids: [UUID], on card: Card) -> CardOrientation {
        func kept(_ orientation: CardOrientation) -> Double {
            var card = card
            card.orientation = orientation
            guard let frame = card.frames.first else { return 0 }
            let shape = Double(frame.width) / Double(frame.height)
            return ids.compactMap { id in photos.first { $0.id == id } }.reduce(0) { sum, photo in
                let own = Double(photo.info.pixels.width) / Double(photo.info.pixels.height)
                return sum + min(own / shape, shape / own)
            }
        }
        return kept(.landscape) > kept(.portrait) + 1e-9 ? .landscape : .portrait
    }

    // MARK: Crops are remembered for each photo and layout

    private static func key(_ photo: UUID, _ layout: LayoutKind) -> String { "\(photo.uuidString)|\(layout.rawValue)" }
    public func crop(of photo: UUID, in layout: LayoutKind) -> Crop? { crops?[Self.key(photo, layout)] }

    /// nil: back to what the app chooses.
    public mutating func setCrop(_ crop: Crop?, card: UUID, slot: Int) {
        guard let index = cards.firstIndex(where: { $0.id == card }), cards[index].slots.indices.contains(slot), let photo = cards[index].slots[slot].photoID else { return }
        for slot in cards[index].twins(of: slot) { cards[index].slots[slot].crop = crop }
        crops = crops ?? [:]
        crops?[Self.key(photo, cards[index].layout)] = crop
    }

    /// Puts another photo into a slot, or empties it. Only passport photos are always alike.
    public mutating func put(_ photo: UUID?, card: UUID, slot: Int) {
        guard let index = cards.firstIndex(where: { $0.id == card }), cards[index].slots.indices.contains(slot), photo == nil || photos.contains(where: { $0.id == photo }) else { return }
        let new = Slot(photoID: photo, crop: photo.flatMap { crop(of: $0, in: cards[index].layout) })
        for slot in cards[index].partners(of: slot) { cards[index].slots[slot] = new }
        updateAspects(of: index)
    }

    /// The photo of a slot for every field that is still empty.
    public mutating func fillEmpty(card: UUID, from slot: Int) {
        guard let index = cards.firstIndex(where: { $0.id == card }), cards[index].slots.indices.contains(slot), let photo = cards[index].slots[slot].photoID else { return }
        for empty in cards[index].slots.indices where cards[index].slots[empty].photoID == nil { cards[index].slots[empty] = Slot(photoID: photo, crop: cards[index].slots[slot].crop) }
        updateAspects(of: index)
    }

    public mutating func swapSlots(card: UUID, _ a: Int, _ b: Int) {
        guard let index = cards.firstIndex(where: { $0.id == card }), cards[index].slots.indices.contains(a), cards[index].slots.indices.contains(b) else { return }
        let first = cards[index].slots[a], second = cards[index].slots[b]
        for slot in cards[index].partners(of: a) { cards[index].slots[slot] = second }
        for slot in cards[index].partners(of: b) { cards[index].slots[slot] = first }
        updateAspects(of: index)
    }

    /// First what holds one photo, in the order of the photos, then the layouts with several, in the order they were made.
    /// Everything that lists cards follows this order, and they are printed in it.
    public mutating func sortCards() {
        let places = Dictionary(photos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func place(_ card: Card) -> Int { card.isSingle ? card.photoIDs.first.flatMap { places[$0] } ?? photos.count : photos.count + 1 }
        let sorted = cards.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
        if sorted.map(\.id) != cards.map(\.id) { cards = sorted }
    }

    /// Copies of cards, each right after its original. Returns their ids.
    @discardableResult
    public mutating func duplicateCards(_ ids: Set<UUID>) -> Set<UUID> {
        var fresh = Set<UUID>()
        cards = cards.flatMap { card -> [Card] in
            guard ids.contains(card.id) else { return [card] }
            var copy = card
            copy.id = UUID()
            fresh.insert(copy.id)
            return [card, copy]
        }
        return fresh
    }

    /// Whether this very card has been printed, or all its photos were ticked by hand.
    public func isPrinted(_ card: Card) -> Bool {
        prints.contains { $0.counts && $0.cardID == card.id }
            || (!card.photoIDs.isEmpty && card.photoIDs.allSatisfy { id in prints.contains { $0.counts && $0.cardID == nil && $0.photoIDs.contains(id) } })
    }
}

extension Card {
    /// The slots that always show the same as this one, itself included.
    func partners(of slot: Int) -> [Int] {
        layout == .passport ? Array(slots.indices) : [slot]
    }

    /// The slots that are cropped together: the same photo at the same place of the other strip, as long as both look alike.
    func twins(of slot: Int) -> [Int] {
        guard let strip = layout.stripLength else { return partners(of: slot) }
        return slots.indices.filter { $0 == slot || $0 % strip == slot % strip && slots[$0] == slots[slot] }
    }

    /// The next empty slot after this one, from the start again at the end.
    public func emptySlot(after slot: Int) -> Int? {
        (1...slots.count).map { (slot + $0) % slots.count }.first { slots[$0].photoID == nil }
    }
}
