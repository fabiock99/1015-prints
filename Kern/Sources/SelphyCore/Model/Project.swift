import Foundation

/// A photo of a project: only a reference, the original stays where it is.
public struct Photo: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Finds the file again after it was moved or renamed on its volume.
    public var bookmark: Data?
    public var path: String
    public var fileSize: Int
    public var fileDate: Date
    public var info: PhotoInfo
    /// Where the faces are; nil: not looked for yet.
    public var faces: [UnitRect]?
    /// nil: neutral.
    public var profile: PrintProfile?
    public var printProfile: PrintProfile { profile ?? .neutral }
    /// Changed by hand on top of the profile; nil: nothing.
    public var adjustment: PrintAdjustment?
    public var setting: PrintSetting {
        get { PrintSetting(printProfile, adjustment ?? .init()) }
        set { profile = newValue.profile == .neutral ? nil : newValue.profile; adjustment = newValue.adjustment.isNone ? nil : newValue.adjustment }
    }

    public init(id: UUID = UUID(), bookmark: Data?, path: String, fileSize: Int, fileDate: Date, info: PhotoInfo, faces: [UnitRect]? = nil) {
        self.id = id; self.bookmark = bookmark; self.path = path; self.fileSize = fileSize; self.fileDate = fileDate; self.info = info; self.faces = faces
    }

    public var name: String { (path as NSString).lastPathComponent }
    /// As it lies in a slot: turned clockwise or not.
    public func seen(in slot: Slot) -> Photo {
        guard slot.isTurned else { return self }
        var photo = self
        photo.info.pixels = info.pixels.turned; photo.faces = faces?.map(\.turned)
        return photo
    }
    public var isLandscape: Bool { info.pixels.width > info.pixels.height }
}

/// A sheet that went to the printer, or a tick set by hand.
public struct PrintRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Outcome: String, Codable, Sendable { case sent, confirmed, unconfirmed, failed, byHand }
    public var id: UUID
    public var cardID: UUID?
    public var photoIDs: [UUID]
    public var date: Date
    public var layout: LayoutKind?
    public var job: Int?
    public var outcome: Outcome
    /// From the simulated printer: gone as soon as it is switched off.
    public var isTest: Bool?

    public init(id: UUID = UUID(), cardID: UUID?, photoIDs: [UUID], date: Date, layout: LayoutKind?, job: Int? = nil, outcome: Outcome, isTest: Bool = false) {
        self.id = id; self.cardID = cardID; self.photoIDs = photoIDs; self.date = date; self.layout = layout; self.job = job; self.outcome = outcome; self.isTest = isTest ? true : nil
    }

    /// Only these give a tick.
    public var counts: Bool { outcome == .confirmed || outcome == .byHand }
}

public enum WorkTab: String, Codable, CaseIterable, Sendable { case photos, layout, colour, printing }

public struct Project: Codable, Equatable, Identifiable, Sendable {
    public static let currentVersion = 8

    public var version = Project.currentVersion
    public var id: UUID
    /// nil: "Schnell drucken", not saved as a project yet.
    public var name: String?
    public var created: Date
    public var modified: Date
    public var photos: [Photo] = []
    public var cards: [Card] = []
    /// The layout new photos get.
    public var layout = LayoutKind.whiteBorder
    public var margins = Margins.standard
    public var fit = FitMode.fill
    /// The background new cards get; nil: white.
    public var background: TextColour?
    public var prints: [PrintRecord] = []
    /// Where the project was left.
    public var tab = WorkTab.photos
    public var selected: UUID?
    /// Crops made by hand, by photo and layout, so that changing the layout and back loses nothing.
    public var crops: [String: Crop]?

    public init(id: UUID = UUID(), name: String?, now: Date = .now) { self.id = id; self.name = name; created = now; modified = now }

    public func printCount(of photo: UUID) -> Int { prints.count { $0.counts && $0.photoIDs.contains(photo) } }
    public var printedPhotos: Int {
        let printed = prints.reduce(into: Set<UUID>()) { if $1.counts { $0.formUnion($1.photoIDs) } }
        return photos.count { printed.contains($0.id) }
    }

    /// Sheets of paper, not photos.
    public var printedSheets: Int { prints.count { $0.counts && $0.layout != nil } }

    /// A tick set by hand.
    public mutating func markPrinted(_ ids: Set<UUID>, now: Date = .now) {
        for photo in photos where ids.contains(photo.id) && printCount(of: photo.id) == 0 {
            prints.append(PrintRecord(cardID: nil, photoIDs: [photo.id], date: now, layout: nil, outcome: .byHand))
        }
    }

    /// Takes the ticks away. Other photos of the same sheet keep theirs, but the card no longer counts as printed.
    public mutating func unmarkPrinted(_ ids: Set<UUID>) {
        for index in prints.indices where !ids.isDisjoint(with: prints[index].photoIDs) { prints[index].photoIDs.removeAll(where: ids.contains); prints[index].cardID = nil }
        prints.removeAll { $0.photoIDs.isEmpty }
    }

    public mutating func markPrinted(_ card: Card, now: Date = .now) {
        prints.append(PrintRecord(cardID: card.id, photoIDs: card.photoIDs, date: now, layout: card.layout, outcome: .byHand))
    }

    /// Forgets the prints of this card; if its photos were ticked by hand, those ticks as well.
    public mutating func unmarkPrinted(_ card: Card) {
        prints.removeAll { $0.cardID == card.id }
        if isPrinted(card) { unmarkPrinted(Set(card.photoIDs)) }
    }

    public mutating func removeTestPrints() { prints.removeAll { $0.isTest == true } }

    /// Adds a photo with a card of its own in the project's layout.
    public mutating func add(_ photo: Photo) {
        photos.append(photo)
        addCard(for: photo)
    }

    /// Layouts for several photos are chosen by hand: a new photo starts alone.
    public mutating func addCard(for photo: Photo) {
        let kind = layout.slotCount == 1 ? layout : .whiteBorder
        cards.append(Card(layout: kind, orientation: photo.isLandscape ? .landscape : .portrait, margins: margins, fit: fit, slots: [Slot(photoID: photo.id)], background: background))
    }

    /// Takes photos out of the project; the files stay. A card without a photo goes too.
    public mutating func remove(_ ids: Set<UUID>) {
        photos.removeAll { ids.contains($0.id) }
        for index in cards.indices {
            for slot in cards[index].slots.indices where cards[index].slots[slot].photoID.map(ids.contains) == true { cards[index].slots[slot] = Slot(photoID: nil) }
        }
        cards.removeAll { $0.photoIDs.isEmpty }
        if let selected, ids.contains(selected) { self.selected = nil }
    }

    /// The same photos and cards, nothing printed yet.
    public func duplicated(name: String, now: Date = .now) -> Project {
        var copy = self
        copy.id = UUID(); copy.name = name; copy.created = now; copy.modified = now; copy.prints = []
        return copy
    }
}
