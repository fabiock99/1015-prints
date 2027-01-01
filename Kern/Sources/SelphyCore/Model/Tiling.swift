import CoreGraphics
import Foundation

/// How a collage divides its space: rows and columns inside each other. The fields, read in order, are the slots of the card.
public indirect enum Tiling: Codable, Equatable, Sendable {
    /// `aspect`: width by height of the photo in it.
    case field(aspect: Double)
    /// `shares`: how the length without the gaps is divided. A row has its parts side by side.
    case split(isRow: Bool, shares: [Double], parts: [Tiling])

    /// For a small drawing of the layout.
    public static let sample = Tiling.split(isRow: false, shares: [0.58, 0.42], parts: [
        .split(isRow: true, shares: [0.62, 0.38], parts: [.field(aspect: 1), .field(aspect: 1)]),
        .split(isRow: true, shares: [0.3, 0.3, 0.4], parts: [.field(aspect: 1), .field(aspect: 1), .field(aspect: 1)])])

    public var aspects: [Double] {
        switch self { case .field(let aspect): [aspect]; case .split(_, _, let parts): parts.flatMap(\.aspects) }
    }
    public var count: Int { switch self { case .field: 1; case .split(_, _, let parts): parts.reduce(0) { $0 + $1.count } } }

    /// Equal parts beside each other, when nothing better is known.
    static func plain(_ aspects: [Double]) -> Tiling {
        aspects.count == 1 ? .field(aspect: aspects[0]) : .split(isRow: true, shares: aspects.map { _ in 1 / Double(aspects.count) }, parts: aspects.map { .field(aspect: $0) })
    }

    // MARK: Dots

    /// The parts of a length: whole dots, every gap exactly as wide as asked for.
    private static func cut(_ start: Int, _ length: Int, _ shares: [Double], gap: Int) -> [(start: Int, length: Int)] {
        let net = max(shares.count, length - gap * (shares.count - 1)), total = shares.reduce(0, +)
        var sum = 0.0, last = 0
        return shares.enumerated().map { index, share in
            sum += share
            let next = Int((sum / total * Double(net)).rounded()), part = (start + last + index * gap, next - last)
            last = next
            return part
        }
    }

    /// The spaces of the direct parts.
    func rects(in rect: PixelRect, gap: Int) -> [PixelRect] {
        guard case .split(let isRow, let shares, let parts) = self else { return [rect] }
        return Self.cut(isRow ? rect.x : rect.y, isRow ? rect.width : rect.height, shares, gap: gap).prefix(parts.count).map {
            isRow ? PixelRect(x: $0.start, y: rect.y, width: $0.length, height: rect.height) : PixelRect(x: rect.x, y: $0.start, width: rect.width, height: $0.length)
        }
    }

    public func frames(in rect: PixelRect, gap: Int) -> [PixelRect] {
        guard case .split(_, _, let parts) = self else { return [rect] }
        return zip(parts, rects(in: rect, gap: gap)).flatMap { $0.frames(in: $1, gap: gap) }
    }

    /// A line between two parts that can be moved.
    public struct Divider: Equatable, Sendable {
        /// The way to the split, and which of its gaps it is.
        public var path: [Int], index: Int
        /// Between things side by side: moved left and right.
        public var isRow: Bool
        /// The gap itself; the space of both parts together.
        public var gap: PixelRect, span: PixelRect
    }

    public func dividers(in rect: PixelRect, gap: Int, path: [Int] = []) -> [Divider] {
        guard case .split(let isRow, _, let parts) = self else { return [] }
        let rects = rects(in: rect, gap: gap)
        let own = (0..<parts.count - 1).map { index in
            let a = rects[index], b = rects[index + 1]
            return isRow ? Divider(path: path, index: index, isRow: true, gap: PixelRect(x: a.maxX, y: a.y, width: b.x - a.maxX, height: a.height), span: PixelRect(x: a.x, y: a.y, width: b.maxX - a.x, height: a.height))
                : Divider(path: path, index: index, isRow: false, gap: PixelRect(x: a.x, y: a.maxY, width: a.width, height: b.y - a.maxY), span: PixelRect(x: a.x, y: a.y, width: a.width, height: b.maxY - a.y))
        }
        return own + zip(parts, rects).enumerated().flatMap { $0.element.0.dividers(in: $0.element.1, gap: gap, path: path + [$0.offset]) }
    }

    /// How long this must be so that no field gets shorter than `least`.
    func shortest(across isRow: Bool, least: Double, gap: Double) -> Double {
        guard case .split(let own, let shares, let parts) = self else { return least }
        let needs = parts.map { $0.shortest(across: isRow, least: least, gap: gap) }
        guard own == isRow else { return needs.max()! }
        let total = shares.reduce(0, +)
        return zip(needs, shares).map { $0 / ($1 / total) }.max()! + gap * Double(parts.count - 1)
    }

    /// Moves a divider so that the part before it gets this length. Only the two parts beside it change.
    func moving(_ divider: Divider, to length: Double, gap: Int, least: Double) -> Tiling {
        change(at: divider.path) { tiling in
            guard case .split(let isRow, var shares, let parts) = tiling, shares.indices.contains(divider.index + 1) else { return tiling }
            let i = divider.index, both = Double((isRow ? divider.span.width : divider.span.height) - gap)
            let from = parts[i].shortest(across: isRow, least: least, gap: Double(gap)), to = both - parts[i + 1].shortest(across: isRow, least: least, gap: Double(gap))
            guard from <= to, both > 0 else { return tiling }
            let sum = shares[i] + shares[i + 1], part = min(max(length, from), to) / both
            shares[i] = sum * part; shares[i + 1] = sum * (1 - part)
            return .split(isRow: isRow, shares: shares, parts: parts)
        }
    }

    private func change(at path: [Int], _ body: (Tiling) -> Tiling) -> Tiling {
        guard let first = path.first else { return body(self) }
        guard case .split(let isRow, let shares, var parts) = self, parts.indices.contains(first) else { return self }
        parts[first] = parts[first].change(at: Array(path.dropFirst()), body)
        return .split(isRow: isRow, shares: shares, parts: parts)
    }

    // MARK: Fields

    /// The same division with other photos.
    func with(aspects: [Double]) -> Tiling {
        var rest = aspects[...]
        func fill(_ tiling: Tiling) -> Tiling {
            switch tiling {
            case .field(let old): .field(aspect: rest.popFirst() ?? old)
            case .split(let isRow, let shares, let parts): .split(isRow: isRow, shares: shares, parts: parts.map(fill))
            }
        }
        return fill(self)
    }

    /// Without one field; its neighbours take the space. nil: it was the only one.
    func removing(_ index: Int) -> Tiling? {
        guard case .split(let isRow, var shares, var parts) = self else { return nil }
        var start = 0
        for i in parts.indices {
            let count = parts[i].count
            if index < start + count {
                if let left = parts[i].removing(index - start) { parts[i] = left } else { parts.remove(at: i); shares.remove(at: i) }
                return parts.count == 1 ? parts[0] : .split(isRow: isRow, shares: shares, parts: parts)
            }
            start += count
        }
        return self
    }

    /// Divides one field in two; the new one comes right after it.
    func dividing(_ index: Int, isRow: Bool) -> Tiling {
        guard case .split(let own, let shares, var parts) = self else {
            guard case .field(let aspect) = self else { return self }
            let half = isRow ? aspect / 2 : aspect * 2
            return .split(isRow: isRow, shares: [0.5, 0.5], parts: [self, .field(aspect: half)])
        }
        var start = 0
        for i in parts.indices {
            let count = parts[i].count
            if index < start + count { parts[i] = parts[i].dividing(index - start, isRow: isRow); break }
            start += count
        }
        return .split(isRow: own, shares: shares, parts: parts)
    }

    // MARK: Photos as they are

    /// With all photos whole, the width follows from the height: width = a * height + b.
    private func shape(gap: Double) -> (a: Double, b: Double) {
        guard case .split(let isRow, _, let parts) = self else { return (aspects[0], 0) }
        let shapes = parts.map { $0.shape(gap: gap) }, gaps = gap * Double(parts.count - 1)
        if isRow { return (shapes.reduce(0) { $0 + $1.a }, shapes.reduce(gaps) { $0 + $1.b }) }
        let sum = shapes.reduce(0) { $0 + 1 / $1.a }
        return (1 / sum, (shapes.reduce(0) { $0 + $1.b / $1.a } - gaps) / sum)
    }

    /// The largest size inside this one where every photo is whole.
    func whole(in width: Double, _ height: Double, gap: Double) -> (width: Double, height: Double) {
        let (a, b) = shape(gap: gap), tall = min(height, (width - b) / a)
        return (a * tall + b, tall)
    }

    /// Shares that cut off as little as possible in this size. nil: the gaps leave no room.
    func fitted(to width: Double, _ height: Double, gap: Double) -> Tiling? {
        guard case .split(let isRow, _, let parts) = self else { return width > 0 && height > 0 ? self : nil }
        let shapes = parts.map { $0.shape(gap: gap) }, net = (isRow ? width : height) - gap * Double(parts.count - 1)
        let wanted = shapes.map { isRow ? $0.a * height + $0.b : (width - $0.b) / $0.a }, sum = wanted.reduce(0, +)
        guard net > 0, wanted.allSatisfy({ $0 > 0 }) else { return nil }
        var fresh: [Tiling] = []
        for (part, length) in zip(parts, wanted) {
            guard let part = part.fitted(to: isRow ? length / sum * net : width, isRow ? height : length / sum * net, gap: gap) else { return nil }
            fresh.append(part)
        }
        return .split(isRow: isRow, shares: wanted.map { $0 / sum }, parts: fresh)
    }
}

