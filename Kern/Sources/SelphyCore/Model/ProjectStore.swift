import Foundation

/// Projects as one JSON file each. All writing happens one after the other on a queue of its own, so an older
/// state can never overwrite a newer one.
public final class ProjectStore: Sendable {
    public enum StoreError: Error, Equatable { case newerVersion }

    public let folder: URL
    private let queue = DispatchQueue(label: "project-store", qos: .utility)

    public init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    public static var standardFolder: URL { Edition.folder.appending(path: "Projekte") }

    private func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    /// All readable projects, the last used first, and how many files could not be read (they are left alone).
    public func all() -> (projects: [Project], unreadable: Int) {
        queue.sync {
            let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
            let projects = files.compactMap { try? Self.read($0) }
            return (projects.sorted { $0.modified > $1.modified }, files.count - projects.count)
        }
    }

    public func load(_ id: UUID) throws -> Project { try queue.sync { try Self.read(file(id)) } }

    private static func read(_ url: URL) throws -> Project {
        struct Head: Decodable { var version: Int }
        let data = try Data(contentsOf: url)
        guard try JSONDecoder().decode(Head.self, from: data).version <= Project.currentVersion else { throw StoreError.newerVersion }
        var project = try JSONDecoder().decode(Project.self, from: data)
        if project.version < 2 {
            // Version 1 could not crop yet: what it wrote down was the middle, never a choice.
            for card in project.cards.indices { for slot in project.cards[card].slots.indices { project.cards[card].slots[slot].crop = nil } }
        }
        if project.version < 7 { project.giveBackOwnCards() }
        project.sortCards()
        project.version = Project.currentVersion
        return project
    }

    public func save(_ project: Project, failed: @escaping @Sendable (any Error) -> Void = { _ in }) {
        let url = file(project.id)
        queue.async {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                try encoder.encode(project).write(to: url, options: .atomic)
            } catch { failed(error) }
        }
    }

    /// Deletes the project file. Photos are never touched.
    public func delete(_ id: UUID) { queue.sync { try? FileManager.default.removeItem(at: file(id)) } }

    /// Waits until everything is written.
    public func finish() { queue.sync {} }
}
