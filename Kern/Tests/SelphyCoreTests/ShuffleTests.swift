import CoreGraphics
import Foundation
import Testing
@testable import SelphyCore

@Suite struct ShuffleTests {
    let files = Fixtures()
    static let mixes: [[Double]] = [[1.5], [0.667], [1.5, 0.667], [1.5, 1.5, 0.667, 1, 1.778]]

    private func setUp(_ count: Int, _ mix: [Double] = mixes[2], _ orientation: CardOrientation = .portrait, fit: FitMode = .fill) -> (card: Card, aspect: (UUID) -> Double) {
        let ids = (0..<count).map { _ in UUID() }, shapes = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, mix[$0 % mix.count]) })
        return (Card(layout: .shuffle, orientation: orientation, fit: fit, slots: ids.map { Slot(photoID: $0) }), { shapes[$0]! })
    }
    private func check(_ card: Card, _ what: String) {
        let frames = card.frames, (rect, _, gap) = card.collage
        #expect(frames.count == card.slots.count, "\(what)")
        for (index, frame) in frames.enumerated() {
            // At the border, or exactly one gap away from a neighbour, on every side.
            func touches(_ side: (PixelRect) -> Bool) -> Bool { frames.contains(where: side) }
            #expect(frame.x == rect.x || touches { $0.maxX + gap == frame.x && $0.y < frame.maxY && $0.maxY > frame.y }, "\(what) links \(index)")
            #expect(frame.maxX == rect.maxX || touches { $0.x - gap == frame.maxX && $0.y < frame.maxY && $0.maxY > frame.y }, "\(what) rechts \(index)")
            #expect(frame.y == rect.y || touches { $0.maxY + gap == frame.y && $0.x < frame.maxX && $0.maxX > frame.x }, "\(what) oben \(index)")
            #expect(frame.maxY == rect.maxY || touches { $0.y - gap == frame.maxY && $0.x < frame.maxX && $0.maxX > frame.x }, "\(what) unten \(index)")
            for other in frames[(index + 1)...] { #expect(!CGRect(frame).insetBy(dx: 0.1, dy: 0.1).intersects(CGRect(other)), "\(what) Überlappung") }
        }
    }

    @Test(arguments: 2...12) func everyNumberOfPhotosGivesSeveralExactProposals(_ count: Int) {
        for (number, mix) in Self.mixes.enumerated() { for orientation in [CardOrientation.portrait, .landscape] {
            let (card, aspect) = setUp(count, mix, orientation), what = "\(count) Bilder, Mischung \(number), \(orientation)"
            let proposals = Shuffle.proposals(for: card, count: 6, seed: 7, tries: 1200, aspect: aspect)
            #expect(proposals.count >= (count == 2 ? 4 : 6), "\(what): \(proposals.count)")
            for (index, proposal) in proposals.enumerated() {
                let made = card.arranged(proposal)
                check(made, what)
                #expect(Set(made.photoIDs) == Set(card.photoIDs) && made.tiling!.aspects == made.slots.map { aspect($0.photoID!) }, "\(what)")
                #expect(!proposals[..<index].contains(proposal))
            }
        } }
    }

    @Test func littleIsCutOffAndNothingIsTiny() {
        var worst = 0.0
        for count in 3...12 { for mix in Self.mixes {
            // The app chooses the way round, so here too the better one counts.
            let best = [CardOrientation.portrait, .landscape].map { orientation -> (Double, Double) in
                let (card, aspect) = setUp(count, mix, orientation), made = card.arranged(Shuffle.proposals(for: card, count: 1, seed: 3, aspect: aspect)[0])
                let kept = zip(made.frames, made.tiling!.aspects).map { frame, own in let shape = Double(frame.width) / Double(frame.height); return min(shape / own, own / shape) }
                let sizes = made.frames.map { Double($0.width * $0.height) }
                return (1 - kept.reduce(0, +) / Double(count), sizes.min()! / (sizes.reduce(0, +) / Double(count)))
            }.min { $0.0 < $1.0 }!
            worst = max(worst, best.0)
            // Three photos of one shape cannot fill this card better than to three quarters, five not quite.
            #expect(best.0 < (count == 3 ? 0.25 : count == 5 ? 0.12 : 0.08) && best.1 > 0.25, "\(count) \(mix): \(best)")
        } }
        print("MESSUNG Shuffle, größter mittlerer Beschnitt: \(Int(worst * 1000)) Promille")
    }

    @Test func wholePhotosStayWholeWithExactGaps() {
        for count in [2, 3, 5, 9, 12] {
            let (card, aspect) = setUp(count, Self.mixes[3], .landscape, fit: .whole)
            for proposal in Shuffle.proposals(for: card, count: 6, seed: 5, aspect: aspect) {
                let made = card.arranged(proposal)
                check(made, "\(count) ganze Bilder")
                // Only the rounding to dots: at most one dot on each side.
                for (frame, own) in zip(made.frames, made.tiling!.aspects) { #expect(abs(Double(frame.width) - Double(frame.height) * own) < 2.6, "\(frame) \(own)") }
                #expect(made.dividers.isEmpty)
            }
        }
    }

    @Test func mixingAgainShowsSomethingNew() {
        let (card, aspect) = setUp(6)
        let first = Shuffle.proposals(for: card, count: 6, seed: 1, aspect: aspect), second = Shuffle.proposals(for: card, count: 6, seed: 2, avoiding: first, aspect: aspect)
        #expect(second.count == 6 && second.allSatisfy { new in !first.contains { $0.tiling == new.tiling } })
        #expect(Shuffle.proposals(for: card, count: 6, seed: 1, aspect: aspect) == first)
    }

    @Test func pinnedPhotosStay() {
        var (card, aspect) = setUp(7)
        card = card.arranged(Shuffle.proposals(for: card, count: 1, seed: 4, aspect: aspect)[0])
        for pins in [[0], [3], [1, 5]] {
            var card = card
            for pin in pins { card.slots[pin].isPinned = true }
            let all = Shuffle.proposals(for: card, count: 6, seed: 9, aspect: aspect)
            #expect(all.count >= 4)
            for proposal in all { for pin in pins {
                let made = card.arranged(proposal), place = made.slots.firstIndex { $0.photoID == card.slots[pin].photoID }!
                check(made, "angepinnt")
                let (a, b) = (made.frames[place], card.frames[pin])
                #expect(made.slots[place].isPinned && abs(a.x - b.x) <= 1 && abs(a.y - b.y) <= 1 && abs(a.maxX - b.maxX) <= 1 && abs(a.maxY - b.maxY) <= 1, "\(pins): \(a) \(b)")
            } }
        }
    }

    @Test func turningHappensOnlyWhenAllowed() {
        var (card, aspect) = setUp(5, [1.5, 1.5, 1.5, 1.5, 0.667])
        #expect(Shuffle.proposals(for: card, count: 6, seed: 1, aspect: aspect).allSatisfy { !$0.slots.contains(where: \.isTurned) })
        card.mayTurn = true
        let all = Shuffle.proposals(for: card, count: 6, seed: 1, aspect: aspect)
        #expect(all.contains { $0.slots.contains(where: \.isTurned) })
        for proposal in all { for (slot, own) in zip(proposal.slots, proposal.tiling.aspects) { #expect(own == (slot.isTurned ? 1 / aspect(slot.photoID!) : aspect(slot.photoID!))) } }
    }

    @Test func movingALineChangesOnlyItsNeighbours() {
        var (card, aspect) = setUp(8)
        card = card.arranged(Shuffle.proposals(for: card, count: 1, seed: 6, aspect: aspect)[0])
        #expect(card.dividers.count >= 4)
        for divider in card.dividers {
            var moved = card
            let middle = Double(divider.isRow ? divider.gap.x : divider.gap.y) + Double(card.collage.gap) / 2
            moved.move(divider, to: middle + 25)
            check(moved, "verschoben")
            for (a, b) in zip(card.frames, moved.frames) where !CGRect(divider.span).contains(CGRect(a)) { #expect(a == b) }
            // Pulled far beyond: every field stays at least 8 mm.
            for far in [-5000.0, 5000] {
                moved.move(divider, to: far)
                check(moved, "weit verschoben")
                let least = moved.frames.map { min($0.width, $0.height) }.min()!
                #expect(least >= Int(Postcard.dots(mm: 8)) - 1, "\(least)")
            }
        }
    }

    @Test func marginsNeverSqueezeAFieldAway() {
        var (card, aspect) = setUp(12)
        card = card.arranged(Shuffle.proposals(for: card, count: 1, seed: 6, aspect: aspect)[0])
        card.margins.outer = card.largestOuter; card.margins.inner = card.largestInner
        check(card, "größte Ränder")
        #expect(card.frames.allSatisfy { min($0.width, $0.height) >= Int(Postcard.dots(mm: 7)) })
    }

    @Test func fieldsCanBeAddedAndTakenAway() {
        var (card, aspect) = setUp(3)
        card = card.arranged(Shuffle.proposals(for: card, count: 1, seed: 6, aspect: aspect)[0])
        card.addField()
        check(card, "ein Feld mehr")
        #expect(card.slots.count == 4 && card.slots.count { $0.photoID == nil } == 1)
        // Mixing closes the empty field.
        #expect(Shuffle.proposals(for: card, count: 1, seed: 1, aspect: aspect)[0].slots.count == 3)
        while card.slots.count > 1 { card.removeField(0); check(card, "ein Feld weniger") }
        card.removeField(0)
        #expect(card.slots.count == 1)
    }

    private func project(_ shapes: [(Int, Int)]) throws -> Project {
        var project = Project(name: "Collage")
        for (width, height) in shapes { project.add(try PhotoLocator.photo(at: files.save(Fixtures.image(width, height) { _, _ in (9, 9, 9) }))) }
        return project
    }

    @Test func thirteenPhotosAreTwoEvenCollages() throws {
        var project = try project(Array(repeating: (30, 20), count: 13))
        project.arrange(Set(project.cards.map(\.id)), as: .shuffle)
        project.cards.removeAll(where: \.isSingle)
        #expect(project.cards.map(\.slots.count) == [7, 6])
        for card in project.cards { check(card, "aus dem Projekt") }
        project.arrange(Set(project.cards.map(\.id)), as: .whiteBorder)
        #expect(project.cards.count == 13 && project.cards.allSatisfy { $0.tiling == nil })
    }

    @Test func turningTheCardOrPhotosArrangesAnew() throws {
        var project = try project([(30, 20), (20, 30), (30, 20), (20, 20), (30, 20)])
        project.arrange(Set(project.cards.map(\.id)), as: .shuffle)
        project.cards.removeAll(where: \.isSingle)
        project.cards[0].slots[1].isPinned = true
        let before = project.cards[0], id = before.id
        project.reshuffle(id, mayTurn: true, seed: 3)
        let place = try #require(project.cards[0].slots.firstIndex { $0.isPinned })
        #expect(project.cards[0].mayTurn && project.cards[0].slots[place].photoID == before.slots[1].photoID && abs(project.cards[0].frames[place].x - before.frames[1].x) <= 1)
        project.reshuffle(id, orientation: before.orientation == .portrait ? .landscape : .portrait, seed: 3)
        #expect(project.cards[0].orientation != before.orientation && Set(project.cards[0].photoIDs) == Set(before.photoIDs))
        check(project.cards[0], "gedrehte Karte")
    }

    @Test func aCollageIsSavedAndSwappingKeepsTheShapesRight() throws {
        var project = try project([(30, 20), (20, 30), (30, 20), (20, 20)])
        project.arrange(Set(project.cards.map(\.id)), as: .shuffle)
        project.cards.removeAll(where: \.isSingle)
        project.swapSlots(card: project.cards[0].id, 0, 3)
        let card = project.cards[0]
        let shapes = card.slots.map { slot in let p = project.photos.first { $0.id == slot.photoID }!.info.pixels; return Double(p.width) / Double(p.height) }
        #expect(card.tiling!.aspects == shapes)
        let store = try ProjectStore(folder: files.folder.appending(path: "P"))
        store.save(project); store.finish()
        #expect(try store.load(project.id) == project)
    }

    @Test func aTurnedPhotoIsPrintedTurned() throws {
        // Left half red, right half blue; the lower left corner green.
        let image = Fixtures.image(60, 40) { x, y in x < 20 && y >= 20 ? (0, 200, 0) : x < 30 ? (200, 0, 0) : (0, 0, 200) }
        for orientation in 1...8 {
            let url = files.save(image, orientation: orientation), id = UUID()
            func sheet(_ turned: Bool) throws -> Bitmap {
                let shape = (orientation >= 5) != turned ? 40.0 / 60 : 60.0 / 40
                return try SheetRenderer.paper(Card(layout: .shuffle, orientation: .portrait, fit: .whole, slots: [Slot(photoID: id, isTurned: turned)], tiling: .field(aspect: shape))) { _ in .init(url: url) }
            }
            let (straight, turned) = (try sheet(false), try sheet(true))
            func at(_ sheet: Bitmap, _ card: Card, _ x: Double, _ y: Double) -> [Int] { let f = card.frames[0]; return sheet.color(f.x + Int(x * Double(f.width)), f.y + Int(y * Double(f.height))) }
            func card(_ turned: Bool) -> Card { Card(layout: .shuffle, orientation: .portrait, fit: .whole, slots: [Slot(photoID: id, isTurned: turned)], tiling: .field(aspect: (orientation >= 5) != turned ? 40.0 / 60 : 1.5)) }
            for (x, y) in [(0.1, 0.1), (0.9, 0.1), (0.1, 0.9), (0.9, 0.9), (0.7, 0.3)] {
                // A quarter turn clockwise: the top left goes to the top right.
                #expect(distance(at(straight, card(false), x, y), at(turned, card(true), 1 - y, x)) < 12, "Lage \(orientation) bei \(x), \(y)")
            }
        }
    }

    @Test func writingStaysWithItsPhotoOrInTheBorder() {
        var (card, aspect) = setUp(5)
        let all = Shuffle.proposals(for: card, count: 6, seed: 6, aspect: aspect)
        card = card.arranged(all[0])
        let frame = card.frames[2], owner = card.slots[2].photoID
        card.captions = [Caption(text: "Bild", x: (Double(frame.x) + 0.5 * Double(frame.width)) / 1181, y: (Double(frame.y) + 0.8 * Double(frame.height)) / 1748), Caption(text: "Rand", x: 0.5, y: 0.987)]
        for proposal in all[1...] {
            let made = card.arranged(proposal)
            #expect(made.photo(of: made.captions[0]) == owner && made.captions[1] == card.captions[1])
        }
    }

    @Test func anOlderProposalKeepsNewerCropsAndPins() {
        var (card, aspect) = setUp(4)
        let all = Shuffle.proposals(for: card, count: 2, seed: 6, aspect: aspect), crop = Crop(zoom: 2, centerX: 0.4, centerY: 0.4), photo = card.slots[1].photoID
        card.slots[1].crop = crop; card.slots[1].isPinned = true
        let slot = card.arranged(all[1]).slots.first { $0.photoID == photo }
        #expect(slot?.crop == crop && slot?.isPinned == true)
    }

    @Test func isFastEnough() {
        let (card, aspect) = setUp(12, Self.mixes[3]), clock = ContinuousClock()
        print("MESSUNG Shuffle mit 12 Bildern: \(clock.measure { _ = Shuffle.proposals(for: card, count: 6, seed: 1, aspect: aspect) })")
    }
}
