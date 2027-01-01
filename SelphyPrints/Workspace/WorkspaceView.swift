import AppKit
import SelphyCore
import SwiftUI

/// An open project: four tabs, and the filmstrip below all but the first, which shows the same photos large.
struct WorkspaceView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: ProjectModel
    @State private var isTarget = false
    @Environment(\.undoManager) private var undo
    @State private var isNaming = false
    @State private var name = ""
    @AppStorage("filmstripHeight", store: .own) private var stripHeight = Look.filmstrip
    @AppStorage("photosAsList", store: .own) private var listsPhotos = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if model.project.photos.isEmpty {
                    EmptyProject(isReading: model.reading > 0)
                } else {
                    switch model.project.tab {
                    case .photos: PhotosTab(model: model)
                    case .layout: LayoutTab(model: model)
                    case .colour: ColourTab(model: model)
                    case .printing: PrintTab(model: model)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !model.project.photos.isEmpty, model.project.tab != .photos { ResizeHandle(size: $stripHeight, usual: Look.filmstrip, range: 44...220, axis: .vertical, isReversed: true).zIndex(1); Filmstrip(model: model, height: stripHeight) }
        }
        .overlay { if isTarget { DropHint() } }
        .overlay { DraggedPicture(model: model) }
        .coordinateSpace(.named(PhotoDrag.space))
        // Files from the Finder: onto a slot, or anywhere else into the project.
        .dropDestination(for: URL.self) { urls, place in model.add(urls, slot: model.slot(at: place)); return true } isTargeted: { isTarget = $0 }
        .toolbar { toolbar }
        .navigationTitle(model.project.name == nil ? .constant("Quick Print") : Binding(get: { model.project.name ?? "" }, set: { if !$0.isEmpty { model.project.name = $0 } }))
        .navigationSubtitle(subtitle)
        .onChange(of: model.project.tab) { old, _ in if old == .printing { model.leavePrinting() } }
        .onChange(of: undo, initial: true) { model.undo = undo }
        .focusable().focusEffectDisabled()
        .onKeyPress(.leftArrow) { model.step(-1); return .handled }
        .onKeyPress(.rightArrow) { model.step(1); return .handled }
        .onKeyPress(.upArrow) { stepCard(-1) }
        .onKeyPress(.downArrow) { stepCard(1) }
        .onKeyPress("j") { guard model.project.tab == .colour else { return .ignored }; Warnings.toggle(hasProfile: app.printerProfile != nil); return .handled }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in Task { await model.findFiles() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in Task { await model.findFiles() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.findFiles() } }
        .alert(model.project.name == nil ? "Save as Project" : "What should the project be called?", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { model.project.name = name }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: app.asksForName, initial: true) { _, asks in
            guard asks else { return }
            app.asksForName = false
            askForName()
        }
    }

    private func askForName() { name = model.project.name ?? ""; isNaming = true }

    private func stepCard(_ by: Int) -> KeyPress.Result {
        if model.project.tab == .photos, listsPhotos { model.step(by); return .handled }
        guard model.project.tab == .layout else { return .ignored }
        model.stepCard(by)
        return .handled
    }

    private var subtitle: String {
        if model.reading > 0 { return "Reading \(counted(model.reading, "photo", "photos"))…" }
        let count = model.project.photos.count
        return count == 0 ? "" : "\(model.project.printedPhotos) of \(count) printed"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Projects", systemImage: "chevron.left") { app.close() }.help("Show All Projects")
        }
        ToolbarItem(placement: .principal) {
            Picker("Section", selection: $model.project.tab) {
                ForEach(WorkTab.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 340)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.project.name != nil {
                Button("Rename Project", systemImage: "pencil", action: askForName).help("Rename Project")
            } else if !model.project.photos.isEmpty {
                Button("Save as Project", systemImage: "folder.badge.plus", action: askForName).help("Save as Project")
            }
            Button("Add Photos", systemImage: "plus") { if let urls = choosePhotos() { model.add(urls) } }.help("Add Photos")
        }
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        ToolbarItem(placement: .primaryAction) {
            Button { app.printChosen() } label: { Label("Print \(counted(model.sheetsToPrint, "Sheet", "Sheets"))" + (app.queue.isTest && !AppModel.isShowcase ? " (Test)" : ""), systemImage: "printer").labelStyle(.titleAndIcon) }
                .disabled(model.sheetsToPrint == 0)
                .help(app.queue.isTest ? "Test mode: nothing is printed" : "Prints the selected cards")
        }
    }
}

private struct EmptyProject: View {
    let isReading: Bool
    var body: some View {
        VStack(spacing: 12) {
            if isReading { ProgressView() } else {
                Image(systemName: "photo.badge.arrow.down").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
                Text("Drop Photos Here").font(.title2.weight(.semibold))
                Text("Single photos or whole folders. The originals stay where they are.").foregroundStyle(.secondary)
            }
        }
        .onNeutralGrey()
    }
}

private struct DropHint: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.9), lineWidth: 3)
            .background(.black.opacity(0.35), in: .rect(cornerRadius: 14))
            .overlay { Text("Add to Project").font(.title2.weight(.semibold)).foregroundStyle(.white) }
            .padding(10).allowsHitTesting(false)
    }
}
