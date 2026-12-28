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
    /// True while the image exists only in this window.
    private(set) var isUnsaved: Bool { didSet { window?.isDocumentEdited = isUnsaved } }
    var onClose: (EditorWindowController) -> Void = { _ in }

    init(_ screenshot: Screenshot, title: String, isUnsaved: Bool) {
        canvas = CanvasView(screenshot)
        self.isUnsaved = isUnsaved
        let visible = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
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
        window.center()
        zoomToFit(nil)
        canvas.onChange = { [weak self] in self?.isUnsaved = true }
        window.initialFirstResponder = canvas
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func makeToolbar() -> NSView {
        let tools = NSSegmentedControl(
            images: Self.tools.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.name)! },
            trackingMode: .selectOne, target: self, action: #selector(pickTool(_:)))
        for (index, item) in Self.tools.enumerated() { tools.setToolTip(item.name, forSegment: index) }
        tools.selectedSegment = Self.tools.firstIndex { $0.tool == canvas.tool }!
        tools.setAccessibilityLabel("Tool")

        colorWell.color = canvas.currentColor
        colorWell.target = self
        colorWell.action = #selector(pickColor(_:))
        colorWell.toolTip = "Color"
        colorWell.setAccessibilityLabel("Color")

        let widths = NSSegmentedControl(labels: Self.widths.map(\.name), trackingMode: .selectOne,
                                        target: self, action: #selector(pickWidth(_:)))
        widths.selectedSegment = 1
        widths.setAccessibilityLabel("Thickness and text size")

        let shadow = NSButton(checkboxWithTitle: "Shadow", target: self, action: #selector(pickShadow(_:)))
        shadow.state = canvas.hasShadow ? .on : .off
        shadow.toolTip = "Shadow behind arrows, shapes, text and steps"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = NSStackView(views: [
            tools, colorWell, widths, shadow, spacer,
            NSButton(title: "Copy", target: self, action: #selector(copy(_:))),
            NSButton(title: "Save…", target: self, action: #selector(saveDocument(_:))),
        ])
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        bar.setHuggingPriority(.required, for: .vertical)
        return bar
    }

    @objc private func pickTool(_ sender: NSSegmentedControl) {
        canvas.tool = Self.tools[sender.selectedSegment].tool
        colorWell.color = canvas.currentColor
    }

    @objc private func pickColor(_ sender: NSColorWell) { canvas.currentColor = sender.color }

    @objc private func pickWidth(_ sender: NSSegmentedControl) {
        canvas.setWidth(points: Self.widths[sender.selectedSegment].points)
    }

    @objc private func pickShadow(_ sender: NSButton) { canvas.setShadow(sender.state == .on) }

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
        canvas.commitText()
        guard let png = canvas.screenshot.export(canvas.markup, as: .png),
              let tiff = canvas.screenshot.export(canvas.markup, as: .tiff) else { return showExportFailure() }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setData(tiff, forType: .tiff)
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.writeObjects([item]) { isUnsaved = false } else { showExportFailure() }
    }

    @objc func saveDocument(_ sender: Any?) { save(thenClose: false) }

    private func save(thenClose: Bool) {
        guard let window else { return }
        canvas.commitText()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.showsContentTypes = true
        panel.nameFieldStringValue = (window.title as NSString).deletingPathExtension
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            let type = UTType(filenameExtension: url.pathExtension) == .jpeg ? UTType.jpeg : .png
            guard let data = canvas.screenshot.export(canvas.markup, as: type) else { return showExportFailure() }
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
        canvas.commitText()
        guard isUnsaved else { return true }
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
