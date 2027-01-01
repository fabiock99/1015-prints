import Foundation
import Testing
@testable import SelphyCore

@Suite struct LayoutTests {
    func card(_ kind: LayoutKind, _ orientation: CardOrientation = .portrait, margins: Margins = .standard, cut: Bool = false) -> Card {
        Card(layout: kind, orientation: kind.orientation ?? orientation, margins: margins, slots: [], isCutApart: cut)
    }
    func mm(_ dots: Int) -> Double { Postcard.millimetres(dots: Double(dots)) }

    /// How many photos fit, and how large they get.
    @Test(arguments: [(LayoutKind.borderless, 100.0, 148.0), (.whiteBorder, 92, 140), (.grid1x2, 92, 69), (.grid2x2, 45, 69), (.grid2x4, 45, 33.5),
                      (.booth2x4, 42, 33.5), (.booth2x3, 42, 45.33), (.polaroidSquare, 66, 66), (.polaroidTall, 66, 80), (.passport, 35, 45)])
    func measuresOfTheTable(_ kind: LayoutKind, _ width: Double, _ height: Double) {
        let frames = card(kind).frames
        #expect(frames.count == kind.slotCount)
        for frame in frames {
            #expect(abs(mm(frame.width) - width) <= 0.09 && abs(mm(frame.height) - height) <= 0.09)
            #expect(frame.size == frames[0].size)
        }
    }

    /// Once a bug: the borders stayed as they were for cutting.
    @Test(arguments: [LayoutKind.grid1x2, .grid2x2, .grid2x4]) func cuttingApartAndBackChangesNothing(_ kind: LayoutKind) throws {
        for margins in [Margins.standard, Margins(outer: 20, inner: 3)] {
            let before = card(kind, margins: margins)
            var now = before
            now.cutApart(true)
            #expect(now.isCutApart && now.margins.outer <= now.largestOuter && now.frames != before.frames)
            // Also when the border was changed meanwhile, and the project was saved and opened again.
            now.margins.outer = 6
            now = try JSONDecoder().decode(Card.self, from: JSONEncoder().encode(now))
            now.cutApart(false)
            #expect(now == before)
        }
    }

