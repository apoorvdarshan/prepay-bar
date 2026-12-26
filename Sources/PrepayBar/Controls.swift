import AppKit

// Small pieces that keep the window's code short. AppKit rather than SwiftUI, which
// costs about 15 MB more for the same window.

private final class Handler: NSObject {
    static nonisolated(unsafe) var key: UInt8 = 0
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

extension NSControl {
    func onAction(_ run: @escaping () -> Void) {
        let handler = Handler(run)
        objc_setAssociatedObject(self, &Handler.key, handler, .OBJC_ASSOCIATION_RETAIN)
        target = handler
        action = #selector(Handler.fire)
    }
}

@MainActor
enum Make {
    static func label(_ text: String, small: Bool = false, secondary: Bool = false, wraps: Bool = false) -> NSTextField {
        let label = wraps ? NSTextField(wrappingLabelWithString: text) : NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: small ? 11 : 13)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.isSelectable = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    static func button(_ title: String, _ run: @escaping () -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.onAction(run)
        return button
    }

    static func toggle(_ name: String, _ isOn: Bool, _ run: @escaping (Bool) -> Void) -> NSView {
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.state = isOn ? .on : .off
        toggle.setAccessibilityLabel(name)
        toggle.onAction { [unowned toggle] in run(toggle.state == .on) }
        return row(name, toggle)
    }

    /// Nil draws a separator.
    static func menu<Value: Equatable>(_ name: String, _ options: [(title: String, value: Value)?], _ selected: Value,
                                       enabled: Bool = true, _ run: @escaping (Value) -> Void) -> NSView {
        let menu = NSPopUpButton()
        // Added one by one because addItems(withTitles:) drops equal titles, and Google
        // calls every first account "My Billing Account".
        for option in options {
            if let option {
                menu.menu!.addItem(NSMenuItem(title: option.title, action: nil, keyEquivalent: ""))
            } else {
                menu.menu!.addItem(.separator())
            }
        }
        menu.selectItem(at: options.firstIndex { $0?.value == selected } ?? 0)
        menu.isEnabled = enabled
        menu.setAccessibilityLabel(name)
        menu.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        menu.onAction { [unowned menu] in
            if options.indices.contains(menu.indexOfSelectedItem), let option = options[menu.indexOfSelectedItem] { run(option.value) }
        }
        return row(name, menu)
    }

    static func row(_ name: String, _ control: NSView) -> NSView {
        line([label(name), NSView(), control])
    }

    static func line(_ views: [NSView]) -> NSStackView {
        let line = NSStackView(views: views)
        line.spacing = 8
        for view in views where type(of: view) == NSView.self { view.setContentHuggingPriority(.init(1), for: .horizontal) }
        return line
    }

    static func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let column = NSStackView(views: views)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = spacing
        for view in views { view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
        return column
    }

    /// A rounded group of rows with lines between them, like System Settings.
    static func card(_ rows: [NSView]) -> NSView {
        var views: [NSView] = []
        for row in rows {
            if !views.isEmpty {
                let line = NSBox()
                line.boxType = .separator
                views.append(line)
            }
            views.append(row)
        }
        let content = column(views, spacing: 9)
        let card = NSBox()
        card.boxType = .custom
        card.titlePosition = .noTitle
        card.borderWidth = 0
        card.cornerRadius = 10
        card.fillColor = .quaternarySystemFill
        card.contentViewMargins = .zero
        content.translatesAutoresizingMaskIntoConstraints = false
        card.contentView!.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.contentView!.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: card.contentView!.trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: card.contentView!.topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: card.contentView!.bottomAnchor, constant: -10),
        ])
        return card
    }
}
