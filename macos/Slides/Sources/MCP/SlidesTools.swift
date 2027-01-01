import AppKit
import Foundation
import SlidesCore

/// The tools an MCP client gets: everything the app can do, on the live app, with undo.
@MainActor
struct SlidesTools {
    let app: AppModel

    static let instructions = """
    Slides is a macOS editor for Instagram-style photo and video carousels. Edits go to the open app live, \
    save automatically, and the user can undo them with ⌘Z (or the undo tool).
    A project is a list of slides in one format (3:4 or 9:16 portrait frames, or 4:3 landscape frames). A slide holds a grid of photos, 1 to 6 \
    rows (layout) by 1 to 5 columns, slots numbered row by row, or spans 2 to 6 frames as a panorama with one photo (span). Slides and slots are \
    numbered from 1. Text boxes sit on top, positioned in 1x pixels from the slide's top-left \
    (frameSize in get_project; a panorama's canvas is span × frame width wide, so text can cross the cuts). \
    Free photos sit on top too, placed anywhere like text, always shown whole, with an optional photo frame. \
    Gradients blend from one color to another (or to nothing) over the whole canvas, usually between photos and text to keep text readable. \
    Free text, free photos and gradients share one back-to-front order (order in get_project); arrange moves an item in it. \
    Most tools need an open project: call open_project or create_project first. \
    Use render_slide to see the result. \
    schedule_project notes when Instagram publishes a project; it doesn't post anything itself. \
    The Instagram grid (get_grid) shows planned tiles before the latest posts: projects, images added in Gridline and placeholders. \
    It syncs with Gridline, and undo doesn't cover it. \
    Slides can hold several Instagram accounts (profiles). Each project belongs to one and goes on that account's grid; \
    the start screen shows one profile or all. Tools without a project or tile take an account; without it they use the profile shown last.
    """

    // MARK: - Definitions

