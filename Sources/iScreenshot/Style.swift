import AppKit

/// Which tools use which style. `.select` stands for "nothing selected", where everything can be set.
extension Tool {
    var usesColor: Bool { self != .blur && self != .crop }
    var usesWidth: Bool { usesColor && self != .highlight }
    /// Highlighter and blur lie flat on the image.
    var usesShadow: Bool { usesWidth }
}

enum StyleChange {
    case color(NSColor)
    case width(CGFloat) // image pixels
    case shadow(Bool)
}

extension Annotation {
    /// Ignores a style this marking does not use.
    mutating func apply(_ change: StyleChange) {
        switch change {
        case .color(let value): if tool.usesColor { color = value }
        case .width(let value): if tool.usesWidth { width = value }
        case .shadow(let value): if tool.usesShadow { hasShadow = value }
        }
    }
}

/// The style new markings get. The shadow choice is remembered between launches.
struct CurrentStyle {
    private static let shadowKey = "markingShadow"
    private var color = NSColor.systemRed
    private var highlightColor = NSColor.systemYellow
    private var width: CGFloat
    private var hasShadow: Bool
    private let preferences: UserDefaults

    init(scale: CGFloat, preferences: UserDefaults) {
        width = 4 * scale
        self.preferences = preferences
        hasShadow = preferences.object(forKey: Self.shadowKey) as? Bool ?? true
    }

    func newMarking(_ tool: Tool, at point: CGPoint) -> Annotation {
        Annotation(tool: tool, start: point, end: point, color: tool == .highlight ? highlightColor : color,
                   width: width, hasShadow: hasShadow && tool.usesShadow)
    }

    mutating func apply(_ change: StyleChange, for tool: Tool) {
        switch change {
        case .color(let value):
            if tool == .highlight { highlightColor = value } else if tool.usesColor { color = value }
        case .width(let value):
            if tool.usesWidth { width = value }
        case .shadow(let value):
            guard tool.usesShadow else { return }
            hasShadow = value
            preferences.set(value, forKey: Self.shadowKey)
        }
    }
}
