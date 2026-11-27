import CoreGraphics
import Foundation

protocol CalculatorEngineProtocol: AnyObject {
    var onFrameReady: (@Sendable () -> Void)? { get set }

    @discardableResult
    func start(model: CalculatorModelId) -> Bool
    func stop(savingSnapshot: Bool)
    func reset()
    func pressKey(group: Int, bit: Int)
    func releaseKey(group: Int, bit: Int)
    func setTouchpad(x: Float, y: Float, contact: Bool, down: Bool)
    func copyLCDFramebuffer() -> CGImage?
}

private func makeRGBACGImage(bytes: UnsafePointer<UInt8>, width: Int, height: Int) -> CGImage? {
    guard width > 0, height > 0 else { return nil }
    let byteCount = width * height * 4
    let data = Data(bytes: bytes, count: byteCount) as CFData
    guard let provider = CGDataProvider(data: data) else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo,
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )
}

final class WabbitEngine: CalculatorEngineProtocol, @unchecked Sendable {
    var onFrameReady: (@Sendable () -> Void)?

    private let emuQueue = DispatchQueue(label: "com.realcalc.wabbit.emu", qos: .userInteractive)
    private let frameLock = NSLock()
    private var timer: DispatchSourceTimer?
    private var isRunning = false
    private var currentModel: CalculatorModelId?

    private var scratchRGBA = [UInt8](repeating: 0, count: 320 * 240 * 4)
    private var cachedCGImage: CGImage?
    private var lastTickTime: UInt64 = 0

    @discardableResult
    func start(model: CalculatorModelId) -> Bool {
        guard model.engineKind == .wabbitemu, let romRel = model.romRelativePath else {
            return false
        }

        CalculatorPaths.ensureDirectories()
        let cachePath = CalculatorPaths.cacheDirectoryURL.path
        let romFilename = URL(fileURLWithPath: romRel).lastPathComponent
        let romURL = CalculatorPaths.resolveRomURL(filename: romFilename) ?? CalculatorPaths.resourceURL(romRel)
        let savURL = CalculatorPaths.liveSnapshotURL(for: model)

        let started: Bool = emuQueue.sync {
            if isRunning {
                wb_release_all_keys()
                wb_shutdown()
                isRunning = false
            }

            guard wb_init(cachePath) else {
                NSLog("WabbitEngine: wb_init failed at %@", cachePath)
                return false
            }

            var loaded = false
            if FileManager.default.fileExists(atPath: savURL.path) {
                loaded = wb_load_file(savURL.path)
                if !loaded {
                    NSLog("WabbitEngine: failed to load snapshot %@, falling back to ROM", savURL.path)
                }
            }
            if !loaded {
                loaded = wb_load_file(romURL.path)
            }
            guard loaded else {
                NSLog("WabbitEngine: failed to load ROM %@", romURL.path)
                wb_shutdown()
                return false
            }

            currentModel = model
            isRunning = true
            lastTickTime = DispatchTime.now().uptimeNanoseconds

            // Run initial step and grab initial frame
            wb_step_ms(16)
            captureFrameLockedOnEmuQueue()
            startTimerOnEmuQueue()
            return true
        }

        if started {
            onFrameReady?()
        }
        return started
    }

    func stop(savingSnapshot: Bool) {
        emuQueue.sync {
            timer?.cancel()
            timer = nil

            guard isRunning else { return }
            wb_release_all_keys()
            if savingSnapshot, let model = currentModel {
                let savURL = CalculatorPaths.liveSnapshotURL(for: model)
                if !wb_save_state(savURL.path) {
                    NSLog("WabbitEngine: wb_save_state failed for %@", savURL.path)
                }
            }
            wb_shutdown()
            isRunning = false
            currentModel = nil
        }

        frameLock.lock()
        cachedCGImage = nil
        frameLock.unlock()
    }

