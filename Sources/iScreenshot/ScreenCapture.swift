import AppKit

/// Runs Apple's screencapture tool and reports how it went.
@MainActor
enum ScreenCapture {
    enum Outcome {
        case image(Screenshot)
        case canceled
        case failed(String)
    }

    static func run(_ arguments: [String]) async -> Outcome {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let clipboard = NSPasteboard.general
        let clipboardBefore = clipboard.changeCount
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments + ["-t", "png", file.path]
        let errors = Pipe()
        process.standardError = errors
        do {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in done.resume() }
                do { try process.run() } catch {
                    process.terminationHandler = nil
                    done.resume(throwing: error)
                }
            }
        } catch {
            return .failed(error.localizedDescription)
        }
        let changed = clipboard.changeCount != clipboardBefore
        return outcome(file: try? Data(contentsOf: file),
                       newClipboard: changed ? clipboard.data(forType: .png) ?? clipboard.data(forType: .tiff) : nil,
                       message: String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    /// screencapture uses the clipboard instead of the file if Ctrl, part of our hotkey, is still held down.
    /// No image and no message means the user pressed Esc.
    static func outcome(file: Data?, newClipboard: Data?, message: String) -> Outcome {
        guard let data = file ?? newClipboard else { return message.isEmpty ? .canceled : .failed(message) }
        guard let screenshot = Screenshot(data: data) else { return .failed("The captured image could not be read.") }
        return .image(screenshot)
    }
}
