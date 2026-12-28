import AppKit
import UniformTypeIdentifiers

/// Keeps an image smaller than the window centered.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let size = documentView?.frame.size else { return rect }
        if size.width < rect.width { rect.origin.x = (size.width - rect.width) / 2 }
        if size.height < rect.height { rect.origin.y = (size.height - rect.height) / 2 }
        return rect
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private static let tools: [(tool: Tool, symbol: String, name: String)] = [
        (.select, "cursorarrow", "Select and move"), (.arrow, "arrow.up.right", "Arrow"),
        (.rectangle, "rectangle", "Rectangle"), (.ellipse, "circle", "Ellipse"),
        (.text, "textformat", "Text"), (.highlight, "highlighter", "Highlighter"),
        (.step, "1.circle.fill", "Numbered step"), (.blur, "drop.fill", "Blur"), (.crop, "crop", "Crop"),
    ]
    private static let widths: [(points: CGFloat, name: String)] = [(2, "Thin"), (4, "Medium"), (8, "Thick")]

    private let canvas: CanvasView
    private let scrollView = NSScrollView()
    private let colorWell = NSColorWell(style: .minimal)
    private let widthControl = NSSegmentedControl(labels: widths.map(\.name), trackingMode: .selectOne, target: nil, action: nil)
    private let shadowBox = NSButton(checkboxWithTitle: "Shadow", target: nil, action: nil)
    private let copyButton = NSButton(title: "", target: nil, action: #selector(copy(_:)))
    var pasteboard = NSPasteboard.general // replaced in tests
    private var isUnsaved: Bool { didSet { window?.isDocumentEdited = isUnsaved } }
    /// True while the image exists only in this window. Finishes open text first, so that counts too.
    var hasUnsavedWork: Bool {
        canvas.commitText()
        return isUnsaved
    }
    var onClose: (EditorWindowController) -> Void = { _ in }

    /// Opens beside `mouse`, on the same display, or centered without it.
    init(_ screenshot: Screenshot, title: String, isUnsaved: Bool, near mouse: NSPoint? = nil,
         preferences: UserDefaults = .standard) {
        canvas = CanvasView(screenshot, preferences: preferences)
        self.isUnsaved = isUnsaved
        let screen = mouse.flatMap { mouse in NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let imageSize = NSSize(width: screenshot.fullRect.width / screenshot.scale,
                               height: screenshot.fullRect.height / screenshot.scale)
        let size = NSSize(width: min(max(imageSize.width + 40, 780), visible.width * 0.9),
                          height: min(max(imageSize.height + 90, 420), visible.height * 0.9))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(width: 780, height: 300)
        window.isDocumentEdited = isUnsaved

        scrollView.contentView = CenteringClipView()
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.05
        scrollView.maxMagnification = 8
        scrollView.backgroundColor = .underPageBackgroundColor

        let stack = NSStackView(views: [makeToolbar(), scrollView])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .width
        window.contentView = stack
        window.layoutIfNeeded()
        if let mouse {
            window.setFrameOrigin(Self.origin(for: window.frame.size, near: mouse, in: visible))
        } else {
            window.center()
        }
        zoomToFit(nil)
        canvas.onChange = { [weak self] in
            self?.isUnsaved = true
            self?.showCopied(false)
        }
        canvas.onTyping = { [weak self] in self?.showCopied(false) }
        canvas.onStyleChange = { [weak self] in self?.showStyle() }
        showStyle()
        window.initialFirstResponder = canvas
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Puts the window's top left corner just below and right of the mouse, moved as needed to stay inside `visible`.
    static func origin(for size: NSSize, near mouse: NSPoint, in visible: NSRect) -> NSPoint {
        NSPoint(x: max(visible.minX, min(mouse.x + 20, visible.maxX - size.width)),
                y: min(visible.maxY - size.height, max(mouse.y - 20 - size.height, visible.minY)))
    }

    private func makeToolbar() -> NSView {
        let tools = NSSegmentedControl(
            images: Self.tools.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.name)! },
            trackingMode: .selectOne, target: self, action: #selector(pickTool(_:)))
        for (index, item) in Self.tools.enumerated() { tools.setToolTip(item.name, forSegment: index) }
        tools.selectedSegment = Self.tools.firstIndex { $0.tool == canvas.tool }!
        tools.setAccessibilityLabel("Tool")

        colorWell.target = self
        colorWell.action = #selector(pickColor(_:))
        colorWell.toolTip = "Color"
        colorWell.setAccessibilityLabel("Color")

        widthControl.target = self
        widthControl.action = #selector(pickWidth(_:))
        widthControl.setAccessibilityLabel("Thickness and text size")

        shadowBox.target = self
        shadowBox.action = #selector(pickShadow(_:))
        shadowBox.toolTip = "Shadow behind arrows, shapes, text and steps"

        copyButton.target = self
        copyButton.imagePosition = .imageOnly
        showCopied(false)

        let saveButton = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)!,
                                  target: self, action: #selector(saveDocument(_:)))
        saveButton.toolTip = "Save…"
        saveButton.setAccessibilityLabel("Save…")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = NSStackView(views: [
            tools, colorWell, widthControl, shadowBox, spacer,
            copyButton, saveButton,
        ])
        for button in [copyButton, saveButton] { button.widthAnchor.constraint(equalToConstant: 40).isActive = true } // no shift when the icon changes
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        bar.setHuggingPriority(.required, for: .vertical)
        return bar
    }

    private func showCopied(_ isCopied: Bool) {
        let label = isCopied ? "Copied" : "Copy"
        copyButton.image = NSImage(systemSymbolName: isCopied ? "checkmark" : "doc.on.doc", accessibilityDescription: nil)
        copyButton.toolTip = label
        copyButton.setAccessibilityLabel(label)
    }

    /// Makes the toolbar match the open text, the selected marking or the active tool.
    private func showStyle() {
        let style = canvas.styleSource
        if colorWell.color != style.color { colorWell.color = style.color }
        colorWell.isEnabled = style.tool.usesColor
        widthControl.selectedSegment = Self.widths.firstIndex { $0.points * canvas.screenshot.scale == style.width } ?? -1
        widthControl.isEnabled = style.tool.usesWidth
        shadowBox.state = style.hasShadow ? .on : .off
        shadowBox.isEnabled = style.tool.usesShadow
    }

    @objc private func pickTool(_ sender: NSSegmentedControl) { canvas.tool = Self.tools[sender.selectedSegment].tool }

    @objc private func pickColor(_ sender: NSColorWell) { canvas.setStyle(.color(sender.color)) }

    @objc private func pickWidth(_ sender: NSSegmentedControl) {
        canvas.setStyle(.width(Self.widths[sender.selectedSegment].points * canvas.screenshot.scale))
    }

    @objc private func pickShadow(_ sender: NSButton) { canvas.setStyle(.shadow(sender.state == .on)) }

    // MARK: Zoom

    @objc func zoomIn(_ sender: Any?) { scrollView.magnification *= 1.25; canvas.needsDisplay = true }
    @objc func zoomOut(_ sender: Any?) { scrollView.magnification /= 1.25; canvas.needsDisplay = true }
    @objc func actualSize(_ sender: Any?) { scrollView.magnification = 1 / canvas.screenshot.scale; canvas.needsDisplay = true }

    /// Never enlarges beyond actual size.
    @objc func zoomToFit(_ sender: Any?) {
        let available = scrollView.frame.size, size = canvas.markup.crop.size
        scrollView.magnification = min(available.width / size.width, available.height / size.height,
                                       1 / canvas.screenshot.scale)
        canvas.needsDisplay = true
    }

    // MARK: Copy, save, close

    @objc func copy(_ sender: Any?) {
        guard let png = canvas.screenshot.export(canvas.finishedMarkup(), as: .png) else { return showExportFailure() }
        pasteboard.clearContents()
        // macOS converts this to TIFF for apps that ask for it.
        guard pasteboard.setData(png, forType: .png) else { return showExportFailure() }
        isUnsaved = false
        // Stays clickable: another app may have replaced the clipboard since.
        showCopied(true)
    }

    @objc func saveDocument(_ sender: Any?) { save(thenClose: false) }

    private func save(thenClose: Bool) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.showsContentTypes = true
        panel.nameFieldStringValue = (window.title as NSString).deletingPathExtension
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            let type = UTType(filenameExtension: url.pathExtension) == .jpeg ? UTType.jpeg : .png
            guard let data = canvas.screenshot.export(canvas.finishedMarkup(), as: type) else { return showExportFailure() }
            do {
                try data.write(to: url, options: .atomic)
                isUnsaved = false
                if thenClose { close() }
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    private func showExportFailure() {
        let alert = NSAlert()
        alert.messageText = "The image could not be exported."
        alert.informativeText = "Your markings are still here. Try again, or crop to a smaller area."
        alert.runModal()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard hasUnsavedWork else { return true }
        let alert = NSAlert()
        alert.messageText = "Save this screenshot before closing?"
        alert.informativeText = "It has not been copied or saved since the last change."
        alert.addButton(withTitle: "Save…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don’t Save").hasDestructiveAction = true
        alert.beginSheetModal(for: sender) { [self] response in
            if response == .alertFirstButtonReturn {
                alert.window.orderOut(nil) // the save sheet cannot open over this one
                save(thenClose: true)
            } else if response == .alertThirdButtonReturn {
                close()
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) { onClose(self) }
}