    @Test func everyLayoutStaysOnThePaperWithoutOverlap() {
        // Collages have tests of their own.
        for kind in LayoutKind.allCases where kind != .shuffle { for orientation in [CardOrientation.portrait, .landscape] { for cut in [false, true] { for outer in [0.0, 2, 4, 9.5, 20] { for inner in [0.0, 2, 10] {
            var card = card(kind, orientation, margins: Margins(outer: outer, inner: inner), cut: cut)
            card.margins.outer = min(outer, card.largestOuter)
            let paper = card.orientation.paper, frames = card.frames
            #expect(frames.count == kind.slotCount)
            for (i, a) in frames.enumerated() {
                #expect(a.x >= 0 && a.y >= 0 && a.maxX <= paper.width && a.maxY <= paper.height && mm(a.width) > 11.8 && mm(a.height) > 11.8, "\(kind) \(orientation) \(cut) \(outer) \(inner)")
                for b in frames.dropFirst(i + 1) { #expect(a.maxX <= b.x || b.maxX <= a.x || a.maxY <= b.y || b.maxY <= a.y) }
            }
            for mark in card.cutMarks {
                #expect(mark.x >= 0 && mark.y >= 0 && mark.maxX <= paper.width && mark.maxY <= paper.height)
                #expect(frames.allSatisfy { mark.maxX <= $0.x || mark.x >= $0.maxX || mark.maxY <= $0.y || mark.y >= $0.maxY }, "mark on a photo: \(kind)")
            }
        } } } } }
    }

    /// After cutting, every piece has the same white on all sides.
    @Test(arguments: [LayoutKind.booth2x4, .booth2x3]) func stripsHaveEvenBorders(_ kind: LayoutKind) {
        let card = card(kind), frames = card.frames, middle = Double(card.orientation.paper.width) / 2
        #expect(abs(Double(frames[0].x) - (middle - Double(frames[0].maxX))) <= 1)
        let right = frames[kind.stripLength!]
        #expect(abs((Double(right.x) - middle) - Double(1181 - right.maxX)) <= 1.5)
        #expect(abs(mm(right.x - frames[0].maxX) - 8) <= 0.09)
        // Down the strip first.
        #expect(frames[1].x == frames[0].x && abs(mm(frames[1].y - frames[0].maxY) - 2) <= 0.09)
    }

    @Test func cutApartGridHasEvenBorders() {
        let card = card(.grid2x2, cut: true), first = card.frames[0], cuts = card.cuts
        #expect(cuts.x.count == 1 && cuts.y.count == 1)
        #expect(abs(cuts.x[0] - first.maxX - first.x) <= 1 && abs(cuts.y[0] - first.maxY - first.y) <= 1)
    }

    @Test func polaroidsHaveTheirFinalSize() {
        let square = card(.polaroidSquare), frame = square.frames[0]
        #expect(abs(mm(square.cuts.x[0]) - 74) <= 0.09 && abs(mm(square.cuts.y[0]) - 90) <= 0.09)
        #expect(abs(mm(square.cuts.y[0] - frame.maxY) - 20) <= 0.09 && abs(mm(frame.x) - 4) <= 0.09 && abs(mm(frame.y) - 4) <= 0.09)
        let tall = card(.polaroidTall)
        #expect(abs(mm(1181 - tall.frames[0].maxY) - 16) <= 0.09)
    }

    @Test func passportPhotosTouch() {
        let frames = card(.passport).frames
        #expect(frames[1].x == frames[0].maxX && frames[4].y == frames[0].maxY)
        #expect(card(.passport).cuts.x.count == 5 && card(.passport).cuts.y.count == 3)
    }

    @Test func bordersAreNoneOrWideEnough() {
        #expect(Margins.validOuter(0.4, upTo: 20) == 0 && Margins.validOuter(1.2, upTo: 20) == 2 && Margins.validOuter(4.3, upTo: 20) == 4.5 && Margins.validOuter(50, upTo: 13.5) == 13.5)
    }

    @Test func cutMarksArePrinted() throws {
        let files = Fixtures(), url = files.save(Fixtures.image(300, 200) { _, _ in (0, 0, 0) }), id = UUID()
        var card = card(.booth2x4); card.slots = (0..<8).map { _ in Slot(photoID: id) }
        #expect(try SheetRenderer.paper(card) { _ in .init(url: url) }.color(590, 5) == [120, 120, 120])
        card.hasCutMarks = false
        #expect(try SheetRenderer.paper(card) { _ in .init(url: url) }.color(590, 5) == [255, 255, 255])
    }
}

@Suite struct ArrangeTests {
    func project(_ shapes: [(Int, Int)]) -> Project {
        var project = Project(name: "x")
        for (i, s) in shapes.enumerated() {
            project.add(Photo(bookmark: nil, path: "/\(i).jpg", fileSize: 0, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: s.0, height: s.1), colour: .sRGB)))
        }
        return project
    }
    let wide = (6000, 4000), tall = (4000, 6000)
    func ids(_ project: Project) -> Set<UUID> { Set(project.cards.map(\.id)) }

    /// The cards with several fields.
    func sheets(_ project: Project) -> [Card] { project.cards.filter { !$0.isSingle } }
    func singles(_ project: Project) -> [Card] { project.cards.filter(\.isSingle) }

    @Test func everyPhotoKeepsItsOwnCard() {
        var project = project(Array(repeating: wide, count: 8)); let photos = project.photos.map(\.id), own = project.cards
        #expect(project.arrange(ids(project), as: .booth2x4).count == 1)
        #expect(sheets(project).map { $0.slots.map(\.photoID) } == [photos] && singles(project) == own)
        // Another layout for the sheet changes the sheet, it does not add one more.
        let sheet = sheets(project)[0].id
        project.arrange([sheet], as: .grid2x4)
        #expect(sheets(project).map(\.id) == [sheet] && singles(project) == own)
        // Back to single photos: the sheet dissolves, nothing is there twice.
        #expect(project.arrange([sheet], as: .borderless) == Set(own.map(\.id)))
        #expect(project.cards.map(\.id) == own.map(\.id) && project.cards.allSatisfy { $0.layout == .borderless })
    }

    @Test func aPhotoWithoutACardOfItsOwnGetsOneWhenASheetDissolves() {
        var project = project([wide, tall]); let photos = project.photos.map(\.id)
        project.arrange(ids(project), as: .grid1x2)
        project.cards.removeAll(where: \.isSingle)
        project.arrange(ids(project), as: .whiteBorder)
        #expect(project.cards.map(\.photoIDs) == photos.map { [$0] })
    }

    @Test func photosForOneStripFillBothButEveryFieldIsFree() {
        var project = project(Array(repeating: wide, count: 5)); let photos = project.photos.map(\.id)
        let id = project.arrange(Set(project.cards.prefix(4).map(\.id)), as: .booth2x4).first!
        func slots() -> [UUID?] { project.cards.first { $0.id == id }!.slots.map(\.photoID) }
        #expect(slots() == Array(photos.prefix(4)) + Array(photos.prefix(4)))
        project.put(photos[4], card: id, slot: 5)
        #expect(slots()[1] == photos[1] && slots()[5] == photos[4])
        project.swapSlots(card: id, 0, 6)
        #expect(slots()[0] == photos[2] && slots()[6] == photos[0] && slots()[2] == photos[2] && slots()[4] == photos[0])
    }

    @Test func sixAndEightDifferentPhotosFitTheBooth() {
        for (kind, count) in [(LayoutKind.booth2x3, 6), (.booth2x4, 8), (.booth2x4, 6)] {
            var project = project(Array(repeating: wide, count: count))
            project.arrange(ids(project), as: kind)
            #expect(sheets(project).count == 1 && sheets(project)[0].photoIDs == project.photos.map(\.id))
            #expect(sheets(project)[0].slots.count { $0.photoID == nil } == kind.slotCount - count)
        }
    }

    @Test func equalStripsAreCroppedTogetherUntilTheyDiffer() {
        var project = project(Array(repeating: wide, count: 4)), crop = Crop(zoom: 2)
        let id = project.arrange(ids(project), as: .booth2x4).first!
        func card() -> Card { project.cards.first { $0.id == id }! }
        project.setCrop(crop, card: id, slot: 1)
        #expect(card().slots.map(\.crop) == [nil, crop, nil, nil, nil, crop, nil, nil])
        project.put(project.photos[0].id, card: id, slot: 5); crop.zoom = 3
        project.setCrop(crop, card: id, slot: 1)
        #expect(card().slots[1].crop == crop && card().slots[5].crop == nil)
    }

    @Test func onePhotoLeavesRoomForOthers() {
        for kind in [LayoutKind.grid1x2, .grid2x2, .grid2x4, .polaroidSquare, .polaroidTall] {
            var project = project([wide, tall]); let other = project.photos[1].id
            let id = project.arrange([project.cards[0].id], as: kind).first!
            func card() -> Card { project.cards.first { $0.id == id }! }
            #expect(card().slots.filter { $0.photoID == nil }.count == kind.slotCount - 1)
            #expect(card().emptySlot(after: 0) == 1)
            project.put(other, card: id, slot: 1)
            #expect(card().photoIDs == project.photos.map(\.id))
            project.fillEmpty(card: id, from: 1)
            #expect(card().slots.dropFirst().allSatisfy { $0.photoID == other } && card().slots[0].photoID == project.photos[0].id)
        }
    }

    @Test func passportsStayAlike() {
        var project = project([tall, tall]); let crop = Crop(zoom: 2)
        let made = project.arrange(ids(project), as: .passport)
        #expect(made.count == 2 && sheets(project).allSatisfy { $0.slots.count == 8 && $0.photoIDs.count == 1 } && singles(project).count == 2)
        project.setCrop(crop, card: sheets(project)[0].id, slot: 3)
        #expect(sheets(project)[0].slots.allSatisfy { $0.crop == crop })
    }

    @Test func leftoversStayEmpty() {
        var project = project(Array(repeating: tall, count: 5))
        project.arrange(ids(project), as: .grid2x2)
        #expect(sheets(project).count == 2 && sheets(project)[1].slots.filter { $0.photoID == nil }.count == 3)
    }

    @Test func aDesignIsCroppedOnlyWhenAsked() {
        var project = project([(1200, 1748)])
        project.arrange(ids(project), as: .design)
        #expect(project.cards[0].fit == .whole)
        project.cards[0].fit = .fill
        let place = CropGeometry.place(photo: project.photos[0].info.pixels, in: project.cards[0].frames[0], crop: .centred, fit: .fill)
        #expect(place.target == project.cards[0].frames[0])
        project.arrange(ids(project), as: .borderless)
        #expect(project.cards[0].fit == .fill)
    }

    @Test func olderProjectsGetTheirSinglePhotosBack() throws {
        let files = Fixtures(), store = try ProjectStore(folder: files.folder); var project = project([wide, tall, wide])
        project.arrange(Set(project.cards.prefix(2).map(\.id)), as: .grid1x2)
        project.cards.removeAll { $0.isSingle && $0.photoIDs != [project.photos[2].id] }
        #expect(project.cards.count == 2)
        for (version, count) in [(6, 4), (7, 2)] {
            var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as! [String: Any]
            json["version"] = version
            try JSONSerialization.data(withJSONObject: json).write(to: files.folder.appending(path: "\(project.id.uuidString).json"))
            let read = try store.load(project.id)
            #expect(read.cards.count == count && project.cards.allSatisfy(read.cards.contains) && read.cards.last?.layout == .grid1x2)
        }
    }

    @Test func theCardLiesSoThatLittleIsCutOff() {
        var tallOnes = project([tall, tall]); tallOnes.arrange(ids(tallOnes), as: .grid1x2)
        #expect(sheets(tallOnes)[0].orientation == .landscape)
        var wideOnes = project([wide, wide]); wideOnes.arrange(ids(wideOnes), as: .grid1x2)
        #expect(sheets(wideOnes)[0].orientation == .portrait)
    }

    @Test func otherCardsAreNotTouched() {
        var project = project([wide, tall, wide]); let first = project.cards[0], last = project.cards[2]
        project.arrange([project.cards[1].id], as: .borderless)
        #expect(project.cards[0] == first && project.cards[2] == last && project.cards[1].layout == .borderless)
    }

    @Test func aCropBelongsToPhotoAndLayout() {
        var project = project([tall]); let crop = Crop(zoom: 2, centerX: 0.4, centerY: 0.3)
        project.setCrop(crop, card: project.cards[0].id, slot: 0)
        project.arrange(ids(project), as: .borderless)
        #expect(project.cards[0].slots[0].crop == nil)
        project.arrange(ids(project), as: .whiteBorder)
        #expect(project.cards[0].slots[0].crop == crop)
    }

    @Test func aPhotoOnTwoCardsKeepsThemApart() {
        var project = project([wide]); let copy = project.duplicateCards(ids(project)).first!
        let first = project.cards[0].id
        project.prints.append(PrintRecord(cardID: first, photoIDs: [project.photos[0].id], date: .now, layout: nil, outcome: .confirmed))
        #expect(project.isPrinted(project.cards[0]) && !project.isPrinted(project.cards.first { $0.id == copy }!))
    }

    @Test func aProjectOfVersion1StillOpens() throws {
        let files = Fixtures(), store = try ProjectStore(folder: files.folder), project = project([tall])
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as! [String: Any]
        json["version"] = 1
        var card = (json["cards"] as! [[String: Any]])[0]
        card["isCutApart"] = nil; card["hasCutMarks"] = nil
        card["slots"] = [["photoID": project.photos[0].id.uuidString, "crop": ["zoom": 1, "centerX": 0.5, "centerY": 0.5]]]
        json["cards"] = [card]
        try JSONSerialization.data(withJSONObject: json).write(to: files.folder.appending(path: "\(project.id.uuidString).json"))
        #expect(try store.load(project.id) == project)
    }
}

