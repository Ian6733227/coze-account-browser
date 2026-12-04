import AppKit
import NativeCompareCore

final class SidebarView: NSView {
    var onSelect: ((UUID) -> Void)?
    var onContext: ((NSEvent, UUID) -> Void)?
    private let stack = NSStackView()
    private let scroll = NSScrollView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        stack.orientation = .vertical
        stack.spacing = 4
        stack.alignment = .leading
        scroll.documentView = stack
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func applyTheme(colors: [String: String]) {
        layer?.backgroundColor = NSColor.fromHex(colors["sidebar"] ?? "#f7f7f5").cgColor
    }

    func render(accounts: [AccountRecord], numbers: [AccountRecord], collapsed: Bool, selected: UUID?) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for account in accounts {
            guard let number = numbers.firstIndex(where: { $0.id == account.id }).map({ $0 + 1 }) else { continue }
            let button = NSButton(title: collapsed ? "#\(number)" : "#\(number) \(account.displayName)", target: self, action: #selector(accountTapped(_:)))
            button.bezelStyle = .recessed
            button.setButtonType(.momentaryChange)
            button.identifier = NSUserInterfaceItemIdentifier(account.id.uuidString)
            if account.id == selected {
                button.contentTintColor = .controlAccentColor
            }
            stack.addArrangedSubview(button)
        }
    }

    @objc private func accountTapped(_ sender: NSButton) {
        guard let id = UUID(uuidString: sender.identifier?.rawValue ?? "") else { return }
        onSelect?(id)
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for view in stack.arrangedSubviews {
            if view.frame.contains(point), let button = view as? NSButton,
               let id = UUID(uuidString: button.identifier?.rawValue ?? "") {
                onContext?(event, id)
                return
            }
        }
    }
}