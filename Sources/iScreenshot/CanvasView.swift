import AppKit

/// Shows and edits the markup. The view's bounds are the crop rectangle, so view coordinates are image pixels.
final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    let screenshot: Screenshot
    private(set) var markup: Markup
    var onChange: () -> Void = {}

    var tool = Tool.arrow {
        didSet { commitText(); selected = nil; window?.invalidateCursorRects(for: self) }
    }
    private var color = NSColor.systemRed
    private var highlightColor = NSColor.systemYellow
    private var width: CGFloat
    private static let shadowKey = "markingShadow"
    private(set) var hasShadow = UserDefaults.standard.object(forKey: shadowKey) as? Bool ?? true

    private var undoStack: [Markup] = []
    private var redoStack: [Markup] = []
    private var isRecoloring = false

    private var selected: Int? { didSet { isRecoloring = false; needsDisplay = true } }

    private enum Drag {
        case move(Int, last: CGPoint)
        case resize(Int, handle: Int)
        case crop(CGPoint, CGPoint)
    }
    private var drag: Drag?
    private var beforeDrag: Markup

    private var editor: NSTextView?
    private var editingIndex: Int?

    init(_ screenshot: Screenshot) {
        self.screenshot = screenshot
        markup = Markup(crop: screenshot.fullRect)
        beforeDrag = markup
        width = 4 * screenshot.scale
        super.init(frame: screenshot.fullRect)
        clipsToBounds = true
        setAccessibilityLabel("Screenshot canvas")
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
        screenshot.draw(markup, hiding: editingIndex, in: context)
        if let selected, editingIndex == nil {
            let item = markup.annotations[selected]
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
        if editor != nil { // the first click outside a text box only finishes it
            commitText()
            return
        }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        beforeDrag = markup

        if tool == .crop {
            drag = .crop(point, point)
            return
        }
        if let selected, let handle = markup.annotations[selected].handles.firstIndex(where: {
            hypot($0.x - point.x, $0.y - point.y) < pixels(9)
        }) {
            drag = .resize(selected, handle: handle)
            return
        }
        let hit = markup.annotations.lastIndex { $0.isHit(point, slop: pixels(5)) }
        switch tool {
        case .select:
            selected = hit
            guard let hit else { return }
            if event.clickCount == 2, markup.annotations[hit].tool == .text {
                editText(at: hit)
            } else {
                drag = .move(hit, last: point)
            }
        case .text:
            if let hit, markup.annotations[hit].tool == .text {
                editText(at: hit)
            } else {
                editText(at: nil, origin: point)
            }
        default:
            var item = Annotation(tool: tool, start: point, end: point, color: currentColor, width: width,
                                  hasShadow: hasShadow)
            if tool == .step {
                item.number = (markup.annotations.filter { $0.tool == .step }.map(\.number).max() ?? 0) + 1
            }
            markup.annotations.append(item)
            let index = markup.annotations.count - 1
            selected = index
            drag = tool == .step ? .move(index, last: point) : .resize(index, handle: 1)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch drag {
        case .move(let index, let last):
            redraw(index) { $0.move(dx: point.x - last.x, dy: point.y - last.y) }
            drag = .move(index, last: point)
        case .resize(let index, let handle):
            redraw(index) { $0.moveHandle(handle, to: point) }
        case .crop(let start, _):
            drag = .crop(start, point)
            needsDisplay = true
        case nil:
            break
        }
    }

    /// Repaints only what the marking covered and covers, which keeps dragging smooth on large captures.
    private func redraw(_ index: Int, _ change: (inout Annotation) -> Void) {
        let margin = pixels(8)
        setNeedsDisplay(markup.annotations[index].paintBounds.insetBy(dx: -margin, dy: -margin))
        change(&markup.annotations[index])
        setNeedsDisplay(markup.annotations[index].paintBounds.insetBy(dx: -margin, dy: -margin))
    }

    override func mouseUp(with event: NSEvent) {
        let finished = drag
        drag = nil
        switch finished {
        case .crop(let a, let b):
            let rect = cropRect(a, b)
            if rect.width >= pixels(4), rect.height >= pixels(4) { markup.crop = rect }
        case .resize(let index, _):
            let size = markup.annotations[index].bounds.size
            // A plain click with a drawing tool must not leave an invisible marking behind.
            if markup.annotations.count > beforeDrag.annotations.count, max(size.width, size.height) < pixels(4) {
                markup = beforeDrag
                selected = nil
            }
        default:
            break
        }
        record(beforeDrag)
    }

    // MARK: Style

    var currentColor: NSColor {
        get { tool == .highlight ? highlightColor : color }
        set {
            if tool == .highlight { highlightColor = newValue } else { color = newValue }
            if let editor { editor.textColor = newValue; return }
            guard let selected else { return }
            let old = markup
            markup.annotations[selected].color = newValue
            // The color picker reports every step of a drag; keep those as one undo step.
            if isRecoloring { changed() } else { record(old) }
            isRecoloring = true
        }
    }

    func setWidth(points: CGFloat) {
        width = points * screenshot.scale
        commitText()
        guard let selected else { return }
        let old = markup
        markup.annotations[selected].width = width
        record(old)
    }

    func setShadow(_ isOn: Bool) {
        hasShadow = isOn
        UserDefaults.standard.set(isOn, forKey: Self.shadowKey)
        commitText()
        guard let selected, markup.annotations[selected].tool.canCastShadow else { return }
        let old = markup
        markup.annotations[selected].hasShadow = isOn
        record(old)
    }

    // MARK: Text

    private func editText(at index: Int?, origin: CGPoint = .zero) {
        let item = index.map { markup.annotations[$0] }
            ?? Annotation(tool: .text, start: origin, end: origin, color: currentColor, width: width)
        let view = NSTextView(frame: CGRect(origin: item.start, size: CGSize(width: pixels(60), height: item.width * 8)))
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
        view.minSize = view.frame.size
        view.maxSize = CGSize(width: 1e6, height: 1e6)
        view.font = item.font
        view.textColor = item.color
        view.insertionPointColor = item.color
        view.string = item.text
        view.wantsLayer = true
        view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        view.layer?.borderWidth = pixels(1)
        view.setAccessibilityLabel("Text marking")
        view.sizeToFit()
        editingIndex = index
        editor = view
        addSubview(view)
        window?.makeFirstResponder(view)
        needsDisplay = true
    }

    func commitText() {
        guard let view = editor else { return }
        editor = nil // first: removing the view ends editing and calls back here
        let index = editingIndex
        editingIndex = nil
        let old = markup
        let isEmpty = view.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let index {
            if isEmpty {
                markup.annotations.remove(at: index)
                selected = nil
            } else {
                markup.annotations[index].text = view.string
                markup.annotations[index].color = view.textColor ?? color
            }
        } else if !isEmpty {
            markup.annotations.append(Annotation(tool: .text, start: view.frame.origin, end: view.frame.origin,
                                                 color: view.textColor ?? color, width: width, text: view.string,
                                                 hasShadow: hasShadow))
            selected = markup.annotations.count - 1
        }
        view.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
        record(old)
    }

    func textDidEndEditing(_ notification: Notification) { commitText() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        commitText()
        return true
    }

    private let typingUndo = UndoManager()
    func undoManager(for view: NSTextView) -> UndoManager? { typingUndo }

    // MARK: Undo, delete

    private func record(_ old: Markup) {
        guard markup != old else { return }
        isRecoloring = false
        undoStack.append(old)
        redoStack = []
        changed()
    }

    private func changed() {
        if frame.size != markup.crop.size || bounds != markup.crop {
            setFrameSize(markup.crop.size)
            bounds = markup.crop
        }
        needsDisplay = true
        onChange()
    }

    @objc func undo(_ sender: Any?) {
        if editor != nil { typingUndo.undo(); return }
        guard drag == nil, let previous = undoStack.popLast() else { return }
        redoStack.append(markup)
        markup = previous
        selected = nil
        changed()
    }

    @objc func redo(_ sender: Any?) {
        if editor != nil { typingUndo.redo(); return }
        guard drag == nil, let next = redoStack.popLast() else { return }
        undoStack.append(markup)
        markup = next
        selected = nil
        changed()
    }

    @objc func delete(_ sender: Any?) {
        guard drag == nil, let index = selected else { return }
        let old = markup
        selected = nil
        markup.annotations.remove(at: index)
        record(old)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: delete(nil)
        case 53: selected = nil
        default: super.keyDown(with: event)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): editor != nil ? typingUndo.canUndo : !undoStack.isEmpty
        case #selector(redo(_:)): editor != nil ? typingUndo.canRedo : !redoStack.isEmpty
        case #selector(delete(_:)): selected != nil
        default: true
        }
    }
}
