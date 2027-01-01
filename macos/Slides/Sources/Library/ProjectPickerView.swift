import SlidesCore
import SwiftUI

struct ProjectPickerView: View {
    let app: AppModel

    @State private var query = ""
    @State private var sort = Sort.recent
    /// The project whose post date is being set.
    @State private var dating: ProjectSummary?
    @State private var removing: Profile?
    @AppStorage("projectsView") private var viewMode = ViewMode.grid
    @AppStorage("showGridPreview") private var showGrid = false

    enum ViewMode: String {
        case grid
        case filmstrip
    }

    enum Sort: String, CaseIterable {
        case recent = "Last Modified"
        case oldest = "Oldest First"
        case name = "Name"
    }

    private var filtered: [ProjectSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = app.shownProjects
        let base = q.isEmpty ? shown : shown.filter { $0.name.localizedCaseInsensitiveContains(q) }
        return switch sort {
        case .recent: base.sorted { $0.modified > $1.modified }
        case .oldest: base.sorted { $0.modified < $1.modified }
        case .name: base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        let count = app.shownProjects.count
        let posted = filtered.filter { app.postedIDs.contains($0.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                projectList(filtered.filter { !app.postedIDs.contains($0.id) })
                if !posted.isEmpty {
                    Text("Posted")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 28)
                        .padding(.top, 12)
                    projectList(posted)
                }
            }
        }
        .overlay {
            if count == 0 {
                ContentUnavailableView {
                    Label { Text("No Projects") } icon: { TablerIcon("photo", size: 40) }
                } description: {
                    Text("A project is one carousel of photos and videos.")
                } actions: {
                    Button("New Project") { app.newProject() }
                        .buttonStyle(.borderedProminent)
                }
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .navigationTitle("Slides")
        .navigationSubtitle("\(count) \(count == 1 ? "project" : "projects")")
        .searchable(text: $query, placement: .toolbarPrincipal, prompt: "Search projects")
        .toolbar {
            if app.profiles.count > 1 || app.profile.instagram.account != nil {
                ToolbarItem(placement: .navigation) {
                    ProfileMenu(app: app, onRemove: { removing = app.profile })
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    viewMode = viewMode == .grid ? .filmstrip : .grid
                } label: {
                    switch viewMode {
                    case .grid: Label { Text("Show as Filmstrip") } icon: { TablerIcon("layout-rows", size: 18) }
                    case .filmstrip: Label { Text("Show as Grid") } icon: { TablerIcon("layout-grid", size: 18) }
                    }
                }
                .help(viewMode == .grid ? "Show each project as a row of its slides" : "Show projects as a grid of covers")
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label { Text("Sort") } icon: { TablerIcon("arrows-sort", size: 18) }
                }
                .help("Sort projects")
                Button { showGrid.toggle() } label: {
                    Label { Text("Instagram Grid") } icon: { TablerIcon("brand-instagram", size: 18) }
                        .foregroundStyle(showGrid ? Color.accentColor : .primary)
                }
                .help(showGrid ? "Hide the Instagram grid" : "Show your projects in your Instagram grid")
                if app.showsAll {
                    Menu {
                        Section("New Project in") {
                            ForEach(app.profiles) { profile in
                                Button { app.newProject(in: profile) } label: { ProfileLabel(profile: profile) }
                            }
                        }
                    } label: {
                        Label { Text("New Project") } icon: { TablerIcon("plus", size: 18) }
                    }
                    .menuIndicator(.hidden)
                    .help("New project in one of your profiles")
                } else {
                    Button { app.newProject() } label: {
                        Label { Text("New Project") } icon: { TablerIcon("plus", size: 18) }
                    }
                    .help("New project (⌘N)")
                }
            }
        }
        .onAppear(perform: app.refresh)
        .onChange(of: app.projects) { _, projects in SlideThumbnails.shared.keep(projects) }
        .sheet(item: $dating) { project in
            PostDateSheet(project: project, date: app.schedule.dates[project.id]) { app.schedule(project, at: $0) }
        }
        .sheet(isPresented: Binding { app.adding != nil } set: { if !$0 { app.cancelAdding() } }) {
            if let adding = app.adding {
                AddProfileSheet(instagram: adding.instagram, onCancel: app.cancelAdding)
            }
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "")?",
            isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
            presenting: removing
        ) { profile in
            Button("Remove Profile", role: .destructive) { app.remove(profile) }
        } message: { profile in
            let next = app.profiles.first { $0 !== profile }?.name ?? ""
            Text("Its projects move to \(next) and lose their post dates. Nothing changes on Instagram or in Gridline.")
        }
        .inspector(isPresented: $showGrid) {
            Group {
                if app.showsAll {
                    GridProfilePicker(profiles: app.profiles, shown: showGrid, onPick: app.show)
                } else {
                    gridPanel
                        // Each profile loads its own posts.
                        .id(app.profile.id)
                }
            }
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
    }

    private var gridPanel: GridPreview {
        GridPreview(
            plan: app.profile.plan,
            projects: Dictionary(app.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            schedule: app.schedule,
            instagram: app.profile.instagram,
            onOpen: { app.open($0) },
            shown: showGrid
        )
    }

    @ViewBuilder
    private func projectList(_ projects: [ProjectSummary]) -> some View {
        let planned = app.profiles.reduce(into: Set<UUID>()) { $0.formUnion($1.plan.grid.projects) }
        switch viewMode {
        case .grid:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 28, alignment: .top)], alignment: .leading, spacing: 28) {
                ForEach(projects) { project in
                    ProjectCard(
                        project: project,
                        inGrid: planned.contains(project.id),
                        posted: app.postedIDs.contains(project.id),
                        schedule: app.schedule,
                        owner: app.showsAll ? app.owner(of: project.id) : nil,
                        onToggleGrid: { app.toggleGrid(project) },
                        onSetDate: { dating = project },
                        onTogglePosted: { app.togglePosted(project) },
                        otherProfiles: app.profiles.filter { $0 !== app.owner(of: project.id) },
                        onMove: { app.move(project, to: $0) },
                        onOpen: { app.open(project) },
                        onCopy: { if let first = project.slides.first { app.copy(first.id, of: project) } },
                        onDelete: { app.delete(project) },
                        onReveal: { app.revealInFinder(project) }
                    )
                }
            }
            .padding(28)
        case .filmstrip:
            LazyVStack(alignment: .leading, spacing: 32) {
                ForEach(projects) { project in
                    ProjectFilmstrip(
                        project: project,
                        library: app.library,
                        inGrid: planned.contains(project.id),
                        posted: app.postedIDs.contains(project.id),
                        schedule: app.schedule,
                        owner: app.showsAll ? app.owner(of: project.id) : nil,
                        onToggleGrid: { app.toggleGrid(project) },
                        onSetDate: { dating = project },
                        onTogglePosted: { app.togglePosted(project) },
                        otherProfiles: app.profiles.filter { $0 !== app.owner(of: project.id) },
                        onMove: { app.move(project, to: $0) },
                        onOpen: { app.open(project, slide: $0) },
                        onCopy: { app.copy($0, of: project) },
                        onDelete: { app.delete(project) },
                        onReveal: { app.revealInFinder(project) }
                    )
                }
            }
            .padding(.vertical, 28)
        }
    }
}

