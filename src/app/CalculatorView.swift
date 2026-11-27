import AppKit
import CoreGraphics

enum CalculatorScalePreset: Double, CaseIterable {
    case small = 0.75
    case standard = 1.0
    case large = 1.25

    var menuTitle: String {
        switch self {
        case .small: return "小 (75%)"
        case .standard: return "标准 (100%)"
        case .large: return "大 (125%)"
        }
    }
}

@MainActor
protocol CalculatorViewActionDelegate: AnyObject {
    func calculatorViewRequestSwitchModel()
    func calculatorViewDidSelectScale(_ scale: CalculatorScalePreset)
    func calculatorViewToggleAlwaysOnTop()
    func calculatorViewToggleMute()
    func calculatorViewColdRestart()
    func calculatorViewQuit()
    var currentScalePreset: CalculatorScalePreset { get }
    var isAlwaysOnTop: Bool { get }
}

@MainActor
final class CalculatorView: NSView {
    let model: CalculatorModelId
    let skin: LoadedSkin
    let engine: CalculatorEngineProtocol
    let soundEngine: SoundEngine
    let keyboardMapper = KeyboardMapper()

    weak var actionDelegate: CalculatorViewActionDelegate?

    private var activeMouseKey: SkinKey?
    private var mousePressedKeys: Set<KeyCoordinate> = []

    // Window drag state
    private var isDraggingWindow = false
    private var dragStartMouseLocation: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero

    // Nspire Touchpad state machine (mirrors Firebird Touchpad.qml)
    private var isTrackingTouchpad = false
    private var touchpadOriginImgPt: CGPoint = .zero
    private var touchpadIsDown = false
    private var touchpadContact = false
    private var touchpadNormX: Float = 0.5
    private var touchpadNormY: Float = 0.5
    private var touchpadHoldTimer: Timer?
    private var touchpadReleaseTimer: Timer?
    private let touchpadMoveThresholdPx: CGFloat = 5.0

