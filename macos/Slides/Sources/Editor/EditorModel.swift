import AppKit
import Foundation
import Observation
import SlidesCore

/// One open project: edits with undo, imports, autosave and export.
@MainActor
@Observable
final class EditorModel {
    /// Changes with every step of a drag. Of the views, only the canvas reads it; the others read `settled`.
    private(set) var project: Project
    /// `project` for the views around the canvas: the inspector, filmstrip, toolbar and menu bar.
    /// It stays put during a drag on the slide, so they don't lay out again on every step.
    private(set) var settled: Project {
        didSet { showMedia() }
    }
    let url: URL
    let library: ProjectLibrary

    var selectedSlideID: Slide.ID {
        didSet { showMedia() }
    }
    private(set) var importing = 0
    private(set) var exportProgress: Double?
    var exportError: String?
    var renaming = false
    var exportSize = ExportSize.instagram
    /// Remembered across projects and launches.
    var exportSharpening = Sharpening(rawValue: UserDefaults.standard.string(forKey: "exportSharpening") ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(exportSharpening.rawValue, forKey: "exportSharpening") }
    }

    /// Text tool: the next click on the slide places a text box.
    var placingText = false
    /// Selected free text, free photo or gradient.
    private(set) var selectedFreeItemID: UUID?
    private(set) var editingTextID: TextBox.ID?
    /// Style of the last text the user styled, for the next new box.
    @ObservationIgnored private var textStyle: TextBox?

    /// Slot of the video the trim bar shows; without a video there, it's the slide's first one.
    var trimSlot: Int?
    /// Frame of a video under the trim handle being dragged, shown in its slot.
    private var scrub: (slide: Slide.ID, slot: Int, frame: CGImage)?

    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var lastEdit: (key: String, time: Date)?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    /// What's on disk, so opening and closing without edits leaves the file (and its date) alone.
    @ObservationIgnored private var savedProject: Project

    init(project: Project, url: URL, library: ProjectLibrary) {
        self.project = project
        settled = project
        savedProject = project
        self.url = url
        self.library = library
        selectedSlideID = project.slides[0].id
    }

    var currentSlide: Slide {
        project.slides.first { $0.id == selectedSlideID } ?? project.slides[0]
    }

    /// `currentSlide` for the views around the canvas, see `settled`.
    var settledSlide: Slide {
        settled.slides.first { $0.id == selectedSlideID } ?? settled.slides[0]
    }

    var currentIndex: Int { project.index(of: selectedSlideID) ?? 0 }

    func mediaURL(_ file: String) -> URL {
        library.mediaURL(file, in: url)
    }

    /// Tells the media cache what the selected slide and the ones next to it need.
    func showMedia() {
        func media(_ slides: some Sequence<Slide>) -> Set<URL> {
            Set(slides.flatMap { slide in slide.mediaFiles.map(mediaURL) + [slide.style.filmEdge?.url].compactMap(\.self) })
        }
        let index = currentIndex
        let neighbours = [index - 1, index + 1].filter(project.slides.indices.contains).map { project.slides[$0] }
        MediaCache.shared.show(current: media([currentSlide]), neighbours: media(neighbours))
    }

    // MARK: - Edits

    /// Applies a change with undo. Edits with the same `key` within a second merge into one undo step,
    /// so a slider drag or a pan undoes in one go.
    func edit(_ key: String? = nil, _ change: (inout Project) -> Void) {
        let before = project
        change(&project)
        // A shorter panorama or a narrower format must not lose free text or photos off the side.
        project.keepFreeItemsOnCanvas(after: before)
        guard project != before else { return }
        let now = Date()
        let merges = key != nil && lastEdit?.key == key && now.timeIntervalSince(lastEdit!.time) < 1
        if !merges { registerUndo(restoring: before) }
        lastEdit = key.map { ($0, now) }
        settle()
        scheduleSave()
    }

    /// Runs one step of a drag on the slide. The canvas follows right away, everything around it once the drag pauses.
    func drag(_ step: () -> Void) {
        dragging = true
        defer { dragging = false }
        step()
    }

    /// Brings `settled` up to date: now, or shortly after the last step of a drag.
    private func settle() {
        settleTask?.cancel()
        settleTask = nil
        guard dragging else { return settled = project }
        settleTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            settled = project
        }
    }

    func editSlide(_ id: Slide.ID? = nil, _ key: String? = nil, _ change: (inout Slide) -> Void) {
        edit(key) { $0.updateSlide(id ?? selectedSlideID, change) }
    }

    private func registerUndo(restoring snapshot: Project) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                // Registering while undoing fills the redo stack.
                model.registerUndo(restoring: model.project)
                model.project = snapshot
                model.settle()
                model.lastEdit = nil
                if model.project.index(of: model.selectedSlideID) == nil {
                    model.selectedSlideID = model.project.slides[0].id
                }
                model.scheduleSave()
            }
        }
    }

    func rename(_ name: String) { edit("name") { $0.name = name } }

    /// A new project's name, until the user or a geotagged photo names it.
    static func defaultName(on date: Date = .now) -> String {
        "Project \(date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year()))"
    }

    /// "Project" and a date, in whatever date style the Mac uses.
    var hasDefaultName: Bool {
        project.name.hasPrefix("Project ") && !project.name.dropFirst(8).contains { $0.isLetter }
    }

    /// Names a project that still has its default name after the first imported file with a GPS position.
    private func nameAfterPlace(of media: [Media]) async {
        guard hasDefaultName else { return }
        for item in media {
            guard let place = await PlaceName.of(mediaURL(item.file)) else { continue }
            if hasDefaultName { rename(place) }
            return
        }
    }
    func setFormat(_ format: Format) { edit { $0.format = format } }
    func setCaption(_ caption: String) { edit("caption") { $0.caption = caption.isEmpty ? nil : caption } }
    func setCaption(_ caption: String, of slideID: Slide.ID) {
        editSlide(slideID, "caption-\(slideID)") { $0.caption = caption.isEmpty ? nil : caption }
    }
    func setCaptionPerSlide(_ on: Bool) { edit { $0.captionPerSlide = on ? true : nil } }
    func chooseLayout(_ layout: Layout, columns: Int = 1, span: Int = 1) { editSlide { $0.choose(layout, columns: columns, span: span) } }
    func setColor(_ color: RGB) { editSlide(nil, "color") { $0.style.color = color } }
    func setGap(_ gap: Double) { editSlide(nil, "gap") { $0.style.gap = gap } }
    func setBorder(_ border: Double) { editSlide(nil, "border") { $0.style.border = border } }
    func setBlur(_ blur: Double) { editSlide(nil, "blur") { $0.style.blur = blur } }
    func setFit(_ fit: Fit) { editSlide { $0.style.fit = fit } }
    /// Picking an edge also picks its own color.
    func setFilmEdge(_ edge: FilmEdge?) { editSlide { $0.style.choose(edge) } }
    func setFilmEdgeWidth(_ width: Double) { editSlide(nil, "film-edge-width") { $0.style.filmEdgeWidth = width } }
    func setFilmEdgeFoot(_ foot: Double) { editSlide(nil, "film-edge-foot") { $0.style.filmEdgeFoot = foot } }
    func setFilmEdgeColor(_ color: RGB) { editSlide(nil, "film-edge-color") { $0.style.filmEdgeColor = color } }
    func setShowCrop(_ on: Bool) { editSlide { $0.style.showCrop = on } }
    func clearBackgroundImage() { editSlide { $0.style.backgroundImage = nil } }
    func moveMedia(from: Int, to: Int, in slideID: Slide.ID) { editSlide(slideID) { $0.moveMedia(from: from, to: to) } }
    func removeMedia(slot: Int, in slideID: Slide.ID) { editSlide(slideID) { $0.removeMedia(at: slot) } }

    func setCrop(_ crop: Crop, slot: Int, in slideID: Slide.ID) {
        editSlide(slideID, "crop-\(slideID)-\(slot)") { $0.slots[slot]?.crop = crop }
    }

    func setAngle(_ angle: Double, slot: Int, in slideID: Slide.ID? = nil) {
        let angle = min(max(angle, -Crop.maxAngle), Crop.maxAngle)
        editSlide(slideID, "angle-\(slideID ?? selectedSlideID)-\(slot)") { $0.slots[slot]?.crop.angle = angle }
    }

    // MARK: - Trim

    /// Trims a slot's video to `start`...`end` seconds, kept inside its `duration`.
    func setTrim(start: Double, end: Double, duration: Double, slot: Int, in slideID: Slide.ID? = nil) {
        editSlide(slideID) { $0.slots[slot]?.trim = Trim(start: start, end: end, duration: duration) }
    }

    func scrubbedFrame(slot: Int, in slideID: Slide.ID) -> CGImage? {
        guard let scrub, scrub.slide == slideID, scrub.slot == slot else { return nil }
        return scrub.frame
    }

    func showScrubbed(_ frame: CGImage, slot: Int, in slideID: Slide.ID) { scrub = (slideID, slot, frame) }
    func endScrubbing() { scrub = nil }

    // MARK: - Slides

    func select(_ id: Slide.ID) {
        guard id != selectedSlideID else { return }
        selectFreeItem(nil)
        selectedSlideID = id
    }

    func selectPrevious() {
        if currentIndex > 0 { select(project.slides[currentIndex - 1].id) }
    }

    func selectNext() {
        if currentIndex < project.slides.count - 1 { select(project.slides[currentIndex + 1].id) }
    }

    func addSlide() {
        var id = selectedSlideID
        edit { id = $0.insertSlide(after: id) }
        select(id)
    }

    /// Puts the slide on the clipboard as PNG, see `SlideClipboard`.
    func copySlide(_ id: Slide.ID) {
        let library = library, url = url
        SlideClipboard.copy(id, of: project) { library.mediaURL($0, in: url) }
    }

    func duplicateSlide(_ id: Slide.ID) {
        var copy: Slide.ID?
        edit { copy = $0.duplicateSlide(id) }
        if let copy { select(copy) }
    }

    func removeSlide(_ id: Slide.ID) {
        var next: Slide.ID?
        edit { next = $0.removeSlide(id) }
        if let next, id == selectedSlideID { select(next) }
    }

    // MARK: - Free items

    /// Selects free text, a free photo or a gradient; nil drops the selection.
    func selectFreeItem(_ id: UUID?) {
        if id != editingTextID { endTextEditing() }
        selectedFreeItemID = id
        if id != nil { placingText = false }
    }

    func removeFreeItem(_ id: UUID, in slideID: Slide.ID? = nil) {
        if editingTextID == id { editingTextID = nil }
        if selectedFreeItemID == id { selectedFreeItemID = nil }
        editSlide(slideID) { $0.removeFreeItem(id) }
    }

    /// Moves free text, a free photo or a gradient toward the front (positive) or the back (negative).
    func arrange(_ id: UUID, by steps: Int, in slideID: Slide.ID? = nil) {
        editSlide(slideID) { $0.arrangeFreeItem(id, by: steps) }
    }

    /// Moves the selected item by whole pixels. Returns false when nothing is selected.
    func nudgeSelection(dx: Double, dy: Double) -> Bool {
        if let box = selectedText {
            drag { updateText(box.id, "nudge") { $0.x += dx; $0.y += dy } }
        } else if let photo = selectedPhoto {
            drag { updatePhoto(photo.id, "nudge") { $0.x += dx; $0.y += dy } }
        } else if let gradient = selectedGradient {
            let canvas = SlideLayout(slide: currentSlide, format: project.format).canvas
            drag { updateGradient(gradient.id, "nudge") { $0.move(dx: dx, dy: dy, in: canvas) } }
        } else {
            return false
        }
        return true
    }

    // MARK: - Text

    var selectedText: TextBox? { currentSlide.texts.first { $0.id == selectedFreeItemID } }

    /// Turns on the text tool.
    func startPlacingText() {
        selectFreeItem(nil)
        placingText = true
    }

    func toggleTextTool() {
        if placingText { placingText = false } else { startPlacingText() }
    }

    /// Places a text box with its top-left at `point` (1x canvas pixels) and starts editing it.
    /// A `width` makes it wrap; without one it grows with the text.
    @discardableResult
    func addText(at point: CGPoint, width: Double? = nil, text: String = "", in slideID: Slide.ID? = nil) -> TextBox.ID {
        let slideID = slideID ?? selectedSlideID
        var box = textStyle ?? TextBox(text: "", x: 0, y: 0)
        box.id = UUID()
        box.text = text
        box.x = point.x
        box.y = point.y
        box.width = width
        box.angle = 0
        if textStyle == nil, let slide = project.slides.first(where: { $0.id == slideID }) {
            // White on dark backgrounds until a color is picked.
            let color = slide.style.color
            box.color = 0.299 * color.r + 0.587 * color.g + 0.114 * color.b < 0.5 ? .white : .black
        }
        editSlide(slideID) { $0.addText(box) }
        placingText = false
        if slideID == selectedSlideID {
            selectedFreeItemID = box.id
            editingTextID = text.isEmpty ? box.id : nil
        }
        return box.id
    }

    /// Changes a text box. `key` merges a drag or typing into one undo step.
    func updateText(_ id: TextBox.ID, in slideID: Slide.ID? = nil, _ key: String? = nil, _ change: (inout TextBox) -> Void) {
        editSlide(slideID, key.map { "text-\(id)-\($0)" }) { $0.updateText(id, change) }
    }

    /// Changes the look of a text box and remembers it for the next new one.
    func styleText(_ id: TextBox.ID, _ key: String? = nil, _ change: (inout TextBox) -> Void) {
        updateText(id, in: nil, key, change)
        if let box = currentSlide.texts.first(where: { $0.id == id }) { textStyle = box }
    }

    func editText(_ id: TextBox.ID) {
        selectedFreeItemID = id
        editingTextID = id
        placingText = false
    }

    /// Adds a copy of `box` on top of the current slide and selects it. `key` merges it with the
    /// drag that follows into one undo step.
    @discardableResult
    func insertCopy(of box: TextBox, key: String? = nil) -> TextBox.ID {
        var copy = box
        copy.id = UUID()
        editSlide(nil, key.map { "text-\(copy.id)-\($0)" }) { $0.addText(copy) }
        selectFreeItem(copy.id)
        return copy.id
    }

    static let textPasteboardType = NSPasteboard.PasteboardType("com.yannickpulver.slides.text")

    /// Copies the selected text box: as a box to paste here, as plain text for other apps.
    func copySelectedText() {
        guard let box = selectedText, let data = try? JSONEncoder().encode(box) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: Self.textPasteboardType)
        pasteboard.setString(box.text, forType: .string)
    }

    /// Pastes a copied text box onto the current slide, 20 px down and right of a box at the same spot.
    func pasteText() {
        guard let data = NSPasteboard.general.data(forType: Self.textPasteboardType),
              var box = try? JSONDecoder().decode(TextBox.self, from: data) else { return }
        while currentSlide.texts.contains(where: { $0.x == box.x && $0.y == box.y }) {
            box.x += 20
            box.y += 20
        }
        insertCopy(of: box)
    }

    /// Leaves the text field. An empty box goes away, like in Figma.
    func endTextEditing() {
        guard let id = editingTextID else { return }
        editingTextID = nil
        if let box = currentSlide.texts.first(where: { $0.id == id }), box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            removeFreeItem(id)
        }
    }

    // MARK: - Free photos

    var selectedPhoto: FreePhoto? { currentSlide.freePhotos.first { $0.id == selectedFreeItemID } }

    /// Lets the user pick photos and puts them on the selected slide as free photos.
    func pickFreePhotos() {
        let urls = FilePanel.pickMedia(imagesOnly: true)
        let slideID = selectedSlideID
        if !urls.isEmpty { Task { await addFreePhotos(urls, in: slideID) } }
    }

    /// Imports photos and places them as free photos in the middle of the slide, each a bit
    /// lower right than the one before. Videos are left out. Selects the last one.
    @discardableResult
    func addFreePhotos(_ urls: [URL], in slideID: Slide.ID? = nil, configure: (inout FreePhoto) -> Void = { _ in }) async -> [FreePhoto.ID] {
        let slideID = slideID ?? selectedSlideID
        let media = await importMedia(urls).filter { $0.kind == .image }
        guard !media.isEmpty, let slide = project.slides.first(where: { $0.id == slideID }) else { return [] }
        let format = project.format
        let canvas = SlideLayout(slide: slide, format: format).canvas
        var photos: [FreePhoto] = []
        for (index, item) in media.enumerated() {
            let size = MediaLoader.imageSize(at: mediaURL(item.file)) ?? CGSize(width: 1, height: 1)
            let aspect = size.height / max(size.width, 1)
            // About half the frame, so it reads as placed on the slide rather than filling it.
            let width = min(format.width * 0.55, format.height * 0.55 / aspect).rounded()
            let offset = Double(index) * 24
            var photo = FreePhoto(file: item.file, x: canvas.midX + offset, y: canvas.midY + offset, width: width, aspect: aspect, origin: item.origin)
            configure(&photo)
            photos.append(photo)
        }
        editSlide(slideID) { slide in photos.forEach { slide.addFreePhoto($0) } }
        if slideID == selectedSlideID, let last = photos.last { selectFreeItem(last.id) }
        return photos.map(\.id)
    }

    /// Changes a free photo. `key` merges a drag or a slider into one undo step.
    func updatePhoto(_ id: FreePhoto.ID, in slideID: Slide.ID? = nil, _ key: String? = nil, _ change: (inout FreePhoto) -> Void) {
        editSlide(slideID, key.map { "photo-\(id)-\($0)" }) { $0.updateFreePhoto(id, change) }
    }

    // MARK: - Gradients

    var selectedGradient: FreeGradient? { currentSlide.gradients.first { $0.id == selectedFreeItemID } }

    /// Adds a gradient between the photos and the text and selects it. By default it darkens the lower half.
    @discardableResult
    func addGradient(in slideID: Slide.ID? = nil, configure: (inout FreeGradient) -> Void = { _ in }) -> FreeGradient.ID? {
        let slideID = slideID ?? selectedSlideID
        guard let slide = project.slides.first(where: { $0.id == slideID }) else { return nil }
        var gradient = FreeGradient(in: SlideLayout(slide: slide, format: project.format).canvas)
        configure(&gradient)
        editSlide(slideID) { $0.addGradient(gradient) }
        if slideID == selectedSlideID { selectFreeItem(gradient.id) }
        return gradient.id
    }

    /// Changes a gradient. `key` merges a drag or a slider into one undo step.
    func updateGradient(_ id: FreeGradient.ID, in slideID: Slide.ID? = nil, _ key: String? = nil, _ change: (inout FreeGradient) -> Void) {
        editSlide(slideID, key.map { "gradient-\(id)-\($0)" }) { $0.updateGradient(id, change) }
    }

    // MARK: - Slide order

    func moveSlide(_ id: Slide.ID, to destination: Int) {
        edit { $0.moveSlide(id, to: destination) }
    }

    // MARK: - Import

    /// Copies dropped or picked files into the project and places them, starting at `slot`.
    func drop(_ urls: [URL], slot: Int?, in slideID: Slide.ID) {
        Task { await place(urls, slot: slot, in: slideID) }
    }

    /// Imports and places the files; returns how many were placed (media that doesn't fit is left out).
    @discardableResult
    func place(_ urls: [URL], slot: Int?, in slideID: Slide.ID) async -> Int {
        let media = await importMedia(urls)
        guard !media.isEmpty else { return 0 }
        var placed = 0
        editSlide(slideID) { placed = $0.place(media, at: slot) }
        return placed
    }

    func setBackgroundImage(_ source: URL) {
        let slideID = selectedSlideID
        Task {
            guard let media = await importMedia([source]).first else { return }
            editSlide(slideID) { $0.style.backgroundImage = media.file }
        }
    }

    /// Copies photos and videos into the project's `media/` folder and decodes them for the editor.
    /// Other files are skipped.
    func importMedia(_ urls: [URL]) async -> [Media] {
        let files = urls.filter { MediaLoader.kind(of: $0) != nil }
        guard !files.isEmpty else { return [] }
        importing += 1
        defer { importing -= 1 }
        let media = await Self.importFiles(files, library: library, project: url)
        for item in media { await MediaCache.shared.preload(mediaURL(item.file)) }
        Task { await nameAfterPlace(of: media) }
        return media
    }

    @concurrent
    private static func importFiles(_ urls: [URL], library: ProjectLibrary, project: URL) async -> [Media] {
        urls.compactMap { source in
            guard let kind = MediaLoader.kind(of: source),
                  let file = try? library.importMedia(source, into: project) else { return nil }
            return Media(file: file, kind: kind, origin: library.origin(of: source, in: project))
        }
    }

    // MARK: - Save

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await save()
        }
    }

    /// Writes `project.json` right away; the cover follows when it's rendered.
    func saveNow() {
        saveTask?.cancel()
        guard writeProject() else { return }
        Task { await saveCover() }
    }

    /// Writes `project.json` and waits for the cover, so the start screen shows it.
    func save() async {
        saveTask?.cancel()
        guard writeProject() else { return }
        await saveCover()
    }

    /// Writes `project.json` if it changed since the last write.
    private func writeProject() -> Bool {
        guard project != savedProject, (try? library.save(project, at: url)) != nil else { return false }
        savedProject = project
        return true
    }

    private func saveCover() async {
        let project = project
        let library = library
        let url = url
        guard let cover = await Self.renderCover(project, mediaURL: { library.mediaURL($0, in: url) }) else { return }
        try? library.saveCover(cover, at: url)
    }

    /// First frame at 480 px high.
    @concurrent
    private static func renderCover(_ project: Project, mediaURL: @Sendable (String) -> URL) async -> CGImage? {
        await SlideRenderer.thumbnails(of: project.slides[0], format: project.format, height: 480, mediaURL: mediaURL).first
    }

    // MARK: - Export

    /// Export sizes. Instagram keeps photos up to 4096 px on the long side, so up to 4× (3072 × 4096 for 3:4).
    /// It follows the photos: a slide only gets as large as its photos and videos are, but at least 2×.
    enum ExportSize: Int, CaseIterable {
        case instagram = 4
        case small = 2

        var name: String {
            switch self {
            case .instagram: "Instagram"
            case .small: "Small"
            }
        }

        /// Smallest scale a slide gets when the size follows its media; nil = always `rawValue`.
        var minScale: Int? {
            switch self {
            case .instagram: 2
            case .small: nil
            }
        }
    }

    func pixelSize(_ size: ExportSize) -> String {
        let scale = Double(size.rawValue)
        let pixels = "\(String(Int(settled.format.width * scale))) × \(String(Int(settled.format.height * scale))) px"
        return size.minScale == nil ? pixels : "up to \(pixels)"
    }

    func exportWithPanel() {
        if let folder = FilePanel.pickFolder() { export(to: folder, size: exportSize) }
    }

    func pickMediaForCurrentSlide() {
        let urls = FilePanel.pickMedia()
        if !urls.isEmpty { drop(urls, slot: nil, in: selectedSlideID) }
    }

    func export(to folder: URL, size: ExportSize = .instagram) {
        Task {
            guard let urls = try? await exportFiles(to: folder, size: size) else { return }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    /// Writes all frames into `folder` and returns the files. Fails while another export runs.
    /// Without `sharpening` it uses the one picked in the export card.
    func exportFiles(to folder: URL, size: ExportSize = .instagram, sharpening: Sharpening? = nil) async throws -> [URL] {
        guard exportProgress == nil else { throw CocoaError(.userCancelled) }
        saveNow()
        exportProgress = 0
        defer { exportProgress = nil }
        let library = library
        let projectURL = url
        let exporter = Exporter(project: project, scale: size.rawValue, minScale: size.minScale, sharpening: sharpening ?? exportSharpening) { library.mediaURL($0, in: projectURL) }
        do {
            return try await exporter.export(to: folder) { fraction in
                Task { @MainActor in
                    if self.exportProgress != nil { self.exportProgress = fraction }
                }
            }
        } catch {
            exportError = error.localizedDescription
            throw error
        }
    }
}