    static let definitions: [[String: Any]] = [
        tool("list_projects", "Lists the projects of all Instagram accounts, newest first, with their account, the time they're scheduled for on Instagram and whether they're posted.", readOnly: true),
        tool("open_project", "Opens a project in the editor.", ["project": projectArg], required: ["project"]),
        tool("create_project", "Creates a project with one empty slide and opens it.", [
            "name": string("Project name. Default: \"Project <date>\"."),
            "account": accountArg,
        ]),
        tool("close_project", "Saves the open project and goes back to the project list."),
        tool("delete_project", "Moves a project to the Trash.", ["project": projectArg], required: ["project"]),
        tool("move_project", "Moves a project to another Instagram account in Slides, also on the grid. Its post date stays.", [
            "project": projectArg,
            "account": string("Username of the account it moves to."),
        ], required: ["project", "account"]),
        tool("schedule_project", "Notes that a project is scheduled on Instagram, or moved to another time. Doesn't schedule the post itself: call it once Instagram has confirmed. Puts the project in that order on the Instagram grid, and marks it as posted once a post is live around that time. Exported files carry their project's id in the extended attribute \(ExportOrigin.attribute).", [
            "project": projectArg,
            "date": string("When Instagram publishes it, in this Mac's time zone, e.g. 2026-12-24T18:30, or with an offset, e.g. 2026-12-24T17:30:00Z."),
            "account": string("Instagram username it's scheduled on. Fails if the project belongs to another one; move_project changes that."),
        ], required: ["project", "date"]),
        tool("unschedule_project", "Notes that a project is no longer scheduled on Instagram. It stays on the grid.", ["project": projectArg], required: ["project"]),
        tool("set_posted", "Marks a project as posted, which also takes it off the grid and drops its post date, or as not posted.", [
            "project": projectArg,
            "posted": ["type": "boolean", "description": "true: it's on Instagram. false: it isn't."],
        ], required: ["project", "posted"]),
        tool("get_grid", "The Instagram grid: the planned tiles, top first, and the links of the pinned posts, which show before them. The latest posts come after. accounts lists all accounts in Slides.", ["account": accountArg], readOnly: true),
        tool("add_to_grid", "Puts a project on the Instagram grid, or moves it there. On a placeholder or an image it takes that tile's place; on another project it goes in front. Without tile a new one goes on top, or where its post date puts it.", [
            "project": projectArg,
            "tile": string("Tile id from get_grid to put it on."),
        ], required: ["project"]),
        tool("add_placeholder", "Adds an empty tile on top of the Instagram grid, for a post that isn't made yet.", ["account": accountArg]),
        tool("move_on_grid", "Moves a planned tile on the Instagram grid; the others slide aside.", [
            "tile": tileArg,
            "to": integer("Position the tile ends up at among the planned ones, 1 = first."),
        ], required: ["tile", "to"]),
        tool("remove_from_grid", "Takes a planned tile off the Instagram grid, also in Gridline. A project itself stays, with its post date.", ["tile": tileArg], required: ["tile"]),
        tool("set_pinned_posts", "Sets which posts are pinned on the Instagram profile, so the grid shows them first. Doesn't pin anything on Instagram. Replaces the ones set before.", [
            "links": ["type": "array", "items": ["type": "string"], "description": "Links of the pinned posts in order, like https://www.instagram.com/p/ABC123/, up to \(Instagram.maxPinned). Empty for none."],
            "account": accountArg,
        ], required: ["links"]),
        tool("get_project", "The open project: name, caption, format, selected slide and every slide with its photos, style and own caption. captionMode says which captions count: the project's (one) or the slides' (per_slide). info holds what is known about a photo: date taken (the camera's clock), camera, lens, exposure and origin, the file it was imported from. Only this tool returns info.", readOnly: true),
        tool("update_project", "Renames the open project, changes its format or sets the post caption, one for the post or one per slide.", [
            "name": string("New name."),
            "caption": string("Caption for the post (Instagram allows \(Project.maxCaption) characters). \"\" clears it."),
            "caption_mode": enumeration(["one", "per_slide"], "one: caption is the post's text. per_slide: every slide has its own, set with caption in update_slide. Switching keeps both texts."),
            "format": enumeration(["3:4", "9:16", "4:3"], "Frame format: 3:4 portrait (768 × 1024), 9:16 portrait (576 × 1024) or 4:3 landscape (1024 × 768)."),
        ]),
        tool("select_slide", "Selects a slide, so the editor shows it.", ["slide": slideArg], required: ["slide"]),
        tool("add_slide", "Adds an empty slide and selects it.", [
            "after": integer("Slide number to insert after. Default: the selected slide."),
        ]),
        tool("duplicate_slide", "Puts a copy of a slide, with everything on it, right after it and selects the copy.", ["slide": slideArg]),
        tool("delete_slide", "Deletes a slide. The last slide can't be deleted.", ["slide": slideArg]),
        tool("move_slide", "Moves a slide to a new position.", [
            "slide": slideArg,
            "to": integer("Position the slide ends up at, 1 = first."),
        ], required: ["slide", "to"]),
        tool("update_slide", "Changes a slide's layout, style and caption. Only the given fields change; all in one undo step.", [
            "slide": slideArg,
            "layout": integer("Rows of photos: 1 to 6. Sets span to 1."),
            "columns": integer("Photos side by side per row: 1 to \(Slide.maxColumns). Sets span to 1."),
            "span": integer("Frames the slide covers: 1 = normal, 2...6 = panorama with one photo."),
            "fit": enumeration(["fill", "full"], "fill: photos cover their slot (pan and zoom apply). full: whole photo visible."),
            "border": number("Margin around the whole slide in 1x pixels (once, not per photo), 0...\(Int(SlideStyle.maxBorder))."),
            "gap": number("Space between photos in 1x pixels, 0...\(Int(SlideStyle.maxGap))."),
            "color": string("Background color as hex, e.g. #FFFFFF."),
            "background_image": string("Absolute path of a photo for a blurred background, or \"\" to remove it."),
            "blur": number("Blur radius of the background photo in 1x pixels, 0...\(Int(SlideStyle.maxBlur))."),
            "film_edge": enumeration(["none", "white", "black", "roll", "instant"], "Film edge around the photos. white, black: thin film-gate edge on the photo. roll: black roll-film border with edge print. instant: instant-film paper with a wide foot. Picking one resets its color and sizes."),
            "film_edge_color": string("Film edge color as hex, e.g. #F2E8D5. Applied after film_edge."),
            "film_edge_width": number("Film edge thickness in 1x pixels: 3...30 for white and black (default 7), 12...80 for roll (30) and instant (34). Applied after film_edge."),
            "film_edge_bottom": number("Height of the instant film's foot in 1x pixels, 12...240 (default 124). Applied after film_edge."),
            "show_crop": ["type": "boolean", "description": "Each slot shows its whole photo dimmed, with the crop as a bright box and thirds grid (also exported)."],
            "caption": string("This slide's caption for the post, not drawn on the slide. Used when captionMode is per_slide, see update_project. \"\" clears it."),
        ]),
        tool("add_media", "Copies photos or videos into the project and puts them on a slide. Fills empty slots first; until a layout is chosen by hand, the layout grows to fit up to 3.", [
            "paths": ["type": "array", "items": ["type": "string"], "description": "Absolute file paths of photos or videos."],
            "slide": slideArg,
            "slot": integer("Slot to start at, 1 = top. Replaces what's there. Default: the first empty slot."),
        ], required: ["paths"]),
        tool("remove_media", "Empties a slot.", ["slide": slideArg, "slot": slotArg], required: ["slot"]),
        tool("move_media", "Moves a photo or video to another slot of the same slide, with its crop and trim. The ones in between move up by one; next to each other, the two swap.", [
            "slide": slideArg,
            "slot": slotArg,
            "to": integer("Slot it ends up in, 1 = top."),
        ], required: ["slot", "to"]),
        tool("set_crop", "Pans, zooms and rotates a photo in its slot. Pan and zoom need fit: fill; rotation works in both fits. Missing values stay as they are.", [
            "slide": slideArg,
            "slot": slotArg,
            "x": number("Horizontal shift as a share of the slot width, about -0.5...0.5. Positive moves the photo right."),
            "y": number("Vertical shift as a share of the slot height, about -0.5...0.5. Positive moves the photo down."),
            "zoom": number("1 = photo just covers the slot, up to \(Int(Crop.maxZoom))."),
            "angle": number("Rotation in degrees, clockwise, -\(Int(Crop.maxAngle))...\(Int(Crop.maxAngle)). Decimals allowed, e.g. 1.5 to straighten a horizon. In fill the photo grows so it still covers the slot."),
        ], required: ["slot"]),
        tool("trim_video", "Trims a slot's video to the part between start and end; only that plays and exports. The file stays whole, so it can be undone or changed later. Missing values stay as they are. 0 and a large end give the whole video back.", [
            "slide": slideArg,
            "slot": slotArg,
            "start": number("Start in seconds of the file."),
            "end": number("End in seconds of the file. At least \(Trim.minLength) s after start."),
        ], required: ["slot"]),
        tool("render_slide", "Renders a slide as PNG at 1x (768 × 1024 for 3:4), one image per panorama frame. Videos show the first frame of their trimmed part.", [
            "slide": slideArg,
        ], readOnly: true),
        tool("export", "Exports all slides into a folder: PNG per frame, MP4 for slides with video. Returns the files.", [
            "folder": string("Absolute folder path. Created if missing."),
            "size": enumeration(["instagram", "small"], "instagram (default): as large as the photos allow, from 2x up to 4x (3072 × 4096 for 3:4, the largest Instagram keeps); photos are never enlarged past 2x. small: always 2x (1536 × 2048)."),
            "sharpening": enumeration(Sharpening.allCases.map(\.rawValue), "Output sharpening for photos exported smaller than their file. Default: the one picked in the app (standard unless changed)."),
        ], required: ["folder"]),
        tool("add_text", "Adds a text box on top of a slide. Without x or y it's centered on the first frame. Without width it grows with the text; with width it wraps.", textProperties.merging(["slide": slideArg]) { a, _ in a }, required: ["text"]),
        tool("update_text", "Changes a text box. Only the given fields change.", textProperties.merging(["slide": slideArg, "box": boxArg, "arrange": arrangeArg]) { a, _ in a }, required: ["box"]),
        tool("remove_text", "Removes a text box.", ["slide": slideArg, "box": boxArg], required: ["box"]),
        tool("add_free_photo", "Copies photos into the project and puts them on a slide as free photos: shown whole, anywhere on the canvas, on top of the slot photos. Without x and y they're centered. Videos aren't allowed.", freePhotoProperties.merging([
            "paths": ["type": "array", "items": ["type": "string"], "description": "Absolute file paths of photos."],
            "slide": slideArg,
        ]) { a, _ in a }, required: ["paths"]),
        tool("update_free_photo", "Changes a free photo. Only the given fields change.", freePhotoProperties.merging([
            "slide": slideArg, "photo": photoArg, "arrange": arrangeArg,
        ]) { a, _ in a }, required: ["photo"]),
        tool("remove_free_photo", "Removes a free photo.", ["slide": slideArg, "photo": photoArg], required: ["photo"]),
        tool("add_gradient", "Adds a gradient over the photos, right behind the text. It covers the whole canvas and runs from its start to its end point; beyond them the color stays. Without values: black 70 % at the bottom, fading out above the middle.", gradientProperties.merging(["slide": slideArg]) { a, _ in a }),
        tool("update_gradient", "Changes a gradient. Only the given fields change.", gradientProperties.merging([
            "slide": slideArg, "gradient": gradientArg, "arrange": arrangeArg,
        ]) { a, _ in a }, required: ["gradient"]),
        tool("remove_gradient", "Removes a gradient.", ["slide": slideArg, "gradient": gradientArg], required: ["gradient"]),
        tool("list_fonts", "Installed font families, or with family the styles of one family and their PostScript names (for the font field).", [
            "family": string("Family name, e.g. Helvetica Neue."),
        ], readOnly: true),
        tool("undo", "Undoes the last edit in the open project."),
        tool("redo", "Redoes the last undone edit."),
    ]

