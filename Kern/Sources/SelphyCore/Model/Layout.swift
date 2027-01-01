import Foundation

public enum LayoutKind: String, Codable, CaseIterable, Sendable {
    case borderless, whiteBorder, design
    case grid1x2, grid2x2, grid2x4
    case booth2x4, booth2x3
    case polaroidSquare, polaroidTall
    case passport
    case shuffle

    public var slotCount: Int {
        switch self {
        case .borderless, .whiteBorder, .design: 1
        case .grid1x2, .polaroidSquare, .polaroidTall: 2
        case .grid2x2: 4
        case .booth2x3: 6
        case .grid2x4, .booth2x4, .passport: 8
        // At most: a collage has as many as it has photos.
        case .shuffle: Shuffle.most
        }
    }

    /// The photos of one strip of the photo booth.
    public var stripLength: Int? { isBooth ? slotCount / 2 : nil }

    /// The way the card must lie; nil: both are possible.
    public var orientation: CardOrientation? {
        switch self { case .booth2x4, .booth2x3: .portrait; case .polaroidSquare, .polaroidTall, .passport: .landscape; default: nil }
    }

    /// Columns and rows of the upright card; a lying one has them the other way round.
    var grid: (columns: Int, rows: Int)? {
        switch self { case .grid1x2: (1, 2); case .grid2x2: (2, 2); case .grid2x4, .booth2x4: (2, 4); case .booth2x3: (2, 3); default: nil }
    }

    public var isGrid: Bool { self == .grid1x2 || self == .grid2x2 || self == .grid2x4 }
    public var isBooth: Bool { self == .booth2x4 || self == .booth2x3 }
    public var isPolaroid: Bool { self == .polaroidSquare || self == .polaroidTall }
    /// The others have fixed measures.
    public var hasOuterMargin: Bool { self == .whiteBorder || isGrid || isBooth || self == .shuffle }
}

private func dots(_ mm: Double) -> Int { Int(Postcard.dots(mm: mm).rounded()) }

extension Card {
    /// The frames on the paper as the card is looked at, in the order of the slots.
    public var frames: [PixelRect] {
        let paper = orientation.paper
        switch layout {
        case .borderless, .design:
            return [PixelRect(x: 0, y: 0, width: paper.width, height: paper.height)]
        case .whiteBorder:
            let edge = dots(margins.outer)
            return [PixelRect(x: edge, y: edge, width: paper.width - 2 * edge, height: paper.height - 2 * edge)]
        case .grid1x2, .grid2x2, .grid2x4, .booth2x4, .booth2x3:
            let edge = dots(margins.outer), upright = layout.grid!
            let (columns, rows) = orientation == .portrait ? upright : (upright.rows, upright.columns)
            let inner = dots(margins.inner), apart = 2 * edge
            let x = Self.fields(columns, across: paper.width, edge: edge, gap: layout.isBooth || isCutApart ? apart : inner)
            let y = Self.fields(rows, across: paper.height, edge: edge, gap: isCutApart && layout.isGrid ? apart : inner)
            // A strip of the photo booth is read downwards, a grid line by line.
            return layout.isBooth ? x.flatMap { x in y.map { PixelRect(x: x.start, y: $0.start, width: x.length, height: $0.length) } }
                : y.flatMap { y in x.map { PixelRect(x: $0.start, y: y.start, width: $0.length, height: y.length) } }
        case .polaroidSquare, .polaroidTall:
            let half = paper.width / 2, width = dots(66), height = dots(layout == .polaroidSquare ? 66 : 80)
            return [0, half].map { PixelRect(x: $0 + (half - width) / 2, y: dots(4), width: width, height: height) }
        case .shuffle:
            let collage = collage
            return collage.tiling.frames(in: collage.rect, gap: collage.gap)
        case .passport:
            let width = dots(35), height = dots(45), left = (paper.width - 4 * width) / 2, top = (paper.height - 2 * height) / 2
            return (0..<8).map { PixelRect(x: left + $0 % 4 * width, y: top + $0 / 4 * height, width: width, height: height) }
        }
    }

    /// Fields of equal size; what does not divide goes to the edges, half to each.
    private static func fields(_ count: Int, across length: Int, edge: Int, gap: Int) -> [(start: Int, length: Int)] {
        let field = (length - 2 * edge - (count - 1) * gap) / count
        let start = (length - count * field - (count - 1) * gap) / 2
        return (0..<count).map { (start + $0 * (field + gap), field) }
    }

    /// The widest border that leaves every photo at least 12 mm.
    public var largestOuter: Double {
        if layout == .shuffle { return largestCollageOuter }
        guard let upright = layout.grid else { return 20 }
        let (columns, rows) = orientation == .portrait ? upright : (upright.rows, upright.columns)
        let width = Postcard.millimetres(dots: Double(orientation.paper.width)), height = Postcard.millimetres(dots: Double(orientation.paper.height))
        func limit(_ length: Double, _ count: Int, apart: Bool) -> Double {
            apart ? (length - 12 * Double(count)) / Double(2 * count) : (length - 12 * Double(count) - margins.inner * Double(count - 1)) / 2
        }
        let least = min(limit(width, columns, apart: layout.isBooth || isCutApart), limit(height, rows, apart: isCutApart && layout.isGrid))
        return min(20, (least * 2).rounded(.down) / 2)
    }

    /// Where the card is cut, in dots across and down.
    public var cuts: (x: [Int], y: [Int]) {
        let paper = orientation.paper, frames = frames
        switch layout {
        case .borderless, .whiteBorder, .design, .shuffle: return ([], [])
        case .booth2x4, .booth2x3: return ([paper.width / 2], [])
        case .grid1x2, .grid2x2, .grid2x4:
            guard isCutApart, margins.outer > 0 else { return ([], []) }
            func between(_ edges: [(Int, Int)]) -> [Int] {
                let sorted = Dictionary(edges, uniquingKeysWith: { a, _ in a }).sorted { $0.key < $1.key }
                return zip(sorted, sorted.dropFirst()).map { ($0.value + $1.key) / 2 }
            }
            return (between(frames.map { ($0.x, $0.maxX) }), between(frames.map { ($0.y, $0.maxY) }))
        case .polaroidSquare: return ([paper.width / 2], [dots(90)])
        case .polaroidTall: return ([paper.width / 2], [])
        case .passport:
            return (Array(Set(frames.flatMap { [$0.x, $0.maxX] })).sorted(), Array(Set(frames.flatMap { [$0.y, $0.maxY] })).sorted())
        }
    }

    /// Fine lines at the edge of the card that show where to cut. They never touch a photo.
    public var cutMarks: [PixelRect] {
        guard hasCutMarks else { return [] }
        let paper = orientation.paper, frames = frames, cuts = cuts
        let top = min(dots(2.5), (frames.map(\.y).min() ?? 0) * 3 / 4), left = min(dots(2.5), (frames.map(\.x).min() ?? 0) * 3 / 4)
        guard top > 0, left > 0 else { return [] }
        return cuts.x.flatMap { [PixelRect(x: $0 - 1, y: 0, width: 2, height: top), PixelRect(x: $0 - 1, y: paper.height - top, width: 2, height: top)] }
            + cuts.y.flatMap { [PixelRect(x: 0, y: $0 - 1, width: left, height: 2), PixelRect(x: paper.width - left, y: $0 - 1, width: left, height: 2)] }
    }
}