    init(model: CalculatorModelId, skin: LoadedSkin, engine: CalculatorEngineProtocol, soundEngine: SoundEngine) {
        self.model = model
        self.skin = skin
        self.engine = engine
        self.soundEngine = soundEngine
        super.init(frame: NSRect(x: 0, y: 0, width: skin.definition.imageWidth, height: skin.definition.imageHeight))

        self.engine.onFrameReady = { [weak self] in
            DispatchQueue.main.async {
                self?.needsDisplay = true
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Coordinate Conversion

    private func viewPointToImagePoint(_ viewPt: NSPoint) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        let scaleX = skin.definition.imageWidth / Double(bounds.width)
        let scaleY = skin.definition.imageHeight / Double(bounds.height)
        return CGPoint(x: Double(viewPt.x) * scaleX, y: Double(viewPt.y) * scaleY)
    }

    private func imageRectToViewRect(_ imgRect: CGRect) -> NSRect {
        guard skin.definition.imageWidth > 0, skin.definition.imageHeight > 0 else { return .zero }
        let scaleX = Double(bounds.width) / skin.definition.imageWidth
        let scaleY = Double(bounds.height) / skin.definition.imageHeight
        return NSRect(
            x: imgRect.origin.x * scaleX,
            y: imgRect.origin.y * scaleY,
            width: imgRect.size.width * scaleX,
            height: imgRect.size.height * scaleY
        )
    }

    // MARK: - Transparency Pass-Through Hit Testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        let imgPt = viewPointToImagePoint(local)
        if skin.alpha(atImagePoint: imgPt) < 10 {
            return nil
        }
        return self
    }

    // MARK: - Mouse Input

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let local = convert(event.locationInWindow, from: nil)
        let imgPt = viewPointToImagePoint(local)

        if let tpDef = skin.definition.touchpadRect, tpDef.cgRect.contains(imgPt) {
            beginTouchpadTracking(at: imgPt, rect: tpDef.cgRect)
            return
        }

        if let key = skin.hitTestKey(atImagePoint: imgPt) {
            activeMouseKey = key
            let coord = KeyCoordinate(group: key.group, bit: key.bit)
            mousePressedKeys.insert(coord)
            engine.pressKey(group: key.group, bit: key.bit)
            soundEngine.playKeyDown()
            needsDisplay = true
            return
        }

        if let window {
            isDraggingWindow = true
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = window.frame.origin
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if isTrackingTouchpad, let tpDef = skin.definition.touchpadRect {
            let local = convert(event.locationInWindow, from: nil)
            let imgPt = viewPointToImagePoint(local)
            updateTouchpadDrag(at: imgPt, rect: tpDef.cgRect)
            return
        }

        if isDraggingWindow, let window {
            let current = NSEvent.mouseLocation
            let dx = current.x - dragStartMouseLocation.x
            let dy = current.y - dragStartMouseLocation.y
            window.setFrameOrigin(NSPoint(x: dragStartWindowOrigin.x + dx, y: dragStartWindowOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isTrackingTouchpad, let tpDef = skin.definition.touchpadRect {
            let local = convert(event.locationInWindow, from: nil)
            let imgPt = viewPointToImagePoint(local)
            endTouchpadTracking(at: imgPt, rect: tpDef.cgRect)
            return
        }

        if let key = activeMouseKey {
            activeMouseKey = nil
            let coord = KeyCoordinate(group: key.group, bit: key.bit)
            mousePressedKeys.remove(coord)
            engine.releaseKey(group: key.group, bit: key.bit)
            soundEngine.playKeyUp()
            needsDisplay = true
        }

        isDraggingWindow = false
    }

    // MARK: - Touchpad State Machine (Touchpad.qml parity)

    private func normalizedTouchpadPoint(_ imgPt: CGPoint, in rect: CGRect) -> (Float, Float) {
        let nx = Float(min(max((imgPt.x - rect.minX) / max(rect.width, 1), 0.0), 1.0))
        let ny = Float(min(max((imgPt.y - rect.minY) / max(rect.height, 1), 0.0), 1.0))
        return (nx, ny)
    }

    private func beginTouchpadTracking(at imgPt: CGPoint, rect: CGRect) {
        touchpadReleaseTimer?.invalidate()
        touchpadReleaseTimer = nil
        touchpadHoldTimer?.invalidate()

        isTrackingTouchpad = true
        touchpadOriginImgPt = imgPt
        touchpadIsDown = false
        touchpadContact = true

        let (nx, ny) = normalizedTouchpadPoint(imgPt, in: rect)
        touchpadNormX = nx
        touchpadNormY = ny
        engine.setTouchpad(x: nx, y: ny, contact: true, down: false)
        needsDisplay = true

        touchpadHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isTrackingTouchpad else { return }
                self.touchpadHoldTimer = nil
                self.touchpadIsDown = true
                self.touchpadContact = true
                self.engine.setTouchpad(x: self.touchpadNormX, y: self.touchpadNormY, contact: true, down: true)
                self.soundEngine.playKeyDown()
                self.needsDisplay = true
            }
        }
    }

    private func updateTouchpadDrag(at imgPt: CGPoint, rect: CGRect) {
        if abs(imgPt.x - touchpadOriginImgPt.x) > touchpadMoveThresholdPx ||
            abs(imgPt.y - touchpadOriginImgPt.y) > touchpadMoveThresholdPx {
            touchpadHoldTimer?.invalidate()
            touchpadHoldTimer = nil
        }

        let (nx, ny) = normalizedTouchpadPoint(imgPt, in: rect)
        touchpadNormX = nx
        touchpadNormY = ny
        touchpadContact = true
        engine.setTouchpad(x: nx, y: ny, contact: true, down: touchpadIsDown)
        needsDisplay = true
    }

    private func endTouchpadTracking(at imgPt: CGPoint, rect: CGRect) {
        let (nx, ny) = normalizedTouchpadPoint(imgPt, in: rect)
        touchpadNormX = nx
        touchpadNormY = ny
        isTrackingTouchpad = false

        if let holdTimer = touchpadHoldTimer, holdTimer.isValid {
            holdTimer.invalidate()
            touchpadHoldTimer = nil
            // Quick tap -> pulse down for 100ms
            touchpadIsDown = true
            touchpadContact = true
            engine.setTouchpad(x: nx, y: ny, contact: true, down: true)
            soundEngine.playKeyDown()
            needsDisplay = true

            touchpadReleaseTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.touchpadReleaseTimer = nil
                    self.touchpadIsDown = false
                    self.touchpadContact = false
                    self.engine.setTouchpad(x: self.touchpadNormX, y: self.touchpadNormY, contact: false, down: false)
                    self.soundEngine.playKeyUp()
                    self.needsDisplay = true
                }
            }
        } else {
            let wasDown = touchpadIsDown
            touchpadIsDown = false
            touchpadContact = false
            engine.setTouchpad(x: nx, y: ny, contact: false, down: false)
            if wasDown {
                soundEngine.playKeyUp()
            }
            needsDisplay = true
        }
    }

    // MARK: - Keyboard Input