private struct ProjectCard: View {
    let project: ProjectSummary
    let inGrid: Bool
    let posted: Bool
    let schedule: PostSchedule
    let owner: Profile?
    let onToggleGrid: () -> Void
    let onSetDate: () -> Void
    let onTogglePosted: () -> Void
    let otherProfiles: [Profile]
    let onMove: (Profile) -> Void
    let onOpen: () -> Void
    /// Copies the cover: the first slide.
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onReveal: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(.quaternary)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    // Covers change on every save, so they are read fresh instead of from the media cache.
                    if let image = NSImage(contentsOf: project.coverURL) {
                        Image(nsImage: image).resizable().scaledToFill()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: hovering ? 3 : 0).padding(-4))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            ProjectCaption(project: project, inGrid: inGrid, schedule: schedule, owner: owner)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { hovering = $0 }
        .gridDraggable(project, enabled: !posted)
        .contextMenu {
            ProjectMenu(
                inGrid: inGrid,
                posted: posted,
                postDate: schedule.dates[project.id],
                copyTitle: "Copy First Slide",
                onOpen: onOpen,
                onCopy: onCopy,
                onToggleGrid: onToggleGrid,
                onSetDate: onSetDate,
                onTogglePosted: onTogglePosted,
                otherProfiles: otherProfiles,
                onMove: onMove,
                onReveal: onReveal,
                onDelete: onDelete
            )
        }
    }
}

