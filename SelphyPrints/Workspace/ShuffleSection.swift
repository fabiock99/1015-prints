import AppKit
import SelphyCore
import SwiftUI

/// The suggestions for a collage, side by side.
struct ShuffleSection: View {
    let model: ProjectModel
    let card: Card
    @State private var isMixing = false

    var body: some View {
        FoldSection("Suggestions", info: [
            InfoNote(nil, "Six ways to arrange your photos. Click one to use it, or shuffle again for six new ones."),
            InfoNote("Pinned Photos", "They stay in place when shuffling."),
            InfoNote("Lines", "Drag the lines between the photos to make one bigger. Hold ⌘ to move them freely."),
            InfoNote("Rotate Photos", "Some photos may lie on their side if they fit better that way."),
            InfoNote("Frame", "Adds an empty frame for another photo, up to \(Shuffle.most).")
        ], key: "opensSuggestions", startsOpen: true) {
            if card.photoIDs.count < 2 { Text("Select several photos and click Shuffle again.").font(.callout) }
            HStack {
                Button("Shuffle Again", systemImage: "shuffle") {
                    isMixing = true
                    Task { await model.mixAgain(); isMixing = false }
                }
                .disabled(isMixing)
                Spacer()
                Button("Frame", systemImage: "plus") { model.changeCard(card.id, "Add frame") { $0.addField() } }
                    .disabled(card.slots.count >= Shuffle.most).help("An empty frame for another photo. At most \(Shuffle.most) photos")
            }
            let shape = Double(card.orientation.paper.width) / Double(card.orientation.paper.height)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, proposal in
                    let isChosen = proposal.tiling == card.tiling && proposal.slots.map(\.photoID) == card.slots.map(\.photoID)
                    Button { model.use(proposal) } label: {
                        CardView(model: model, card: card.arranged(proposal), isLarge: false)
                            .frame(maxWidth: .infinity)
                            .padding(5)
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(isChosen ? 0.7 : 0), lineWidth: 2) }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Suggestion").accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            // Room for them from the start, so that nothing jumps.
            .frame(minHeight: 2 * (75 / shape + 10) + 8, alignment: .top)
            .padding(.horizontal, -4)
            Toggle("Rotate Photos", isOn: Binding { card.mayTurn } set: { model.reshuffle("Rotate Photos", mayTurn: $0) })
                .help("Some photos may lie on their side if they fit better that way")
        }
        .task(id: ProjectModel.ProposalsKey(card)) { await model.findProposals() }
    }

    /// Only those that fit the photos on the card now.
    private var shown: [Shuffle.Proposal] { model.proposalsKey == ProjectModel.ProposalsKey(card) ? model.proposals : [] }
}

/// The lines between the photos of a collage, to be dragged. On the screen only.
struct DividerLayer: View {
    let model: ProjectModel
    let card: Card
    @State private var active: Int?
    /// From the pointer to the middle of the gap.
    @State private var grip: Double?
    private static let space = "dividers"

    var body: some View {
        GeometryReader { space in
            let scale = space.size.width / Double(card.orientation.paper.width), dividers = card.dividers
            ForEach(Array(dividers.enumerated()), id: \.offset) { index, divider in
                let gap = divider.gap.scaled(scale), wide = max(12, divider.isRow ? gap.width : gap.height)
                let size = divider.isRow ? CGSize(width: wide, height: max(8, gap.height - 14)) : CGSize(width: max(8, gap.width - 14), height: wide)
                Capsule().fill(Color(white: 0.45)).frame(width: divider.isRow ? 3 : nil, height: divider.isRow ? nil : 3)
                    .overlay { Capsule().stroke(.white, lineWidth: 1) }
                    .frame(width: divider.isRow ? 3 : min(44, size.width), height: divider.isRow ? min(44, size.height) : 3)
                    .opacity(active == index ? 1 : 0)
                    .frame(width: size.width, height: size.height)
                    .contentShape(.rect)
                    .pointerStyle(divider.isRow ? .columnResize : .rowResize)
                    .onHover { if model.drag == nil { active = $0 ? index : (active == index ? nil : active) } }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space)).onChanged { drag in
                        let middle = Double(divider.isRow ? divider.gap.x : divider.gap.y) + Double(divider.isRow ? divider.gap.width : divider.gap.height) / 2
                        // Only at the start: afterwards the line has moved.
                        let grip = grip ?? middle - (divider.isRow ? drag.startLocation.x : drag.startLocation.y) / scale
                        self.grip = grip; active = index
                        move(divider, to: (divider.isRow ? drag.location.x : drag.location.y) / scale + grip, among: dividers, scale: scale)
                    }.onEnded { _ in grip = nil; active = nil })
                    .position(x: gap.midX, y: gap.midY)
            }
        }
        .coordinateSpace(.named(Self.space))
    }

    /// Catches on the middle of the card and in line with other lines. Not with Cmd.
    private func move(_ divider: Tiling.Divider, to place: Double, among all: [Tiling.Divider], scale: Double) {
        var place = place
        if !NSEvent.modifierFlags.contains(.command) {
            let paper = card.orientation.paper
            let lines = all.filter { $0.isRow == divider.isRow && !$0.path.starts(with: divider.path) }.map { Double($0.isRow ? $0.gap.x + $0.gap.maxX : $0.gap.y + $0.gap.maxY) / 2 } + [Double(divider.isRow ? paper.width : paper.height) / 2]
            if let near = lines.min(by: { abs($0 - place) < abs($1 - place) }), abs(near - place) < 5 / scale { place = near }
        }
        model.changeCard(card.id, "Move Line") { $0.move(divider, to: place) }
    }
}
