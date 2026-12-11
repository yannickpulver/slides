import AppKit
import SlidesCore
import SwiftUI
import UniformTypeIdentifiers

/// Planned projects and placeholders before the latest Instagram posts, cut to 3:4 tiles like the profile grid.
/// A project shows its cover, the first slide, as Instagram does for a carousel. Pinned posts stay
/// in front, like on the profile; only the planned tiles can be dragged around.
/// Shows the sign-in until Instagram is connected.
struct GridPreview: View {
    /// Added to the grid, the last added first.
    let projects: [ProjectSummary]
    let placeholders: [UUID]
    let instagram: Instagram
    let onOpen: (ProjectSummary) -> Void
    let onRemove: (ProjectSummary) -> Void
    let onRemovePlaceholder: (UUID) -> Void
    let onAddPlaceholder: () -> Void
    /// Whether the grid panel is open.
    let shown: Bool
    /// Puts a project dragged in from the overview on the grid.
    let onAdd: (UUID) -> Void

    /// The planned tiles' order after dragging, as keys: `project:<id>` or `placeholder:<id>`.
    @AppStorage("gridOrder") private var savedOrder = ""
    /// The planned tile being dragged, and the tile under the pointer while it is over the grid.
    @State private var dragging: String?
    @State private var hovered: String?
    @State private var editingPinned = false
    /// Something is dragged over the grid.
    @State private var dropTargeted = false

    /// What a dragged project carries, from the grid and from the overview.
    static func dragKey(_ id: UUID) -> String { "project:\(id.uuidString)" }
    private static func key(_ project: ProjectSummary) -> String { dragKey(project.id) }
    private static func key(_ placeholder: UUID) -> String { "placeholder:\(placeholder.uuidString)" }

    var body: some View {
        VStack(spacing: 0) {
            switch instagram.status {
            case .signedIn: grid
            case .signingIn: signingIn
            case .signedOut: signedOut
            }
        }
        .frame(maxHeight: .infinity)
        .task(id: instagram.status == .signedIn) { await instagram.refresh() }
        .sheet(isPresented: $editingPinned) {
            PinnedPostsSheet(instagram: instagram)
        }
        // Items of its own give the grid its own part of the toolbar, so search and buttons stay above the projects.
        // The inspector keeps its toolbar items while closed, so they show only while the grid is open.
        .toolbar {
            if shown {
                if instagram.status == .signedIn {
                    ToolbarItem(placement: .primaryAction) { account }
                        .sharedBackgroundVisibility(.hidden)
                }
                ToolbarSpacer(.flexible)
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onAddPlaceholder) {
                        Label { Text("Add Placeholder") } icon: { TablerIcon("square-plus", size: 18) }
                    }
                    .help("Add an empty spot for a post that isn't made yet")
                    .disabled(instagram.status != .signedIn)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Refresh") { Task { await instagram.refresh() } }
                            .disabled(instagram.loading)
                        Button("Pinned Posts…") { editingPinned = true }
                        Button("Reset Order") { savedOrder = "" }
                            .disabled(savedOrder.isEmpty)
                        Divider()
                        Button("Sign Out", action: instagram.signOut)
                    } label: {
                        Label { Text("More") } icon: { TablerIcon("dots", size: 18) }
                    }
                    .menuIndicator(.hidden)
                    .help("Refresh, pinned posts and account")
                    .disabled(instagram.status != .signedIn)
                }
            }
        }
    }

    // MARK: - Signed in

    private var grid: some View {
        VStack(spacing: 0) {
            ScrollView {
                if projects.isEmpty && placeholders.isEmpty {
                    Text("Drag a project here to see its cover in your grid.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(12)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(instagram.posts.filter(\.pinned)) { PostTile(post: $0) }
                    let planned = Dictionary(projects.map { (Self.key($0), $0) }, uniquingKeysWith: { first, _ in first })
                    ForEach(plannedKeys, id: \.self) { key in
                        plannedTile(key, projects: planned)
                            // The dragged tile stays as a faint gap where it would land.
                            .opacity(dragging == key && hovered != nil ? 0.3 : 1)
                            .onDrag {
                                dragging = key
                                return NSItemProvider(object: key as NSString)
                            }
                            .onDrop(of: [.text], delegate: ReorderDrop(target: key, dragging: $dragging, hovered: $hovered, move: move, place: place))
                    }
                    ForEach(instagram.posts.filter { !$0.pinned }) { PostTile(post: $0) }
                }
                if let error = instagram.error {
                    Text(error).font(.caption).foregroundStyle(.secondary).padding(12)
                }
            }
            // A project from the overview dropped anywhere but on a planned tile goes on top of them.
            .onDrop(of: [.text], isTargeted: $dropTargeted) { providers in
                let fromGrid = dragging != nil
                dragging = nil
                hovered = nil
                return fromGrid || Self.loadKey(providers) { place($0, before: nil) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor, lineWidth: dropTargeted && dragging == nil ? 2 : 0)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Reads a dragged key and hands it over on the main thread.
    static func loadKey(_ providers: [NSItemProvider], then handle: @escaping @MainActor (String) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let key = object as? String else { return }
            Task { @MainActor in handle(key) }
        }
        return true
    }

    /// Puts a project from the overview in front of `target`, or on top without one. One already on the grid moves there.
    private func place(_ key: String, before target: String?) {
        guard key.hasPrefix("project:"), let id = UUID(uuidString: String(key.dropFirst("project:".count))) else { return }
        if !plannedKeys.contains(key) { onAdd(id) }
        var order = plannedKeys.filter { $0 != key }
        order.insert(key, at: target.flatMap { order.firstIndex(of: $0) } ?? 0)
        withAnimation(.snappy) { savedOrder = order.joined(separator: ",") }
    }

    @ViewBuilder
    private func plannedTile(_ key: String, projects: [String: ProjectSummary]) -> some View {
        if let project = projects[key] {
            ProjectTile(project: project)
                .onTapGesture { onOpen(project) }
                .contextMenu {
                    Button("Open") { onOpen(project) }
                    Button("Remove from Grid") { onRemove(project) }
                }
        } else if let id = placeholders.first(where: { Self.key($0) == key }) {
            PlaceholderTile()
                .contextMenu {
                    Button("Remove Placeholder") { onRemovePlaceholder(id) }
                }
        }
    }

    /// Planned tiles in order: the dragged arrangement, with new ones in front of it.
    private var plannedKeys: [String] {
        let present = placeholders.map(Self.key) + projects.map(Self.key)
        let saved = savedOrder.split(separator: ",").map(String.init).filter(present.contains)
        return present.filter { !saved.contains($0) } + saved
    }

    /// Puts the dragged tile in place of the one under it.
    private func move(_ key: String, to target: String) {
        var order = plannedKeys
        guard key != target, let from = order.firstIndex(of: key), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(key, at: to)
        savedOrder = order.joined(separator: ",")
    }

    private var account: some View {
        HStack(spacing: 8) {
            AsyncImage(url: instagram.account?.pictureURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Circle().fill(.quaternary)
            }
            .frame(width: 22, height: 22)
            .clipShape(Circle())
            Text(instagram.account.map { "@\($0.username)" } ?? "Instagram")
                .font(.headline)
                .lineLimit(1)
            if instagram.loading {
                ProgressView().controlSize(.small)
            }
        }
        .fixedSize()
    }

    // MARK: - Signed out

    private var signedOut: some View {
        VStack(spacing: 12) {
            TablerIcon("brand-instagram", size: 32).foregroundStyle(.secondary)
            Text("Grid Preview").font(.headline)
            Text("Sign in with Instagram to plan projects in your grid, before your latest posts.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Sign in with Instagram", action: instagram.startSignIn)
                .controlSize(.large)
            if let error = instagram.error {
                Text(error).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity)
    }

    private var signingIn: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Finish signing in in your browser.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Cancel", action: instagram.cancelSignIn)
        }
        .padding(24)
        .frame(maxHeight: .infinity)
    }
}

/// A project's cover, cut to 3:4 like Instagram crops it. Click to open the project.
private struct ProjectTile: View {
    let project: ProjectSummary

    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                // Covers change on every save, so they are read fresh, like on the project cards.
                if let image = NSImage(contentsOf: project.coverURL) {
                    Image(nsImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: hovering ? 3 : 0))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .help(project.name)
    }
}