// MARK: On a card

extension Card {
    /// Fields stay at least this large, in millimetres, when lines or borders are moved.
    static let leastField = 8.0

    /// The space of the collage and how it is divided. With whole photos the border varies, the gaps do not.
    var collage: (rect: PixelRect, tiling: Tiling, gap: Int) {
        let paper = orientation.paper, edge = Int(Postcard.dots(mm: margins.outer).rounded()), gap = Int(Postcard.dots(mm: margins.inner).rounded())
        let rect = PixelRect(x: edge, y: edge, width: paper.width - 2 * edge, height: paper.height - 2 * edge), tiling = tiling ?? .sample
        guard fit == .whole, self.tiling != nil else { return (rect, tiling, gap) }
        let size = tiling.whole(in: Double(rect.width), Double(rect.height), gap: Double(gap))
        guard size.width > 1, size.height > 1, let fitted = tiling.fitted(to: size.width, size.height, gap: Double(gap)) else { return (rect, tiling, gap) }
        let width = min(rect.width, Int(size.width.rounded())), height = min(rect.height, Int(size.height.rounded()))
        return (PixelRect(x: rect.x + (rect.width - width) / 2, y: rect.y + (rect.height - height) / 2, width: width, height: height), fitted, gap)
    }

    /// The lines that can be moved. With whole photos there are none: the photos decide.
    public var dividers: [Tiling.Divider] {
        guard layout == .shuffle, fit == .fill, tiling != nil else { return [] }
        let collage = collage
        return collage.tiling.dividers(in: collage.rect, gap: collage.gap)
    }

