import CoreGraphics
import Foundation

/// The same start gives the same numbers, so that a result can be repeated.
public struct SeededNumbers: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Collages by trial: many divisions are thrown, the ones that cut off little and look balanced are kept, and of these
/// some that differ from each other.
public enum Shuffle {
    public static let most = 12

    public struct Proposal: Equatable, Sendable {
        public var tiling: Tiling, slots: [Slot]
        public init(tiling: Tiling, slots: [Slot]) { self.tiling = tiling; self.slots = slots }
    }

    private struct Try { var proposal: Proposal, frames: [CGRect], photos: [Int], cost: Double }

    /// `aspect`: width by height of a photo as it is. Empty slots are closed. `avoiding`: already seen.
    public static func proposals(for card: Card, count: Int, seed: UInt64, avoiding: [Proposal] = [], tries: Int = 2500, aspect: (UUID) -> Double) -> [Proposal] {
        search(card, count: count, seed: seed, avoiding: avoiding, tries: tries, aspect: aspect).map(\.proposal)
    }

    /// The best arrangement and how well the card's shape suits it; lower is better.
    static func best(for card: Card, seed: UInt64, tries: Int = 400, aspect: (UUID) -> Double) -> (proposal: Proposal, cost: Double)? {
        search(card, count: 1, seed: seed, avoiding: [], tries: tries, aspect: aspect).first.map { ($0.proposal, $0.cost) }
    }

    private static func search(_ card: Card, count: Int, seed: UInt64, avoiding: [Proposal], tries: Int, aspect: (UUID) -> Double) -> [Try] {
        var numbers = SeededNumbers(seed: seed), old = card.tiling, slots = card.slots
        for index in slots.indices.reversed() where slots[index].photoID == nil { old = old?.removing(index); slots.remove(at: index) }
        guard !slots.isEmpty else { return [] }
        var plain = card; plain.fit = .fill
        let area = plain.collage.rect, gap = Double(plain.collage.gap), isWhole = card.fit == .whole
        let aspects = slots.map { slot in slot.photoID.map(aspect) ?? 1 }
        let pinned = Set(slots.indices.filter { slots[$0].isPinned }), before = old.flatMap { old in
            old.count == slots.count ? { var c = card; c.tiling = old; c.slots = slots; return c.frames.map(CGRect.init) }() : nil
        }

        func rated(_ tiling: Tiling, _ order: [Int], turned: [Bool]) -> Try? {
            var trial = card
            trial.tiling = tiling
            let frames = trial.frames.map { CGRect($0) }, own = tiling.aspects, sizes = frames.map { $0.width * $0.height }, mean = sizes.reduce(0, +) / Double(sizes.count)
            guard frames.allSatisfy({ min($0.width, $0.height) >= Postcard.dots(mm: 10) }) else { return nil }
            let lost = zip(frames, own).map { frame, own in 1 - min(frame.width / frame.height / own, own / (frame.width / frame.height)) }
            var cost = isWhole ? 1 - sizes.reduce(0, +) / Double(area.width * area.height) : lost.reduce(0, +) / Double(lost.count) + lost.max()! * 0.7
            // Balanced: some larger, some smaller, but none tiny.
            let spread = sizes.map { log($0 / mean) }
            cost += 0.12 * (spread.reduce(0) { $0 + $1 * $1 } / Double(spread.count)).squareRoot() + 1.5 * max(0, 0.45 - sizes.min()! / mean)
            cost += 0.02 * Double(turned.count { $0 })
            if let before { for (place, photo) in order.enumerated() where pinned.contains(photo) { cost += 0.5 * (1 - overlap(frames[place], before[photo])) } }
            let placed = zip(order, turned).map { photo, isTurned in var slot = slots[photo]; slot.isTurned = isTurned; return slot }
            return Try(proposal: Proposal(tiling: tiling, slots: placed), frames: frames, photos: order, cost: cost)
        }

        var found: [Try] = []
        for _ in 0..<(slots.count == 1 ? 1 : tries) {
            var order: [Int] = []
            // A pinned photo stays as it lies.
            let turned = slots.map { slot in slot.isPinned ? slot.isTurned : card.mayTurn && Bool.random(using: &numbers) }
            let seen = zip(aspects, turned).map { $1 ? 1 / $0 : $0 }
            let tiling: Tiling?
            if !pinned.isEmpty, let old, old.count == slots.count {
                tiling = remix(old, area: area, gap: Int(gap), pinned: pinned, aspects: seen, order: &order, using: &numbers)
            } else {
                order = Array(slots.indices).shuffled(using: &numbers)
                tiling = throwing(order.map { seen[$0] }, isRow: .random(using: &numbers), using: &numbers).fitted(to: Double(area.width), Double(area.height), gap: gap)
                    .map { isWhole || Double.random(in: 0..<1, using: &numbers) > 0.3 ? $0 : loosened($0, using: &numbers) }
            }
            if let tiling, let rated = rated(tiling, order, turned: order.map { turned[$0] }) { found.append(rated) }
        }
        // Nothing fits, for instance with very wide gaps: the photos in a plain row are better than nothing.
        guard !found.isEmpty else {
            let slots = slots.map { var slot = $0; slot.isTurned = false; return slot }
            return [Try(proposal: Proposal(tiling: .plain(aspects), slots: slots), frames: [], photos: Array(slots.indices), cost: 9)]
        }
        found.sort { $0.cost < $1.cost }
        guard count > 1 || !avoiding.isEmpty else { return [found[0]] }
        return varied(found, count: count, avoiding: avoiding.compactMap { proposal in
            guard proposal.slots.count == slots.count else { return nil }
            var trial = card
            trial.tiling = proposal.tiling
            return Try(proposal: proposal, frames: trial.frames.map(CGRect.init), photos: proposal.slots.map { slot in slots.firstIndex { $0.photoID == slot.photoID } ?? 0 }, cost: 0)
        })
    }

