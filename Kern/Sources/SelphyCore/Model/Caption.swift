import CoreGraphics
import Foundation

/// sRGB, from 0 to 1.
public struct TextColour: Codable, Equatable, Hashable, Sendable {
    public var red: Double, green: Double, blue: Double
    public init(red: Double, green: Double, blue: Double) { self.red = red; self.green = green; self.blue = blue }
    public static let black = TextColour(red: 0, green: 0, blue: 0), white = TextColour(red: 1, green: 1, blue: 1)
    /// How light it looks, from 0 to 1.
    public var lightness: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
    /// Black or white, whichever is easier to read on it.
    public var readable: TextColour { lightness > 0.5 ? .black : .white }
}

public enum TextAlignment: String, Codable, CaseIterable, Sendable { case left, center, right }

public struct CaptionStyle: Codable, Equatable, Hashable, Sendable {
    /// PostScript name, so that the cut (bold, italic) is part of it.
    public var font: String
    /// Points as in print: 1/72 inch on the paper.
    public var size: Double
    /// Thousandths of the size, as in layout programs.
    public var tracking: Double
    public var colour: TextColour
    public var alignment: TextAlignment
    public init(font: String = "HelveticaNeue", size: Double = 12, tracking: Double = 0, colour: TextColour = .black, alignment: TextAlignment = .center) {
        self.font = font; self.size = size; self.tracking = tracking; self.colour = colour; self.alignment = alignment
    }
    public static let standard = CaptionStyle()
    public static let sizes = 3.0...300.0, trackings = -200.0...1000.0
}

/// Writing on a card. The same caption on several cards has the same id, so that it can be changed on all of them together.
public struct Caption: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// May hold placeholders: {Date}, {Place}, {Filename}.
    public var text: String
    public var style: CaptionStyle
    /// From 0 to 1 across the paper, from the top left. x: the left edge, the middle or the right edge, by alignment.
    /// y: the middle between the top of the capitals and the last baseline.
    public var x: Double, y: Double
    public init(id: UUID = UUID(), text: String = "", style: CaptionStyle = .standard, x: Double = 0.5, y: Double = 0.5) {
        self.id = id; self.text = text; self.style = style; self.x = x; self.y = y
    }

    public enum Placeholder: String, CaseIterable, Sendable {
        case date = "{Date}", place = "{Place}", name = "{Filename}"
        /// The names from when the app was German live on in older projects.
        var names: [String] { [rawValue] + (self == .date ? ["{Datum}"] : self == .place ? ["{Ort}"] : ["{Dateiname}"]) }
    }

    public func uses(_ placeholder: Placeholder) -> Bool { placeholder.names.contains { text.range(of: $0, options: .caseInsensitive) != nil } }

    /// What gets printed. What the photo does not tell stays empty.
    public func written(_ facts: CaptionFacts?) -> String {
        Placeholder.allCases.reduce(text) { text, kind in kind.names.reduce(text) { $0.replacingOccurrences(of: $1, with: facts?[kind] ?? "", options: .caseInsensitive) } }
    }
}

/// What a photo tells for the placeholders.
public struct CaptionFacts: Equatable, Sendable {
    public var name: String, taken: Date?, place: String?
    public init(name: String, taken: Date? = nil, place: String? = nil) { self.name = name; self.taken = taken; self.place = place }

    static let locale = Locale(identifier: Locale.preferredLanguages.first ?? "en_US")

    subscript(_ placeholder: Caption.Placeholder) -> String? {
        switch placeholder {
        case .date:
            let format = DateFormatter()
            // As dates are written where the Mac is used, whatever language the app speaks.
            format.locale = Self.locale; format.setLocalizedDateFormatFromTemplate("ddMMyyyy")
            return taken.map(format.string)
        case .place: return place.flatMap { $0.isEmpty ? nil : $0 }
        case .name: return (name as NSString).deletingPathExtension
        }
    }
}

extension Photo {
    public var facts: CaptionFacts { CaptionFacts(name: name, taken: info.taken, place: info.place) }
}

// MARK: Where captions are

/// A place seen from a frame: inside it a part of the way, outside it a distance in dots.
private enum Along {
    case inside(Double), before(Double), after(Double)
    init(_ value: Double, _ start: Int, _ length: Int) {
        let from = value - Double(start)
        self = from < 0 ? .before(from) : from > Double(length) ? .after(from - Double(length)) : .inside(from / Double(length))
    }
    func value(_ start: Int, _ length: Int) -> Double {
        switch self {
        case .inside(let part): Double(start) + part * Double(length)
        case .before(let dots): Double(start) + dots
        case .after(let dots): Double(start + length) + dots
        }
    }
}

extension CGRect {
    init(_ rect: PixelRect) { self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
}

extension Card {
    /// The slot a caption belongs to: the nearest one with a photo. Its photo fills the placeholders.
    public func slot(of caption: Caption) -> Int? {
        let paper = orientation.paper, x = caption.x * Double(paper.width), y = caption.y * Double(paper.height)
        let all = Array(zip(slots, frames).enumerated()), filled = all.filter { $0.element.0.photoID != nil }
        return (filled.isEmpty ? all : filled).min { a, b in
            func distance(_ frame: PixelRect) -> Double {
                hypot(max(Double(frame.x) - x, 0, x - Double(frame.maxX)), max(Double(frame.y) - y, 0, y - Double(frame.maxY)))
            }
            return distance(a.element.1) < distance(b.element.1)
        }?.offset
    }

