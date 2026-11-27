import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, CalculatorViewActionDelegate {
    private static let scaleDefaultsKey = "RealCalc.scalePreset"
    private static let alwaysOnTopDefaultsKey = "RealCalc.alwaysOnTop"
    private static let lastModelDefaultsKey = "RealCalc.lastModel"

    private var pickerController: PickerWindowController?
    private var calculatorWindow: CalculatorWindow?
    private var calculatorView: CalculatorView?
    private var currentEngine: CalculatorEngineProtocol?
    private var currentModel: CalculatorModelId?

    private(set) var currentScalePreset: CalculatorScalePreset = .standard
    private(set) var isAlwaysOnTop: Bool = false

    private var alwaysOnTopMenuItem: NSMenuItem?
    private var muteMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let savedScale = UserDefaults.standard.double(forKey: Self.scaleDefaultsKey)
        if let preset = CalculatorScalePreset(rawValue: savedScale) {
            currentScalePreset = preset
        }
        isAlwaysOnTop = UserDefaults.standard.bool(forKey: Self.alwaysOnTopDefaultsKey)

        setupMainMenu()

        if let cliModel = parseModelFromCLI() {
            openCalculator(model: cliModel)
        } else {
            showPicker()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveWindowOrigin()
        calculatorView?.releaseAllInputs()
        currentEngine?.stop(savingSnapshot: true)
        currentEngine = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Window & App Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: "RealCalc")

        let switchItem = NSMenuItem(title: "切换计算器…", action: #selector(handleSwitchModelShortcut), keyEquivalent: "k")
        switchItem.keyEquivalentModifierMask = [.command]
        switchItem.target = self
        appMenu.addItem(switchItem)

        let topItem = NSMenuItem(title: "窗口置顶", action: #selector(handleToggleAlwaysOnTopShortcut), keyEquivalent: "t")
        topItem.keyEquivalentModifierMask = [.command]
        topItem.target = self
        appMenu.addItem(topItem)
        self.alwaysOnTopMenuItem = topItem

        let soundItem = NSMenuItem(title: "按键音效", action: #selector(handleToggleMuteShortcut), keyEquivalent: "m")
        soundItem.keyEquivalentModifierMask = [.command]
        soundItem.target = self
        appMenu.addItem(soundItem)
        self.muteMenuItem = soundItem

        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 RealCalc", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
        syncMenuStates()
    }

    private func syncMenuStates() {
        alwaysOnTopMenuItem?.state = isAlwaysOnTop ? .on : .off
        muteMenuItem?.state = SoundEngine.shared.isMuted ? .off : .on
    }

    @objc private func handleSwitchModelShortcut() {
        calculatorViewRequestSwitchModel()
    }

    @objc private func handleToggleAlwaysOnTopShortcut() {
        calculatorViewToggleAlwaysOnTop()
    }

    @objc private func handleToggleMuteShortcut() {
        calculatorViewToggleMute()
    }

    // MARK: - CLI Parsing

    private func parseModelFromCLI() -> CalculatorModelId? {
        let args = CommandLine.arguments
        for (idx, arg) in args.enumerated() {
            if arg == "--model", idx + 1 < args.count {
                if let model = CalculatorModelId(rawValue: args[idx + 1].lowercased()) {
                    return model
                }
            } else if arg.hasPrefix("--model=") {
                let raw = String(arg.dropFirst("--model=".count)).lowercased()
                if let model = CalculatorModelId(rawValue: raw) {
                    return model
                }
            }
        }
        return nil
    }

    // MARK: - Picker & Calculator Lifecycle

    private func showPicker() {
        if pickerController == nil {
            let controller = PickerWindowController()
            controller.onSelectModel = { [weak self] selected in
                self?.openCalculator(model: selected)
            }
            controller.onDismissWithoutSelection = { [weak self] in
                guard let self else { return }
                if self.calculatorWindow == nil {
                    NSApp.terminate(nil)
                }
            }
            pickerController = controller
        }
        pickerController?.showCentered()
    }

    private func showMissingRomAlert(for model: CalculatorModelId, missingFiles: [String]) {
        let romDir = CalculatorPaths.userRomsDirectoryURL
        let fileList = missingFiles.map { "• \($0)" }.joined(separator: "\n")
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Missing ROM for \(model.displayName) / 缺少固件文件"
        alert.informativeText = """
        RealCalc ships without copyrighted TI ROMs. Please place the following file(s) into:
        \(romDir.path)

        \(fileList)
        """
        alert.addButton(withTitle: "Open ROMs Folder / 打开目录")
        alert.addButton(withTitle: "Cancel / 取消")
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            NSWorkspace.shared.open(romDir)
        }
    }

    private func openCalculator(model: CalculatorModelId) {
        let missing = CalculatorPaths.missingRomFilenames(for: model)
        if !missing.isEmpty {
            showMissingRomAlert(for: model, missingFiles: missing)
            if calculatorWindow == nil {
                showPicker()
            }
            return
        }

        guard let skin = SkinManager.shared.skin(for: model) else {
            NSLog("AppDelegate: failed to load skin for %@", model.rawValue)
            showPicker()
            return
        }

        // Tear down existing calculator if switching
        if let existingView = calculatorView {
            saveWindowOrigin()
            existingView.releaseAllInputs()
        }
        currentEngine?.stop(savingSnapshot: true)
        currentEngine = nil
        calculatorWindow?.orderOut(nil)
        calculatorWindow = nil
        calculatorView = nil

        let engine = makeCalculatorEngine(for: model)
        guard engine.start(model: model) else {
            NSLog("AppDelegate: failed to start engine for %@", model.rawValue)
            showPicker()
            return
        }

        let targetSize = computeWindowSize(for: skin, scale: currentScalePreset)
        let origin = restoredWindowOrigin(for: model, size: targetSize)
        let frame = NSRect(origin: origin, size: targetSize)

        let window = CalculatorWindow(contentRect: frame)
        window.level = isAlwaysOnTop ? .floating : .normal
        window.delegate = self

        let view = CalculatorView(model: model, skin: skin, engine: engine, soundEngine: SoundEngine.shared)
        view.actionDelegate = self
        view.frame = NSRect(origin: .zero, size: targetSize)
        window.contentView = view
        window.makeFirstResponder(view)
        window.makeKeyAndOrderFront(nil)
        window.invalidateShadow()

        self.currentModel = model
        self.currentEngine = engine
        self.calculatorWindow = window
        self.calculatorView = view

        UserDefaults.standard.set(model.rawValue, forKey: Self.lastModelDefaultsKey)
        syncMenuStates()
    }

    private func computeWindowSize(for skin: LoadedSkin, scale: CalculatorScalePreset) -> NSSize {
        let baseHeight: Double = 680.0
        var targetHeight = baseHeight * scale.rawValue
        let imgW = max(skin.definition.imageWidth, 1.0)
        let imgH = max(skin.definition.imageHeight, 1.0)
        let aspect = imgW / imgH

        if let screen = calculatorWindow?.screen ?? NSScreen.main {
            let maxH = Double(screen.visibleFrame.height) * 0.92
            let maxW = Double(screen.visibleFrame.width) * 0.92
            targetHeight = min(targetHeight, maxH)
            if targetHeight * aspect > maxW {
                targetHeight = maxW / aspect
            }
        }

        let targetWidth = (targetHeight * aspect).rounded()
        return NSSize(width: targetWidth, height: targetHeight.rounded())
    }

    private func windowOriginDefaultsKey(for model: CalculatorModelId) -> String {
        "RealCalc.windowOrigin.\(model.rawValue)"
    }

    private func saveWindowOrigin() {
        guard let model = currentModel, let window = calculatorWindow else { return }
        let origin = window.frame.origin
        UserDefaults.standard.set([Double(origin.x), Double(origin.y)], forKey: windowOriginDefaultsKey(for: model))
    }

    private func restoredWindowOrigin(for model: CalculatorModelId, size: NSSize) -> NSPoint {
        if let coords = UserDefaults.standard.array(forKey: windowOriginDefaultsKey(for: model)) as? [Double],
           coords.count == 2 {
            let candidate = NSPoint(x: coords[0], y: coords[1])
            let rect = NSRect(origin: candidate, size: size)
            for screen in NSScreen.screens where screen.visibleFrame.intersects(rect) {
                return clampOrigin(candidate, size: size, inside: screen.visibleFrame)
            }
        }

        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(
            x: visible.midX - size.width / 2.0,
            y: visible.midY - size.height / 2.0
        )
    }

    private func clampOrigin(_ origin: NSPoint, size: NSSize, inside frame: NSRect) -> NSPoint {
        let x = min(max(origin.x, frame.minX), max(frame.minX, frame.maxX - size.width))
        let y = min(max(origin.y, frame.minY), max(frame.minY, frame.maxY - size.height))
        return NSPoint(x: x, y: y)
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        calculatorView?.releaseAllInputs()
    }

    func windowDidMove(_ notification: Notification) {
        saveWindowOrigin()
    }

    // MARK: - CalculatorViewActionDelegate

    func calculatorViewRequestSwitchModel() {
        showPicker()
    }

    func calculatorViewDidSelectScale(_ scale: CalculatorScalePreset) {
        currentScalePreset = scale
        UserDefaults.standard.set(scale.rawValue, forKey: Self.scaleDefaultsKey)

        guard let window = calculatorWindow, let view = calculatorView else { return }
        let newSize = computeWindowSize(for: view.skin, scale: scale)
        let oldFrame = window.frame
        let newOrigin = NSPoint(
            x: oldFrame.midX - newSize.width / 2.0,
            y: oldFrame.midY - newSize.height / 2.0
        )
        let clampedOrigin: NSPoint
        if let screen = window.screen ?? NSScreen.main {
            clampedOrigin = clampOrigin(newOrigin, size: newSize, inside: screen.visibleFrame)
        } else {
            clampedOrigin = newOrigin
        }

        window.setFrame(NSRect(origin: clampedOrigin, size: newSize), display: true, animate: true)
        view.frame = NSRect(origin: .zero, size: newSize)
        view.needsDisplay = true
        window.invalidateShadow()
    }

    func calculatorViewToggleAlwaysOnTop() {
        isAlwaysOnTop.toggle()
        UserDefaults.standard.set(isAlwaysOnTop, forKey: Self.alwaysOnTopDefaultsKey)
        calculatorWindow?.level = isAlwaysOnTop ? .floating : .normal
        syncMenuStates()
    }

    func calculatorViewToggleMute() {
        SoundEngine.shared.isMuted.toggle()
        syncMenuStates()
    }

    func calculatorViewColdRestart() {
        calculatorView?.releaseAllInputs()
        currentEngine?.reset()
        calculatorView?.needsDisplay = true
    }

    func calculatorViewQuit() {
        NSApp.terminate(nil)
    }
}
