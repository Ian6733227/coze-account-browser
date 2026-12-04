import AppKit
final class AccountTableView: NSTableView {
    var contextMenu: ((NSEvent) -> NSMenu?)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let press = NSPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        press.minimumPressDuration = 0.6
        addGestureRecognizer(press)
    }
    required init?(coder: NSCoder) { nil }
    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?(event) }
    @objc private func longPress(_ sender: NSPressGestureRecognizer) {
        guard sender.state == .began, let event = NSApp.currentEvent, let menu = contextMenu?(event) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 && event.modifierFlags.contains(.control), selectedRow >= 0 {
            let point = rect(ofRow: selectedRow).origin
            if let menuEvent = NSEvent.mouseEvent(with: .rightMouseDown, location: convert(point, to: nil), modifierFlags: [], timestamp: event.timestamp, windowNumber: window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1), let menu = contextMenu?(menuEvent) {
                NSMenu.popUpContextMenu(menu, with: menuEvent, for: self)
            }
            return
        }
        super.keyDown(with: event)
    }
}
