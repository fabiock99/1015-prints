import SwiftUI

/// Who made the app, and whose work is in it. Opened from the menu of the app, in place of the plain window of macOS.
struct AboutView: View {
    static let id = "about"
    /// The measured colours of the printer may not come with the app, everybody gets them there.
    static let freeProfile = "https://www.farbenwerk.com/en/blogs/news/canon-selphy-cp1500-icc-profile"
    @State private var showsLicense = false

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    private var copyright: String { Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            Text(AppModel.appName).font(.title.weight(.bold)).padding(.top, 8)
            Text("Version \(version)").foregroundStyle(.secondary).padding(.top, 2)
            VStack(spacing: 3) {
                Text("Designed and built by Fabio Jock").fontWeight(.medium)
                link("fabiojock.com", "https://fabiojock.com")
                Text(copyright).foregroundStyle(.secondary)
            }
            .padding(.top, 16)
            VStack(alignment: .leading, spacing: 14) {
                Divider()
                part("With Code by Michele Spinolo") {
                    Text("The part that talks to the printer is based on selphyC1500print, © 2026 Michele Spinolo, used under the MIT License. Thank you!")
                    HStack(spacing: 14) {
                        link("View on GitHub", "https://github.com/mik12358/selphyC1500print")
                        Button("Show License") { showsLicense = true }.buttonStyle(.plain).underline().pointerStyle(.link)
                    }
                    .padding(.top, 2)
                }
                part("Print Preview") {
                    Text("Works with the free color profile for the CP1500 by farbenwerk. The profile is not part of the app.")
                    link("Get the Free Profile", Self.freeProfile).padding(.top, 2)
                }
                Divider()
                Text("Canon and SELPHY are trademarks of Canon Inc. 1015 Prints is not affiliated with Canon.").font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 20)
        }
        .textSelection(.enabled)
        .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 28)
        .frame(width: 400)
        .sheet(isPresented: $showsLicense) { LicenseView() }
    }

    private func link(_ title: String, _ address: String) -> some View {
        Link(destination: URL(string: address)!) { Text(title).underline() }.foregroundStyle(.secondary).pointerStyle(.link)
    }

    private func part(_ title: String, @ViewBuilder text: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.semibold))
            VStack(alignment: .leading, spacing: 4) { text() }.font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The license asks for its text to come with every copy of the app.
private struct LicenseView: View {
    @Environment(\.dismiss) private var dismiss
    private let text = Bundle.main.url(forResource: "selphyC1500print", withExtension: "txt", subdirectory: "LICENSES").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "https://github.com/mik12358/selphyC1500print"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("selphyC1500print").font(.headline)
            Text(text).font(.callout).textSelection(.enabled)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(width: 620)
    }
}