    /// `place`: where the middle of the gap should be, in dots across or down the card.
    public mutating func move(_ divider: Tiling.Divider, to place: Double) {
        let gap = collage.gap, start = Double(divider.isRow ? divider.span.x : divider.span.y)
        tiling = tiling?.moving(divider, to: place - Double(gap) / 2 - start, gap: gap, least: Postcard.dots(mm: Self.leastField))
    }

    /// The widest space between the photos of a collage that leaves every one large enough.
    public var largestInner: Double {
        guard layout == .shuffle, let tiling else { return 10 }
        let width = Postcard.millimetres(dots: Double(orientation.paper.width)) - 2 * margins.outer, height = Postcard.millimetres(dots: Double(orientation.paper.height)) - 2 * margins.outer
        return stride(from: 10, to: 0, by: -0.5).first {
            tiling.shortest(across: true, least: Self.leastField, gap: $0) <= width && tiling.shortest(across: false, least: Self.leastField, gap: $0) <= height
        } ?? 0
    }

    var largestCollageOuter: Double {
        guard let tiling else { return 20 }
        func room(_ dots: Int, _ isRow: Bool) -> Double { Postcard.millimetres(dots: Double(dots)) - tiling.shortest(across: isRow, least: Self.leastField, gap: margins.inner) }
        return max(0, min(20, (min(room(orientation.paper.width, true), room(orientation.paper.height, false))).rounded(.down) / 2))
    }

    /// One more, empty field, taken from the largest.
    public mutating func addField() {
        guard layout == .shuffle, let tiling, slots.count < LayoutKind.shuffle.slotCount else { return }
        let old = self, frames = frames
        guard let largest = frames.indices.max(by: { frames[$0].width * frames[$0].height < frames[$1].width * frames[$1].height }) else { return }
        self.tiling = tiling.dividing(largest, isRow: frames[largest].width > frames[largest].height)
        slots.insert(Slot(photoID: nil), at: largest + 1)
        captions = captions.map { settled($0, from: old) { $0 > largest ? $0 + 1 : $0 } }
    }

    public mutating func removeField(_ index: Int) {
        guard layout == .shuffle, slots.count > 1, slots.indices.contains(index), let left = tiling?.removing(index) else { return }
        let old = self
        tiling = left; slots.remove(at: index)
        captions = captions.map { settled($0, from: old) { $0 == index ? nil : $0 > index ? $0 - 1 : $0 } }
    }

    /// The same photos in another arrangement. Writing goes along with its photo, or stays in the border.
    public func arranged(_ proposal: Shuffle.Proposal) -> Card {
        var card = self
        card.tiling = proposal.tiling
        // The proposal may be older than the last crop or pin: only the order and the turning come from it.
        var left = slots
        card.slots = proposal.slots.map { new in
            guard let index = left.firstIndex(where: { $0.photoID == new.photoID }) else { return new }
            var slot = left.remove(at: index)
            // A crop belongs to the photo as it lay.
            if slot.isTurned != new.isTurned { slot.crop = nil }
            slot.isTurned = new.isTurned
            return slot
        }
        card.captions = captions.map { card.settled($0, from: self) { old in proposal.slots.firstIndex { $0.photoID == slots[old].photoID } } }
        return card
    }

    private func settled(_ caption: Caption, from old: Card, slot: (Int) -> Int?) -> Caption {
        let paper = orientation.paper, spot = CGPoint(x: caption.x * Double(paper.width), y: caption.y * Double(paper.height))
        let wasOnPhoto = old.frames.contains { CGRect($0).contains(spot) }
        if old.orientation == orientation, !wasOnPhoto, !frames.contains(where: { CGRect($0).contains(spot) }) { return caption }
        guard let from = old.slot(of: caption), let to = slot(from) else { return caption }
        return placed(caption, from: old, slot: from, at: to)
    }
}
