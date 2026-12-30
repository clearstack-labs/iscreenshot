import AppKit
import Testing
@testable import iScreenshot

/// Starts empty and writes nothing to disk, so tests never touch the real preferences.
final class MemoryPreferences: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

/// Drives the real editor window with synthetic mouse events.
@MainActor
struct EditorTests {
    let editor: EditorWindowController
    let canvas: CanvasView
    let preferences = MemoryPreferences(suiteName: nil)!

    init() {
        _ = NSApplication.shared
        let context = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        context.setFillColor(CGColor(srgbRed: 0, green: 0.3, blue: 0.6, alpha: 1))
        for row in 0..<12 { context.fill(CGRect(x: 40, y: 30 + row * 48, width: 300 + row * 30, height: 14)) }
        editor = EditorWindowController(Screenshot(image: context.makeImage()!, scale: 2), title: "Test", isUnsaved: false,
                                        preferences: preferences)
        let scroll = editor.window!.contentView!.subviews.compactMap { $0 as? NSScrollView }.first!
        canvas = scroll.documentView as! CanvasView
    }

    func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: editor.window!.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func drag(_ tool: Tool, _ from: CGPoint, _ to: CGPoint) {
        if canvas.tool != tool { canvas.tool = tool }
        canvas.mouseDown(with: event(.leftMouseDown, from))
        if from != to { canvas.mouseDragged(with: event(.leftMouseDragged, to)) }
        canvas.mouseUp(with: event(.leftMouseUp, to))
    }

    func click(_ tool: Tool, _ point: CGPoint) { drag(tool, point, point) }

    var textBox: NSTextView? { canvas.subviews.compactMap { $0 as? NSTextView }.first }

    func type(_ text: String, finish: Bool = true) {
        textBox?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        if finish { canvas.commitText() }
    }

    func control<T: NSControl>(_ type: T.Type, _ label: String) -> T {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(editor.window!.contentView!).compactMap { $0 as? T }
            .first { $0.accessibilityLabel() == label || ($0 as? NSButton)?.title == label }!
    }

    // MARK: Text that is still being typed

    @Test func openTextCountsAsUnsavedAndIsExported() {
        click(.text, CGPoint(x: 100, y: 100))
        type("Hello", finish: false)
        #expect(editor.hasUnsavedWork)
        click(.text, CGPoint(x: 100, y: 400))
        type("World", finish: false)
        #expect(canvas.finishedMarkup().annotations.map(\.text) == ["Hello", "World"])
    }

    @Test func windowOpensBesideTheMouseButStaysOnScreen() {
        let size = NSSize(width: 800, height: 500), visible = NSRect(x: 1000, y: 50, width: 1600, height: 900)
        func origin(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            EditorWindowController.origin(for: size, near: NSPoint(x: x, y: y), in: visible)
        }
        #expect(origin(1200, 800) == NSPoint(x: 1220, y: 280))
        #expect(origin(2590, 60) == NSPoint(x: 1800, y: 50)) // bottom right corner
        #expect(origin(900, 980) == NSPoint(x: 1000, y: 450)) // over the Dock and menu bar
    }

