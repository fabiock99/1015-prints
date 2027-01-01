import SelphyCore
import SwiftUI

/// Tells that there is a new version. It only tells: downloading and replacing the app is done by hand.
/// Once a day at most the website is asked for one small file, and nothing is said about this Mac or its photos.
@Observable final class Updates {
    /// Built in, never taken from the answer: whatever the file says, the button leads here.
    static let page = URL(string: "https://1015.fabiojock.com")!
    static let automaticKey = "checksForUpdates"
    private static let newestKey = "newestVersion", dismissedKey = "dismissedVersion", askedKey = "askedForUpdates"

    enum Answer { case newer(AppVersion), current, silent }
    /// The answer to somebody who asked by hand.
    var answer: Answer?
    private var newest = UserDefaults.own.string(forKey: newestKey).flatMap { AppVersion($0) }
    private var dismissed = UserDefaults.own.string(forKey: dismissedKey).flatMap { AppVersion($0) }
    @ObservationIgnored private var running: Task<AppVersion?, Never>?

    private let own = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap { AppVersion($0) }

    /// For the line on the start screen.
    var toTell: AppVersion? {
        guard let newest, let own, newest > own, newest != dismissed else { return nil }
        return newest
    }

    func dismiss() {
        dismissed = newest
        UserDefaults.own.set(newest?.description, forKey: Self.dismissedKey)
    }

    /// Without a connection nothing happens, and it is tried again the next time.
    func askIfDue() async {
        guard UserDefaults.own.object(forKey: Self.automaticKey) as? Bool ?? true else { return }
        let last = UserDefaults.own.object(forKey: Self.askedKey) as? Date ?? .distantPast
        // A clock that was once set to the future must not silence it for good.
        guard abs(last.timeIntervalSinceNow) > 24 * 3600 else { return }
        _ = await ask()
    }

    func askByHand() async {
        let found = await ask()
        answer = if let found, let own { found > own ? .newer(found) : .current } else { .silent }
    }

    private static var file: URL? {
        let environment = ProcessInfo.processInfo.environment
        #if DEBUG
        if let other = environment["SELPHY_UPDATE"] { return URL(string: other) }
        #endif
        // Trying things out never goes online.
        return environment["SELPHY_DATA_DIR"] == nil ? page.appending(path: "version.json") : nil
    }

    /// Whoever asks while an answer is on its way waits for that one.
    private func ask() async -> AppVersion? {
        if let running { return await running.value }
        let task = Task { await fetch() }
        running = task
        defer { running = nil }
        return await task.value
    }

    private func fetch() async -> AppVersion? {
        guard let file = Self.file else { return nil }
        // No cookies, nothing stored, and not even which version or language this is.
        let setup = URLSessionConfiguration.ephemeral
        setup.httpAdditionalHeaders = ["User-Agent": "1015 Prints", "Accept-Language": "en"]
        setup.httpShouldSetCookies = false
        setup.requestCachePolicy = .reloadIgnoringLocalCacheData
        setup.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: setup)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, answer) = try? await session.data(from: file), let status = (answer as? HTTPURLResponse)?.statusCode else { return nil }
        UserDefaults.own.set(Date.now, forKey: Self.askedKey)
        guard status == 200, let found = AppVersion(file: data) else { return nil }
        newest = found
        UserDefaults.own.set(found.description, forKey: Self.newestKey)
        return found
    }
}

/// One quiet line on the start screen. Nothing opens by itself while somebody prints.
struct UpdateLine: View {
    let updates: Updates

    var body: some View {
        if let version = updates.toTell {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
                Text("Version \(version.description) is available")
                Link(destination: Updates.page) { Text("Download").underline() }.foregroundStyle(.primary).pointerStyle(.link)
                Spacer()
                Button { updates.dismiss() } label: { Image(systemName: "xmark").foregroundStyle(.secondary).padding(4).contentShape(.rect) }
                    .buttonStyle(.plain).help("Hide until the next version").accessibilityLabel("Hide")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.quinary.opacity(0.6), in: .rect(cornerRadius: 12))
        }
    }
}

extension View {
    /// What "Check for Updates…" found out.
    func tellsAboutUpdates(_ updates: Updates) -> some View {
        let title = switch updates.answer { case .newer(let version): "Version \(version.description) is available"; case .current: "You have the newest version"; case .silent, nil: "Could not check for updates" }
        return alert(title, isPresented: Binding(get: { updates.answer != nil }, set: { if !$0 { updates.answer = nil } }), presenting: updates.answer) { answer in
            if case .newer = answer {
                Button("Open Website") { NSWorkspace.shared.open(Updates.page) }
                Button("Later", role: .cancel) {}
            }
        } message: { answer in
            switch answer {
            case .newer: Text("Download it and put it in your Applications folder instead of this one. Your projects stay.")
            case .current: Text("There is nothing to do.")
            case .silent: Text("Maybe there is no internet connection right now. You can also have a look at 1015.fabiojock.com.")
            }
        }
    }
}
