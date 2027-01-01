import SelphyCore
import SelphyPrinting
import SwiftUI

/// What gets printed: every card can be switched on or off, also one that was printed before.
struct PrintTab: View {
    @Environment(AppModel.self) private var app
    let model: ProjectModel
    @AppStorage("printsAsList", store: .own) private var isList = true

    var body: some View {
        let cards = model.project.cards, chosen = model.chosenCards, again = chosen.count(where: model.project.isPrinted)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("Cards").font(.caption.weight(.semibold))
                    Spacer()
                    ListSwitch(isList: $isList)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                Divider()
                ScrollView {
                    if isList {
                        LazyVStack(spacing: 0) {
                            ForEach(model.cardGroups, id: \.title) { group in
                                if let title = group.title { heading(title).padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4) }
                                ForEach(group.cards) { PrintRow(model: model, card: $0); Divider().padding(.leading, 46) }
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 210), spacing: 18)], spacing: 18) {
                            ForEach(model.cardGroups, id: \.title) { group in
                                Section { ForEach(group.cards) { PrintCell(model: model, card: $0) } } header: { if let title = group.title { heading(title) } }
                            }
                        }
                        .padding(22)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .onNeutralGrey()
            SideColumn {
                Section {
                    LabeledContent("Selected", value: "\(chosen.count) of \(cards.count)")
                    HStack(spacing: 8) {
                        Button("All") { model.chooseForPrinting { _ in true } }
                        Button("Not Printed Yet") { model.chooseForPrinting { !model.project.isPrinted($0) } }
                        Button("None") { model.chooseForPrinting { _ in false } }
                    }
                    .controlSize(.small)
                } header: {
                    HStack(spacing: 5) { Text("What Gets Printed?"); InfoButton(title: "What Gets Printed?", notes: [InfoNote(nil, "Click a card to turn it on or off. Minus and plus below it set how many of it are printed.")]) }
                } footer: {
                    if again > 0 { Text("\(counted(again, "of these cards is", "of these cards are")) already printed and will be printed again.").foregroundStyle(.secondary) }
                }
                QueueSection(queue: app.queue, open: model.project.id)
                PrintedSection(queue: app.queue, project: model.project)
                ExportSection(export: app.export, model: model)
                if app.queue.isTest, !AppModel.isShowcase { TestSection(app: app) }
            }
        }
    }
}

private func heading(_ title: String) -> some View {
    Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
}

private struct PrintCell: View {
    @Environment(AppModel.self) private var app
    let model: ProjectModel
    let card: Card

    var body: some View {
        let isOn = model.cardSelection.contains(card.id)
        VStack(spacing: 0) {
        Button { model.toggleForPrinting(card.id) } label: {
            VStack(spacing: 8) {
                CardView(model: model, card: card, isLarge: false).frame(height: 160).opacity(isOn ? 1 : 0.45)
                HStack(spacing: 6) {
                    Text(card.layout.label)
                    if let state = app.state(of: card, in: model.project) { Label(state.label, systemImage: state.symbol).labelStyle(.titleAndIcon) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(12)
            .overlay(alignment: .topLeading) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title2)
                    .symbolRenderingMode(.palette).foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(.secondary), .white).padding(8)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        CopiesControl(copies: card.copies) { copies in model.changeCard(card.id, "Copies") { $0.copies = copies } }.padding(.bottom, 10)
        }
        .background(.primary.opacity(isOn ? 0.12 : 0), in: .rect(cornerRadius: 10))
        .contextMenu { TickButton(model: model, card: card) }
    }
}

/// The same card as one line, as in the Finder's list: small picture, names, format, state, number.
private struct PrintRow: View {
    @Environment(AppModel.self) private var app
    let model: ProjectModel
    let card: Card

    var body: some View {
        let isOn = model.cardSelection.contains(card.id), last = model.project.prints.last { $0.counts && $0.cardID == card.id }
        HStack(spacing: 14) {
            Button { model.toggleForPrinting(card.id) } label: {
                HStack(spacing: 14) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3)
                        .symbolRenderingMode(.palette).foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(.secondary), .white)
                    CardView(model: model, card: card, isLarge: false).frame(width: 46, height: 46)
                    Text(model.title(of: card)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    Text(card.layout.label).foregroundStyle(.secondary).lineLimit(1).frame(width: 110, alignment: .leading)
                    Group {
                        if let state = app.state(of: card, in: model.project) {
                            Label(state == .printed ? last.map { $0.date.formatted(date: .numeric, time: .shortened) } ?? state.label : state.label, systemImage: state.symbol).help(state.label)
                        } else { Text("Not printed") }
                    }
                    .foregroundStyle(.secondary).lineLimit(1).frame(width: 150, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            CopiesControl(copies: card.copies) { copies in model.changeCard(card.id, "Copies") { $0.copies = copies } }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.primary.opacity(isOn ? 0.1 : 0), in: .rect(cornerRadius: 8))
        .contextMenu { TickButton(model: model, card: card) }
    }
}

private struct TickButton: View {
    let model: ProjectModel
    let card: Card
    var body: some View {
        if model.project.isPrinted(card) { Button("Mark as Not Printed") { model.project.unmarkPrinted(card) } } else { Button("Mark as Printed") { model.project.markPrinted(card) } }
    }
}
