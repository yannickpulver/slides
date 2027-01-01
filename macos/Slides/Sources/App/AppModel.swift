import AppKit
import Foundation
import Observation
import SlidesCore

/// The project list and the open editor.
@MainActor
@Observable
final class AppModel {
    let library: ProjectLibrary
    /// The Instagram accounts, in the order they were added. There is always one, even before the first sign-in.
    private(set) var profiles: [Profile] = []
    /// The profile the start screen shows, or showed last before it shows all.
    private(set) var profile: Profile
    /// The start screen shows the projects of all profiles.
    private(set) var showsAll = AppModel.defaults.bool(forKey: "showsAllProfiles")
    /// The profile being added, until its sign-in is done.
    private(set) var adding: Profile?
    /// Each project's profile. Projects without one belong to the first.
    private var owners: [UUID: String] = AppModel.savedOwners
    /// Projects already on Instagram. They move to their own section below the others.
    private(set) var postedIDs: Set<UUID> = Set(AppModel.defaults.stringArray(forKey: "postedProjects")?.compactMap(UUID.init(uuidString:)) ?? [])
    /// Projects scheduled on Instagram. They move to Posted once their post is out.
    private(set) var schedule = PostSchedule(dates: AppModel.savedSchedule)
    /// The projects of all profiles.
    private(set) var projects: [ProjectSummary] = []
    private(set) var editor: EditorModel? {
        didSet {
            guard editor !== oldValue else { return }
            MediaCache.shared.clear()
            editor?.showMedia()
        }
    }
    @ObservationIgnored private var mcp: MCPServer?