    override func keyDown(with event: NSEvent) {
        if keyboardMapper.handleKeyDown(event: event, model: model, engine: engine, soundEngine: soundEngine) {
            needsDisplay = true
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if keyboardMapper.handleKeyUp(event: event, engine: engine, soundEngine: soundEngine) {
            needsDisplay = true
            return
        }
        super.keyUp(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        if keyboardMapper.handleFlagsChanged(event: event, model: model, engine: engine, soundEngine: soundEngine) {
            needsDisplay = true
            return
        }
        super.flagsChanged(with: event)
    }

    func releaseAllInputs() {
        if let key = activeMouseKey {
            activeMouseKey = nil
            engine.releaseKey(group: key.group, bit: key.bit)
        }
        mousePressedKeys.removeAll()
        keyboardMapper.releaseAll(engine: engine)
        touchpadHoldTimer?.invalidate()
        touchpadHoldTimer = nil
        touchpadReleaseTimer?.invalidate()
        touchpadReleaseTimer = nil
        if isTrackingTouchpad || touchpadIsDown || touchpadContact {
            isTrackingTouchpad = false
            touchpadIsDown = false
            touchpadContact = false
            engine.setTouchpad(x: touchpadNormX, y: touchpadNormY, contact: false, down: false)
        }
        isDraggingWindow = false
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // 1. Draw calculator skin image
        skin.skinImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)

        // 2. Draw live LCD framebuffer
        if let lcdCG = engine.copyLCDFramebuffer() {
            let targetRect = imageRectToViewRect(skin.definition.lcdRect.cgRect)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = (skin.definition.lcdPixelWidth <= 128) ? .none : .high
            let lcdNS = NSImage(cgImage: lcdCG, size: targetRect.size)
            lcdNS.draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }

        // 3. Draw pressed key highlights
        let allPressed = mousePressedKeys.union(keyboardMapper.pressedKeyCoords)
        if !allPressed.isEmpty {
            NSColor.black.withAlphaComponent(0.28).setFill()
            for coord in allPressed {
                for key in skin.keys(forGroup: coord.group, bit: coord.bit) {
                    let keyRect = imageRectToViewRect(key.cgRect)
                    let radius = min(4.0, min(keyRect.width, keyRect.height) * 0.2)
                    NSBezierPath(roundedRect: keyRect, xRadius: radius, yRadius: radius).fill()
                }
            }
        }

        // 4. Draw subtle Nspire touchpad contact/click indicator
        if (touchpadContact || touchpadIsDown), let tpDef = skin.definition.touchpadRect {
            let tpRect = imageRectToViewRect(tpDef.cgRect)
            let cx = tpRect.minX + CGFloat(touchpadNormX) * tpRect.width
            let cy = tpRect.minY + CGFloat(touchpadNormY) * tpRect.height
            let dotSize: CGFloat = touchpadIsDown ? 11 : 9
            let dotRect = NSRect(x: cx - dotSize / 2, y: cy - dotSize / 2, width: dotSize, height: dotSize)
            let dotColor = touchpadIsDown
                ? NSColor(calibratedRed: 0.93, green: 0.95, blue: 0.0, alpha: 0.72)
                : NSColor(calibratedRed: 0.50, green: 0.50, blue: 1.0, alpha: 0.65)
            dotColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }
    }

    // MARK: - Right-Click Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu(title: "RealCalc")

        let switchItem = NSMenuItem(title: "切换计算器…", action: #selector(menuSwitchModel), keyEquivalent: "k")
        switchItem.keyEquivalentModifierMask = [.command]
        switchItem.target = self
        menu.addItem(switchItem)

        let sizeRoot = NSMenuItem(title: "尺寸", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu(title: "尺寸")
        let currentScale = actionDelegate?.currentScalePreset ?? .standard
        for preset in CalculatorScalePreset.allCases {
            let item = NSMenuItem(title: preset.menuTitle, action: #selector(menuSelectScale(_:)), keyEquivalent: "")
            item.representedObject = preset.rawValue
            item.state = (preset == currentScale) ? .on : .off
            item.target = self
            sizeMenu.addItem(item)
        }
        sizeRoot.submenu = sizeMenu
        menu.addItem(sizeRoot)

        let topItem = NSMenuItem(title: "窗口置顶", action: #selector(menuToggleAlwaysOnTop), keyEquivalent: "t")
        topItem.keyEquivalentModifierMask = [.command]
        topItem.state = (actionDelegate?.isAlwaysOnTop == true) ? .on : .off
        topItem.target = self
        menu.addItem(topItem)

        let soundItem = NSMenuItem(title: "按键音效", action: #selector(menuToggleMute), keyEquivalent: "m")
        soundItem.keyEquivalentModifierMask = [.command]
        soundItem.state = soundEngine.isMuted ? .off : .on
        soundItem.target = self
        menu.addItem(soundItem)

        let resetItem = NSMenuItem(title: "冷重启计算器", action: #selector(menuColdRestart), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 RealCalc", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func menuSwitchModel() {
        actionDelegate?.calculatorViewRequestSwitchModel()
    }

    @objc private func menuSelectScale(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? Double,
              let preset = CalculatorScalePreset(rawValue: raw) else {
            return
        }
        actionDelegate?.calculatorViewDidSelectScale(preset)
    }

    @objc private func menuToggleAlwaysOnTop() {
        actionDelegate?.calculatorViewToggleAlwaysOnTop()
    }

    @objc private func menuToggleMute() {
        actionDelegate?.calculatorViewToggleMute()
    }

    @objc private func menuColdRestart() {
        actionDelegate?.calculatorViewColdRestart()
    }

    @objc private func menuQuit() {
        actionDelegate?.calculatorViewQuit()
    }
}