    private static let projectArg = string("Project id or exact name (see list_projects).")
    private static let tileArg = string("Tile id (see get_grid).")
    private static let accountArg = string("Instagram username of an account in Slides. Default: the one the start screen shows, or showed last when it shows all.")
    private static let slideArg = integer("Slide number, 1 = first. Default: the selected slide.")
    private static let slotArg = integer("Slot number, 1 = top.")
    private static let boxArg = integer("Text box number on the slide, 1 = first (see texts in get_project).")
    private static let photoArg = integer("Free photo number on the slide, 1 = first (see freePhotos in get_project).")
    private static let arrangeArg = enumeration(["front", "forward", "backward", "back"], "Moves it in the slide's back-to-front order of free text, free photos and gradients.")
    private static let gradientArg = integer("Gradient number on the slide, 1 = first (see gradients in get_project).")
    private static let gradientProperties: [String: [String: Any]] = [
        "shape": enumeration(FreeGradient.Shape.allCases.map(\.rawValue), "linear (default): straight from start to end. radial: from the start (center) outward in a circle through the end."),
        "start_x": number("Start in 1x pixels from the slide's left. Both ends can lie outside the slide, up to one slide width or height away."),
        "start_y": number("Start in 1x pixels from the slide's top."),
        "start_color": string("Hex color at the start, e.g. #000000."),
        "start_opacity": number("Opacity at the start in %, 0...100."),
        "end_x": number("End in 1x pixels from the slide's left."),
        "end_y": number("End in 1x pixels from the slide's top."),
        "end_color": string("Hex color at the end. Doesn't matter while end_opacity is 0."),
        "end_opacity": number("Opacity at the end in %, 0...100. 0 fades out."),
    ]
    private static let freePhotoProperties: [String: [String: Any]] = [
        "x": number("Center in 1x pixels from the slide's left."),
        "y": number("Center in 1x pixels from the slide's top."),
        "width": number("Width of the photo in 1x pixels, without the frame. The height follows from the photo's aspect ratio."),
        "angle": number("Rotation in degrees, clockwise, -180...180."),
        "frame": string("Photo frame color as hex, e.g. #FFFFFF, or \"none\". New photos have no frame."),
        "frame_width": number("Photo frame width in 1x pixels, 1...\(Int(PhotoFrame.maxWidth))."),
    ]
    private static let textProperties: [String: [String: Any]] = [
        "text": string("The text. Newlines start new lines."),
        "x": number("Left edge in 1x pixels from the slide's left."),
        "y": number("Top edge in 1x pixels from the slide's top."),
        "width": number("Fixed width in 1x pixels; the text wraps inside it. 0 = auto width (grows with the text)."),
        "font": string("PostScript name, e.g. HelveticaNeue-Bold (see list_fonts)."),
        "size": number("Font size in 1x pixels (default 64)."),
        "color": string("Hex color, e.g. #FFFFFF."),
        "align": enumeration(["left", "center", "right"], "Alignment of the lines inside the box."),
        "line_height": number("Line height in % of the font size, e.g. 120. 0 = the font's own."),
        "letter_spacing": number("Letter spacing in % of the font size, e.g. -2."),
        "opacity": number("Opacity in %, 0...100 (default 100)."),
        "angle": number("Rotation in degrees, clockwise around the box's middle, -180...180."),
    ]

