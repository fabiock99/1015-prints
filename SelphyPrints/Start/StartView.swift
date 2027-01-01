import SelphyCore
import SwiftUI

/// Everything at a glance: print something quickly, or open a project.
struct StartView: View {
    @Environment(AppModel.self) private var app
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deleting: Project?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                VStack(spacing: 14) { UpdateLine(updates: app.updates); QuickPrintArea() }
                VStack(alignment: .leading, spacing: 16) {
                    Text("Projects").font(.title2.weight(.semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 24)], alignment: .leading, spacing: 28) {
                        NewProjectTile()
                        ForEach(app.named) { project in
                            ProjectTile(project: project) { newName = project.name ?? ""; renaming = project }
                                .contextMenu {
                                    Button("Open") { app.open(project) }
                                    Button("Rename…") { newName = project.name ?? ""; renaming = project }
                                    Button("Duplicate") { app.duplicate(project) }
                                    Divider()
                                    Button("Delete Project…", role: .destructive) { deleting = project }
                                }
                        }
                    }
                    if app.unreadable > 0 {
                        Text("\(counted(app.unreadable, "project file", "project files")) could not be read and will be left unchanged.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(36)
            .frame(maxWidth: 1280)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(AppModel.appName)
        .alert("Rename Project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { project in
            TextField("Name", text: $newName)
            Button("Rename") { app.rename(project, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { project in
            Button("Delete Project", role: .destructive) { app.delete(project) }
        } message: { _ in Text("Layouts and print history will be lost. Your photos stay where they are.") }
    }
}

private struct QuickPrintArea: View {
    @Environment(AppModel.self) private var app
    @State private var isTarget = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.badge.arrow.down").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text("Quick Print").font(.title2.weight(.semibold))
            Text("Drop a photo here. No project needed.").foregroundStyle(.secondary)
            HStack {
                Button("Choose Photo…") { if let urls = choosePhotos() { app.create(name: nil, with: urls) } }
                if let last = app.lastQuick {
                    Button("Continue with the Last \(counted(last.photos.count, "Photo", "Photos"))") { app.open(last) }
                }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 34)
        .background(.quinary.opacity(isTarget ? 1 : 0.6), in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(isTarget ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), style: StrokeStyle(lineWidth: isTarget ? 2 : 1, dash: isTarget ? [] : [6, 5])) }
        .dropDestination(for: URL.self) { urls, _ in app.create(name: nil, with: urls); return true } isTargeted: { isTarget = $0 }
        .animation(.easeOut(duration: 0.15), value: isTarget)
    }
}

private struct NewProjectTile: View {
    @Environment(AppModel.self) private var app
    @State private var isTarget = false

    var body: some View {
        Button { app.createProject(with: []) } label: {
            VStack(alignment: .leading, spacing: 10) {
                RoundedRectangle(cornerRadius: 12).fill(.quinary.opacity(isTarget ? 1 : 0.6))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(isTarget ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear), lineWidth: 2) }
                    .overlay { Image(systemName: "plus").font(.system(size: 28, weight: .light)).foregroundStyle(.secondary) }
                    .aspectRatio(3 / 2, contentMode: .fit)
                VStack(alignment: .leading, spacing: 2) {
                    Text("New Project").font(.headline)
                    Text("Or drop a folder here").font(.callout).foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in app.createProject(with: urls); return true } isTargeted: { isTarget = $0 }
    }
}

private struct ProjectTile: View {
    @Environment(AppModel.self) private var app
    let project: Project
    let rename: () -> Void
    @State private var pictures: [CGImage] = []
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { app.open(project) } label: {
                Rectangle().fill(.quinary)
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { mosaic }
                    .clipShape(.rect(cornerRadius: 12))
                    .shadow(color: .black.opacity(isHovered ? 0.28 : 0), radius: 10, y: 4)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Open \(project.name ?? "")")
            VStack(alignment: .leading, spacing: 2) {
                // As in the Finder: a click on the name changes it.
                Button(action: rename) {
                    HStack(spacing: 6) {
                        Text(project.name ?? "").font(.headline).lineLimit(1)
                        Image(systemName: "pencil").foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).help("Rename Project")
                Text(state).font(.callout).foregroundStyle(.secondary)
            }
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .task(id: project.modified) {
            let photos = Array(project.photos.prefix(4)), thumbnails = app.thumbnails
            pictures = await Task.detached { photos.compactMap { thumbnails.picture(of: $0, at: PhotoLocator.url(of: $0)) } }.value
        }
    }

    private var state: String {
        project.photos.isEmpty ? "No photos yet" : "\(project.printedPhotos) of \(project.photos.count) printed"
    }

    @ViewBuilder private var mosaic: some View {
        if pictures.count >= 4 {
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow { Filled(image: pictures[0]); Filled(image: pictures[1]) }
                GridRow { Filled(image: pictures[2]); Filled(image: pictures[3]) }
            }
        } else if let first = pictures.first {
            Filled(image: first)
        } else {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
        }
    }
}

/// A picture that fills its place, cropped, never stretched.
struct Filled: View {
    let image: CGImage
    var body: some View {
        Color.clear.overlay { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill() }.clipped()
    }
}