@Suite struct AutoCropTests {
    let frame = PixelRect(x: 0, y: 0, width: 496, height: 395)

    @Test func withoutFacesTheMiddleStays() { #expect(AutoCrop.crop(photo: PixelSize(width: 4000, height: 6000), faces: [], frame: frame) == .centred) }

    @Test func aHeadAtTheTopIsKept() {
        let photo = PixelSize(width: 4000, height: 6000), face = UnitRect(x: 0.4, y: 0.1, width: 0.2, height: 0.12)
        let place = CropGeometry.place(photo: photo, faces: [face], in: frame, crop: nil, fit: .fill)
        #expect(Double(place.source.y) <= (0.1 - 0.12 * 0.4) * 6000 && Double(place.source.maxY) >= 0.22 * 6000)
    }

    @Test func aHeadInTheMiddleMovesNothing() {
        #expect(AutoCrop.crop(photo: PixelSize(width: 4000, height: 6000), faces: [UnitRect(x: 0.4, y: 0.45, width: 0.1, height: 0.08)], frame: frame) == .centred)
    }

    static let portrait = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Referenz/selphyC1500print/Packaging/TestPhotos/portrait-flowers.png").standardizedFileURL
    @Test(.enabled(if: FileManager.default.fileExists(atPath: portrait.path))) func aRealFaceIsFound() throws {
        let faces = AutoCrop.faces(in: try PhotoReader.thumbnail(of: Self.portrait, longSide: 1024))
        let face = try #require(faces.first)
        #expect(faces.count == 1 && (0.3...0.7).contains(face.x + face.width / 2) && (0.3...0.8).contains(face.y + face.height / 2))
    }
}

@Suite struct CardOrderTests {
    @Test func singlePhotosComeFirst() {
        var project = Project(name: nil)
        let photos = (0..<3).map { _ in Photo(bookmark: nil, path: "/x/\(UUID().uuidString).jpg", fileSize: 0, fileDate: .now, info: PhotoInfo(pixels: PixelSize(width: 300, height: 200), colour: .sRGB)) }
        photos.forEach { project.add($0) }
        let sheet = Card(layout: .grid1x2, orientation: .portrait, slots: photos.prefix(2).map { Slot(photoID: $0.id) }), second = Card(layout: .polaroidTall, orientation: .portrait, slots: [Slot(photoID: photos[2].id), Slot(photoID: nil)])
        let single = project.cards
        project.cards = [sheet, single[2], single[0], second, single[1]]
        project.sortCards()
        #expect(project.cards.map(\.id) == (single + [sheet, second]).map(\.id))
        // A copy stays beside its original.
        let copy = project.duplicateCards([single[0].id]).first
        project.sortCards()
        #expect(project.cards.map(\.id) == [single[0].id, copy, single[1].id, single[2].id, sheet.id, second.id])
    }
}