/// The shown profile, in the toolbar. Switches to another one, adds and removes profiles.
private struct ProfileMenu: View {
    let app: AppModel
    let onRemove: () -> Void

    var body: some View {
        Menu {
            Picker("Profile", selection: Binding { app.showsAll ? nil : app.profile.id } set: { id in
                if let profile = app.profiles.first(where: { $0.id == id }) { app.show(profile) } else { app.showAll() }
            }) {
                if app.profiles.count > 1 { AllProfilesLabel().tag(String?.none) }
                ForEach(app.profiles) { ProfileLabel(profile: $0).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("Add Profile…", action: app.addProfile)
            if app.profiles.count > 1, !app.showsAll {
                Button("Remove Profile…", action: onRemove)
            }
        } label: {
            Group {
                if app.showsAll { AllProfilesLabel() } else { ProfileLabel(profile: app.profile) }
            }
            .labelStyle(.titleAndIcon)
        }
        .help("Switch to another Instagram profile")
    }
}

private struct ProfileLabel: View {
    let profile: Profile

    var body: some View {
        Label {
            Text(profile.name)
        } icon: {
            if let picture = profile.instagram.picture ?? MenuLabel.image("brand-instagram") { Image(nsImage: picture) }
        }
    }
}

private struct AllProfilesLabel: View {
    var body: some View {
        Label {
            Text("All Profiles")
        } icon: {
            if let image = MenuLabel.image("stack-2") { Image(nsImage: image) }
        }
    }
}

/// Instead of the grid while all profiles are shown: a grid belongs to one.
private struct GridProfilePicker: View {
    let profiles: [Profile]
    /// Whether the grid panel is open.
    let shown: Bool
    let onPick: (Profile) -> Void

    var body: some View {
        VStack(spacing: 12) {
            TablerIcon("brand-instagram", size: 32).foregroundStyle(.secondary)
            Text("Each profile has its own grid.")
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(profiles) { profile in
                Button { onPick(profile) } label: { ProfileLabel(profile: profile) }
                    .controlSize(.large)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Keeps search and buttons above the projects, like the grid does.
        .toolbar {
            if shown { ToolbarSpacer(.flexible) }
        }
    }
}

/// Shows while the browser signs in another account, and why it didn't work.
private struct AddProfileSheet: View {
    let instagram: Instagram
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Profile").font(.headline)
            Text(instagram.error ?? "Sign in to the other Instagram account in your browser. It needs to be a creator or business account.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if instagram.status == .signingIn { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                if instagram.status == .signedOut {
                    Button("Sign In Again", action: instagram.startSignIn)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

/// Right-click menu of a project: open, publishing, sharing, then trash.
private struct ProjectMenu: View {
    let inGrid: Bool
    let posted: Bool
    let postDate: Date?
    let copyTitle: String
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onToggleGrid: () -> Void
    let onSetDate: () -> Void
    let onTogglePosted: () -> Void
    let otherProfiles: [Profile]
    let onMove: (Profile) -> Void
    let onReveal: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onOpen) { MenuLabel("Open", icon: "arrow-up-right") }
        Divider()
        if !posted {
            Button(action: onToggleGrid) { MenuLabel(inGrid ? "Remove from Grid" : "Add to Grid", icon: "brand-instagram") }
            Button(action: onSetDate) {
                MenuLabel(
                    postDate == nil ? "Set Post Date…" : "Change Post Date…",
                    icon: "clock",
                    subtitle: postDate?.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute())
                )
            }
        }
        Button(action: onTogglePosted) { MenuLabel(posted ? "Mark as Not Posted" : "Mark as Posted", icon: "circle-check") }
        if !otherProfiles.isEmpty {
            Menu {
                ForEach(otherProfiles) { profile in
                    Button { onMove(profile) } label: { ProfileLabel(profile: profile) }
                }
            } label: {
                MenuLabel("Move to Profile", icon: "arrows-move")
            }
        }
        Divider()
        Button(action: onCopy) { MenuLabel(copyTitle, icon: "copy") }
        Button(action: onReveal) { MenuLabel("Show in Finder", icon: "folder") }
        Divider()
        Button(role: .destructive, action: onDelete) { MenuLabel("Move to Trash", icon: "trash") }
    }
}

/// Name, slide count, date and marks of a project.
private struct ProjectCaption: View {
    let project: ProjectSummary
    let inGrid: Bool
    let schedule: PostSchedule
    /// Whose project it is, when projects of several profiles are shown.
    let owner: Profile?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let owner {
                    Group {
                        if let picture = owner.instagram.picture {
                            Image(nsImage: picture).resizable().frame(width: 16, height: 16)
                        } else {
                            TablerIcon("brand-instagram", size: 16).foregroundStyle(.secondary)
                        }
                    }
                    .help(owner.name)
                }
                Text(project.name)
                    .font(.headline)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Text("\(project.frameCount) \(project.frameCount == 1 ? "slide" : "slides") · \(project.modified.formatted(.relative(presentation: .named)))")
                if project.hasPanorama {
                    TablerIcon("panorama-horizontal", size: 14).help("Contains a panorama")
                }
                if inGrid {
                    TablerIcon("brand-instagram", size: 14).help("In your Instagram grid, with its first slide")
                }
                if let help = schedule.help(for: project.id) {
                    TablerIcon("clock", size: 14)
                        .foregroundStyle(schedule.missed(project.id) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .help(help)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }
}

/// One project as a row: its name, then all its slides side by side. A click opens the project on that slide.
struct ProjectFilmstrip: View {
    let project: ProjectSummary
    let library: ProjectLibrary
    let inGrid: Bool
    let posted: Bool
    let schedule: PostSchedule
    let owner: Profile?
    let onToggleGrid: () -> Void
    let onSetDate: () -> Void
    let onTogglePosted: () -> Void
    let otherProfiles: [Profile]
    let onMove: (Profile) -> Void
    let onOpen: (Slide.ID?) -> Void
    let onCopy: (Slide.ID) -> Void
    let onDelete: () -> Void
    let onReveal: () -> Void

    /// Frame height in points.
    static let height = 200.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectCaption(project: project, inGrid: inGrid, schedule: schedule, owner: owner)
                .padding(.horizontal, 28)
                .contentShape(Rectangle())
                .onTapGesture { onOpen(nil) }
                .gridDraggable(project, enabled: !posted)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(project.slides) { slide in
                        FilmstripSlide(slide: slide, project: project, library: library)
                            .onTapGesture { onOpen(slide.id) }
                            // Any slide drags its whole project: the grid shows the first one.
                            .gridDraggable(project, enabled: !posted)
                            .contextMenu {
                                ProjectMenu(
                                    inGrid: inGrid,
                                    posted: posted,
                                    postDate: schedule.dates[project.id],
                                    copyTitle: "Copy Slide",
                                    onOpen: { onOpen(slide.id) },
                                    onCopy: { onCopy(slide.id) },
                                    onToggleGrid: onToggleGrid,
                                    onSetDate: onSetDate,
                                    onTogglePosted: onTogglePosted,
                                    otherProfiles: otherProfiles,
                                    onMove: onMove,
                                    onReveal: onReveal,
                                    onDelete: onDelete
                                )
                            }
                    }
                }
                .padding(.horizontal, 28)
                // Room for the hover ring and the shadow.
                .padding(.vertical, 6)
            }
        }
        .contextMenu {
            ProjectMenu(
                inGrid: inGrid,
                posted: posted,
                postDate: schedule.dates[project.id],
                copyTitle: "Copy First Slide",
                onOpen: { onOpen(nil) },
                onCopy: { if let first = project.slides.first { onCopy(first.id) } },
                onToggleGrid: onToggleGrid,
                onSetDate: onSetDate,
                onTogglePosted: onTogglePosted,
                otherProfiles: otherProfiles,
                onMove: onMove,
                onReveal: onReveal,
                onDelete: onDelete
            )
        }
    }
}

