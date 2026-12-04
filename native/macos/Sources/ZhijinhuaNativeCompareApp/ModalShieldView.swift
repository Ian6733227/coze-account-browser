import AppKit

final class ModalShieldView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override var acceptsFirstResponder: Bool { true }
}