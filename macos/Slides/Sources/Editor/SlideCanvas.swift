import SlidesCore
import SwiftUI

/// The selected slide, as large as the window allows. A panorama shows all its parts.
struct SlideCanvas: View {
    let editor: EditorModel

    var body: some View {
        GeometryReader { proxy in
            let slide = editor.currentSlide
            let format = editor.project.format
            let padding = 40.0
            // Room for the trim bar below the slide.
            let trimGap = 14.0
            let trimSpace = slide.hasVideo ? TrimBar.height + trimGap : 0
            let scale = max(0.05, min(
                (proxy.size.width - padding * 2) / (format.width * Double(slide.span)),
                (proxy.size.height - padding * 2 - trimSpace) / format.height
            ))
            let size = CGSize(width: format.width * Double(slide.span) * scale, height: format.height * scale)
            let centerY = (proxy.size.height - trimSpace) / 2
            SlideView(slide: slide, format: format, frameNumber: editor.project.slides.frameNumber(of: slide.id), editor: editor, mediaURL: editor.mediaURL)
                .frame(width: size.width, height: size.height)
                .contextMenu {
                    Button("Copy") { editor.copySlide(slide.id) }
                    Button("Duplicate Slide") { editor.duplicateSlide(slide.id) }
                }
                .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                .id(slide.id)
                .position(x: proxy.size.width / 2, y: centerY)
            if slide.hasVideo {
                TrimBar(editor: editor, slide: slide)
                    .frame(width: size.width)
                    .position(x: proxy.size.width / 2, y: centerY + size.height / 2 + trimGap + TrimBar.height / 2)
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture { editor.selectFreeItem(nil) }
        .dropDestination(for: URL.self) { urls, _ in
            editor.drop(urls, slot: nil, in: editor.selectedSlideID)
            return true
        }
    }
}
