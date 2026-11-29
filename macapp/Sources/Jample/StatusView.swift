import AppKit

/// The native screen shown while the server isn't ready: starting, stopping, or a problem with
/// a way out (buttons).
final class StatusView: NSView {
    struct Action {
        let title: String
        let isPrimary: Bool
        let handler: () -> Void
    }

    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let buttons = NSStackView()
    private let logScroll = NSScrollView()
    private let logText = NSTextView()
    private var handlers: [() -> Void] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 96).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 96).isActive = true

        titleLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        titleLabel.alignment = .center
        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        detailLabel.preferredMaxLayoutWidth = 460
        detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 460).isActive = true

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false

        buttons.orientation = .horizontal
        buttons.spacing = 12

        logText.isEditable = false
        logText.isSelectable = true
        logText.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logText.textColor = .secondaryLabelColor
        logText.backgroundColor = .textBackgroundColor
        logText.textContainerInset = NSSize(width: 6, height: 6)
        logText.isVerticallyResizable = true
        logText.autoresizingMask = [.width]
        logScroll.documentView = logText
        logScroll.hasVerticalScroller = true
        logScroll.borderType = .bezelBorder
        logScroll.widthAnchor.constraint(equalToConstant: 560).isActive = true
        logScroll.heightAnchor.constraint(equalToConstant: 160).isActive = true

        let stack = NSStackView(views: [icon, titleLabel, detailLabel, spinner, buttons, logScroll])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.setCustomSpacing(20, after: icon)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    func show(title: String, detail: String = "", busy: Bool = false, actions: [Action] = [], log: String? = nil) {
        titleLabel.stringValue = title
        detailLabel.stringValue = detail
        detailLabel.isHidden = detail.isEmpty
        busy ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)

        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        handlers = actions.map(\.handler)
        for (i, action) in actions.enumerated() {
            let button = NSButton(title: action.title, target: self, action: #selector(buttonPressed(_:)))
            button.tag = i
            button.bezelStyle = .rounded
            button.controlSize = .large
            if action.isPrimary { button.keyEquivalent = "\r" }
            buttons.addArrangedSubview(button)
        }
        buttons.isHidden = actions.isEmpty

        let trimmed = log?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        logText.string = trimmed
        logScroll.isHidden = trimmed.isEmpty
        if !trimmed.isEmpty { logText.scrollToEndOfDocument(nil) }
    }

    @objc private func buttonPressed(_ sender: NSButton) {
        guard handlers.indices.contains(sender.tag) else { return }
        handlers[sender.tag]()
    }
}