    public func photo(of caption: Caption) -> UUID? { slot(of: caption).flatMap { slots[$0].photoID } }

    /// Puts a caption of another card at the same place relative to a frame of this one, never off the paper.
    func placed(_ caption: Caption, from card: Card, slot: Int, at target: Int) -> Caption {
        let here = orientation.paper, there = card.orientation.paper
        guard card.frames.indices.contains(slot), frames.indices.contains(target) else { return caption }
        let old = card.frames[slot], new = frames[target], edge = Postcard.dots(mm: 2)
        var x = Along(caption.x * Double(there.width), old.x, old.width).value(new.x, new.width)
        var y = Along(caption.y * Double(there.height), old.y, old.height).value(new.y, new.height)
        // It was in the white beside its photo, and here is none, or the field of another photo: then onto its own.
        let spot = CGPoint(x: x, y: y), wasBeside = !CGRect(old).contains(CGPoint(x: caption.x * Double(there.width), y: caption.y * Double(there.height)))
        let isFree = CGRect(x: 0, y: 0, width: here.width, height: here.height).contains(spot) && !frames.contains { CGRect($0).contains(spot) }
        if wasBeside, !isFree {
            let place = placeForCaption(at: target)
            y = place.y * Double(here.height)
            if !(Double(new.x)...Double(new.maxX)).contains(x) { x = place.x * Double(here.width) }
        }
        var placed = caption
        placed.x = min(max(x, edge), Double(here.width) - edge) / Double(here.width)
        placed.y = min(max(y, edge), Double(here.height) - edge) / Double(here.height)
        return placed
    }

    /// Sets a caption, taken from another card, over the one with the same id.
    public mutating func take(_ caption: Caption, from card: Card) {
        let slot = card.slot(of: caption) ?? 0
        let new = card.frames == frames && card.orientation == orientation ? caption : placed(caption, from: card, slot: slot, at: min(slot, slots.count - 1))
        if let index = captions.firstIndex(where: { $0.id == caption.id }) { captions[index] = new } else { captions.append(new) }
    }

    /// After the card was turned: every caption stays with its frame.
    public mutating func keepCaptions(from old: Card) {
        guard old.orientation != orientation else { return }
        captions = old.captions.map { caption in old.slot(of: caption).map { placed(caption, from: old, slot: $0, at: min($0, slots.count - 1)) } ?? caption }
    }

    /// Where a new caption goes: into the white below a photo if there is enough of it, else onto the photo.
    public func placeForCaption(at slot: Int) -> (x: Double, y: Double, isOnPhoto: Bool) {
        let paper = orientation.paper, frame = frames[slot]
        let below = frames.filter { $0.y >= frame.maxY }.map(\.y) + cuts.y.filter { $0 >= frame.maxY } + [paper.height]
        let white = below.min()! - frame.maxY, hasRoom = Double(white) >= Postcard.dots(mm: 8)
        let y = hasRoom ? Double(frame.maxY) + Double(white) / 2 : Double(frame.maxY) - min(Postcard.dots(mm: 9), Double(frame.height) / 6)
        return ((Double(frame.x) + Double(frame.width) / 2) / Double(paper.width), y / Double(paper.height), !hasRoom)
    }

    /// The first photo without a caption, else the first photo.
    public var slotForCaption: Int {
        let filled = slots.indices.filter { slots[$0].photoID != nil }, taken = Set(captions.compactMap(slot(of:)))
        return filled.first { !taken.contains($0) } ?? filled.first ?? 0
    }

    public var slotsWithoutCaption: [Int] {
        let taken = Set(captions.compactMap(slot(of:)))
        return slots.indices.filter { slots[$0].photoID != nil && !taken.contains($0) }
    }

    /// The same caption for every photo that has none yet, at the same place relative to it.
    public mutating func repeatCaption(_ id: UUID) {
        guard let caption = captions.first(where: { $0.id == id }), let from = slot(of: caption) else { return }
        for slot in slotsWithoutCaption {
            var copy = placed(caption, from: self, slot: from, at: slot)
            copy.id = UUID()
            captions.append(copy)
        }
    }
}

extension Project {
    /// After photos were dealt out anew: every caption follows its photo.
    func handOn(captionsOf old: [Card], to fresh: inout [Card]) {
        guard old.contains(where: { !$0.captions.isEmpty }) else { return }
        for index in fresh.indices { fresh[index].captions = [] }
        for card in old { for caption in card.captions {
            guard let slot = card.slot(of: caption), let photo = card.slots[slot].photoID ?? card.photoIDs.first,
                  let index = fresh.firstIndex(where: { $0.photoIDs.contains(photo) }) else { continue }
            let new = fresh[index], isSame = new.layout == card.layout && new.orientation == card.orientation && new.frames == card.frames && new.slots == card.slots
            let target = new.slots.indices.contains(slot) && new.slots[slot].photoID == photo ? slot : new.slots.firstIndex { $0.photoID == photo } ?? 0
            var moved = isSame ? caption : new.placed(caption, from: card, slot: slot, at: target)
            if new.captions.contains(where: { $0.id == moved.id }) { moved.id = UUID() }
            fresh[index].captions.append(moved)
        } }
    }
}
