import AppKit
import CoreGraphics
import Foundation
import ImageIO

struct SkinRect: Codable, Sendable {
    let x: Double
    let y: Double
    let w: Double
    let h: Double

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }
}

struct SkinKey: Codable, Sendable, Hashable {
    let label: String
    let group: Int
    let bit: Int
    let x: Double
    let y: Double
    let w: Double
    let h: Double
    let keymapRGB: [Int]?

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }
}

struct SkinDefinition: Codable, Sendable {
    let id: String
    let displayName: String
    let engine: CalculatorEngineKind
    let skinImage: String
    let keymapImage: String?
    let imageWidth: Double
    let imageHeight: Double
    let lcdRect: SkinRect
    let lcdPixelWidth: Int
    let lcdPixelHeight: Int
    let touchpadRect: SkinRect?
    let keys: [SkinKey]
}

struct KeyCoordinate: Hashable, Sendable {
    let group: Int
    let bit: Int
}

private struct RGBColorKey: Hashable {
    let r: UInt8
    let g: UInt8
    let b: UInt8
}

final class LoadedSkin {
    let definition: SkinDefinition
    let skinImage: NSImage
    let skinWidth: Int
    let skinHeight: Int
    private let skinAlphaBytes: [UInt8]

    private let keymapWidth: Int
    private let keymapHeight: Int
    private let keymapRGBABytes: [UInt8]?
    private let rgbToKey: [RGBColorKey: SkinKey]
    private let keysByCoord: [KeyCoordinate: [SkinKey]]

    init?(model: CalculatorModelId) {
        let jsonURL = CalculatorPaths.resourceURL(model.skinJSONRelativePath)
        guard let data = try? Data(contentsOf: jsonURL),
              let def = try? JSONDecoder().decode(SkinDefinition.self, from: data) else {
            NSLog("SkinManager: failed to load or decode skin JSON at %@", jsonURL.path)
            return nil
        }

        let skinURL = CalculatorPaths.resourceURL("skins/\(def.skinImage)")
        guard let skinCG = Self.loadCGImage(at: skinURL),
              let skinBuffer = Self.extractRGBABytes(from: skinCG, preserveColorSpace: false) else {
            NSLog("SkinManager: failed to load skin image at %@", skinURL.path)
            return nil
        }

        self.definition = def
        self.skinWidth = skinCG.width
        self.skinHeight = skinCG.height
        self.skinImage = NSImage(cgImage: skinCG, size: NSSize(width: def.imageWidth, height: def.imageHeight))

        var alphaOnly = [UInt8](repeating: 0, count: skinCG.width * skinCG.height)
        for i in 0..<alphaOnly.count {
            alphaOnly[i] = skinBuffer[i * 4 + 3]
        }
        self.skinAlphaBytes = alphaOnly

        var byCoord: [KeyCoordinate: [SkinKey]] = [:]
        var byRGB: [RGBColorKey: SkinKey] = [:]
        for key in def.keys {
            byCoord[KeyCoordinate(group: key.group, bit: key.bit), default: []].append(key)
            if let rgb = key.keymapRGB, rgb.count >= 3 {
                let r = UInt8(clamping: rgb[0])
                let g = UInt8(clamping: rgb[1])
                let b = UInt8(clamping: rgb[2])
                if !(r == 0 && g == 0 && b == 0) && !(r == 255 && g == 0 && b == 0) {
                    byRGB[RGBColorKey(r: r, g: g, b: b)] = key
                }
            }
        }
        self.keysByCoord = byCoord
        self.rgbToKey = byRGB

        if let keymapName = def.keymapImage, !keymapName.isEmpty {
            let keymapURL = CalculatorPaths.resourceURL("skins/\(keymapName)")
            if let keymapCG = Self.loadCGImage(at: keymapURL),
               let keymapBytes = Self.extractRGBABytes(from: keymapCG, preserveColorSpace: true) {
                self.keymapWidth = keymapCG.width
                self.keymapHeight = keymapCG.height
                self.keymapRGBABytes = keymapBytes
            } else {
                self.keymapWidth = 0
                self.keymapHeight = 0
                self.keymapRGBABytes = nil
            }
        } else {
            self.keymapWidth = 0
            self.keymapHeight = 0
            self.keymapRGBABytes = nil
        }
    }

    func alpha(atImagePoint pt: CGPoint) -> UInt8 {
        guard definition.imageWidth > 0, definition.imageHeight > 0 else { return 0 }
        let px = Int((pt.x / definition.imageWidth) * Double(skinWidth))
        let py = Int((pt.y / definition.imageHeight) * Double(skinHeight))
        guard px >= 0, px < skinWidth, py >= 0, py < skinHeight else {
            return 0
        }
        return skinAlphaBytes[py * skinWidth + px]
    }

    func hitTestKey(atImagePoint pt: CGPoint) -> SkinKey? {
        if let keymapBytes = keymapRGBABytes, keymapWidth > 0, keymapHeight > 0,
           definition.imageWidth > 0, definition.imageHeight > 0 {
            let px = Int((pt.x / definition.imageWidth) * Double(keymapWidth))
            let py = Int((pt.y / definition.imageHeight) * Double(keymapHeight))
            if px >= 0, px < keymapWidth, py >= 0, py < keymapHeight {
                let idx = (py * keymapWidth + px) * 4
                let r = keymapBytes[idx]
                let g = keymapBytes[idx + 1]
                let b = keymapBytes[idx + 2]
                if (r == 0 && g == 0 && b == 0) || (r == 255 && g == 0 && b == 0) {
                    return nil
                }
                return rgbToKey[RGBColorKey(r: r, g: g, b: b)]
            }
            return nil
        }

        for key in definition.keys {
            if key.cgRect.contains(pt) {
                return key
            }
        }
        return nil
    }

    func keys(forGroup group: Int, bit: Int) -> [SkinKey] {
        keysByCoord[KeyCoordinate(group: group, bit: bit)] ?? []
    }

    private static func loadCGImage(at url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func extractRGBABytes(from cgImage: CGImage, preserveColorSpace: Bool) -> [UInt8]? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let colorSpace: CGColorSpace
        if preserveColorSpace, let imgCS = cgImage.colorSpace, imgCS.model == .rgb {
            colorSpace = imgCS
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }

        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: height * bytesPerRow)
        let alphaInfo: CGImageAlphaInfo = preserveColorSpace ? .noneSkipLast : .premultipliedLast

        let ok = bytes.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: alphaInfo.rawValue
                  ) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? bytes : nil
    }
}

@MainActor
final class SkinManager {
    static let shared = SkinManager()

    private var cache: [CalculatorModelId: LoadedSkin] = [:]

    private init() {}

    func skin(for model: CalculatorModelId) -> LoadedSkin? {
        if let cached = cache[model] {
            return cached
        }
        guard let loaded = LoadedSkin(model: model) else {
            return nil
        }
        cache[model] = loaded
        return loaded
    }
}