    @Test func copyButtonShowsCopiedUntilTheNextChange() {
        editor.pasteboard = .withUniqueName()
        defer { editor.pasteboard.releaseGlobally() }
        let button = control(NSButton.self, "Copy")
        button.performClick(nil)
        #expect(button.accessibilityLabel() == "Copied")
        drag(.arrow, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200))
        #expect(button.accessibilityLabel() == "Copy")
        button.performClick(nil)
        click(.text, CGPoint(x: 100, y: 300))
        #expect(button.accessibilityLabel() == "Copied")
        type("Hi", finish: false)
        #expect(button.accessibilityLabel() == "Copy")
        button.performClick(nil) // finishes the text first, which must not reset the title
        #expect(button.accessibilityLabel() == "Copied")
        let bar = button.superview!
        #expect(bar.fittingSize.width <= editor.window!.contentMinSize.width)
    }

    @Test func clickingAwayOnlyFinishesTextAndIsOneUndoStep() {
        click(.text, CGPoint(x: 100, y: 100))
        type("Hello", finish: false)
        click(.text, CGPoint(x: 500, y: 450))
        #expect(canvas.markup.annotations.map(\.text) == ["Hello"] && textBox == nil)
        let undo = NSMenuItem(title: "", action: #selector(CanvasView.undo(_:)), keyEquivalent: "")
        canvas.undo(nil)
        #expect(canvas.markup.annotations.isEmpty && !canvas.validateMenuItem(undo))
    }

    /// A live window moves focus to the canvas, ending the text box, before it delivers the click.
    @Test func clickingAwayWorksWhenFocusMovesFirst() {
        click(.text, CGPoint(x: 100, y: 100))
        type("Hello", finish: false)
        let click = event(.leftMouseDown, CGPoint(x: 500, y: 450))
        canvas.currentEvent = { click }
        editor.window!.makeFirstResponder(canvas)
        canvas.mouseDown(with: click)
        #expect(canvas.markup.annotations.map(\.text) == ["Hello"] && textBox == nil)
    }

    @Test func styleGoesToTheTextBeingEdited() {
        click(.text, CGPoint(x: 100, y: 100)); type("AAAA")
        click(.text, CGPoint(x: 100, y: 400)); type("BBBB")
        click(.text, CGPoint(x: 110, y: 115))
        canvas.setStyle(.width(16))
        canvas.setStyle(.shadow(false))
        let result = canvas.finishedMarkup().annotations
        #expect(result.map(\.text) == ["AAAA", "BBBB"])
        #expect(result.map(\.width) == [16, 8] && result.map(\.hasShadow) == [false, true])
    }

    // MARK: Toolbar

    @Test func toolbarFollowsTheSelection() {
        let shadow = control(NSButton.self, "Shadow"), color = control(NSColorWell.self, "Color")
        let width = control(NSSegmentedControl.self, "Thickness and text size")
        drag(.arrow, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100))
        canvas.setStyle(.shadow(false)); canvas.setStyle(.width(16)); canvas.setStyle(.color(.systemGreen))
        drag(.arrow, CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 300))
        canvas.setStyle(.shadow(true)); canvas.setStyle(.width(4)); canvas.setStyle(.color(.systemBlue))
        click(.select, CGPoint(x: 200, y: 100))
        #expect(shadow.state == .off && width.selectedSegment == 2 && color.color == .systemGreen)
        click(.select, CGPoint(x: 200, y: 300))
        #expect(shadow.state == .on && width.selectedSegment == 0 && color.color == .systemBlue)
        drag(.blur, CGPoint(x: 500, y: 300), CGPoint(x: 600, y: 400))
        #expect(!shadow.isEnabled && !width.isEnabled && !color.isEnabled)
    }

    // MARK: Drawing

    @Test func drawMoveResizeDeleteUndoRedo() {
        drag(.rectangle, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200))
        #expect(canvas.markup.annotations.first?.bounds == CGRect(x: 100, y: 100, width: 200, height: 100))
        #expect(editor.hasUnsavedWork)
        drag(.rectangle, CGPoint(x: 300, y: 200), CGPoint(x: 400, y: 260)) // grabs the corner handle
        #expect(canvas.markup.annotations.map(\.bounds) == [CGRect(x: 100, y: 100, width: 300, height: 160)])
        drag(.select, CGPoint(x: 200, y: 100), CGPoint(x: 210, y: 120))
        #expect(canvas.markup.annotations.first?.bounds.origin == CGPoint(x: 110, y: 120))
        canvas.delete(nil)
        #expect(canvas.markup.annotations.isEmpty)
        for _ in 0..<4 { canvas.undo(nil) }
        #expect(canvas.markup.annotations.isEmpty)
        for _ in 0..<3 { canvas.redo(nil) }
        #expect(canvas.markup.annotations.first?.bounds.origin == CGPoint(x: 110, y: 120))
    }

    @Test func plainClickLeavesNothing() {
        drag(.arrow, CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 100))
        #expect(canvas.markup.annotations.isEmpty && !editor.hasUnsavedWork)
    }

    @Test func shadowAppliesToSelectionAndNewMarkingsAndCanBeUndone() {
        drag(.arrow, CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200))
        canvas.setStyle(.shadow(false))
        drag(.ellipse, CGPoint(x: 400, y: 300), CGPoint(x: 500, y: 400))
        #expect(canvas.markup.annotations.map(\.hasShadow) == [false, false])
        canvas.undo(nil); canvas.undo(nil)
        #expect(canvas.markup.annotations.map(\.hasShadow) == [true])
    }

    @Test func stepsCountUp() {
        for x in [100, 300, 500] { drag(.step, CGPoint(x: x, y: 100), CGPoint(x: x, y: 100)) }
        #expect(canvas.markup.annotations.map(\.number) == [1, 2, 3])
    }

    @Test func typedTextIsKeptAndEmptyTextIsNot() {
        drag(.text, CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 100))
        type("Hello")
        drag(.text, CGPoint(x: 400, y: 400), CGPoint(x: 400, y: 400))
        type("  ")
        #expect(canvas.markup.annotations.map(\.text) == ["Hello"])
        #expect(canvas.markup.annotations.first?.start == CGPoint(x: 100, y: 100))
    }

    @Test func croppingKeepsMarkingsInPlaceAndCanBeUndone() {
        drag(.crop, CGPoint(x: 100, y: 100), CGPoint(x: 500, y: 400))
        #expect(canvas.markup.crop == CGRect(x: 100, y: 100, width: 400, height: 300))
        #expect(canvas.bounds == canvas.markup.crop)
        drag(.rectangle, CGPoint(x: 150, y: 150), CGPoint(x: 250, y: 250))
        #expect(canvas.markup.annotations.first?.bounds == CGRect(x: 150, y: 150, width: 100, height: 100))
        canvas.undo(nil); canvas.undo(nil)
        #expect(canvas.bounds == CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    @Test func draggingACropEdgeShrinksAndRestores() {
        let full = CGRect(x: 0, y: 0, width: 800, height: 600)
        drag(.crop, CGPoint(x: 800, y: 300), CGPoint(x: 600, y: 350)) // right side: height stays
        #expect(canvas.markup.crop == CGRect(x: 0, y: 0, width: 600, height: 600))
        drag(.crop, .zero, CGPoint(x: 100, y: 50))
        #expect(canvas.markup.crop == CGRect(x: 100, y: 50, width: 500, height: 550))
        drag(.crop, CGPoint(x: 100, y: 50), CGPoint(x: -900, y: -900)) // outward, past the image
        #expect(canvas.markup.crop == CGRect(x: 0, y: 0, width: 600, height: 600))
        click(.crop, CGPoint(x: 600, y: 300)) // changes nothing, so no undo step
        canvas.undo(nil); canvas.undo(nil); canvas.undo(nil)
        #expect(canvas.markup.crop == full)
    }

    @Test func cropEdgeCanBeGrabbedFromJustOutsideTheImage() {
        drag(.crop, CGPoint(x: 100, y: 100), CGPoint(x: 500, y: 400))
        let outside = canvas.convert(CGPoint(x: 97, y: 250), to: canvas.superview)
        #expect(canvas.hitTest(outside) === canvas)
        canvas.tool = .arrow
        #expect(canvas.hitTest(outside) == nil)
    }

    /// Set SNAPSHOT_DIR to look at the editor and its export without opening the app.
    @Test func editorDrawsEveryTool() throws {
        drag(.arrow, CGPoint(x: 700, y: 80), CGPoint(x: 520, y: 200))
        drag(.rectangle, CGPoint(x: 30, y: 20), CGPoint(x: 400, y: 100))
        drag(.ellipse, CGPoint(x: 450, y: 220), CGPoint(x: 760, y: 330))
        drag(.highlight, CGPoint(x: 30, y: 200), CGPoint(x: 420, y: 250))
        drag(.blur, CGPoint(x: 30, y: 340), CGPoint(x: 420, y: 560))
        drag(.step, CGPoint(x: 620, y: 420), CGPoint(x: 620, y: 420))
        drag(.text, CGPoint(x: 480, y: 480), CGPoint(x: 480, y: 480))
        type("Look here")
        #expect(canvas.markup.annotations.count == 7)
        let view = editor.window!.contentView!
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            let url = URL(fileURLWithPath: folder)
            try bitmap.representation(using: .png, properties: [:])!.write(to: url.appendingPathComponent("editor.png"))
            try canvas.screenshot.export(canvas.markup, as: .png)!.write(to: url.appendingPathComponent("export.png"))
        }
    }
}
