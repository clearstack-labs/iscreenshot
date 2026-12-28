import AppKit

/// Shows and edits the markup. The view's bounds are the crop rectangle, so view coordinates are image pixels.
final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    let screenshot: Screenshot
    var onChange: () -> Void = {}
    /// Text was typed that is not part of the markup yet.
    var onTyping: () -> Void = {}
    /// The style to show in the toolbar may have changed.
    var onStyleChange: () -> Void = {}

    var tool = Tool.arrow {
        didSet { commitText(); model.selected = nil; window?.invalidateCursorRects(for: self) }
    }

    private var model: MarkupEditor {
        didSet {
            if model.revision != oldValue.revision { onChange() }
            if model.markup.crop != oldValue.markup.crop {
                setFrameSize(model.markup.crop.size)
                bounds = model.markup.crop
            }
            // A drag repaints only the area it touches.
            if !model.isDragging || model.selected != oldValue.selected {
                needsDisplay = true
                onStyleChange()
            }
        }
    }
    private var style: CurrentStyle

    private enum Drag {
        case move(last: CGPoint)
        case resize(handle: Int)
        case crop(CGPoint, CGPoint)
    }
    private var drag: Drag?

    /// The open text box, and the marking it will become. `index` is nil for a new one.
    private var textEdit: (view: NSTextView, index: Int?, marking: Annotation)?
    private var clickThatEndedText: TimeInterval?
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent } // replaced in tests

    init(_ screenshot: Screenshot, preferences: UserDefaults = .standard) {
        self.screenshot = screenshot
        model = MarkupEditor(crop: screenshot.fullRect)
        style = CurrentStyle(scale: screenshot.scale, preferences: preferences)
        super.init(frame: screenshot.fullRect)
        clipsToBounds = true
        setAccessibilityLabel("Screenshot canvas")
    }

    /// The markup so far, without text that is still being typed. To export, use `finishedMarkup()`.
    var markup: Markup { model.markup }

    func finishedMarkup() -> Markup {
        commitText()
        return model.markup
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: tool == .select ? .arrow : tool == .text ? .iBeam : .crosshair)
    }

    /// Converts screen points to image pixels at the current zoom.
    private func pixels(_ points: CGFloat) -> CGFloat {
        points / (enclosingScrollView?.magnification ?? 1)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        screenshot.draw(markup, hiding: textEdit?.index, in: context)
        if textEdit == nil, let item = model.selectedMarking {
            NSColor.controlAccentColor.set()
            if item.handles.isEmpty {
                let outline = NSBezierPath(rect: item.bounds.insetBy(dx: -pixels(3), dy: -pixels(3)))
                outline.lineWidth = pixels(1.5)
                outline.stroke()
            }
            for handle in item.handles {
                let dot = NSBezierPath(ovalIn: CGRect(origin: handle, size: .zero).insetBy(dx: -pixels(5), dy: -pixels(5)))
                NSColor.white.setFill()
                dot.fill()
                dot.lineWidth = pixels(1.5)
                dot.stroke()
            }
        }
        if case .crop(let a, let b) = drag {
            let shade = NSBezierPath(rect: bounds)
            shade.append(NSBezierPath(rect: cropRect(a, b)))
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.5).setFill()
            shade.fill()
        }
    }

    private func cropRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            .integral.intersection(markup.crop)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        // The window may already have ended the text box for this same click, before calling us.
        let endedText = textEdit != nil || clickThatEndedText == event.timestamp
        clickThatEndedText = nil
        commitText()
        if endedText, tool == .text { return } // the click only finishes the text, it does not start another
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        if tool == .crop {
            drag = .crop(point, point)
            return
        }
        if let handle = model.selectedMarking?.handles.firstIndex(where: {
            hypot($0.x - point.x, $0.y - point.y) < pixels(9)
        }) {
            beginDrag(.resize(handle: handle))
            return
        }
        let hit = markup.annotations.lastIndex { $0.isHit(point, slop: pixels(5)) }
        switch tool {
        case .select:
            model.selected = hit
            guard let hit else { return }
            if event.clickCount == 2, markup.annotations[hit].tool == .text {
                editText(at: hit)
            } else {
                beginDrag(.move(last: point))
            }
        case .text:
            if let hit, markup.annotations[hit].tool == .text {
                editText(at: hit)
            } else {
                editText(at: nil, origin: point)
            }
        default:
            var item = style.newMarking(tool, at: point)
            if tool == .step {
                item.number = (markup.annotations.filter { $0.tool == .step }.map(\.number).max() ?? 0) + 1
            }
            beginDrag(tool == .step ? .move(last: point) : .resize(handle: 1))
            model.add(item)
        }
    }

    private func beginDrag(_ new: Drag) {
        drag = new
        model.beginDrag()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch drag {
        case .move(let last):
            dragSelected { $0.move(dx: point.x - last.x, dy: point.y - last.y) }
            drag = .move(last: point)
        case .resize(let handle):
            dragSelected { $0.moveHandle(handle, to: point) }
        case .crop(let start, _):
            drag = .crop(start, point)
            needsDisplay = true
        case nil:
            break
        }
    }

    /// Repaints only what the marking covered and covers, which keeps dragging smooth on large captures.
    private func dragSelected(_ change: (inout Annotation) -> Void) {
        func repaint() {
            guard let item = model.selectedMarking else { return }
            setNeedsDisplay(item.paintBounds.insetBy(dx: -pixels(8), dy: -pixels(8)))
        }
        repaint()
        model.changeSelected(change)
        repaint()
    }

    override func mouseUp(with event: NSEvent) {
        let finished = drag
        drag = nil
        switch finished {
        case .crop(let a, let b):
            let rect = cropRect(a, b)
            if rect.width >= pixels(4), rect.height >= pixels(4) { model.change { $0.crop = rect } }
            needsDisplay = true
        case .resize:
            model.endDrag(minimumSize: pixels(4))
        case .move:
            model.endDrag()
        case nil:
            break
        }
    }

    // MARK: Style

    /// A marking with the style in use: the open text, else the selection, else what would be drawn next.
    var styleSource: Annotation {
        textEdit?.marking ?? model.selectedMarking ?? style.newMarking(tool, at: .zero)
    }

    func setStyle(_ change: StyleChange) {
        style.apply(change, for: styleSource.tool)
        if textEdit != nil {
            textEdit?.marking.apply(change)
            styleTextBox()
        } else {
            // The color picker reports every step of a drag; keep those as one undo step.
            var isColor = false
            if case .color = change { isColor = true }
            model.changeSelected(merging: isColor) { $0.apply(change) }
        }
        onStyleChange()
    }

    // MARK: Text

    private func editText(at index: Int?, origin: CGPoint = .zero) {
        model.selected = index
        let item = index.map { markup.annotations[$0] } ?? style.newMarking(.text, at: origin)
        let view = NSTextView(frame: CGRect(origin: item.start, size: .zero))
        view.delegate = self
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.size = CGSize(width: 1e6, height: 1e6)
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = true
        view.maxSize = CGSize(width: 1e6, height: 1e6)
        view.string = item.text
        view.wantsLayer = true
        view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        view.layer?.borderWidth = pixels(1)
        view.setAccessibilityLabel("Text marking")
        typingUndo.removeAllActions() // left over from the previous text box
        textEdit = (view, index, item)
        styleTextBox()
        addSubview(view)
        window?.makeFirstResponder(view)
        needsDisplay = true
        onStyleChange()
    }

    private func styleTextBox() {
        guard let (view, _, item) = textEdit else { return }
        view.font = item.font
        view.textColor = item.color
        view.insertionPointColor = item.color
        view.minSize = CGSize(width: pixels(60), height: item.width * 8)
        view.sizeToFit()
    }

    func commitText() {
        guard let (view, index, marking) = textEdit else { return }
        var item = marking
        textEdit = nil // first: removing the view ends editing and calls back here
        item.text = view.string
        let isEmpty = item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let index {
            model.selected = index
            if isEmpty { model.removeSelected() } else { model.changeSelected { $0 = item } }
        } else if !isEmpty {
            model.add(item)
        }
        view.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
        onStyleChange()
    }

    func textDidChange(_ notification: Notification) { onTyping() }

    func textDidEndEditing(_ notification: Notification) {
        guard textEdit != nil else { return }
        clickThatEndedText = currentEvent().flatMap { $0.type == .leftMouseDown ? $0.timestamp : nil }
        commitText()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        commitText()
        return true
    }

    private let typingUndo = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { typingUndo }

    // MARK: Undo, delete

    @objc func undo(_ sender: Any?) {
        if textEdit != nil { typingUndo.undo() } else { model.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if textEdit != nil { typingUndo.redo() } else { model.redo() }
    }

    @objc func delete(_ sender: Any?) { model.removeSelected() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: delete(nil)
        case 53: if drag == nil { model.selected = nil }
        default: super.keyDown(with: event)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): textEdit != nil ? typingUndo.canUndo : model.canUndo
        case #selector(redo(_:)): textEdit != nil ? typingUndo.canRedo : model.canRedo
        case #selector(delete(_:)): model.selected != nil
        default: true
        }
    }
}
