import AppKit
import SelphyCore
import SwiftUI

@main
struct SelphyPrintsApp: App {
    @State private var app = AppModel()
    @AppStorage(Look.appearanceKey) private var appearance = Appearance.system

    init() {
        // A printer that hangs up in the middle of a question must not take the app with it.
        signal(SIGPIPE, SIG_IGN)
    }

    var body: some Scene {
        Window(AppModel.appName, id: "main") {
            RootView()
                .environment(app)
                .preferredColorScheme(appearance.scheme)
                .frame(minWidth: 980, minHeight: 620)
                #if DEBUG
                .task { ClickScript.app = app; ClickScript.runIfAsked() }
                #endif
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in app.close() }
        }
        .defaultSize(width: 1280, height: 820)
        .commands { AppCommands(app: app) }

        Settings { SettingsView(app: app).preferredColorScheme(appearance.scheme) }

        Window("About \(AppModel.appName)", id: AboutView.id) { AboutView().containerBackground(NeutralWindow(), for: .window).preferredColorScheme(appearance.scheme) }
            .windowStyle(.hiddenTitleBar).windowResizability(.contentSize).defaultPosition(.center)
            .restorationBehavior(.disabled).defaultLaunchBehavior(.suppressed).commandsRemoved()
    }
}

private struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            if let model = app.open { WorkspaceView(model: model).id(model.project.id) } else { StartView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if app.queue.isActive || app.finishedSheets != nil { VStack(spacing: 0) { Divider(); QueueBar(app: app) }.background(NeutralWindow()) }
        }
        // No coloured accents next to photos, whatever is chosen in macOS.
        .tint(Color(.sRGB, white: 0.5))
        .containerBackground(NeutralWindow(), for: .window)
        .alert(app.printQuestion?.title ?? "", isPresented: Binding(get: { app.printQuestion != nil }, set: { if !$0 { app.printQuestion = nil } }), presenting: app.printQuestion) { question in
            if question.again.isEmpty {
                Button("Print \(counted(PrintQuestion.sheets(question.fresh), "Sheet", "Sheets"))") { app.send(question.fresh) }
            } else {
                if !question.fresh.isEmpty { Button("Only New Ones, \(counted(PrintQuestion.sheets(question.fresh), "Sheet", "Sheets"))") { app.send(question.fresh) } }
                Button(question.fresh.isEmpty ? "Print Again" : "All, \(counted(PrintQuestion.sheets(question.fresh + question.again), "Sheet", "Sheets"))") { app.send(question.fresh + question.again) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
        .tellsAboutUpdates(app.updates)
        .task { await app.updates.askIfDue() }
        // It may stay open for days.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await app.updates.askIfDue() } }
        .alert("Note", isPresented: Binding(get: { app.problem != nil }, set: { if !$0 { app.problem = nil } })) {} message: { Text(app.problem ?? "") }
    }
}

private struct AppCommands: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppModel.appName)") { openWindow(id: AboutView.id) }
            Button("Check for Updates…") { openWindow(id: "main"); Task { await app.updates.askByHand() } }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Project") { app.createProject(with: []) }.keyboardShortcut("n")
            Button("Add Photos…") { if let urls = choosePhotos() { app.open?.add(urls) } }.keyboardShortcut("o").disabled(app.open == nil)
            Divider()
            Button("Show All Projects") { app.close() }.keyboardShortcut("w", modifiers: [.command, .shift]).disabled(app.open == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print Selected Cards") { app.printChosen() }.keyboardShortcut("p").disabled(app.open?.cardSelection.isEmpty ?? true)
            Button("Print All Unprinted Cards") { app.printOpenOnes() }.keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(app.open.map { open in open.project.cards.allSatisfy(open.project.isPrinted) } ?? true)
        }
        CommandGroup(after: .pasteboard) {
            Button("Select Everything") { app.open?.chooseAll() }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(app.open == nil)
            Button("Remove from Project") { app.open?.removeChosen() }.keyboardShortcut(.delete).disabled(app.open?.selection.isEmpty ?? true)
        }
        CommandMenu("Photo") {
            Button("Mark as Printed") { app.open?.markPrinted(true) }.disabled(app.open?.selection.isEmpty ?? true)
            Button("Mark as Not Printed") { app.open?.markPrinted(false) }.disabled(app.open?.selection.isEmpty ?? true)
        }
        CommandMenu("Card") {
            Button("Duplicate") { app.open?.duplicateCards() }.keyboardShortcut("d").disabled(app.open?.cardSelection.isEmpty ?? true)
            Button("Delete") { app.open?.deleteCards() }.disabled(app.open?.cardSelection.isEmpty ?? true)
        }
        CommandGroup(before: .toolbar) {
            ForEach(Array(WorkTab.allCases.enumerated()), id: \.element) { index, tab in
                Button(tab.label) { app.open?.project.tab = tab }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)"))).disabled(app.open == nil)
            }
            Divider()
        }
    }
}

/// The open panel for photos and folders.
func choosePhotos() -> [URL]? {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = true
    panel.allowedContentTypes = PhotoReader.types
    panel.prompt = "Add"
    return panel.runModal() == .OK ? panel.urls : nil
}

func chooseProfile() -> URL? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.init(filenameExtension: "icc"), .init(filenameExtension: "icm")].compactMap(\.self)
    panel.directoryURL = .libraryDirectory.appending(path: "ColorSync/Profiles")
    panel.prompt = "Choose"
    return panel.runModal() == .OK ? panel.url : nil
}

func chooseFolder(prompt: String, forSaving: Bool = false) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = forSaving
    panel.prompt = prompt
    return panel.runModal() == .OK ? panel.url : nil
}