    private static func tool(
        _ name: String,
        _ description: String,
        _ properties: [String: [String: Any]] = [:],
        required: [String] = [],
        readOnly: Bool = false
    ) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": description, "inputSchema": schema, "annotations": ["readOnlyHint": readOnly]]
    }

    private static func string(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
    private static func integer(_ description: String) -> [String: Any] { ["type": "integer", "description": description] }
    private static func number(_ description: String) -> [String: Any] { ["type": "number", "description": description] }
    private static func enumeration(_ values: [String], _ description: String) -> [String: Any] {
        ["type": "string", "enum": values, "description": description]
    }

    // MARK: - Calls

    /// Runs a tool and returns its MCP content blocks. Each call is one undo step.
    func call(_ name: String, _ args: Arguments) async throws -> [[String: Any]] {
        let result: Result<[[String: Any]], Error>
        do { result = .success(try await perform(name, args)) } catch { result = .failure(error) }
        await closeUndoGroup()
        return try result.get()
    }

    /// AppKit closes the open undo group after each event, but calls come without one. A no-op event makes it do so.
    /// The reply waits for that, or the next call could land in the same group and undo together with this one.
    /// Closing the group by hand crashes: AppKit still closes it once more.
    private func closeUndoGroup() async {
        guard let manager = app.editor?.undoManager, manager.groupingLevel > 0, let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0
        ) else { return }
        NSApp.postEvent(event, atStart: false)
        // An open menu or a drag can hold events back, so it doesn't wait forever.
        let deadline = ContinuousClock.now + .seconds(1)
        while manager.groupingLevel > 0, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(2)) }
    }

    private func perform(_ name: String, _ args: Arguments) async throws -> [[String: Any]] {
        switch name {
        case "list_projects":
            app.refresh()
            let openURL = app.editor?.url
            return json(app.projects.sorted { $0.modified > $1.modified }.map { project in
                [
                    "id": project.id.uuidString,
                    "name": project.name,
                    "frames": project.frameCount,
                    "modified": project.modified.ISO8601Format(),
                    "open": project.url == openURL,
                    "account": app.owner(of: project.id).instagram.account?.username ?? NSNull(),
                    "posted": app.postedIDs.contains(project.id),
                    "scheduled": app.schedule.dates[project.id].map(Self.local) ?? NSNull(),
                ] as [String: Any]
            })

        case "open_project":
            let summary = try project(args)
            if app.editor?.url != summary.url {
                app.close()
                app.open(summary)
            }
            return try projectState()

        case "create_project":
            app.newProject(in: try profile(args))
            if let name = args.string("name"), !name.isEmpty { try editor().rename(name) }
            return try projectState()

        case "close_project":
            app.close()
            return text("Closed.")

        case "delete_project":
            let summary = try project(args)
            if app.editor?.url == summary.url { app.close() }
            app.delete(summary)
            return text("Moved \"\(summary.name)\" to the Trash.")

        case "move_project":
            let summary = try project(args)
            guard args.has("account") else { throw ToolError("account is missing.") }
            let target = try profile(args)
            app.move(summary, to: target)
            return text("\"\(summary.name)\" belongs to \(target.name).")

        case "schedule_project":
            let summary = try project(args)
            guard let date = args.string("date").flatMap(Self.date) else { throw ToolError("date must look like 2026-12-24T18:30.") }
            if let account = args.string("account")?.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")),
               let own = app.owner(of: summary.id).instagram.account?.username, account.caseInsensitiveCompare(own) != .orderedSame {
                throw ToolError("\"\(summary.name)\" belongs to @\(own), not @\(account), so it stays as it is. move_project moves it to another account in Slides.")
            }
            app.schedule(summary, at: date)
            let signedOut = app.owner(of: summary.id).instagram.token == nil ? " Slides isn't signed in to Instagram, so it can't mark it as posted by itself." : ""
            return text("\"\(summary.name)\" is scheduled for \(Self.local(date)).\(signedOut)")

        case "unschedule_project":
            let summary = try project(args)
            guard app.schedule.dates[summary.id] != nil else { return text("\"\(summary.name)\" wasn't scheduled.") }
            app.schedule(summary, at: nil)
            return text("\"\(summary.name)\" is no longer scheduled.")

        case "set_posted":
            let summary = try project(args)
            guard let posted = args.bool("posted") else { throw ToolError("posted must be true or false.") }
            if app.postedIDs.contains(summary.id) != posted { app.togglePosted(summary) }
            return text("\"\(summary.name)\" is marked as \(posted ? "posted" : "not posted").")

        case "get_grid":
            app.refresh()
            return try gridState(of: profile(args))

        case "add_to_grid":
            let summary = try project(args)
            let profile = app.owner(of: summary.id)
            try requireSignIn(profile)
            let tile = try args.has("tile") ? tile(args) : nil
            if let tile, tile.profile !== profile {
                throw ToolError("\"\(summary.name)\" belongs to \(profile.name), but the tile is on the grid of \(tile.profile.name).")
            }
            guard !app.postedIDs.contains(summary.id) else {
                throw ToolError("\"\(summary.name)\" is already posted. Call set_posted with false first.")
            }
            if let tile {
                profile.plan.change { $0.place(project: summary.id, on: tile.tile.id) }
            } else if !profile.plan.grid.projects.contains(summary.id) {
                app.toggleGrid(summary)
            }
            return try gridState(of: profile)

        case "add_placeholder":
            let profile = try profile(args)
            try requireSignIn(profile)
            profile.plan.change { $0.addPlaceholder() }
            return try gridState(of: profile)

        case "move_on_grid":
            let (tile, profile) = try tile(args)
            let tiles = profile.plan.grid.visible
            guard let to = args.int("to"), tiles.indices.contains(to - 1) else { throw ToolError("to must be 1...\(tiles.count).") }
            profile.plan.change { $0.move(tile.id, to: tiles[to - 1].id) }
            return try gridState(of: profile)

        case "remove_from_grid":
            let (tile, profile) = try tile(args)
            profile.plan.change { $0.remove(tile.id) }
            return try gridState(of: profile)

        case "set_pinned_posts":
            let profile = try profile(args)
            try requireSignIn(profile)
            guard let links = args.strings("links"), links.count <= Instagram.maxPinned else {
                throw ToolError("links must be a list of up to \(Instagram.maxPinned) links.")
            }
            if let bad = links.first(where: { Instagram.shortcode(of: $0) == nil }) { throw ToolError("\(bad) isn't a link to a post.") }
            guard let missing = await profile.instagram.setPinned(links: links) else {
                throw ToolError("Couldn't look up the posts on Instagram, so the pinned posts stay as they are.")
            }
            var state = try gridState(of: profile)
            if missing > 0 {
                state.insert(["type": "text", "text": "\(missing) of \(links.count) posts aren't on \(profile.name), so they're left out."], at: 0)
            }
            return state

        case "get_project":
            return try projectState(info: true)

        case "update_project":
            let editor = try editor()
            let captionMode = args.string("caption_mode")
            guard [nil, "one", "per_slide"].contains(captionMode) else { throw ToolError("caption_mode must be one or per_slide.") }
            if let name = args.string("name") { editor.rename(name) }
            if let caption = args.string("caption") { editor.setCaption(caption) }
            if let captionMode { editor.setCaptionPerSlide(captionMode == "per_slide") }
            if let label = args.string("format") {
                guard let format = Format.allCases.first(where: { $0.label == label }) else { throw ToolError("Unknown format \(label).") }
                editor.setFormat(format)
            }
            return try projectState()

        case "select_slide":
            let editor = try editor()
            editor.select(try slideID(args, in: editor))
            return try projectState()

        case "add_slide":
            let editor = try editor()
            if args.has("after") { editor.select(try slideID(args, key: "after", in: editor)) }
            editor.addSlide()
            return try projectState()

        case "duplicate_slide":
            let editor = try editor()
            editor.duplicateSlide(try slideID(args, in: editor))
            return try projectState()

        case "delete_slide":
            let editor = try editor()
            guard editor.project.slides.count > 1 else { throw ToolError("The last slide can't be deleted.") }
            editor.removeSlide(try slideID(args, in: editor))
            return try projectState()

        case "move_slide":
            let editor = try editor()
            let id = try slideID(args, in: editor)
            guard let to = args.int("to"), (1...editor.project.slides.count).contains(to) else {
                throw ToolError("to must be 1...\(editor.project.slides.count).")
            }
            let from = editor.currentIndex(of: id)
            // `moveSlide` inserts before the slide now at the destination.
            editor.moveSlide(id, to: to - 1 > from ? to : to - 1)
            return try projectState()

        case "update_slide":
            return try await updateSlide(args)

        case "add_media":
            let editor = try editor()
            let id = try slideID(args, in: editor)
            let urls = try (args.strings("paths") ?? []).map { try existingFile($0) }
            let slot = try args.int("slot").map { try slotIndex($0, in: editor.slide(id)) }
            let placed = await editor.place(urls, slot: slot, in: id)
            var state = try projectState()
            if placed < urls.count {
                state.insert(["type": "text", "text": "Placed \(placed) of \(urls.count) files; the rest didn't fit or aren't photos or videos."], at: 0)
            }
            return state

        case "remove_media":
            let editor = try editor()
            let id = try slideID(args, in: editor)
            editor.removeMedia(slot: try slotIndex(args.int("slot"), in: editor.slide(id)), in: id)
            return try projectState()

        case "move_media":
            let editor = try editor()
            let id = try slideID(args, in: editor)
            let slide = editor.slide(id)
            let from = try slotIndex(args.int("slot"), in: slide)
            let to = try slotIndex(args.int("to"), key: "to", in: slide)
            guard slide.slots[from] != nil else { throw ToolError("Slot \(from + 1) is empty.") }
            editor.moveMedia(from: from, to: to, in: id)
            return try projectState()

        case "set_crop":
            let editor = try editor()
            let id = try slideID(args, in: editor)
            let slot = try slotIndex(args.int("slot"), in: editor.slide(id))
            guard var crop = editor.slide(id).slots[slot]?.crop else { throw ToolError("Slot \(slot + 1) is empty.") }
            if let x = args.double("x") { crop.x = min(max(x, -1), 1) }
            if let y = args.double("y") { crop.y = min(max(y, -1), 1) }
            if let zoom = args.double("zoom") { crop.zoom = min(max(zoom, 1), Crop.maxZoom) }
            if let angle = args.double("angle") { crop.angle = min(max(angle, -Crop.maxAngle), Crop.maxAngle) }
            editor.setCrop(crop, slot: slot, in: id)
            return try projectState()

        case "trim_video":
            let editor = try editor()
            let id = try slideID(args, in: editor)
            let slot = try slotIndex(args.int("slot"), in: editor.slide(id))
            guard let media = editor.slide(id).slots[slot], media.kind == .video else { throw ToolError("Slot \(slot + 1) has no video.") }
            guard let duration = await MediaLoader.duration(at: editor.mediaURL(media.file)) else { throw ToolError("The video can't be read.") }
            // The slide can change while the file is read.
            guard editor.project.index(of: id) != nil, editor.slide(id).slots.indices.contains(slot), editor.slide(id).slots[slot]?.file == media.file else {
                throw ToolError("The slide changed in the meantime.")
            }
            editor.setTrim(
                start: args.double("start") ?? media.startTime,
                end: args.double("end") ?? media.trim?.end ?? duration,
                duration: duration, slot: slot, in: id
            )
            var state = try projectState()
            state.insert(["type": "text", "text": "The file is \(String(format: "%.2f", duration)) s long."], at: 0)
            return state

        case "render_slide":
            let editor = try editor()
            let id = try slideID(args, in: editor)
            let library = editor.library
            let projectURL = editor.url
            let exporter = Exporter(project: editor.project, scale: 1) { library.mediaURL($0, in: projectURL) }
            let images = await exporter.render(slideAt: editor.currentIndex(of: id))
            return images.compactMap(Exporter.pngData).map {
                ["type": "image", "mimeType": "image/png", "data": $0.base64EncodedString()]
            }

        case "export":
            let editor = try editor()
            guard let path = args.string("folder"), path.hasPrefix("/") else { throw ToolError("folder must be an absolute path.") }
            let folder = URL(filePath: path, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let size: EditorModel.ExportSize = args.string("size") == "small" ? .small : .instagram
            let sharpening = args.string("sharpening").flatMap(Sharpening.init(rawValue:))
            let urls = try await editor.exportFiles(to: folder, size: size, sharpening: sharpening)
            return json(urls.map(\.path))

        case "add_text":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            guard let text = args.string("text"), !text.isEmpty else { throw ToolError("text must not be empty.") }
            let change = try textChange(args)
            let frame = editor.project.format
            let id = editor.addText(at: .zero, text: text, in: slideID)
            editor.updateText(id, in: slideID) { box in
                change(&box)
                let size = TextRenderer.size(of: box)
                if !args.has("x") { box.x = ((frame.width - size.width) / 2).rounded() }
                if !args.has("y") { box.y = ((frame.height - size.height) / 2).rounded() }
            }
            return try projectState()

        case "update_text":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            let id = try textID(args, in: editor.slide(slideID))
            let change = try textChange(args)
            let steps = try arrangeSteps(args, in: editor.slide(slideID))
            editor.updateText(id, in: slideID) { change(&$0) }
            if let steps { editor.arrange(id, by: steps, in: slideID) }
            return try projectState()

        case "remove_text":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            editor.removeFreeItem(try textID(args, in: editor.slide(slideID)), in: slideID)
            return try projectState()

        case "add_free_photo":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            let urls = try (args.strings("paths") ?? []).map { try existingFile($0) }
            guard !urls.isEmpty else { throw ToolError("paths must name at least one photo.") }
            let change = try freePhotoChange(args)
            let ids = await editor.addFreePhotos(urls, in: slideID, configure: change)
            var state = try projectState()
            if ids.count < urls.count {
                state.insert(["type": "text", "text": "Added \(ids.count) of \(urls.count) files; the rest aren't photos."], at: 0)
            }
            return state

        case "update_free_photo":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            let id = try photoID(args, in: editor.slide(slideID))
            let change = try freePhotoChange(args)
            let steps = try arrangeSteps(args, in: editor.slide(slideID))
            editor.updatePhoto(id, in: slideID) { change(&$0) }
            if let steps { editor.arrange(id, by: steps, in: slideID) }
            return try projectState()

        case "remove_free_photo":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            editor.removeFreeItem(try photoID(args, in: editor.slide(slideID)), in: slideID)
            return try projectState()

        case "add_gradient":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            editor.addGradient(in: slideID, configure: try gradientChange(args))
            return try projectState()

        case "update_gradient":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            let id = try gradientID(args, in: editor.slide(slideID))
            let change = try gradientChange(args)
            let steps = try arrangeSteps(args, in: editor.slide(slideID))
            editor.updateGradient(id, in: slideID) { change(&$0) }
            if let steps { editor.arrange(id, by: steps, in: slideID) }
            return try projectState()

        case "remove_gradient":
            let editor = try editor()
            let slideID = try slideID(args, in: editor)
            editor.removeFreeItem(try gradientID(args, in: editor.slide(slideID)), in: slideID)
            return try projectState()

        case "list_fonts":
            if let family = args.string("family") {
                let members = Fonts.members(of: family)
                guard !members.isEmpty else { throw ToolError("No font family \(family). Call list_fonts without family.") }
                return json(members.map { ["style": $0.style, "font": $0.postScript] })
            }
            return json(Fonts.families)

        case "undo", "redo":
            let editor = try editor()
            guard let manager = editor.undoManager else { throw ToolError("Undo isn't available.") }
            if name == "undo" {
                guard manager.canUndo else { throw ToolError("Nothing to undo.") }
                manager.undo()
            } else {
                guard manager.canRedo else { throw ToolError("Nothing to redo.") }
                manager.redo()
            }
            return try projectState()

        default:
            throw ToolError("Unknown tool \(name).")
        }
    }

    private func updateSlide(_ args: Arguments) async throws -> [[String: Any]] {
        let editor = try editor()
        let id = try slideID(args, in: editor)

        // Check everything first, so a bad value changes nothing.
        let layout = try args.int("layout").map { value in
            guard let layout = Layout(rawValue: value) else { throw ToolError("layout must be 1...\(Layout.allCases.count).") }
            return layout
        }
        let columns = try args.int("columns").map { value in
            guard (1...Slide.maxColumns).contains(value) else { throw ToolError("columns must be 1...\(Slide.maxColumns).") }
            return value
        }
        let span = try args.int("span").map { value in
            guard (1...Slide.maxSpan).contains(value) else { throw ToolError("span must be 1...\(Slide.maxSpan).") }
            return value
        }
        let fit = try args.string("fit").map { value in
            guard let fit = Fit(rawValue: value) else { throw ToolError("fit must be fill or full.") }
            return fit
        }
        let color = try args.string("color").map { value in
            guard let color = RGB(hex: value) else { throw ToolError("color must be a hex color like #FFFFFF.") }
            return color
        }
        let filmEdge = try args.string("film_edge").map { value -> FilmEdge? in
            switch value {
            case "none": return nil
            case "white": return .gateWhite
            case "black": return .gateBlack
            case "roll": return .roll
            case "instant": return .instant
            default: throw ToolError("film_edge must be none, white, black, roll or instant.")
            }
        }
        let filmEdgeColor = try args.string("film_edge_color").map { value in
            guard let color = RGB(hex: value) else { throw ToolError("film_edge_color must be a hex color like #FFFFFF.") }
            return color
        }
        var background: String??
        if let path = args.string("background_image") {
            if path.isEmpty {
                background = .some(nil)
            } else {
                let url = try existingFile(path)
                guard let media = await editor.importMedia([url]).first, media.kind == .image else {
                    throw ToolError("\(path) isn't a photo.")
                }
                background = media.file
            }
        }

        editor.editSlide(id) { slide in
            if layout != nil || columns != nil || span != nil {
                // Rows or columns alone end a panorama; a span above 1 forces one photo.
                slide.choose(layout ?? slide.layout, columns: columns ?? slide.columns, span: span ?? 1)
            }
            if let fit { slide.style.fit = fit }
            if let border = args.double("border") { slide.style.border = min(max(border, 0), SlideStyle.maxBorder) }
            if let gap = args.double("gap") { slide.style.gap = min(max(gap, 0), SlideStyle.maxGap) }
            if let blur = args.double("blur") { slide.style.blur = min(max(blur, 0), SlideStyle.maxBlur) }
            if let color { slide.style.color = color }
            if let filmEdge {
                slide.style.choose(filmEdge)
            }
            if let filmEdgeColor { slide.style.filmEdgeColor = filmEdgeColor }
            if let width = args.double("film_edge_width"), let edge = slide.style.filmEdge {
                slide.style.filmEdgeWidth = min(max(width, edge.widthRange.lowerBound), edge.widthRange.upperBound)
            }
            if let foot = args.double("film_edge_bottom"), slide.style.filmEdge?.foot != nil {
                slide.style.filmEdgeFoot = min(max(foot, FilmEdge.footRange.lowerBound), FilmEdge.footRange.upperBound)
            }
            if let showCrop = args.bool("show_crop") { slide.style.showCrop = showCrop }
            if let background { slide.style.backgroundImage = background }
            if let caption = args.string("caption") { slide.caption = caption.isEmpty ? nil : caption }
        }
        return try projectState()
    }

    // MARK: - Lookups

    private func editor() throws -> EditorModel {
        guard let editor = app.editor else { throw ToolError("No project is open. Call open_project or create_project first.") }
        return editor
    }

    private func project(_ args: Arguments) throws -> ProjectSummary {
        app.refresh()
        let key = args.string("project") ?? ""
        let named = app.projects.filter { $0.name == key }
        guard let summary = app.projects.first(where: { $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame }) ?? named.first else {
            throw ToolError("No project \(key) found. Call list_projects.")
        }
        if named.count > 1 { throw ToolError("\(named.count) projects are named \(key). Use the id from list_projects.") }
        return summary
    }

    /// The grid only shows once Instagram is connected, so it can't be planned before either.
    private func requireSignIn(_ profile: Profile) throws {
        guard profile.instagram.status == .signedIn else {
            let account = profile.instagram.account.map { " as @\($0.username)" } ?? ""
            throw ToolError("Slides isn't signed in to Instagram\(account). The user can sign in on the start screen's Instagram grid.")
        }
    }

    /// The profile of the account in `args`, or the shown one without it.
    private func profile(_ args: Arguments) throws -> Profile {
        guard let name = args.string("account")?.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")), !name.isEmpty else { return app.profile }
        guard let profile = app.profiles.first(where: { $0.instagram.account?.username.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw ToolError("@\(name) has no profile in Slides. There is \(app.profiles.map(\.name).joined(separator: ", ")). The user can add one on the start screen.")
        }
        return profile
    }

    /// The tile on any profile's grid.
    private func tile(_ args: Arguments) throws -> (tile: PlannedTile, profile: Profile) {
        let key = args.string("tile") ?? ""
        for profile in app.profiles {
            guard let tile = profile.plan.grid.visible.first(where: { $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame }) else { continue }
            try requireSignIn(profile)
            return (tile, profile)
        }
        throw ToolError("No tile \(key) on the grid. Call get_grid.")
    }

    private func slideID(_ args: Arguments, key: String = "slide", in editor: EditorModel) throws -> Slide.ID {
        guard let number = args.int(key) else { return editor.selectedSlideID }
        guard editor.project.slides.indices.contains(number - 1) else {
            throw ToolError("\(key) must be 1...\(editor.project.slides.count).")
        }
        return editor.project.slides[number - 1].id
    }

    private func textID(_ args: Arguments, in slide: Slide) throws -> TextBox.ID {
        guard let number = args.int("box"), slide.texts.indices.contains(number - 1) else {
            throw ToolError(slide.texts.isEmpty ? "This slide has no text." : "box must be 1...\(slide.texts.count).")
        }
        return slide.texts[number - 1].id
    }

    private func photoID(_ args: Arguments, in slide: Slide) throws -> FreePhoto.ID {
        let photos = slide.freePhotos
        guard let number = args.int("photo"), photos.indices.contains(number - 1) else {
            throw ToolError(photos.isEmpty ? "This slide has no free photos." : "photo must be 1...\(photos.count).")
        }
        return photos[number - 1].id
    }

    private func gradientID(_ args: Arguments, in slide: Slide) throws -> FreeGradient.ID {
        let gradients = slide.gradients
        guard let number = args.int("gradient"), gradients.indices.contains(number - 1) else {
            throw ToolError(gradients.isEmpty ? "This slide has no gradients." : "gradient must be 1...\(gradients.count).")
        }
        return gradients[number - 1].id
    }

    /// Checks the gradient fields of a call and returns the change they make.
    private func gradientChange(_ args: Arguments) throws -> (inout FreeGradient) -> Void {
        let shape = try args.string("shape").map { value in
            guard let shape = FreeGradient.Shape(rawValue: value) else { throw ToolError("shape must be linear or radial.") }
            return shape
        }
        func stopChange(_ prefix: String) throws -> (inout FreeGradient.Stop) -> Void {
            let color = try args.string("\(prefix)_color").map { value in
                guard let color = RGB(hex: value) else { throw ToolError("\(prefix)_color must be a hex color like #000000.") }
                return color
            }
            return { stop in
                if let x = args.double("\(prefix)_x") { stop.x = x }
                if let y = args.double("\(prefix)_y") { stop.y = y }
                if let color { stop.color = color }
                if let opacity = args.double("\(prefix)_opacity") { stop.opacity = min(max(opacity, 0), 100) }
            }
        }
        let start = try stopChange("start"), end = try stopChange("end")
        return { gradient in
            if let shape { gradient.shape = shape }
            start(&gradient.start)
            end(&gradient.end)
        }
    }

    /// Places to move in the back-to-front order for `arrange`, or nil without it.
    private func arrangeSteps(_ args: Arguments, in slide: Slide) throws -> Int? {
        guard let value = args.string("arrange") else { return nil }
        let count = slide.freeItems.count
        switch value {
        case "front": return count
        case "forward": return 1
        case "backward": return -1
        case "back": return -count
        default: throw ToolError("arrange must be front, forward, backward or back.")
        }
    }

    /// Checks the free photo fields of a call and returns the change they make.
    private func freePhotoChange(_ args: Arguments) throws -> (inout FreePhoto) -> Void {
        let frameColor = try args.string("frame").map { value -> RGB? in
            if value == "none" { return nil }
            guard let color = RGB(hex: value) else { throw ToolError("frame must be a hex color like #FFFFFF or none.") }
            return color
        }
        return { photo in
            if let x = args.double("x") { photo.x = x }
            if let y = args.double("y") { photo.y = y }
            if let width = args.double("width") { photo.width = max(width, FreePhoto.minWidth) }
            if let angle = args.double("angle") { photo.angle = min(max(angle, -180), 180) }
            if let frameColor {
                photo.frame = frameColor.map { PhotoFrame(width: photo.frame?.width ?? 16, color: $0) }
            }
            if let width = args.double("frame_width"), photo.frame != nil {
                photo.frame?.width = min(max(width, 1), PhotoFrame.maxWidth)
            }
        }
    }

    /// Checks the text fields of a call and returns the change they make.
    private func textChange(_ args: Arguments) throws -> (inout TextBox) -> Void {
        let alignment = try args.string("align").map { value in
            guard let alignment = TextAlignment(rawValue: value) else { throw ToolError("align must be left, center or right.") }
            return alignment
        }
        let color = try args.string("color").map { value in
            guard let color = RGB(hex: value) else { throw ToolError("color must be a hex color like #FFFFFF.") }
            return color
        }
        if let font = args.string("font"), NSFont(name: font, size: 12) == nil {
            throw ToolError("No font \(font). Use a PostScript name from list_fonts.")
        }
        return { box in
            if let text = args.string("text") { box.setText(text) }
            if let x = args.double("x") { box.x = x }
            if let y = args.double("y") { box.y = y }
            if let width = args.double("width") { box.width = width > 0 ? width : nil }
            if let font = args.string("font") { box.font = font }
            if let size = args.double("size") { box.size = min(max(size, TextBox.sizeRange.lowerBound), TextBox.sizeRange.upperBound) }
            if let color { box.color = color }
            if let alignment { box.alignment = alignment }
            if let lineHeight = args.double("line_height") { box.lineHeight = lineHeight > 0 ? max(lineHeight, 10) : nil }
            if let spacing = args.double("letter_spacing") { box.letterSpacing = spacing }
            if let opacity = args.double("opacity") { box.opacity = min(max(opacity, 0), 100) }
            if let angle = args.double("angle") { box.angle = min(max(angle, -180), 180) }
        }
    }

    /// `2026-12-24T18:30` in this Mac's time zone, or a full ISO 8601 date with an offset.
    private static func date(_ string: String) -> Date? {
        if let date = try? Date(string, strategy: .iso8601) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }

    private static func local(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current))
    }

    private func slotIndex(_ number: Int?, key: String = "slot", in slide: Slide) throws -> Int {
        guard let number, slide.slots.indices.contains(number - 1) else {
            throw ToolError("\(key) must be 1...\(slide.slots.count) for this slide's layout.")
        }
        return number - 1
    }

    private func existingFile(_ path: String) throws -> URL {
        let url = URL(filePath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ToolError("No file at \(path).") }
        return url
    }

    // MARK: - Output

    private func gridState(of profile: Profile) throws -> [[String: Any]] {
        try requireSignIn(profile)
        let projects = Dictionary(app.projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return json([
            "account": profile.instagram.account?.username ?? NSNull(),
            "accounts": app.profiles.compactMap { $0.instagram.account?.username },
            "syncedWithGridline": profile.plan.linked,
            "error": profile.instagram.error ?? profile.plan.error ?? NSNull(),
            "pinned": profile.instagram.pinned.map(\.link),
            "planned": profile.plan.grid.visible.enumerated().map { index, tile -> [String: Any] in
                var item: [String: Any] = ["position": index + 1, "tile": tile.id.uuidString]
                if let project = tile.project.flatMap({ projects[$0] }) {
                    item["kind"] = "project"
                    item["project"] = project.id.uuidString
                    item["name"] = project.name
                    item["scheduled"] = app.schedule.dates[project.id].map(Self.local) ?? NSNull()
                } else if let url = tile.url {
                    item["kind"] = "image"
                    item["url"] = url
                } else {
                    item["kind"] = "placeholder"
                }
                return item
            },
        ] as [String: Any])
    }

    /// What a photo's file says and where it came from, as far as known.
    private static func info(of file: URL, origin: String?) -> [String: Any] {
        let camera = MediaCache.shared.camera(for: file)
        var info: [String: Any] = [:]
        // Without a time zone: it's the camera's clock.
        info["taken"] = camera.taken?.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
        info["camera"] = camera.camera
        info["lens"] = camera.lens
        if !camera.exposure.isEmpty { info["exposure"] = camera.exposure }
        info["origin"] = origin
        return info
    }

    /// `info` adds what the photos' files say, which edits leave out to keep replies short.
    private func projectState(info: Bool = false) throws -> [[String: Any]] {
        let editor = try editor()
        let project = editor.project
        func withInfo(_ item: [String: Any], file: String, origin: String?) -> [String: Any] {
            info ? item.merging(["info": Self.info(of: editor.mediaURL(file), origin: origin)]) { a, _ in a } : item
        }
        return json([
            "id": project.id.uuidString,
            "name": project.name,
            "caption": project.caption ?? "",
            "captionMode": project.captionPerSlide == true ? "per_slide" : "one",
            "folder": editor.url.path,
            "format": project.format.label,
            "frameSize": ["width": project.format.width, "height": project.format.height],
            "frames": project.frameCount,
            "selectedSlide": editor.currentIndex + 1,
            "slides": project.slides.enumerated().map { index, slide in
                [
                    "slide": index + 1,
                    "layout": slide.layout.rawValue,
                    "columns": slide.columns,
                    "span": slide.span,
                    "caption": slide.caption ?? "",
                    "slots": slide.slots.map { media -> Any in
                        guard let media else { return NSNull() }
                        return withInfo([
                            "file": media.file,
                            "kind": media.kind.rawValue,
                            "crop": ["x": media.crop.x, "y": media.crop.y, "zoom": media.crop.zoom, "angle": media.crop.angle],
                            "trim": media.trim.map { ["start": $0.start, "end": $0.end] } ?? NSNull(),
                        ], file: media.file, origin: media.origin)
                    },
                    "style": [
                        "fit": slide.style.fit.rawValue,
                        "border": slide.style.border,
                        "gap": slide.style.gap,
                        "color": slide.style.color.hex,
                        "backgroundImage": slide.style.backgroundImage ?? NSNull(),
                        "blur": slide.style.blur,
                        "filmEdge": slide.style.filmEdge?.name.lowercased() ?? "none",
                        "filmEdgeColor": slide.style.filmEdgeTint?.hex ?? NSNull(),
                        "filmEdgeWidth": slide.style.filmEdgeThickness ?? NSNull(),
                        "filmEdgeBottom": slide.style.filmEdgeFootHeight ?? NSNull(),
                        "showCrop": slide.style.showCrop,
                    ] as [String: Any],
                    "order": slide.freeItems.map { item -> String in
                        switch item {
                        case .text(let box): "text \((slide.texts.firstIndex { $0.id == box.id } ?? 0) + 1)"
                        case .photo(let photo): "photo \((slide.freePhotos.firstIndex { $0.id == photo.id } ?? 0) + 1)"
                        case .gradient(let gradient): "gradient \((slide.gradients.firstIndex { $0.id == gradient.id } ?? 0) + 1)"
                        }
                    },
                    "gradients": slide.gradients.enumerated().map { index, gradient in
                        func stop(_ stop: FreeGradient.Stop) -> [String: Any] {
                            ["x": stop.x, "y": stop.y, "color": stop.color.hex, "opacity": stop.opacity]
                        }
                        return [
                            "gradient": index + 1,
                            "shape": gradient.shape.rawValue,
                            "start": stop(gradient.start),
                            "end": stop(gradient.end),
                        ] as [String: Any]
                    },
                    "freePhotos": slide.freePhotos.enumerated().map { index, photo in
                        withInfo([
                            "photo": index + 1,
                            "file": photo.file,
                            "x": photo.x,
                            "y": photo.y,
                            "width": photo.width,
                            "height": photo.height,
                            "angle": photo.angle,
                            "frame": photo.frame.map { ["color": $0.color.hex, "width": $0.width] as [String: Any] } ?? "none",
                        ], file: photo.file, origin: photo.origin)
                    },
                    "texts": slide.texts.enumerated().map { index, box in
                        let size = TextRenderer.size(of: box)
                        return [
                            "box": index + 1,
                            "text": box.text,
                            "x": box.x,
                            "y": box.y,
                            "width": box.width ?? NSNull(),
                            "measured": ["width": size.width, "height": size.height],
                            "font": box.font,
                            "size": box.size,
                            "color": box.color.hex,
                            "align": box.alignment.rawValue,
                            "lineHeight": box.lineHeight ?? NSNull(),
                            "letterSpacing": box.letterSpacing,
                            "opacity": box.opacity,
                            "angle": box.angle,
                        ] as [String: Any]
                    },
                ] as [String: Any]
            },
        ] as [String: Any])
    }

    private func json(_ value: Any) -> [[String: Any]] {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return text(String(decoding: data, as: UTF8.self))
    }

    private func text(_ string: String) -> [[String: Any]] {
        [["type": "text", "text": string]]
    }
}

private extension EditorModel {
    func slide(_ id: Slide.ID) -> Slide { project.slides[project.index(of: id) ?? 0] }
    func currentIndex(of id: Slide.ID) -> Int { project.index(of: id) ?? 0 }
}

private extension RGB {
    init?(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(r: Double(value >> 16 & 0xFF) / 255, g: Double(value >> 8 & 0xFF) / 255, b: Double(value & 0xFF) / 255)
    }

    var hex: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}
