# Slides

A native macOS editor for Instagram-style photo and video carousels.

![Slides](screenshot.png)

## Install

```sh
brew install --cask yannickpulver/tap/slides
```

Slides updates itself through Sparkle. It needs macOS 26 or later.

## Features

- Drop photos and videos onto a slide, or click a slot to pick files. While you drag photos, a zone at the bottom of the slide adds them as photo layers instead
- Photos in a grid of 1 to 6 rows and 1 to 5 columns per slide, or a panorama across 2 to 6 slides
- Pan and zoom each photo by dragging, or with two fingers on the trackpad; it always covers its slot
- Trim videos: drag the ends of the strip below the slide or type start and end in seconds; the file itself stays whole
- Background color or blurred background image, gap and border
- Film edges: thin film gate in white or black, roll film with edge print, instant film with a wide foot; set width, bottom and color
- Free text like in Figma: press T and click (or drag for a wrapping width), move with snapping, double-click to edit, drag a corner to scale, just outside a corner to rotate (⇧ snaps to 15°), ⌥-drag or ⌘C / ⌘V to copy, set opacity; any installed font, recent ones on top
- Photo layers anywhere on a slide, shown whole: move, resize from the corners, rotate, add a photo frame; stack them with the text (⌥⌘[ / ⌥⌘])
- Text, photos and gradients are layers: drag them in the layer list to change what covers what
- Gradients between photo and text, linear or radial: drag the two ends on or next to the slide, pick color and opacity for each
- Start screen as a grid of covers or as a filmstrip: one row per project with all its slides; click a slide to open the project there
- Right-click any slide (canvas, filmstrip, start screen) to copy it as PNG
- A caption for the post, or one per slide, with a character count and a copy button
- Export as PNG or MP4: Instagram (as large as the photos allow, up to 3072 × 4096 for 3:4, at least 2x) or Small (2x) with the audio of the first video
- Exported files are dated one second apart, so apps keep the order
- Output sharpening (off, low, standard, high) for photos exported smaller than their file
- Instagram grid on the start screen: sign in with Instagram, drag a project onto the grid (or right-click › Add to Grid) to see its cover before your latest posts (3:4 tiles like the profile); add placeholders, drag planned tiles into order, set your pinned posts
- Several Instagram accounts: switch the profile at the top of the start screen to see its projects and grid, or show the projects of all; add one there, or right-click a project › Move to Profile
- The planned grid syncs with [Gridline](https://github.com/yannickpulver/gridline), so you see it on your phone too: covers, placeholders, images added there, their order and your pinned posts, in both directions. Drop a project on a placeholder or image to put it there
- Scheduled posts: right-click a project › Set Post Date…, or let an agent set it over MCP after scheduling on Instagram. The project gets a clock icon, sorts into the grid by its date, and moves to Posted once the post is live on Instagram; the clock turns orange if none shows up within an hour
- Right-click a project › Mark as Posted to move it into a Posted section below the others

## MCP

While Slides runs, agents like Claude Code can control it over MCP: open and create projects, add photos and text, trim videos, change layouts and styles, render slides, export, plan the Instagram grid, and note when a project is scheduled or posted. Edits to a project show up live and undo with ⌘Z.

```sh
claude mcp add --transport http slides http://127.0.0.1:47100/mcp
```

The command is also under Slides › Copy MCP Setup Command. The server only listens on this Mac. Debug builds use port 47101.

## Development

```sh
cd macos
tuist install && tuist generate
```

`SlidesCore` holds the model, layout, renderer and export. Its tests run with `swift test` in `macos/SlidesCore`.

A release builds when `VERSION` changes on `main`.

When the GitHub Mac runners are stuck, release from a Mac: `scripts/release.sh` on the pushed release branch, then `scripts/release.sh --publish`, then merge. Merging first would let the workflow release the same version too.

## License

MIT