    // MARK: Throwing

    /// Photos in groups, the groups in groups, rows and columns in turn.
    private static func throwing(_ aspects: [Double], isRow: Bool, using numbers: inout SeededNumbers) -> Tiling {
        guard aspects.count > 1 else { return .field(aspect: aspects[0]) }
        let dice = Double.random(in: 0..<1, using: &numbers), groups = min(aspects.count, dice < 0.45 ? 2 : dice < 0.8 ? 3 : 4)
        let ends = Array(Array(1..<aspects.count).shuffled(using: &numbers).prefix(groups - 1)).sorted() + [aspects.count]
        var start = 0, parts: [Tiling] = []
        for end in ends { parts.append(throwing(Array(aspects[start..<end]), isRow: !isRow, using: &numbers)); start = end }
        return .split(isRow: isRow, shares: parts.map { _ in 1 / Double(parts.count) }, parts: parts)
    }

    /// One line somewhere else: cuts off a little more, but few photos then have more than one arrangement.
    private static func loosened(_ tiling: Tiling, using numbers: inout SeededNumbers) -> Tiling {
        guard case .split(let isRow, var shares, var parts) = tiling else { return tiling }
        let inner = parts.indices.filter { parts[$0].count > 1 }
        if let part = inner.randomElement(using: &numbers), Bool.random(using: &numbers) { parts[part] = loosened(parts[part], using: &numbers) } else {
            shares[Int.random(in: shares.indices, using: &numbers)] *= exp(Double.random(in: -0.4...0.4, using: &numbers))
        }
        let sum = shares.reduce(0, +)
        return .split(isRow: isRow, shares: shares.map { $0 / sum }, parts: parts)
    }