    init(library: ProjectLibrary = AppModel.defaultLibrary) {
        self.library = library
        try? FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true)
        let projects = library.list()
        let ids = Self.defaults.stringArray(forKey: "profiles") ?? [Profile.firstID]
        let profiles = ids.map { Profile(id: $0, settings: Self.defaults, projects: Set(projects.map(\.id))) }
        let shown = Self.defaults.string(forKey: "activeProfile")
        profile = profiles.first { $0.id == shown } ?? profiles[0]
        self.profiles = profiles
        profiles.forEach(connect)
        refresh()
        let tools = MCPProtocol(tools: SlidesTools(app: self))
        mcp = MCPServer { await tools.handle($0) }
        mcp?.start()
        watchSchedule()
        #if DEBUG
            // `SLIDES_ADD_PROFILE=1` starts adding a profile, `SLIDES_BACKEND` signs it in.
            if ProcessInfo.processInfo.environment["SLIDES_ADD_PROFILE"] != nil { addProfile() }
            // `SLIDES_OPEN_PROJECT=<path to .slides folder>` opens a project at launch, for screenshots.
            if let path = ProcessInfo.processInfo.environment["SLIDES_OPEN_PROJECT"],
               let summary = projects.first(where: { $0.url.standardizedFileURL.path == URL(filePath: path).standardizedFileURL.path }) {
                open(summary)
                if let index = ProcessInfo.processInfo.environment["SLIDES_SELECT"].flatMap(Int.init),
                   let editor, editor.project.slides.indices.contains(index) {
                    editor.select(editor.project.slides[index].id)
                }
                if let folder = ProcessInfo.processInfo.environment["SLIDES_EXPORT"] {
                    editor?.export(to: URL(filePath: folder, directoryHint: .isDirectory))
                }
            }
        #endif
    }

    #if DEBUG
        /// `SLIDES_LIBRARY` runs also keep their settings apart from the real ones.
        nonisolated static let isTestRun = ProcessInfo.processInfo.environment["SLIDES_LIBRARY"] != nil
    #endif

    private static var defaults: UserDefaults {
        #if DEBUG
            if isTestRun, let test = UserDefaults(suiteName: "com.yannickpulver.slides.test") { return test }
        #endif
        return .standard
    }

    private static var defaultLibrary: ProjectLibrary {
        #if DEBUG
            // `SLIDES_LIBRARY=<folder>` keeps test runs out of the real projects.
            if let path = ProcessInfo.processInfo.environment["SLIDES_LIBRARY"] {
                return ProjectLibrary(root: URL(filePath: path, directoryHint: .isDirectory))
            }
        #endif
        return ProjectLibrary(root: ProjectLibrary.defaultRoot)
    }

    func refresh() {
        projects = library.list()
        // A changed first slide is a new cover in Gridline.
        for profile in profiles { profile.plan.sync() }
    }

    /// Creates a project in a profile, the shown one by default, and opens it.
    func newProject(in owner: Profile? = nil) {
        close()
        let owner = owner ?? profile
        guard let (project, url) = try? library.create(name: EditorModel.defaultName()) else { return }
        setOwner(owner, of: project.id)
        follow(owner)
        editor = EditorModel(project: project, url: url, library: library)
        refresh()
    }

    /// Opens a project, on `slide` when given.
    func open(_ summary: ProjectSummary, slide: Slide.ID? = nil) {
        guard let project = try? library.load(summary.url) else { return }
        let editor = EditorModel(project: project, url: summary.url, library: library)
        if let slide, project.slides.contains(where: { $0.id == slide }) { editor.select(slide) }
        // An agent can open any project; going back leads to the list it's in.
        follow(owner(of: summary.id))
        self.editor = editor
    }

    /// Saves and goes back to the project list.
    func close() {
        guard let editor else { return }
        self.editor = nil
        refresh()
        Task {
            await editor.save()
            refresh()
        }
    }

    /// A text field undoes its typing; otherwise the open project undoes its last edit.
    /// The menu's own Undo can't reach the project: the editor's key-focus proxy has no undo manager.
    func undo() {
        if NSApp.keyWindow?.firstResponder is NSTextView {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
        } else if editor?.undoManager?.canUndo == true {
            editor?.undoManager?.undo()
        }
    }

    func redo() {
        if NSApp.keyWindow?.firstResponder is NSTextView {
            NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
        } else if editor?.undoManager?.canRedo == true {
            editor?.undoManager?.redo()
        }
    }

    func delete(_ summary: ProjectSummary) {
        guard (try? library.trash(summary.url)) != nil else { return }
        setDate(nil, for: summary.id)
        owner(of: summary.id).plan.change { $0.remove(project: summary.id) }
        refresh()
    }

    // MARK: - Profiles

    /// The projects of the shown profile, or of all.
    var shownProjects: [ProjectSummary] { showsAll ? projects : projects.filter { owner(of: $0.id) === profile } }

    func owner(of project: UUID) -> Profile {
        profiles.first { $0.id == owners[project] } ?? profiles[0]
    }

    func show(_ profile: Profile) {
        if showsAll { setShowsAll(false) }
        guard profile !== self.profile else { return }
        self.profile = profile
        Self.defaults.set(profile.id, forKey: "activeProfile")
    }

    func showAll() {
        if !showsAll, profiles.count > 1 { setShowsAll(true) }
    }

    /// Shows the profile of a project that opens, unless its project is on the start screen anyway.
    private func follow(_ profile: Profile) {
        if !showsAll { show(profile) }
    }

    private func setShowsAll(_ all: Bool) {
        showsAll = all
        Self.defaults.set(all, forKey: "showsAllProfiles")
    }

    /// Opens Instagram's login for another account. It becomes a profile once it's signed in.
    func addProfile() {
        cancelAdding()
        let new = Profile(settings: Self.defaults)
        connect(new)
        adding = new
        new.instagram.startSignIn()
    }

    func cancelAdding() {
        adding?.erase()
        adding = nil
    }

    /// Forgets a profile. Its projects go to the first one left, without their post dates, which were for that account.
    func remove(_ removed: Profile) {
        guard profiles.count > 1 else { return }
        for project in projects where owner(of: project.id) === removed { setDate(nil, for: project.id) }
        profiles.removeAll { $0 === removed }
        owners = owners.filter { $0.value != removed.id }
        saveProfiles()
        if profile === removed || profiles.count == 1 { show(profiles[0]) }
        removed.erase()
    }

    /// Moves a project to another profile, also on the grid. Its post date stays.
    func move(_ summary: ProjectSummary, to target: Profile) {
        let source = owner(of: summary.id)
        guard target !== source else { return }
        let planned = source.plan.grid.projects.contains(summary.id)
        source.plan.change { $0.remove(project: summary.id) }
        setOwner(target, of: summary.id)
        if let date = schedule.dates[summary.id] {
            // It was only compared with the posts of the account before.
            setDate(nil, for: summary.id)
            schedule(summary, at: date)
        } else if planned {
            toggleGrid(summary)
        }
    }

    private func setOwner(_ profile: Profile, of project: UUID) {
        owners[project] = profile.id
        saveProfiles()
    }

    private func saveProfiles() {
        Self.defaults.set(profiles.map(\.id), forKey: "profiles")
        Self.defaults.set(Dictionary(uniqueKeysWithValues: owners.map { ($0.key.uuidString, $0.value) }), forKey: "projectProfiles")
    }

    private static var savedOwners: [UUID: String] {
        let saved = defaults.dictionary(forKey: "projectProfiles") as? [String: String] ?? [:]
        return Dictionary(uniqueKeysWithValues: saved.compactMap { id, profile in UUID(uuidString: id).map { ($0, profile) } })
    }

    private func connect(_ profile: Profile) {
        let instagram = profile.instagram
        let plan = profile.plan
        plan.covers = { [weak self] in
            Dictionary((self?.projects ?? []).compactMap { project in project.coverFingerprint.map { (project.id, $0) } }, uniquingKeysWith: { first, _ in first })
        }
        plan.renderCover = { [weak self] in await self?.renderCover(of: $0) }
        instagram.onSignOut = { [weak plan] in plan?.unlink() }
        instagram.onPinned = { [weak plan] in plan?.sync() }
        instagram.onPosts = { [weak self, weak profile] posts, loadedAt in
            if let self, let profile { markPublished(in: profile, posts: posts, loadedAt: loadedAt) }
        }
        instagram.refusal = { [weak self, weak profile] account in
            guard let self, let profile else { return nil }
            if profiles.contains(where: { $0 !== profile && $0.instagram.account?.isSame(as: account) == true }) {
                return "@\(account.username) already has a profile. Please sign in with another account."
            }
            if let own = profile.instagram.account, !own.isSame(as: account) {
                return "You signed in as @\(account.username), but this is the profile of @\(own.username). Add a profile for @\(account.username) instead."
            }
            return nil
        }
        instagram.asksForLogin = { [weak self] in
            guard let self else { return false }
            return adding != nil || profiles.count > 1
        }
        instagram.onSignIn = { [weak self, weak profile] in
            guard let self, let profile else { return }
            if profile === adding {
                adding = nil
                profiles.append(profile)
                saveProfiles()
                show(profile)
            }
            profile.plan.sync()
        }
    }

    // MARK: - Grid

    /// Adds a project to the grid, on top or where its date puts it, or takes it off.
    func toggleGrid(_ summary: ProjectSummary) {
        owner(of: summary.id).plan.change { grid in
            if grid.projects.contains(summary.id) {
                grid.remove(project: summary.id)
            } else if schedule.dates[summary.id] != nil {
                grid.place(project: summary.id, scheduled: schedule.dates)
            } else {
                grid.place(project: summary.id)
            }
        }
    }

    /// The first slide's first frame as JPEG, as large as Gridline keeps images: 2x, 1536 × 2048 for 3:4.
    private func renderCover(of id: UUID) async -> Data? {
        guard let summary = projects.first(where: { $0.id == id }), let project = try? library.load(summary.url) else { return nil }
        let library = library
        let exporter = Exporter(project: project, scale: 2) { library.mediaURL($0, in: summary.url) }
        return await exporter.render(slideAt: 0).first.flatMap(Exporter.jpegData)
    }

    /// Marks a project as posted, which also takes it off the grid, or as not posted.
    func togglePosted(_ summary: ProjectSummary) {
        setPosted(!postedIDs.contains(summary.id), [summary.id])
    }

    private func setPosted(_ posted: Bool, _ projects: Set<UUID>) {
        if posted {
            postedIDs.formUnion(projects)
            for project in projects { setDate(nil, for: project) }
            for project in projects { owner(of: project).plan.change { $0.remove(project: project) } }
        } else {
            postedIDs.subtract(projects)
        }
        Self.defaults.set(postedIDs.map(\.uuidString), forKey: "postedProjects")
    }

    // MARK: - Schedule

    /// Notes when Instagram publishes a project and puts it in that order on the grid, or that it's no longer scheduled.
    func schedule(_ summary: ProjectSummary, at date: Date?) {
        if date != nil, postedIDs.contains(summary.id) { setPosted(false, [summary.id]) }
        setDate(date, for: summary.id)
        owner(of: summary.id).plan.change { $0.place(project: summary.id, scheduled: schedule.dates) }
        // It may be out already.
        Task { await checkSchedule() }
    }

    private func setDate(_ date: Date?, for project: UUID) {
        schedule.set(date, for: project)
        saveSchedule()
    }

    private func saveSchedule() {
        Self.defaults.set(Dictionary(uniqueKeysWithValues: schedule.dates.map { ($0.key.uuidString, $0.value) }), forKey: "scheduledProjects")
    }

    private static var savedSchedule: [UUID: Date] {
        let saved = defaults.dictionary(forKey: "scheduledProjects") as? [String: Date] ?? [:]
        return Dictionary(uniqueKeysWithValues: saved.compactMap { id, date in UUID(uuidString: id).map { ($0, date) } })
    }

    /// Asks Instagram at launch and whenever a date passes, until the post is there or an hour is over.
    private func watchSchedule() {
        Task { [weak self] in
            while let self {
                await checkSchedule()
                try? await Task.sleep(for: .seconds(120))
            }
        }
    }

    /// Every profile, not only the shown one.
    private func checkSchedule() async {
        let waiting = Set(schedule.toCheck().map { owner(of: $0).id })
        for profile in profiles where waiting.contains(profile.id) { await profile.instagram.refresh() }
    }

    private func markPublished(in profile: Profile, posts: [Date], loadedAt: Date) {
        let own = Set(schedule.dates.keys.filter { owner(of: $0) === profile })
        let published = schedule.check(own, posts: posts, at: loadedAt)
        guard !published.isEmpty else { return }
        saveSchedule()
        setPosted(true, published)
    }

    func revealInFinder(_ summary: ProjectSummary) {
        NSWorkspace.shared.activateFileViewerSelecting([summary.url])
    }

    /// Puts one slide on the clipboard, see `SlideClipboard`.
    func copy(_ slide: Slide.ID, of summary: ProjectSummary) {
        guard let project = try? library.load(summary.url) else { return }
        let library = library
        let url = summary.url
        SlideClipboard.copy(slide, of: project) { library.mediaURL($0, in: url) }
    }
}

/// Puts one slide on the clipboard as PNG, rendered like the export at Instagram size.
/// A panorama goes on as one image per frame; a video slide as its first frame.
enum SlideClipboard {
    @MainActor
    static func copy(_ slide: Slide.ID, of project: Project, mediaURL: @escaping @Sendable (String) -> URL) {
        guard let index = project.slides.firstIndex(where: { $0.id == slide }) else { return }
        let size = EditorModel.ExportSize.instagram
        let exporter = Exporter(project: project, scale: size.rawValue, minScale: size.minScale, mediaURL: mediaURL)
        Task {
            let items = await exporter.render(slideAt: index).compactMap { image -> NSPasteboardItem? in
                guard let png = Exporter.pngData(image) else { return nil }
                let item = NSPasteboardItem()
                item.setData(png, forType: .png)
                return item
            }
            guard !items.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(items)
        }
    }
}
