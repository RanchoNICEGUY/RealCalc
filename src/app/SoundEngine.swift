import AVFoundation
import Foundation

@MainActor
final class SoundEngine {
    static let shared = SoundEngine()

    private static let muteDefaultsKey = "RealCalc.isMuted"

    private let audioEngine = AVAudioEngine()
    private var playerPool: [AVAudioPlayerNode] = []
    private var nextPlayerIndex = 0
    private var keyDownBuffer: AVAudioPCMBuffer?
    private var keyUpBuffer: AVAudioPCMBuffer?
    private var isEngineConfigured = false

    var isMuted: Bool {
        didSet {
            UserDefaults.standard.set(isMuted, forKey: Self.muteDefaultsKey)
        }
    }

    private init() {
        self.isMuted = UserDefaults.standard.bool(forKey: Self.muteDefaultsKey)
        setupAudio()
    }

    private func setupAudio() {
        let downURL = CalculatorPaths.resourceURL("sounds/key_down.wav")
        let upURL = CalculatorPaths.resourceURL("sounds/key_up.wav")

        keyDownBuffer = loadPCMBuffer(from: downURL)
        keyUpBuffer = loadPCMBuffer(from: upURL)

        let format = keyDownBuffer?.format ?? keyUpBuffer?.format
        guard let bufferFormat = format else {
            return
        }

        for _ in 0..<6 {
            let player = AVAudioPlayerNode()
            audioEngine.attach(player)
            audioEngine.connect(player, to: audioEngine.mainMixerNode, format: bufferFormat)
            playerPool.append(player)
        }

        do {
            try audioEngine.start()
            isEngineConfigured = true
        } catch {
            NSLog("SoundEngine: AVAudioEngine start failed: %@", error.localizedDescription)
            isEngineConfigured = false
        }
    }

    private func loadPCMBuffer(from url: URL) -> AVAudioPCMBuffer? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        do {
            let file = try AVAudioFile(forReading: url)
            let frameCapacity = AVAudioFrameCount(file.length)
            guard frameCapacity > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frameCapacity) else {
                return nil
            }
            try file.read(into: buffer)
            return buffer
        } catch {
            NSLog("SoundEngine: failed to load %@: %@", url.path, error.localizedDescription)
            return nil
        }
    }

    func playKeyDown() {
        playBuffer(keyDownBuffer)
    }

    func playKeyUp() {
        playBuffer(keyUpBuffer)
    }

    private func playBuffer(_ buffer: AVAudioPCMBuffer?) {
        guard !isMuted, let buffer, !playerPool.isEmpty else { return }

        if !audioEngine.isRunning {
            do {
                try audioEngine.start()
                isEngineConfigured = true
            } catch {
                return
            }
        }
        guard isEngineConfigured else { return }

        let player = playerPool[nextPlayerIndex]
        nextPlayerIndex = (nextPlayerIndex + 1) % playerPool.count

        player.volume = Float.random(in: 0.90...1.0)
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        if !player.isPlaying {
            player.play()
        }
    }
}
