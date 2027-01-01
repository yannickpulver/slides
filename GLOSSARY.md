# Slides

A macOS editor for Instagram-style photo carousels.

## Language

**Project**:
A carousel: an ordered list of slides in one format.
_Avoid_: Document, deck

**Slide**:
One item of the carousel. Covers one frame, or several when it is a panorama.
_Avoid_: Page, post

**Frame** (of a slide):
One exported image, the size of the format. A panorama of 3 exports 3 frames.
_Avoid_: Part, tile

**Panorama**:
A slide that spans 2 to 6 frames with one wide canvas, cut into frames on export.

**Slot**:
One cell in a slide's grid of rows and columns.
_Avoid_: Cell, box

**Slot photo**:
A photo or video that fills a slot. It always covers the slot and can be panned, zoomed and rotated inside it.
_Avoid_: Grid image

**Trim**:
The part of a video, from start to end, that plays and exports. The file in the project stays whole.
_Avoid_: Cut (that's a panorama's), clip, crop

**Photo layer**:
A still image placed anywhere on a slide's canvas, like free text. Always shown whole, keeps its aspect ratio, and can be moved, resized, rotated and given a photo frame. Shares one back-to-front order with free text, above the slot photos. The code and the MCP tools call it `FreePhoto` / `free_photo`.
_Avoid_: Free photo, sticker, floating image

**Profile**:
One Instagram account in Slides, with its own projects, grid, pinned posts and sign-in. The start screen shows one at a time; every project belongs to one. The MCP tools call it `account`, by its username.
_Avoid_: Tenant, workspace, channel

**Planned tile**:
One spot in the Instagram grid before the latest posts: a project (shown with its first slide), an image added in Gridline, or a placeholder.
_Avoid_: Post (that's what is on Instagram), grid image

**Scheduled project**:
A project whose post is scheduled on Instagram, with the time it goes live, its post date. Slides only knows about it; Instagram publishes it.
_Avoid_: Planned (that's a tile in the grid, with or without a date)

**Caption**:
The text that goes with the post, not drawn on a slide. A project has one for the whole post, or one per slide; switching keeps both.
_Avoid_: Description, text (that's free text)

**Free text**:
Text placed anywhere on a slide's canvas.
_Avoid_: Caption, label

**Gradient**:
A soft blend between two colors, or from a color to nothing, over a slide's whole canvas. Linear or radial; its two ends set where it runs. Shares the back-to-front order with free text and photo layers, and starts out right behind the text.
_Avoid_: Overlay, scrim, vignette

**Layer**:
One free text, photo layer or gradient in a slide's back-to-front order. The slot photos are always behind all layers.
_Avoid_: Item, element

**Border**:
The slide-wide inset around each slot photo, where the background shows through.
_Avoid_: Padding, margin

**Photo frame**:
The colored edge around one photo layer, even on all sides.
_Avoid_: Border (that's the slide's inset), outline, stroke
