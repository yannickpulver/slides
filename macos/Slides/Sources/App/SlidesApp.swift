import AppKit
import SwiftUI

@main
struct SlidesApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var app = AppModel()
    @State private var updater = Updater()

    var body: some Scene {
        Window("Slides", id: "main") {
            RootView(app: app)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear { delegate.app = app }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
                Button("Copy MCP Setup Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("claude mcp add --transport http slides \(MCPServer.url)", forType: .string)
                }
                .help("Lets an agent like Claude Code control Slides while it runs")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { app.undo() }
                    .keyboardShortcut("z")
                Button("Redo") { app.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .newItem) {
                // In a project ⌘N adds a slide, so a new project moves to ⇧⌘N.
                Button("New Project") { app.newProject() }
                    .keyboardShortcut("n", modifiers: app.editor == nil ? .command : [.command, .shift])
                Button("Back to Projects") { app.close() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(app.editor == nil)
            }
            // In a text field these edit the text; otherwise they cut, copy and paste the selected text box.
            CommandGroup(replacing: .pasteboard) {
                Button("Cut") {
                    pasteboard(#selector(NSText.cut(_:))) { editor in
                        editor.copySelectedText()
                        editor.selectedText.map { editor.removeFreeItem($0.id) }
                    }
                }
                .keyboardShortcut("x")
                Button("Copy") { pasteboard(#selector(NSText.copy(_:))) { $0.copySelectedText() } }
                    .keyboardShortcut("c")
                Button("Paste") { pasteboard(#selector(NSText.paste(_:))) { $0.pasteText() } }
                    .keyboardShortcut("v")
                Button("Select All") { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                    .keyboardShortcut("a")
            }
            CommandGroup(after: .saveItem) {
                Group {
                    Button("Save") { app.editor?.saveNow() }
                        .keyboardShortcut("s")
                    Button("Rename Project…") { app.editor?.renaming = true }
                    Button("Export…") { app.editor?.exportWithPanel() }
                        .keyboardShortcut("e")
                }
                .disabled(app.editor == nil)
            }
            CommandMenu("Slide") {
                Group {
                    Button("Add Slide") { app.editor?.addSlide() }
                        .keyboardShortcut(app.editor == nil ? nil : KeyboardShortcut("n"))
                    Button("Add Photos…") { app.editor?.pickMediaForCurrentSlide() }
                        .keyboardShortcut("o")
                    Divider()
                    Button("Previous Slide") { app.editor?.selectPrevious() }
                        .keyboardShortcut("[")
                    Button("Next Slide") { app.editor?.selectNext() }
                        .keyboardShortcut("]")
                    Divider()
                    // ⌘[ and ⌘] already switch slides, so the order takes ⌥⌘.
                    Button("Bring Forward") { app.editor.map { editor in editor.selectedFreeItemID.map { editor.arrange($0, by: 1) } } }
                        .keyboardShortcut("]", modifiers: [.command, .option])
                        .disabled(app.editor?.selectedFreeItemID == nil)
                    Button("Send Backward") { app.editor.map { editor in editor.selectedFreeItemID.map { editor.arrange($0, by: -1) } } }
                        .keyboardShortcut("[", modifiers: [.command, .option])
                        .disabled(app.editor?.selectedFreeItemID == nil)
                    Divider()
                    Button("Delete Slide") { app.editor.map { $0.removeSlide($0.selectedSlideID) } }
                        .disabled((app.editor?.project.slides.count ?? 0) < 2)
                }
                .disabled(app.editor == nil)
            }
        }
    }

    /// Sends `action` to the text field being typed in (or anything else outside the editor);
    /// otherwise the open editor handles it.
    private func pasteboard(_ action: Selector, editor handle: (EditorModel) -> Void) {
        if let editor = app.editor, !(NSApp.keyWindow?.firstResponder is NSTextView) {
            handle(editor)
        } else {
            NSApp.sendAction(action, to: nil, from: nil)
        }
    }
}

struct RootView: View {
    let app: AppModel

    var body: some View {
        if let editor = app.editor {
            EditorView(editor: editor, onBack: app.close)
                .id(editor.url)
        } else {
            ProjectPickerView(app: app)
        }
    }
}

/// Saves the open project when the app quits.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var app: AppModel?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { app?.editor?.saveNow() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