/// One slide in a project row. A panorama shows its frames edge to edge.
private struct FilmstripSlide: View {
    let slide: Slide
    let project: ProjectSummary
    let library: ProjectLibrary

    @State private var hovering = false

    var body: some View {
        let frameWidth = ProjectFilmstrip.height * project.format.width / project.format.height
        let frames = SlideThumbnails.shared.frames(of: slide, in: project, library: library)
        HStack(spacing: 0) {
            ForEach(0..<slide.span, id: \.self) { part in
                if let frames, part < frames.count {
                    Image(decorative: frames[part], scale: 2)
                        .resizable()
                        .frame(width: frameWidth, height: ProjectFilmstrip.height)
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .frame(width: frameWidth, height: ProjectFilmstrip.height)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: hovering ? 3 : 0).padding(-4))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

private extension View {
    /// Lets a project be dragged onto the Instagram grid. Posted projects stay put.
    @ViewBuilder
    func gridDraggable(_ project: ProjectSummary, enabled: Bool) -> some View {
        if enabled {
            onDrag { NSItemProvider(object: GridPreview.dragKey(project.id) as NSString) }
        } else {
            self
        }
    }
}

extension PostSchedule {
    /// Tooltip for a scheduled project, nil when it isn't scheduled.
    func help(for project: UUID) -> String? {
        guard let date = dates[project] else { return nil }
        let time = date.formatted(.dateTime.weekday(.abbreviated).day().month().year().hour().minute())
        return missed(project) ? "Was scheduled for \(time), but no post went live on Instagram" : "Scheduled for \(time)"
    }
}

/// Notes when a project goes live. The post itself is scheduled on Instagram.
private struct PostDateSheet: View {
    let project: ProjectSummary
    let isScheduled: Bool
    let onSet: (Date?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(project: ProjectSummary, date: Date?, onSet: @escaping (Date?) -> Void) {
        self.project = project
        isScheduled = date != nil
        self.onSet = onSet
        // Tomorrow at the next full hour.
        let calendar = Calendar.current
        let nextHour = calendar.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
        _date = State(initialValue: date ?? calendar.date(byAdding: .day, value: 1, to: nextHour) ?? nextHour)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Post Date of “\(project.name)”").font(.headline).lineLimit(1)
            Text("Enter the time you scheduled it for on Instagram. Slides doesn't post it: it sorts your grid by this date and marks the project as posted once the post is live.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DatePicker("Post Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
            HStack {
                if isScheduled {
                    Button("Remove Date") { finish(nil) }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Set Date") { finish(date) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func finish(_ date: Date?) {
        onSet(date)
        dismiss()
    }
}
