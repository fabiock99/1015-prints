import Foundation
import Observation
import SelphyCore
import SelphyPrinting

/// The projects on this Mac and the one that is open.
@Observable
final class AppModel {
    private(set) var projects: [Project] = []
    private(set) var unreadable = 0
    private(set) var open: ProjectModel?
    /// Something the user should know, shown as an alert.
    var problem: String?

    /// A project that was just made by hand asks for its name.
    var asksForName = false

    /// Waiting for an answer before anything is sent off.
    var printQuestion: PrintQuestion?
    /// Shown until it is clicked away.
    var finishedSheets: Int?
    private(set) var queue: PrintQueue
    /// Saving cards as pictures; goes on when another tab or project is opened.
    let export = PictureExport()
    /// What is set at the printer itself; nil: it did not answer.
    var printerMenu: PrinterMenu?
    var menuRead: Date?
    /// How the picture is moved on the paper.
    var paperShift = AppModel.savedShift { didSet { Self.savedShift = paperShift } }
    /// Between the click and the question: a second click must not print twice.
    @ObservationIgnored var isAsking = false
    /// The measured colours of the printer; nil: nothing can be corrected or simulated.
    private(set) var printerProfile = AppModel.loadPrinterProfile()

    @ObservationIgnored let printer: SimulatedPrinter
    @ObservationIgnored private let base: URL
    /// Started for trying things out.
    @ObservationIgnored let isTrial: Bool
    /// Pictures of the app for its website: practice data without the hints at the test mode. Practice data never prints.
    nonisolated static let isShowcase = ProcessInfo.processInfo.environment["SELPHY_DATA_DIR"] != nil && ProcessInfo.processInfo.environment["SELPHY_SHOWCASE"] != nil
    /// Pictures for the website show the app there is to download.
    nonisolated static let appName = isShowcase ? "1015 Prints" : Edition.name
    @ObservationIgnored let updates = Updates()
    @ObservationIgnored let store: ProjectStore
    @ObservationIgnored let thumbnails: ThumbnailCache

    init() {
        // For trying things out without touching the real projects.
        let trial = ProcessInfo.processInfo.environment["SELPHY_DATA_DIR"].map { URL(filePath: $0) }
        let folder = trial?.appending(path: "Projekte") ?? ProjectStore.standardFolder
        do { store = try ProjectStore(folder: folder) } catch { fatalError("The projects folder cannot be created: \(error)") }
        thumbnails = ThumbnailCache(folder: trial?.appending(path: "Vorschau") ?? URL.cachesDirectory.appending(path: "com.fabiojock.SelphyPrints\(Edition.isBeta ? ".beta" : "")/Vorschau"))
        isTrial = trial != nil
        base = trial ?? Edition.folder
        // Its name until the app became English.
        let old = base.appending(path: "Testdrucke"), new = base.appending(path: "Test Prints")
        if FileManager.default.fileExists(atPath: old.path), !FileManager.default.fileExists(atPath: new.path) { try? FileManager.default.moveItem(at: old, to: new) }
        let printer = SimulatedPrinter(folder: base.appending(path: "Test Prints")) { AppModel.testSeconds }
        self.printer = printer
        queue = Self.makeQueue(in: base, test: Self.printsForReal ? nil : printer)
        reload()
        queue.startTotal(at: projects.reduce(0) { $0 + $1.printedSheets })
        connectQueue()
        #if DEBUG
        if trial != nil, let id = ProcessInfo.processInfo.environment["SELPHY_OPEN"], let project = projects.first(where: { $0.id.uuidString == id }) { open(project) }
        if trial != nil, let folder = ProcessInfo.processInfo.environment["SELPHY_ADD"] { create(name: nil, with: [URL(filePath: folder, directoryHint: .isDirectory)]) }
        #endif
    }

    /// From test mode to the real printer or back. Each has a queue of its own: nothing meant as a test ever reaches paper.
    func printForReal(_ isReal: Bool) {
        guard isReal == queue.isTest else { return }
        guard !queue.isActive else { problem = "Some sheets are still waiting. Print or discard them first."; return }
        Self.printsForReal = isReal
        finishedSheets = nil
        if isReal { forgetTestPrints() }
        queue = Self.makeQueue(in: base, test: isReal ? nil : printer)
        queue.startTotal(at: projects.reduce(0) { $0 + $1.printedSheets })
        connectQueue()
    }

    /// What was only simulated does not count as printed.
    private func forgetTestPrints() {
        open?.project.removeTestPrints(); open?.saveNow(); store.finish()
        for var project in projects where project.id != open?.project.id && project.prints.contains(where: { $0.isTest == true }) { project.removeTestPrints(); store.save(project) }
        store.finish(); reload()
        open?.printedElsewhere = printedElsewhere(than: open?.project.id)
    }

    nonisolated private static let profileKey = "printerProfile"

    /// The chosen file, else one that is installed on this Mac.
    nonisolated static func loadPrinterProfile() -> PrinterProfile? {
        if let path = UserDefaults.own.string(forKey: profileKey), let profile = try? PrinterProfile(url: URL(filePath: path)) { return profile }
        return PrinterProfile.installed().flatMap { try? PrinterProfile(url: $0) }
    }

    func choosePrinterProfile() {
        guard let url = chooseProfile() else { return }
        do {
            printerProfile = try PrinterProfile(url: url)
            UserDefaults.own.set(url.path, forKey: Self.profileKey)
        } catch { problem = "“\(url.lastPathComponent)” does not fit. \(error.localizedDescription)" }
    }

    /// Named projects; quick prints are not among them.
    var named: [Project] { projects.filter { $0.name != nil } }
    var lastQuick: Project? { projects.first { $0.name == nil && !$0.photos.isEmpty } }

    func reload() { (projects, unreadable) = store.all() }

    func open(_ project: Project) {
        let model = ProjectModel(project: project, store: store, thumbnails: thumbnails)
        model.report = { [weak self] in self?.problem = $0 }
        model.printedElsewhere = printedElsewhere(than: project.id)
        open = model
    }

    func close() {
        open?.saveNow()
        store.finish()
        open = nil
        reload()
    }

    /// `name` nil: a quick print.
    func create(name: String?, with urls: [URL] = []) {
        if open != nil { close() }
        var project = Project(name: name)
        project.margins = .preferred
        open(project)
        open?.saveNow()
        if !urls.isEmpty { open?.add(urls) }
    }

    /// A dropped folder gives the project its name.
    func createProject(with urls: [URL]) {
        let folder = urls.count == 1 && urls[0].hasDirectoryPath ? urls[0].lastPathComponent : nil
        create(name: free(folder ?? "New Project"), with: urls)
        asksForName = folder == nil
    }

    func rename(_ project: Project, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var project = try? store.load(project.id) else { return }
        project.name = name
        store.save(project); store.finish(); reload()
    }

    func duplicate(_ project: Project) {
        store.save(project.duplicated(name: free("\(project.name ?? "Project") Copy"))); store.finish(); reload()
    }

    func delete(_ project: Project) { store.delete(project.id); reload() }

    private func free(_ name: String) -> String {
        let taken = Set(named.compactMap(\.name))
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) }!
    }
}