/// An empty spot for a post that isn't made yet.
private struct PlaceholderTile: View {
    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay { TablerIcon("square-plus", size: 22).foregroundStyle(.tertiary) }
            .contentShape(Rectangle())
            .help("Placeholder")
    }
}

/// One Instagram post, cut to 3:4. Double-click opens it on Instagram.
private struct PostTile: View {
    let post: Instagram.Post

    var body: some View {
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                AsyncImage(url: post.imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipped()
            .overlay(alignment: .topTrailing) {
                if post.pinned {
                    TablerIcon("pin", size: 14)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .padding(5)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                if let url = post.permalink { NSWorkspace.shared.open(url) }
            }
    }
}

/// The links of the posts pinned on the profile: the API doesn't say which are pinned.
private struct PinnedPostsSheet: View {
    let instagram: Instagram

    @Environment(\.dismiss) private var dismiss
    @State private var links: [String] = []
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pinned Posts").font(.headline)
            Text("Paste the links of the posts pinned on your profile. They show first in the grid.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(links.indices, id: \.self) { index in
                TextField("instagram.com/p/…", text: $links[index])
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    saving = true
                    Task {
                        await instagram.setPinned(links: links)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            let current = instagram.pinned.map { "https://www.instagram.com/p/\($0.shortcode)/" }
            links = (0..<Instagram.maxPinned).map { current.indices.contains($0) ? current[$0] : "" }
        }
    }
}

/// Moves the dragged tile as soon as it is over another planned tile, so the others slide aside while dragging.
private struct ReorderDrop: DropDelegate {
    let target: String
    @Binding var dragging: String?
    @Binding var hovered: String?
    let move: (String, String) -> Void
    /// A project from the overview dropped on this tile.
    let place: (String, String?) -> Void

    func dropEntered(info: DropInfo) {
        hovered = target
        guard let dragging, dragging != target else { return }
        withAnimation(.snappy) { move(dragging, target) }
    }

    func dropExited(info: DropInfo) {
        if hovered == target { hovered = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        let fromGrid = dragging != nil
        dragging = nil
        hovered = nil
        if fromGrid { return true }
        let target = target
        let place = place
        return GridPreview.loadKey(info.itemProviders(for: [.text])) { place($0, target) }
    }
}