    func reset() {
        emuQueue.async { [weak self] in
            guard let self, self.isRunning else { return }
            wb_release_all_keys()
            wb_reset()
            self.captureFrameLockedOnEmuQueue()
            self.onFrameReady?()
        }
    }

    func pressKey(group: Int, bit: Int) {
        emuQueue.async { [weak self] in
            guard let self, self.isRunning else { return }
            wb_key_press(Int32(group), Int32(bit))
        }
    }

    func releaseKey(group: Int, bit: Int) {
        emuQueue.async { [weak self] in
            guard let self, self.isRunning else { return }
            wb_key_release(Int32(group), Int32(bit))
        }
    }

    func setTouchpad(x: Float, y: Float, contact: Bool, down: Bool) {
        // Not applicable to TI-84 models
    }

    func copyLCDFramebuffer() -> CGImage? {
        frameLock.lock()
        let image = cachedCGImage
        frameLock.unlock()
        return image
    }

    private func startTimerOnEmuQueue() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: emuQueue)
        t.schedule(deadline: .now() + .milliseconds(16), repeating: .nanoseconds(16_666_667), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in
            guard let self, self.isRunning else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            let elapsedMs = Int((now &- self.lastTickTime) / 1_000_000)
            self.lastTickTime = now
            let stepMs = min(max(elapsedMs, 1), 50)
            wb_step_ms(Int32(stepMs))
            self.captureFrameLockedOnEmuQueue()
            self.onFrameReady?()
        }
        timer = t
        t.resume()
    }

    private func captureFrameLockedOnEmuQueue() {
        var w: Int32 = 0
        var h: Int32 = 0
        let ok = scratchRGBA.withUnsafeMutableBufferPointer { buf -> Bool in
            guard let ptr = buf.baseAddress else { return false }
            return wb_get_lcd_rgba(ptr, &w, &h)
        }
        guard ok, w > 0, h > 0, Int(w) * Int(h) * 4 <= scratchRGBA.count else { return }

        let image = scratchRGBA.withUnsafeBufferPointer { buf -> CGImage? in
            guard let ptr = buf.baseAddress else { return nil }
            return makeRGBACGImage(bytes: ptr, width: Int(w), height: Int(h))
        }
        if let image {
            frameLock.lock()
            cachedCGImage = image
            frameLock.unlock()
        }
    }
}

final class FirebirdEngine: CalculatorEngineProtocol, @unchecked Sendable {
    var onFrameReady: (@Sendable () -> Void)?

    private let pollQueue = DispatchQueue(label: "com.realcalc.firebird.poll", qos: .userInteractive)
    private let frameLock = NSLock()
    private var timer: DispatchSourceTimer?
    private var turboOffWorkItem: DispatchWorkItem?
    private var isRunning = false
    private var currentModel: CalculatorModelId?

    private var scratchRGBA = [UInt8](repeating: 0, count: 320 * 240 * 4)
    private var cachedCGImage: CGImage?

