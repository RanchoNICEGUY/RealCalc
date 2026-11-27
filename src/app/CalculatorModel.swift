import Foundation

enum CalculatorEngineKind: String, Codable, Sendable {
    case wabbitemu
    case firebird
}

enum CalculatorModelId: String, CaseIterable, Sendable {
    case ti84p
    case ti84pse
    case ti84pcse
    case nspire

    var displayName: String {
        switch self {
        case .ti84p: return "TI-84 Plus"
        case .ti84pse: return "TI-84 Plus SE"
        case .ti84pcse: return "TI-84 Plus C SE"
        case .nspire: return "TI-Nspire CX CAS"
        }
    }

    var subtitle: String {
        switch self {
        case .ti84p: return "96×64 Monochrome"
        case .ti84pse: return "Silver Edition"
        case .ti84pcse: return "320×240 Color"
        case .nspire: return "320×240 CAS"
        }
    }

    var engineKind: CalculatorEngineKind {
        switch self {
        case .ti84p, .ti84pse, .ti84pcse:
            return .wabbitemu
        case .nspire:
            return .firebird
        }
    }

    var romRelativePath: String? {
        switch self {
        case .ti84p: return "roms/Ti-84.rom"
        case .ti84pse: return "roms/ti84se.rom"
        case .ti84pcse: return "roms/ti84pcse.rom"
        case .nspire: return nil
        }
    }

    var skinJSONRelativePath: String {
        "skins/\(rawValue).json"
    }
}

struct CalculatorPaths {
    static var resourceRootURL: URL {
        if let bundleRes = Bundle.main.resourcePath {
            let bundleURL = URL(fileURLWithPath: bundleRes, isDirectory: true)
            if FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("roms").path) ||
                FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent("skins").path) {
                return bundleURL
            }
        }
        let cwdResources = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("resources", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwdResources.path) {
            return cwdResources
        }
        return Bundle.main.resourceURL ?? cwdResources
    }

    static func resourceURL(_ relativePath: String) -> URL {
        resourceRootURL.appendingPathComponent(relativePath)
    }

    static var appSupportRootURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("RealCalc", isDirectory: true)
    }

    static var stateDirectoryURL: URL {
        appSupportRootURL.appendingPathComponent("state", isDirectory: true)
    }

    static var cacheDirectoryURL: URL {
        appSupportRootURL.appendingPathComponent("cache", isDirectory: true)
    }

    static func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: stateDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
    }

    static func liveSnapshotURL(for model: CalculatorModelId) -> URL {
        stateDirectoryURL.appendingPathComponent("\(model.rawValue).sav")
    }

    static var mutableNspireFlashURL: URL {
        stateDirectoryURL.appendingPathComponent("nspire_flash.bin")
    }

    static var nspireBoot1URL: URL {
        resourceURL("roms/Boot1cx.img")
    }

    static var nspireBundledFlashURL: URL {
        resourceURL("roms/TI-NspireCXCAS-4.5.2.8.bin")
    }

    static var nspireInitialSnapshotURL: URL {
        resourceURL("snapshots/nspire_cx_cas_initial.sav")
    }

    static var nspireInitialFlashURL: URL {
        resourceURL("snapshots/nspire_cx_cas_initial.bin")
    }

    static func prepareNspireMutableFlash() -> URL? {
        ensureDirectories()
        let fm = FileManager.default
        let dst = mutableNspireFlashURL
        if fm.fileExists(atPath: dst.path) {
            return dst
        }

        let src: URL
        if fm.fileExists(atPath: nspireInitialFlashURL.path) {
            src = nspireInitialFlashURL
        } else if fm.fileExists(atPath: nspireBundledFlashURL.path) {
            src = nspireBundledFlashURL
        } else {
            return nil
        }

        let tmp = dst.appendingPathExtension("tmp")
        try? fm.removeItem(at: tmp)
        do {
            try fm.copyItem(at: src, to: tmp)
            try fm.moveItem(at: tmp, to: dst)
            return dst
        } catch {
            try? fm.removeItem(at: tmp)
            return nil
        }
    }
}
