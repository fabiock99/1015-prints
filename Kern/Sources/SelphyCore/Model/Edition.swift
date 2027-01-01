import Foundation

/// The app there is to download, or the beta beside it. Both can be installed at once, so each keeps its own projects, queue and settings.
public enum Edition {
    public static let isBeta = Bundle.main.bundleIdentifier?.hasSuffix(".beta") == true
    public static let name = isBeta ? "1015 Prints Beta" : "1015 Prints"
    /// Projects, queue and test prints. The name is from the time before the app was called 1015 Prints.
    public static var folder: URL { .applicationSupportDirectory.appending(path: isBeta ? "Selphy Prints Beta" : "Selphy Prints") }
}