    @discardableResult
    func start(model: CalculatorModelId) -> Bool {
        guard model == .nspire else { return false }

        CalculatorPaths.ensureDirectories()
        guard let boot1URL = CalculatorPaths.nspireBoot1URL else {
            NSLog("FirebirdEngine: missing Boot1cx.img")
            return false
        }
        guard let flashURL = CalculatorPaths.prepareNspireMutableFlash() else {
            NSLog("FirebirdEngine: failed to prepare mutable Nspire flash")
            return false
        }

        let liveSavURL = CalculatorPaths.liveSnapshotURL(for: model)
        let initialSavURL = CalculatorPaths.nspireInitialSnapshotURL
        let fm = FileManager.default

        let snapshotPath: String?
        let isColdBoot: Bool
        if fm.fileExists(atPath: liveSavURL.path) {
            snapshotPath = liveSavURL.path
            isColdBoot = false
        } else if fm.fileExists(atPath: initialSavURL.path) {
            snapshotPath = initialSavURL.path
            isColdBoot = false
        } else {
            snapshotPath = nil
            isColdBoot = true
        }

        let bootTurbo = isColdBoot
        var started = false
        if let snap = snapshotPath {
            started = snap.withCString { snapPtr in
                fb_start(boot1URL.path, flashURL.path, snapPtr, bootTurbo)
            }
            if !started {
                NSLog("FirebirdEngine: failed with snapshot %@, retrying cold boot", snap)
                started = fb_start(boot1URL.path, flashURL.path, nil, true)
                if started {
                    scheduleTurboOffAfterColdBoot()
                }
            }
        } else {
            started = fb_start(boot1URL.path, flashURL.path, nil, true)
            if started {
                scheduleTurboOffAfterColdBoot()
            }
        }

        guard started else {
            NSLog("FirebirdEngine: fb_start failed (boot1=%@, flash=%@)", boot1URL.path, flashURL.path)
            return false
        }

        currentModel = model
        isRunning = true
        startPollTimer()
        return true
    }

    func stop(savingSnapshot: Bool) {
        turboOffWorkItem?.cancel()
        turboOffWorkItem = nil

        pollQueue.sync {
            timer?.cancel()
            timer = nil
        }

        guard isRunning else { return }
        if savingSnapshot, let model = currentModel {
            let savURL = CalculatorPaths.liveSnapshotURL(for: model)
            savURL.path.withCString { ptr in
                fb_stop(ptr)
            }
        } else {
            fb_stop(nil)
        }

        isRunning = false
        currentModel = nil

        frameLock.lock()
        cachedCGImage = nil
        frameLock.unlock()
    }

    func reset() {
        guard isRunning else { return }
        turboOffWorkItem?.cancel()
        turboOffWorkItem = nil
        fb_reset()
        fb_set_turbo(true)
        scheduleTurboOffAfterColdBoot()
    }

    func pressKey(group: Int, bit: Int) {
        guard isRunning else { return }
        fb_key_set(Int32(group), Int32(bit), true)
    }

    func releaseKey(group: Int, bit: Int) {
        guard isRunning else { return }
        fb_key_set(Int32(group), Int32(bit), false)
    }

    func setTouchpad(x: Float, y: Float, contact: Bool, down: Bool) {
        guard isRunning else { return }
        fb_touchpad_set(x, y, contact, down)
    }

    func copyLCDFramebuffer() -> CGImage? {
        frameLock.lock()
        let image = cachedCGImage
        frameLock.unlock()
        return image
    }

    private func scheduleTurboOffAfterColdBoot() {
        turboOffWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            fb_set_turbo(false)
        }
        turboOffWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: item)
    }

    private func startPollTimer() {
        pollQueue.sync {
            timer?.cancel()
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: pollQueue)
            t.schedule(deadline: .now() + .milliseconds(16), repeating: .nanoseconds(16_666_667), leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in
                guard let self, self.isRunning else { return }
                let ok = self.scratchRGBA.withUnsafeMutableBufferPointer { buf -> Bool in
                    guard let ptr = buf.baseAddress else { return false }
                    return fb_get_lcd_rgba(ptr)
                }
                guard ok else { return }
                let image = self.scratchRGBA.withUnsafeBufferPointer { buf -> CGImage? in
                    guard let ptr = buf.baseAddress else { return nil }
                    return makeRGBACGImage(bytes: ptr, width: 320, height: 240)
                }
                if let image {
                    self.frameLock.lock()
                    self.cachedCGImage = image
                    self.frameLock.unlock()
                    self.onFrameReady?()
                }
            }
            timer = t
            t.resume()
        }
    }
}

func makeCalculatorEngine(for model: CalculatorModelId) -> CalculatorEngineProtocol {
    switch model.engineKind {
    case .wabbitemu:
        return WabbitEngine()
    case .firebird:
        return FirebirdEngine()
    }
}