    /// Pinned photos keep their place; what lies between them is thrown anew.
    private static func remix(_ old: Tiling, area: PixelRect, gap: Int, pinned: Set<Int>, aspects: [Double], order: inout [Int], using numbers: inout SeededNumbers) -> Tiling? {
        struct Group { var parts: Range<Int>, isFree: Bool, length: Double }
        func isFree(_ tiling: Tiling, _ start: Int) -> Bool { !(start..<start + tiling.count).contains(where: pinned.contains) }
        func groups(_ isRow: Bool, _ parts: [Tiling], _ rects: [PixelRect], _ start: Int) -> [Group] {
            var all: [Group] = [], first = start
            for (index, part) in parts.enumerated() {
                let free = isFree(part, first), length = Double(isRow ? rects[index].width : rects[index].height)
                if free, let last = all.last, last.isFree { all[all.count - 1] = Group(parts: last.parts.lowerBound..<index + 1, isFree: true, length: last.length + length + Double(gap)) } else { all.append(Group(parts: index..<index + 1, isFree: free, length: length)) }
                first += part.count
            }
            return all
        }
        func free(_ tiling: Tiling, _ rect: PixelRect, _ start: Int) -> Int {
            guard case .split(let isRow, _, let parts) = tiling, !isFree(tiling, start) else { return isFree(tiling, start) ? 1 : 0 }
            let rects = tiling.rects(in: rect, gap: gap), all = groups(isRow, parts, rects, start)
            return all.reduce(0) { $0 + ($1.isFree ? 1 : free(parts[$1.parts.lowerBound], rects[$1.parts.lowerBound], start + parts[..<$1.parts.lowerBound].reduce(0) { $0 + $1.count })) }
        }
        var pool = aspects.indices.filter { !pinned.contains($0) }.shuffled(using: &numbers)
        let spaces = free(old, area, 0)
        // How many photos each free space gets: at least one.
        var counts = [Int](repeating: 1, count: spaces)
        if spaces > 0 { for _ in 0..<(pool.count - spaces) { counts[Int.random(in: 0..<spaces, using: &numbers)] += 1 } }

        func build(_ tiling: Tiling, _ rect: PixelRect, _ start: Int) -> Tiling? {
            if isFree(tiling, start) {
                let mine = Array(pool.prefix(counts.removeFirst()))
                pool.removeFirst(mine.count); order += mine
                return throwing(mine.map { aspects[$0] }, isRow: .random(using: &numbers), using: &numbers).fitted(to: Double(rect.width), Double(rect.height), gap: Double(gap))
            }
            guard case .split(let isRow, _, let parts) = tiling else { order.append(start); return .field(aspect: aspects[start]) }
            let rects = tiling.rects(in: rect, gap: gap), all = groups(isRow, parts, rects, start)
            var fresh: [Tiling] = []
            for group in all {
                let first = group.parts.lowerBound, leaf = start + parts[..<first].reduce(0) { $0 + $1.count }, from = rects[first], to = rects[group.parts.upperBound - 1]
                let space = PixelRect(x: from.x, y: from.y, width: to.maxX - from.x, height: to.maxY - from.y)
                guard let part = build(parts[first], space, leaf) else { return nil }
                fresh.append(part)
            }
            guard fresh.count > 1 else { return fresh[0] }
            let sum = all.reduce(0) { $0 + $1.length }
            return .split(isRow: isRow, shares: all.map { $0.length / sum }, parts: fresh)
        }
        return build(old, area, 0)
    }

    // MARK: Choosing

    static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let both = a.intersection(b)
        guard !both.isNull else { return 0 }
        let shared = both.width * both.height
        return shared / (a.width * a.height + b.width * b.height - shared)
    }

    /// The best first; then only what differs clearly from everything chosen, with ever less strict rules until there are enough.
    private static func varied(_ found: [Try], count: Int, avoiding: [Try]) -> [Try] {
        func division(_ a: Try, _ b: Try) -> Double { a.frames.reduce(0) { sum, frame in sum + (b.frames.map { overlap(frame, $0) }.max() ?? 0) } / Double(a.frames.count) }
        func places(_ a: Try, _ b: Try) -> Double {
            var there = [Int: CGRect](); for (photo, frame) in zip(b.photos, b.frames) { there[photo] = frame }
            return zip(a.photos, a.frames).reduce(0) { sum, one in sum + (there[one.0].map { overlap(one.1, $0) } ?? 0) } / Double(a.frames.count)
        }
        var chosen: [Try] = []
        let best = found[0].cost, field = Array(found.prefix(500))
        let rules: [(Double, (Try, Try) -> Bool)] = [(0.15, { division($0, $1) < 0.7 }), (0.25, { division($0, $1) < 0.8 }), (0.25, { places($0, $1) < 0.6 }), (.infinity, { places($0, $1) < 0.9 })]
        for (limit, differs) in rules {
            for one in limit == .infinity ? found : field where chosen.count < count && one.cost <= best + limit { if (chosen + avoiding).allSatisfy({ differs(one, $0) }) { chosen.append(one) } }
            if chosen.count == count { break }
        }
        // Everything has been seen: then again from the start.
        if chosen.isEmpty { chosen = [found[0]] }
        return chosen
    }
}

