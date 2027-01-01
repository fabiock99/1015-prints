import Foundation

/// Finds the files of a project. They may lie in a Nextcloud folder or on a disk that is not connected.
public enum PhotoLocator {
    /// Reads a file for the first time.
    public static func photo(at url: URL) throws -> Photo {
        let info = try PhotoReader.info(of: url)
        let facts = facts(url)
        return Photo(bookmark: try? url.bookmarkData(), path: url.path(percentEncoded: false), fileSize: facts?.size ?? 0, fileDate: facts?.date ?? .distantPast, info: info)
    }

    /// Where the file is now; nil when it is missing. Never mounts a disk or asks anything.
    public static func url(of photo: Photo) -> URL? {
        var stale = false
        if let bookmark = photo.bookmark,
           let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
           isThere(url), !url.pathComponents.contains(".Trash") { return url }
        // Nextcloud replaces files when it syncs: then only the path still leads there.
        let url = URL(filePath: photo.path)
        return isThere(url) ? url : nil
    }

    /// The photo with its reference brought up to date, read again if the file was edited; nil when nothing changed.
    public static func refreshed(_ photo: Photo, at url: URL) -> Photo? {
        guard let facts = facts(url) else { return nil }
        let path = url.path(percentEncoded: false)
        let edited = facts.size != photo.fileSize || abs(facts.date.timeIntervalSince(photo.fileDate)) > 1
        guard edited || path != photo.path else { return nil }
        var fresh = photo
        if edited {
            guard let info = try? PhotoReader.info(of: url) else { return nil }
            fresh.info = info
        }
        fresh.path = path; fresh.fileSize = facts.size; fresh.fileDate = facts.date
        fresh.bookmark = (try? url.bookmarkData()) ?? photo.bookmark
        return fresh
    }

    /// Looks for missing photos in a folder and everything below, by name; the size decides between namesakes.
    public static func search(_ folder: URL, for photos: [Photo]) -> [UUID: URL] {
        let wanted = Dictionary(grouping: photos) { $0.name.lowercased() }
        var candidates: [String: [URL]] = [:]
        for url in images(in: folder) where wanted[url.lastPathComponent.lowercased()] != nil { candidates[url.lastPathComponent.lowercased(), default: []].append(url) }
        var found: [UUID: URL] = [:]
        for photo in photos {
            guard let urls = candidates[photo.name.lowercased()] else { continue }
            if let same = urls.first(where: { facts($0)?.size == photo.fileSize }) { found[photo.id] = same } else if urls.count == 1 { found[photo.id] = urls[0] }
        }
        return found
    }

    /// All photos in a list of files and folders, sorted as the Finder does.
    public static func images(in urls: [URL]) -> [URL] {
        urls.flatMap { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? images(in: $0) : [$0] }
    }

    private static func images(in folder: URL) -> [URL] {
        var urls: [URL] = []
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentTypeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = all?.nextObject() as? URL {
            if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType, PhotoReader.types.contains(where: type.conforms) { urls.append(url) }
        }
        return urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func isThere(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    private static func facts(_ url: URL) -> (size: Int, date: Date)? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)), let size = facts[.size] as? Int,
              let date = facts[.modificationDate] as? Date else { return nil }
        return (size, date)
    }
}
