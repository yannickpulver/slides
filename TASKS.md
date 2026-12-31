# Swift rewrite

Breaking rewrite of the Compose desktop app as a native SwiftUI macOS app (`macos/`).
No migration of old projects.

## 1. Skeleton
- [x] Tuist project (`macos/Project.swift`), app target, `SlidesCore` package, Sparkle
- [x] Updater + "Check for Updates…" menu
- [x] Release workflow (copier style), PRs as rehearsal
- [x] Local dry run of the CI archive: universal, 13 MB app, 8.3 MB zip

## 2. Core (`SlidesCore`)
- [x] Model (Project, Slide, Media, Crop, SlideStyle, Format, Layout, FilmEdge)
- [x] `SlideLayout` geometry (slots, gap, border, fit/fill, crop clamp, panorama parts, film-edge rect)
- [x] Media loading (ImageIO oriented images, video posters)
- [x] `SlideRenderer` (color, blurred background image, photos, film edge)
- [x] PNG export (1x/2x/3x, one file per panorama part, dates 1 s apart)
- [x] `ProjectLibrary` (packages, scan, trash, media import dedupe, cover)
- [x] Editing operations (drop with auto layout, layout/span, move, remove, crop, styles)
- [x] Tests (25, incl. MP4 with audio at 2x)

## 3. Start screen
- [x] Grid with covers, search, sort, new, delete (context menu: Show in Finder)

## 4. Editor
- [x] Top bar (back, name, format switch)
- [x] Slide row (all slides, selected centered, panorama shrinks to fit)
- [x] Sidebar (layout, canvas, image, export), system color panel
- [x] Filmstrip (thumbs, drag to reorder, add, remove)
- [x] Keys (← → Esc, ⌘[ ⌘]), undo/redo via Edit menu, autosave 1 s after a change

## 5. Canvas
- [x] Drop files on canvas/slot, pick file, replace, remove
- [x] Pan / pinch zoom / corner handles
- [x] Panorama editing with cut lines

## 6. Video
- [x] Poster + play/pause in slot
- [x] MP4 export (30 fps, audio of first video, shortest length, Rec. 709)

## Native UI (like Print Lab)
- [x] Horizontal filmstrip below the canvas (drag to reorder, drop files, context menu)
- [x] Selected slide centered on the canvas, inspector with cards (Tabler icons)
- [x] Native toolbar: back, export, inspector toggle; title + subtitle. Format (4:3 / 16:9) as the first inspector card
- [x] Start screen: toolbar search, sort menu, new; ContentUnavailableView
- [x] System font and appearance (light/dark), system accent color
- [x] Rename via File › Rename Project…, Add Photos ⌘O, Export ⌘E

## Export size
- [x] Frames are 768 × 1024 (4:3) and 576 × 1024 (16:9) at 1x; Export size dropdown: Instagram (2×, 1536 × 2048, default) or Large (3×)

## Film edges
- [x] Only the thin gate masks from Figma ("Film mask/thin"): white and black; landscape = rotated portrait
- [x] Older projects with removed edge names still open (edge dropped)
- [x] Roll and Instant frames, drawn as shapes around the photos (`FilmFrame`); width for every edge, bottom for Instant

## 7. Switch over
- [x] Rendering checked in the running app (editor, start screen, export contact sheet)
- [ ] Click through drag & drop, pan/zoom, reorder, undo, video play by hand (not automated)
- [x] Delete Kotlin, Conveyor, iosApp, fastlane leftovers
- [x] README, VERSION 2.0.0, homebrew workflow
- [x] `SPARKLE_PRIVATE_KEY` secret on the repo
- [x] New `screenshot.png` for the README

## MCP server (`macos/Slides/Sources/MCP/`)
- [x] HTTP server on 127.0.0.1 (Streamable HTTP, JSON replies), Origin check
- [x] JSON-RPC: initialize, ping, tools/list, tools/call
- [x] Tools: projects (list, open, create, close, delete), project (get, update), slides (select, add, delete, move, update), media (add, remove, crop), render, export, undo/redo
- [x] Async import + export in `EditorModel` for the tools
- [x] `Exporter.render(slideAt:)` + test
- [x] Menu: copy the `claude mcp add` command; README section
- [x] Verified against the running app with curl + Claude Code

## Text (free-flowing, like Figma)
- [x] Model: `TextBox` (text, x/y, auto or fixed width, font, size, color, align, line height, letter spacing) on `Slide`, old projects still open
- [x] `TextRenderer` (CoreText): measure + draw; renderer draws text over photos (PNG, MP4, cover, thumbnails)
- [x] Editor: T / toolbar text tool, click to place, drag for fixed width
- [x] Select, move (snap to centers), left/right handles for width, double-click to edit in place
- [x] Keys: ⌫ deletes text, arrows nudge, Esc deselects, Enter edits
- [x] Inspector Text card: font family + style, size, color, align, width mode, line height, letter spacing
- [x] MCP: add_text, update_text, remove_text, list_fonts; texts in get_project
- [x] Tests (decode old project, measure, render)
- [x] Verified via MCP + renders + editor screenshot
- [x] Clicked through the canvas with the real cursor: place, drag for width, select, move + snap, width handle, inline edit, Esc, ⌫, arrows
- [x] Edit › Undo/Redo menu reaches the project (the focus proxy has no undo manager)
- [ ] ⌘Z keystroke still doesn't undo (also on main): needs a check with a real keypress