extension Project {
    private func aspect(_ id: UUID) -> Double { photos.first { $0.id == id }.map { Double($0.info.pixels.width) / Double($0.info.pixels.height) } ?? 1 }

    /// Ways to arrange the photos of a collage.
    public func proposals(for card: Card, count: Int = 6, seed: UInt64, avoiding: [Shuffle.Proposal] = []) -> [Shuffle.Proposal] {
        let known = Dictionary(card.photoIDs.map { ($0, aspect($0)) }, uniquingKeysWith: { a, _ in a })
        return Shuffle.proposals(for: card, count: count, seed: seed, avoiding: avoiding) { known[$0] ?? 1 }
    }

    /// The best collage of these photos on a card. `orientation` nil: the one that suits them better.
    func shuffled(_ card: Card, photos: [UUID], orientation: CardOrientation?, seed: UInt64) -> Card {
        let tries = (orientation.map { [$0] } ?? [.portrait, .landscape]).compactMap { orientation -> (card: Card, cost: Double)? in
            var trial = card
            trial.orientation = orientation
            trial.slots = photos.map { id in card.slots.first { $0.photoID == id } ?? Slot(photoID: id, crop: crop(of: id, in: .shuffle)) }
            for index in trial.slots.indices { trial.slots[index].isPinned = false }
            trial.tiling = nil; trial.captions = []
            guard let best = Shuffle.best(for: trial, seed: seed, aspect: aspect) else { return nil }
            trial.tiling = best.proposal.tiling; trial.slots = best.proposal.slots
            return (trial, best.cost)
        }
        var best = tries.min { $0.cost < $1.cost }?.card ?? card
        best.captions = card.captions
        return best
    }

    /// Arranges a collage anew after the card was turned, or photos may be turned now.
    public mutating func reshuffle(_ id: UUID, orientation: CardOrientation? = nil, mayTurn: Bool? = nil, seed: UInt64 = .random(in: 0 ... .max)) {
        guard let index = cards.firstIndex(where: { $0.id == id }), cards[index].layout == .shuffle else { return }
        let old = [cards[index]]
        var card = cards[index]
        if let mayTurn { card.mayTurn = mayTurn }
        // The same shape of card: pinned photos keep their place.
        if orientation ?? card.orientation == card.orientation, let first = proposals(for: card, count: 1, seed: seed).first { cards[index] = card.arranged(first); return }
        var fresh = [shuffled(card, photos: card.photoIDs, orientation: orientation ?? card.orientation, seed: seed)]
        handOn(captionsOf: old, to: &fresh)
        cards[index] = fresh[0]
    }

    /// The shapes of the photos may have changed: another photo in a field, or an edited file.
    public mutating func updateAspects() {
        for index in cards.indices where cards[index].layout == .shuffle { updateAspects(of: index) }
    }

    mutating func updateAspects(of index: Int) {
        guard cards[index].layout == .shuffle, let tiling = cards[index].tiling else { return }
        let fresh = zip(cards[index].slots, tiling.aspects).map { slot, old in slot.photoID.map { slot.isTurned ? 1 / aspect($0) : aspect($0) } ?? old }
        if fresh != tiling.aspects { cards[index].tiling = tiling.with(aspects: fresh) }
    }
}
