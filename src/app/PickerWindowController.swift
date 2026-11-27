import AppKit
import Foundation

@MainActor
private final class PickerWindow: NSWindow {
    var onEscapePressed: (() -> Void)?
    var onQuickSelectIndex: ((Int) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onEscapePressed?()
            return
        }
        if let chars = event.charactersIgnoringModifiers, let idx = Int(chars), (1...4).contains(idx) {
            onQuickSelectIndex?(idx - 1)
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
private final class PickerCardView: NSView {
    private let model: CalculatorModelId
    private let onSelect: (CalculatorModelId) -> Void
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { updateHoverAppearance() }
    }

    init(model: CalculatorModelId, onSelect: @escaping (CalculatorModelId) -> Void) {
        self.model = model
        self.onSelect = onSelect
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor

        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        if let skin = SkinManager.shared.skin(for: model) {
            imageView.image = skin.skinImage
        } else {
            imageView.image = NSImage(systemSymbolName: "function", accessibilityDescription: model.displayName)
        }

        let titleLabel = NSTextField(labelWithString: model.displayName)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail

        let subtitleLabel = NSTextField(labelWithString: model.subtitle)
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = NSColor.white.withAlphaComponent(0.58)
        subtitleLabel.alignment = .center

        addSubview(imageView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            imageView.heightAnchor.constraint(equalToConstant: 210),

            titleLabel.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.push()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.pop()
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onSelect(model)
        }
    }

    private func updateHoverAppearance() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.allowsImplicitAnimation = true
            if isHovered {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(0.13).cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
                layer?.borderWidth = 1.5
                animator().layer?.setAffineTransform(CGAffineTransform(scaleX: 1.025, y: 1.025))
            } else {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
                layer?.borderWidth = 1.0
                animator().layer?.setAffineTransform(.identity)
            }
        }
    }
}

@MainActor
final class PickerWindowController: NSWindowController {
    var onSelectModel: ((CalculatorModelId) -> Void)?
    var onDismissWithoutSelection: (() -> Void)?

    init() {
        let width: CGFloat = 760
        let height: CGFloat = 316
        let window = PickerWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.managed, .moveToActiveSpace]

        super.init(window: window)
        setupContent(in: window)

        window.onEscapePressed = { [weak self] in
            self?.dismissWithoutSelection()
        }
        window.onQuickSelectIndex = { [weak self] index in
            let models = CalculatorModelId.allCases
            guard models.indices.contains(index) else { return }
            self?.selectModel(models[index])
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makeRoundedMask(size: NSSize, radius: CGFloat) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor.black.setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: radius, yRadius: radius).fill()
        img.unlockFocus()
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        return img
    }

    private func setupContent(in window: NSWindow) {
        let effectView = NSVisualEffectView(frame: window.contentRect(forFrameRect: window.frame))
        effectView.material = .hudWindow
        effectView.state = .active
        effectView.blendingMode = .behindWindow
        effectView.appearance = NSAppearance(named: .darkAqua)
        effectView.maskImage = Self.makeRoundedMask(size: NSSize(width: 760, height: 316), radius: 20)
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 20
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1.0
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.alignment = .centerY
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        for model in CalculatorModelId.allCases {
            let card = PickerCardView(model: model) { [weak self] selected in
                self?.selectModel(selected)
            }
            card.translatesAutoresizingMaskIntoConstraints = false
            card.widthAnchor.constraint(equalToConstant: 170).isActive = true
            stack.addArrangedSubview(card)
        }

        effectView.addSubview(stack)
        NSLayoutConstraint.activate([
            effectView.widthAnchor.constraint(equalToConstant: 760),
            effectView.heightAnchor.constraint(equalToConstant: 316),
            stack.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -18),
            stack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -18)
        ])

        window.contentView = effectView
    }

    func showCentered() {
        guard let window else { return }
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.invalidateShadow()
    }

    private func selectModel(_ model: CalculatorModelId) {
        window?.orderOut(nil)
        onSelectModel?(model)
    }

    private func dismissWithoutSelection() {
        window?.orderOut(nil)
        onDismissWithoutSelection?()
    }
}
