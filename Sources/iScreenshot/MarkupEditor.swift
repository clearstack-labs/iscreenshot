import CoreGraphics

/// Owns the markup and every way it can change: undo, redo, selection and the drag in progress.
/// Each finished edit is exactly one undo step, and an edit that changes nothing is none.
struct MarkupEditor {
    private(set) var markup: Markup
    var selected: Int? { didSet { lastStepMerges = false } }
    /// Goes up with every finished edit, undo and redo.
    private(set) var revision = 0

    private var undoStack: [Markup] = []
    private var redoStack: [Markup] = []
    private var beforeDrag: Markup?
    private var lastStepMerges = false

    init(crop: CGRect) { markup = Markup(crop: crop) }

    var selectedMarking: Annotation? { selected.map { markup.annotations[$0] } }
    var isDragging: Bool { beforeDrag != nil }
    var canUndo: Bool { !isDragging && !undoStack.isEmpty }
    var canRedo: Bool { !isDragging && !redoStack.isEmpty }

    /// Consecutive `merging` changes to one selection become a single undo step.
    mutating func change(merging: Bool = false, _ body: (inout Markup) -> Void) {
        let old = markup
        body(&markup)
        guard !isDragging, markup != old else { return }
        if !(merging && lastStepMerges) { undoStack.append(old) }
        redoStack = []
        lastStepMerges = merging
        revision += 1
    }

    mutating func changeSelected(merging: Bool = false, _ body: (inout Annotation) -> Void) {
        guard let selected else { return }
        change(merging: merging) { body(&$0.annotations[selected]) }
    }

    mutating func add(_ marking: Annotation) {
        change { $0.annotations.append(marking) }
        selected = markup.annotations.count - 1
    }

    mutating func removeSelected() {
        guard !isDragging, let index = selected else { return }
        selected = nil
        change { $0.annotations.remove(at: index) }
    }

    /// Everything changed until `endDrag` is one undo step.
    mutating func beginDrag() { beforeDrag = markup }

    /// Takes the drag back if it left the selected marking too small to see.
    mutating func endDrag(minimumSize: CGFloat = 0) {
        guard let before = beforeDrag else { return }
        beforeDrag = nil
        var after = markup
        if let marking = selectedMarking, marking.isSmaller(than: minimumSize) {
            after = before
            if before.annotations.count < markup.annotations.count { selected = nil }
        }
        markup = before
        change { $0 = after }
    }

    mutating func undo() {
        guard canUndo, let previous = undoStack.popLast() else { return }
        redoStack.append(markup)
        restore(previous)
    }

    mutating func redo() {
        guard canRedo, let next = redoStack.popLast() else { return }
        undoStack.append(markup)
        restore(next)
    }

    private mutating func restore(_ other: Markup) {
        selected = nil
        markup = other
        revision += 1
    }
}
