import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var statusItem: NSStatusItem?
    private var editors: [EditorWindowController] = []
    private var isCapturing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "iScreenshot")
        item.menu = makeStatusMenu()
        statusItem = item
        registerHotKey()
    }

    // MARK: Menus

    private func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector, key: String = "",
                 modifiers: NSEvent.ModifierFlags = .command) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        menu.addItem(.sectionHeader(title: "Capture"))
        add("Area or Window", "rectangle.dashed", #selector(captureArea), key: "c", modifiers: [.control, .shift])
        add("Full Screen", "display", #selector(captureFullScreen))
        menu.addItem(.separator())
        add("Open Image…", "photo", #selector(openDocument(_:)))
        menu.addItem(.separator())
        add("Launch at Login", "arrow.up.forward.app", #selector(toggleLaunchAtLogin))
        add("Quit iScreenshot", "power", #selector(NSApplication.terminate(_:)), key: "q")
        return menu
    }

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("iScreenshot", [("Quit iScreenshot", #selector(NSApplication.terminate(_:)), "q")])
        add("File", [
            ("Open…", #selector(openDocument(_:)), "o"),
            ("Save…", #selector(EditorWindowController.saveDocument(_:)), "s"),
            ("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add("Edit", [
            ("Undo", #selector(CanvasView.undo(_:)), "z"),
            ("Redo", #selector(CanvasView.redo(_:)), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Delete", #selector(NSText.delete(_:)), ""),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("View", [
            ("Actual Size", #selector(EditorWindowController.actualSize(_:)), "0"),
            ("Zoom to Fit", #selector(EditorWindowController.zoomToFit(_:)), "9"),
            ("Zoom In", #selector(EditorWindowController.zoomIn(_:)), "+"),
            ("Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-"),
        ])
        return main
    }

    // MARK: Launch at login

    /// macOS stores the setting, so the checkmark also follows changes made in System Settings.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleLaunchAtLogin) {
            switch SMAppService.mainApp.status {
            case .enabled: item.state = .on
            case .requiresApproval: item.state = .mixed
            default: item.state = .off
            }
        }
        return true
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else if service.status != .requiresApproval {
                try service.register()
            }
        } catch where service.status != .requiresApproval {
            return show("Launch at Login could not be changed", error.localizedDescription)
        } catch {}
        if service.status == .requiresApproval {
            show("Allow iScreenshot to open at login", "Turn on iScreenshot in the Login Items list that opens next.")
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    // MARK: Hotkey

    /// Carbon is still the only system hotkey API that needs no Accessibility permission.
    private func registerHotKey() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.captureArea() }
            return noErr
        }, 1, &pressed, nil, nil)
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(controlKey | shiftKey),
                                         EventHotKeyID(signature: 0x6953_6372, id: 1),
                                         GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr {
            show("Ctrl+Shift+C is not available", "Another app is using it. You can still capture from the menu bar icon.")
        }
    }

    // MARK: Capture

    @objc func captureArea() { capture(["-i"]) }

    @objc func captureFullScreen() {
        // The display under the pointer, in the top-left-origin coordinates screencapture expects.
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        let r = CGDisplayBounds(id)
        // Give the menu time to fade so it is not in the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
            capture(["-R\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))"])
        }
    }

    private func capture(_ arguments: [String]) {
        guard !isCapturing else { return }
        guard CGPreflightScreenCaptureAccess() else { return askForPermission() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        let clipboardBefore = NSPasteboard.general.changeCount
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments + ["-t", "png", file.path]
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { _ in
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async { [self] in
                isCapturing = false
                finishCapture(file, clipboardBefore: clipboardBefore, message: message)
            }
        }
        do {
            try process.run()
            isCapturing = true
        } catch {
            show("The screen could not be captured", error.localizedDescription)
        }
    }

    private func finishCapture(_ file: URL, clipboardBefore: Int, message: String) {
        var data = try? Data(contentsOf: file)
        try? FileManager.default.removeItem(at: file)
        // screencapture uses the clipboard instead of the file if Ctrl, part of our hotkey, is still held down.
        let clipboard = NSPasteboard.general
        if data == nil, clipboard.changeCount != clipboardBefore {
            data = clipboard.data(forType: .png) ?? clipboard.data(forType: .tiff)
        }
        guard let data else {
            if !message.isEmpty { show("The screen could not be captured", message) }
            return // Esc
        }
        guard let screenshot = Screenshot(data: data) else {
            return show("The screen could not be captured", "The captured image could not be read.")
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        openEditor(screenshot, title: "Screenshot \(formatter.string(from: Date()))", isUnsaved: true)
    }

    private func askForPermission() {
        CGRequestScreenCaptureAccess() // also adds the app to the list in System Settings
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "iScreenshot needs Screen Recording permission"
        alert.informativeText = "Turn on iScreenshot under Privacy & Security → Screen & System Audio Recording, then quit and reopen it."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    // MARK: Editors

    @objc func openDocument(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let screenshot = Screenshot(data: try Data(contentsOf: url)) else {
                return show("The image could not be opened", "\(url.lastPathComponent) is not an image this app can read.")
            }
            openEditor(screenshot, title: url.lastPathComponent, isUnsaved: false)
        } catch {
            show("The image could not be opened", error.localizedDescription)
        }
    }

    func openEditor(_ screenshot: Screenshot, title: String, isUnsaved: Bool) {
        let editor = EditorWindowController(screenshot, title: title, isUnsaved: isUnsaved)
        editor.onClose = { [weak self] closed in
            guard let self else { return }
            editors.removeAll { $0 === closed }
            if editors.isEmpty { NSApp.setActivationPolicy(.accessory) }
        }
        editors.append(editor)
        NSApp.setActivationPolicy(.regular) // Dock icon and menu bar only while something is open
        editor.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard editors.contains(where: \.isUnsaved) else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Quit and lose unsaved screenshots?"
        alert.informativeText = "At least one open screenshot has not been copied or saved."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    private func show(_ title: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
