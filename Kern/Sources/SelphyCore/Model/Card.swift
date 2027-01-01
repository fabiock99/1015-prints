import Foundation

public enum CardOrientation: String, Codable, Sendable {
    case portrait, landscape
    /// The paper as the card is looked at, in dots.
    public var paper: PixelSize { self == .portrait ? Postcard.paper : Postcard.paper.turned }
}

/// How a photo meets its frame. Never stretched, either way.
public enum FitMode: String, Codable, Sendable {
    /// The frame is filled exactly, the photo is cropped a little.
    case fill
    /// The whole photo, the white around it varies.
    case whole
}

/// White space in millimetres.
public struct Margins: Codable, Equatable, Sendable {
    public var outer: Double, inner: Double
    public init(outer: Double = 4, inner: Double = 2) { self.outer = outer; self.inner = inner }
    public static let standard = Margins()
    /// The paper moves up to about 1 mm in the printer: a thinner border would look crooked.
    public static let smallestOuter = 2.0

    /// Half millimetres; no border at all, or one that is wide enough.
    public static func validOuter(_ value: Double, upTo limit: Double) -> Double {
        value < smallestOuter / 2 ? 0 : min(max((value * 2).rounded() / 2, smallestOuter), limit)
    }
}

/// The visible part of a photo: independent of the size of the frame and of the photo.
public struct Crop: Codable, Equatable, Sendable {
    /// 1: as much of the photo as fits. Larger: closer.
    public var zoom: Double
    /// The middle of the visible part, from 0 to 1 across the upright photo, from the top left.
    public var centerX: Double, centerY: Double
    public init(zoom: Double = 1, centerX: Double = 0.5, centerY: Double = 0.5) {
        self.zoom = zoom; self.centerX = centerX; self.centerY = centerY
    }
    public static let centred = Crop()
    public static let largestZoom = 5.0
}

public struct Slot: Codable, Equatable, Sendable {
    public var photoID: UUID?
    /// nil: chosen by the app, so that no head is cut off.
    public var crop: Crop?
    /// The photo lies on its side, a quarter turn clockwise. Collages only.
    public var isTurned: Bool
    /// Keeps its place when a collage is arranged anew.
    public var isPinned: Bool
    public init(photoID: UUID?, crop: Crop? = nil, isTurned: Bool = false, isPinned: Bool = false) {
        self.photoID = photoID; self.crop = crop; self.isTurned = isTurned; self.isPinned = isPinned
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        photoID = try c.decodeIfPresent(UUID.self, forKey: .photoID); crop = try c.decodeIfPresent(Crop.self, forKey: .crop)
        // Not in projects before version 4.
        isTurned = try c.decodeIfPresent(Bool.self, forKey: .isTurned) ?? false
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }
}

/// One sheet of paper with its own layout.
public struct Card: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var layout: LayoutKind
    public var orientation: CardOrientation
    public var margins: Margins
    public var fit: FitMode
    public var slots: [Slot]
    public var copies: Int
    /// Grids only: the space between the photos is twice the border, so every piece has the same border after cutting.
    public private(set) var isCutApart: Bool
    /// The margins from before, so that switching it off brings back exactly the same card.
    private var marginsBeforeCutting: Margins?
    public var hasCutMarks: Bool
    public var captions: [Caption]
    /// Collages only: how the card is divided.
    public var tiling: Tiling?
    /// Collages only: photos may be turned to use the space better.
    public var mayTurn = false
    /// What is printed where no photo lies; nil: the white of the paper.
    public var background: TextColour?
    public var paperColour: TextColour { background ?? .white }

    public init(id: UUID = UUID(), layout: LayoutKind, orientation: CardOrientation, margins: Margins = .standard,
                fit: FitMode = .fill, slots: [Slot], copies: Int = 1, isCutApart: Bool = false, hasCutMarks: Bool = true, captions: [Caption] = [], tiling: Tiling? = nil, background: TextColour? = nil) {
        self.id = id; self.layout = layout; self.orientation = orientation; self.margins = margins
        self.fit = fit; self.slots = slots; self.copies = copies; self.isCutApart = isCutApart; self.hasCutMarks = hasCutMarks; self.captions = captions; self.tiling = tiling; self.background = background
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); layout = try c.decode(LayoutKind.self, forKey: .layout)
        orientation = try c.decode(CardOrientation.self, forKey: .orientation); margins = try c.decode(Margins.self, forKey: .margins)
        fit = try c.decode(FitMode.self, forKey: .fit); slots = try c.decode([Slot].self, forKey: .slots)
        copies = try c.decode(Int.self, forKey: .copies)
        // Not in projects of version 1.
        isCutApart = try c.decodeIfPresent(Bool.self, forKey: .isCutApart) ?? false
        marginsBeforeCutting = try c.decodeIfPresent(Margins.self, forKey: .marginsBeforeCutting)
        hasCutMarks = try c.decodeIfPresent(Bool.self, forKey: .hasCutMarks) ?? true
        captions = try c.decodeIfPresent([Caption].self, forKey: .captions) ?? []
        mayTurn = try c.decodeIfPresent(Bool.self, forKey: .mayTurn) ?? false
        tiling = try c.decodeIfPresent(Tiling.self, forKey: .tiling)
        background = try c.decodeIfPresent(TextColour.self, forKey: .background)
        if layout == .shuffle, tiling?.count != slots.count { tiling = slots.isEmpty ? nil : .plain(slots.map { _ in 1 }) }
    }

    public mutating func cutApart(_ isOn: Bool) {
        guard isOn != isCutApart else { return }
        isCutApart = isOn
        if isOn { marginsBeforeCutting = margins } else if let before = marginsBeforeCutting { margins = before; marginsBeforeCutting = nil }
        margins.outer = min(margins.outer, largestOuter)
    }

    /// The same card, cut in the same way as another one with these margins.
    public func cutting(like other: Card) -> Card {
        var card = self
        card.isCutApart = other.isCutApart; card.marginsBeforeCutting = other.marginsBeforeCutting
        return card
    }

    /// Whether the photos leave any of the paper free.
    public var showsBackground: Bool {
        fit == .whole || frames.reduce(0) { $0 + $1.width * $1.height } < orientation.paper.width * orientation.paper.height
    }

    /// A photo by itself, not a sheet with several fields.
    public var isSingle: Bool { layout.slotCount == 1 }

    /// Every photo once, in the order of the slots.
    public var photoIDs: [UUID] {
        var seen = Set<UUID>()
        return slots.compactMap(\.photoID).filter { seen.insert($0).inserted }
    }
}