## Free photos (design A, see GLOSSARY.md)
- [x] Model: `FreePhoto`, `PhotoFrame`, `FreeItem`; `Slide.freeItems` replaces `texts` (old projects open), `mediaFiles` keeps them
- [x] Renderer draws free items in order (PNG, MP4, cover, thumbnails); export decodes them as large as drawn
- [x] Free items nudged back when the canvas shrinks (span, format)
- [x] Editor: draw in order, select, move with snapping, corner resize, trackpad rotate, context menu, deselect on empty click
- [x] Keys: arrows nudge, ⌫ deletes, Esc deselects, ⌥⌘[ / ⌥⌘] order (text too)
- [x] Inspector: "Free Photo" card on top (rotate, frame, width, order, delete), "Free Photos" card with Add Free Photo…
- [x] MCP: add/update/remove_free_photo, arrange, get_project lists them
- [x] Tests: decode old project, render with frame, mediaFiles, keep visible, order
- [x] Verified in a second app instance: click select, drag, corner resize, ⌥⌘], frame swatch, ⌫ + undo; MCP add/update/arrange/remove, span and format shrink, render
- [ ] MP4 export of a video slide with a free photo not checked by hand (same renderer as PNG)
- [x] README feature line

## Filmstrip start screen
- [x] Toolbar toggle Grid / Filmstrip, remembered across launches
- [x] One row per project (in the sort order, newest on top by default): name, then all slides; panorama frames edge to edge
- [x] Small renders per slide (`SlideRenderer.thumbnails`, also draws the cover), cached until the project saves again
- [x] Click a slide opens the project on it; context menu like the grid
- [x] Test: thumbnails per panorama part
- [ ] Built and clicked through on a Mac (only CI builds here)

## Gridline sync
- [x] `PlannedGrid` (SlidesCore): projects, Gridline images and placeholders in one ordered list, merge like Gridline's `GridStore`; replaces the separate lists and takes over the saved ones
- [x] `Gridline` client: anonymous Supabase sign-in linked with the Instagram token, rows, cover upload
- [x] `GridPlan`: changes show right away, sync afterwards; offline changes stay pending; polls every 10 s while the grid is on screen
- [x] Drop a project on a placeholder or image to put it there
- [x] Tested against a mock backend (`SLIDES_BACKEND`): first link, changes from the phone, new cover, offline, delete, move, expired session, account without Gridline
- [x] No key in the build: Gridline's `instagram-auth/key` hands it out for the Instagram token
- [x] First sync with the real grid
- [x] Pinned posts sync through Gridline's `pinned_posts` table; ones set offline stay pending
- [ ] Drag and drop checked by hand

## Scheduled posts
- [x] `PostSchedule` (SlidesCore): post date per project; a post on Instagram from 5 min before to 1 h after counts, each for the closest project
- [x] Scheduled projects sort into the grid: below the ones without a date, later dates further up
- [x] Moves to Posted by itself, also when Slides wasn't running or was offline (compares the last 50 posts)
- [x] Clock icon on project and tile with the date as tooltip, orange when no post showed up
- [x] Set Post Date… in the project's context menu
- [x] MCP: schedule_project, unschedule_project; list_projects shows date and posted
- [x] Exported files carry their project's ID (extended attribute), so a renamed export is still traced back
- [x] `instagram-schedule` skill tells Slides after scheduling, rescheduling and deleting (`scripts/slides`)
- [ ] Checked with a real scheduled post
- [ ] Set Post Date… clicked through by hand

## Trim videos
- [x] Model: `Media.trim` (start, end in seconds), older projects still open
- [x] Export, poster, cover and thumbnails follow the trim; the same video can be trimmed two ways on one slide
- [x] Trim bar below the slide: frame strip, two handles, start and end fields, Reset Trim
- [x] MCP: trim_video
- [ ] Dragging the handles and playing the trimmed loop checked by hand

## Gradients
- [x] Model: `FreeGradient` (linear or radial, two ends with position, color, opacity) as a `FreeItem`; draws in PNG, MP4, cover, thumbnails
- [x] Editor: two ends and a line on the slide, inspector cards, arrows, ⌫, Esc, order
- [x] MCP: add_gradient, update_gradient, remove_gradient
- [ ] Dragging the ends on the slide checked by hand
- [x] Ends can go next to the slide, up to one slide size away; past the window's area they stay at its edge
- [x] Layers card on top of the inspector: all free items front to back, click to select, drag to reorder, + to add; replaces the Free Photos and Gradients cards and the order buttons
- [ ] Dragging layers checked by hand

## MCP: tools that were missing
- [x] duplicate_slide, move_media
- [x] get_project returns date taken, camera, lens, exposure and source file per photo
- [x] Instagram grid: get_grid, add_to_grid, add_placeholder, move_on_grid, remove_from_grid, set_pinned_posts
- [x] set_posted
- [x] Calls in quick succession undo one by one (were sometimes merged into one step)
