import AppKit
import Testing
@testable import iScreenshot

/// Editing, style and capture rules, without a window.
@MainActor
struct MarkupEditorTests {
    var editor = MarkupEditor(crop: CGRect(x: 0, y: 0, width: 800, height: 600))

    func box(_ tool: Tool, _ width: CGFloat = 100, _ height: CGFloat = 100) -> Annotation {
        Annotation(tool: tool, start: .zero, end: CGPoint(x: width, y: height), color: .systemRed, width: 8)
    }

    @Test mutating func oneUndoTakesBackAWholeColorDragAndNothingElse() {
        editor.add(box(.arrow))
        editor.changeSelected(merging: true) { $0.apply(.color(.systemRed)) } // same color: no step
        for color in [NSColor.systemGreen, .systemBlue, .systemPink] {
            editor.changeSelected(merging: true) { $0.apply(.color(color)) }
        }
        editor.undo()
        #expect(editor.markup.annotations.map(\.color) == [.systemRed])
        editor.redo()
        #expect(editor.markup.annotations.map(\.color) == [.systemPink])
    }

    @Test mutating func aDragIsOneStepAndCannotBeUndoneHalfway() {
        editor.add(box(.rectangle))
        editor.beginDrag()
        for _ in 0..<5 { editor.changeSelected { $0.move(dx: 10, dy: 0) } }
        #expect(!editor.canUndo)
        editor.endDrag()
        #expect(editor.markup.annotations[0].start.x == 50)
        editor.undo()
        #expect(editor.markup.annotations[0].start.x == 0)
    }

    @Test(arguments: [Tool.highlight, .blur])
    mutating func flatFillsAreDiscarded(_ tool: Tool) {
        editor.beginDrag()
        editor.add(box(tool, 200, 0))
        editor.endDrag(minimumSize: 4)
        #expect(editor.markup.annotations.isEmpty && editor.selected == nil && !editor.canUndo && editor.revision == 0)
    }

    @Test mutating func flatArrowsAreKeptAndShrinkingToNothingIsTakenBack() {
        editor.beginDrag()
        editor.add(box(.arrow, 200, 0))
        editor.endDrag(minimumSize: 4)
        #expect(editor.markup.annotations.count == 1)
        editor.beginDrag()
        editor.changeSelected { $0.moveHandle(1, to: .zero) }
        editor.endDrag(minimumSize: 4)
        #expect(editor.markup.annotations[0].end.x == 200 && editor.selected == 0)
    }

    @Test mutating func stylesABlurDoesNotUseAreNoStep() {
        editor.add(box(.blur))
        let revision = editor.revision
        for change in [StyleChange.width(16), .color(.systemBlue), .shadow(true)] {
            editor.changeSelected { $0.apply(change) }
        }
        #expect(editor.revision == revision)
    }

    @Test func highlighterKeepsItsOwnColorAndShadowIsRemembered() {
        let preferences = MemoryPreferences(suiteName: nil)!
        var style = CurrentStyle(scale: 2, preferences: preferences)
        #expect(style.newMarking(.arrow, at: .zero).hasShadow)
        style.apply(.color(.systemGreen), for: .highlight)
        style.apply(.shadow(false), for: .arrow)
        #expect(style.newMarking(.highlight, at: .zero).color == .systemGreen)
        #expect(style.newMarking(.arrow, at: .zero).color == .systemRed)
        #expect(!CurrentStyle(scale: 2, preferences: preferences).newMarking(.arrow, at: .zero).hasShadow)
    }

    /// Runs the real tool with an option it rejects, so nothing on screen is captured.
    @Test func captureReportsWhatTheToolSays() async {
        guard case .failed(let message) = await ScreenCapture.run(["-?"]) else { Issue.record("expected a failure"); return }
        #expect(!message.isEmpty)
    }

    @Test func captureOutcomes() throws {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        func describe(_ file: Data?, _ clipboard: Data?, _ message: String) -> String {
            switch ScreenCapture.outcome(file: file, newClipboard: clipboard, message: message) {
            case .image(let shot): "image \(shot.image.width)x\(shot.image.height)"
            case .canceled: "canceled"
            case .failed(let text): text
            }
        }
        #expect(describe(png, nil, "") == "image 3x2")
        #expect(describe(nil, png, "") == "image 3x2") // Ctrl still held down
        #expect(describe(nil, nil, "") == "canceled")
        #expect(describe(nil, nil, "no access") == "no access")
        #expect(describe(Data([1, 2, 3]), nil, "") == "The captured image could not be read.")
    }
}
