import AppKit
import Foundation

enum MappedInputState: Equatable {
    case key(KeyCoordinate)
    case touchpadArrow(x: Float, y: Float)
}

@MainActor
final class KeyboardMapper {
    private var activeStates: [UInt16: MappedInputState] = [:]
    private var activeModifierFlags: NSEvent.ModifierFlags = []

    private(set) var pressedKeyCoords: Set<KeyCoordinate> = []

    func handleKeyDown(event: NSEvent, model: CalculatorModelId, engine: CalculatorEngineProtocol, soundEngine: SoundEngine) -> Bool {
        if event.modifierFlags.contains(.command) {
            return false
        }
        if event.isARepeat {
            return activeStates[event.keyCode] != nil
        }

        let keyCode = event.keyCode
        if activeStates[keyCode] != nil {
            return true
        }

        let mapped: MappedInputState?
        switch model.engineKind {
        case .wabbitemu:
            mapped = mapWabbitKey(event: event)
        case .firebird:
            mapped = mapFirebirdKey(event: event)
        }

        guard let state = mapped else {
            return false
        }

        activeStates[keyCode] = state
        switch state {
        case .key(let coord):
            pressedKeyCoords.insert(coord)
            engine.pressKey(group: coord.group, bit: coord.bit)
            soundEngine.playKeyDown()
        case .touchpadArrow(let x, let y):
            engine.setTouchpad(x: x, y: y, contact: true, down: true)
            soundEngine.playKeyDown()
        }
        return true
    }

    func handleKeyUp(event: NSEvent, engine: CalculatorEngineProtocol, soundEngine: SoundEngine) -> Bool {
        guard let state = activeStates.removeValue(forKey: event.keyCode) else {
            return false
        }

        switch state {
        case .key(let coord):
            if !activeStates.values.contains(where: {
                if case .key(let c) = $0 { return c == coord }
                return false
            }) {
                pressedKeyCoords.remove(coord)
            }
            engine.releaseKey(group: coord.group, bit: coord.bit)
            soundEngine.playKeyUp()
        case .touchpadArrow:
            engine.setTouchpad(x: 0.5, y: 0.5, contact: false, down: false)
            soundEngine.playKeyUp()
        }
        return true
    }

    func handleFlagsChanged(event: NSEvent, model: CalculatorModelId, engine: CalculatorEngineProtocol, soundEngine: SoundEngine) -> Bool {
        guard model.engineKind == .firebird else { return false }

        let keyCode = event.keyCode
        let flags = event.modifierFlags
        var changed = false

        // Left/Right Control (keyCodes 59, 62) -> Nspire Ctrl (7, 9)
        if keyCode == 59 || keyCode == 62 {
            let isPressed = flags.contains(.control)
            let coord = KeyCoordinate(group: 7, bit: 9)
            if isPressed && !activeModifierFlags.contains(.control) {
                pressedKeyCoords.insert(coord)
                engine.pressKey(group: coord.group, bit: coord.bit)
                soundEngine.playKeyDown()
                changed = true
            } else if !isPressed && activeModifierFlags.contains(.control) {
                pressedKeyCoords.remove(coord)
                engine.releaseKey(group: coord.group, bit: coord.bit)
                soundEngine.playKeyUp()
                changed = true
            }
        }

        // Left/Right Shift (keyCodes 56, 60) -> Nspire Shift (7, 8)
        if keyCode == 56 || keyCode == 60 {
            let isPressed = flags.contains(.shift)
            let coord = KeyCoordinate(group: 7, bit: 8)
            if isPressed && !activeModifierFlags.contains(.shift) {
                pressedKeyCoords.insert(coord)
                engine.pressKey(group: coord.group, bit: coord.bit)
                soundEngine.playKeyDown()
                changed = true
            } else if !isPressed && activeModifierFlags.contains(.shift) {
                pressedKeyCoords.remove(coord)
                engine.releaseKey(group: coord.group, bit: coord.bit)
                soundEngine.playKeyUp()
                changed = true
            }
        }

        activeModifierFlags = flags
        return changed
    }

    func releaseAll(engine: CalculatorEngineProtocol) {
        var hadTouchpad = false
        for state in activeStates.values {
            switch state {
            case .key(let coord):
                engine.releaseKey(group: coord.group, bit: coord.bit)
            case .touchpadArrow:
                hadTouchpad = true
            }
        }
        activeStates.removeAll()

        if activeModifierFlags.contains(.control) {
            engine.releaseKey(group: 7, bit: 9)
        }
        if activeModifierFlags.contains(.shift) {
            engine.releaseKey(group: 7, bit: 8)
        }
        activeModifierFlags = []
        pressedKeyCoords.removeAll()

        if hadTouchpad {
            engine.setTouchpad(x: 0.5, y: 0.5, contact: false, down: false)
        }
    }

    // MARK: - Wabbitemu TI-84 Matrix (from keys.c MACVER)

    private func mapWabbitKey(event: NSEvent) -> MappedInputState? {
        let code = event.keyCode
        let chars = event.characters ?? ""
        let unmod = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Special hardware keys first
        switch code {
        case 125: return .key(KeyCoordinate(group: 0, bit: 0)) // Down
        case 123: return .key(KeyCoordinate(group: 0, bit: 1)) // Left
        case 124: return .key(KeyCoordinate(group: 0, bit: 2)) // Right
        case 126: return .key(KeyCoordinate(group: 0, bit: 3)) // Up
        case 36, 76: return .key(KeyCoordinate(group: 1, bit: 0)) // Return / Numpad Enter
        case 51, 117: return .key(KeyCoordinate(group: 6, bit: 7)) // Delete / Forward Delete
        case 53: return .key(KeyCoordinate(group: 6, bit: 6)) // Escape -> MODE
        case 48: return .key(KeyCoordinate(group: 6, bit: 5)) // Tab -> 2ND
        case 49: return .key(KeyCoordinate(group: 4, bit: 0)) // Space -> 0
        case 122: return .key(KeyCoordinate(group: 6, bit: 4)) // F1 -> Y=
        case 120: return .key(KeyCoordinate(group: 6, bit: 3)) // F2 -> WINDOW
        case 99: return .key(KeyCoordinate(group: 6, bit: 2))  // F3 -> ZOOM
        case 118: return .key(KeyCoordinate(group: 6, bit: 1)) // F4 -> TRACE
        case 96: return .key(KeyCoordinate(group: 6, bit: 0))  // F5 -> GRAPH
        case 97: return .key(KeyCoordinate(group: 5, bit: 0))  // F6 -> ON
        case 71: return .key(KeyCoordinate(group: 1, bit: 6))  // Numpad Clear -> CLEAR
        case 115: return .key(KeyCoordinate(group: 5, bit: 6)) // Home -> MATH
        case 119: return .key(KeyCoordinate(group: 4, bit: 6)) // End -> APPS
        case 116: return .key(KeyCoordinate(group: 3, bit: 6)) // PageUp -> PRGM
        case 121: return .key(KeyCoordinate(group: 2, bit: 6)) // PageDown -> VARS
        // Numpad digits & operators
        case 82: return .key(KeyCoordinate(group: 4, bit: 0)) // Numpad 0
        case 83: return .key(KeyCoordinate(group: 4, bit: 1)) // Numpad 1
        case 84: return .key(KeyCoordinate(group: 3, bit: 1)) // Numpad 2
        case 85: return .key(KeyCoordinate(group: 2, bit: 1)) // Numpad 3
        case 86: return .key(KeyCoordinate(group: 4, bit: 2)) // Numpad 4
        case 87: return .key(KeyCoordinate(group: 3, bit: 2)) // Numpad 5
        case 88: return .key(KeyCoordinate(group: 2, bit: 2)) // Numpad 6
        case 89: return .key(KeyCoordinate(group: 4, bit: 3)) // Numpad 7
        case 91: return .key(KeyCoordinate(group: 3, bit: 3)) // Numpad 8
        case 92: return .key(KeyCoordinate(group: 2, bit: 3)) // Numpad 9
        case 65: return .key(KeyCoordinate(group: 3, bit: 0)) // Numpad .
        case 69: return .key(KeyCoordinate(group: 1, bit: 1)) // Numpad +
        case 78: return .key(KeyCoordinate(group: 1, bit: 2)) // Numpad -
        case 67: return .key(KeyCoordinate(group: 1, bit: 3)) // Numpad *
        case 75: return .key(KeyCoordinate(group: 1, bit: 4)) // Numpad /
        case 81: return .key(KeyCoordinate(group: 4, bit: 7)) // Numpad = -> X,T,θ,n
        default: break
        }

        // Character-based symbols (handles Shift+8='*', Shift+9='(', Shift+='=' -> '+', etc.)
        switch chars {
        case "+": return .key(KeyCoordinate(group: 1, bit: 1))
        case "-": return .key(KeyCoordinate(group: 1, bit: 2))
        case "*": return .key(KeyCoordinate(group: 1, bit: 3))
        case "/", "\\": return .key(KeyCoordinate(group: 1, bit: 4))
        case "^": return .key(KeyCoordinate(group: 1, bit: 5))
        case "(", "[": return .key(KeyCoordinate(group: 3, bit: 4))
        case ")", "]": return .key(KeyCoordinate(group: 2, bit: 4))
        case "=": return .key(KeyCoordinate(group: 4, bit: 7)) // X,T,θ,n
        case ".": return .key(KeyCoordinate(group: 3, bit: 0))
        case ",": return .key(KeyCoordinate(group: 4, bit: 4))
        case "_", "`": return .key(KeyCoordinate(group: 2, bit: 0)) // (-)
        case "~": return .key(KeyCoordinate(group: 5, bit: 7)) // ALPHA
        case "0": return .key(KeyCoordinate(group: 4, bit: 0))
        case "1": return .key(KeyCoordinate(group: 4, bit: 1))
        case "2": return .key(KeyCoordinate(group: 3, bit: 1))
        case "3": return .key(KeyCoordinate(group: 2, bit: 1))
        case "4": return .key(KeyCoordinate(group: 4, bit: 2))
        case "5": return .key(KeyCoordinate(group: 3, bit: 2))
        case "6": return .key(KeyCoordinate(group: 2, bit: 2))
        case "7": return .key(KeyCoordinate(group: 4, bit: 3))
        case "8": return .key(KeyCoordinate(group: 3, bit: 3))
        case "9": return .key(KeyCoordinate(group: 2, bit: 3))
        default: break
        }

        // Letter shortcuts matching Wabbitemu MACVER defaultkeys
        switch unmod {
        case "a": return .key(KeyCoordinate(group: 5, bit: 7)) // ALPHA
        case "c": return .key(KeyCoordinate(group: 1, bit: 6)) // CLEAR
        case "d": return .key(KeyCoordinate(group: 1, bit: 1)) // +
        case "e": return .key(KeyCoordinate(group: 2, bit: 0)) // (-)
        case "g": return .key(KeyCoordinate(group: 5, bit: 3)) // LOG
        case "h": return .key(KeyCoordinate(group: 4, bit: 6)) // APPS
        case "i": return .key(KeyCoordinate(group: 4, bit: 5)) // SIN
        case "j": return .key(KeyCoordinate(group: 3, bit: 6)) // PRGM
        case "k": return .key(KeyCoordinate(group: 2, bit: 6)) // VARS
        case "l": return .key(KeyCoordinate(group: 5, bit: 2)) // LN
        case "m": return .key(KeyCoordinate(group: 5, bit: 6)) // MATH
        case "n": return .key(KeyCoordinate(group: 6, bit: 5)) // 2ND
        case "o": return .key(KeyCoordinate(group: 3, bit: 5)) // COS
        case "p": return .key(KeyCoordinate(group: 1, bit: 5)) // ^
        case "q": return .key(KeyCoordinate(group: 5, bit: 4)) // x²
        case "s": return .key(KeyCoordinate(group: 3, bit: 7)) // STAT
        case "t": return .key(KeyCoordinate(group: 2, bit: 5)) // TAN
        case "u": return .key(KeyCoordinate(group: 1, bit: 3)) // ×
        case "v": return .key(KeyCoordinate(group: 5, bit: 5)) // x⁻¹
        case "x": return .key(KeyCoordinate(group: 5, bit: 1)) // STO►
        default: return nil
        }
    }

    // MARK: - Firebird Nspire CX CAS Matrix (from keymap.h + qtkeypadbridge.cpp, COLS = 11)

    private func firebirdCoord(_ keymapId: Int) -> MappedInputState {
        .key(KeyCoordinate(group: keymapId / 11, bit: keymapId % 11))
    }

    private func mapFirebirdKey(event: NSEvent) -> MappedInputState? {
        let code = event.keyCode
        let hasOption = event.modifierFlags.contains(.option)
        let chars = event.characters ?? ""
        let unmod = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Arrow keys -> Touchpad edges (matching qtkeypadbridge.cpp)
        switch code {
        case 126: return .touchpadArrow(x: 0.5, y: 0.0) // Up
        case 125: return .touchpadArrow(x: 0.5, y: 1.0) // Down
        case 123: return .touchpadArrow(x: 0.0, y: 0.5) // Left
        case 124: return .touchpadArrow(x: 1.0, y: 0.5) // Right
        default: break
        }

        // Special hardware keys
        switch code {
        case 53: return firebirdCoord(hasOption ? 9 : 73)   // Esc -> esc (73) or Option+Esc -> on (9)
        case 36, 76: return firebirdCoord(hasOption ? 0 : 1)// Return/Enter -> enter (1) or Option+Enter -> ret (0)
        case 51, 117: return firebirdCoord(64)              // Delete / Forward Delete -> del (64)
        case 48: return firebirdCoord(75)                   // Tab -> tab (75)
        case 49: return firebirdCoord(4)                    // Space -> space (4)
        case 115, 97: return firebirdCoord(9)               // Home / F6 -> on (9)
        case 119: return firebirdCoord(65)                  // End -> pad (65)
        case 116: return firebirdCoord(69)                  // PageUp -> doc (69)
        case 121: return firebirdCoord(71)                  // PageDown -> menu (71)
        case 122: return firebirdCoord(60)                  // F1 -> ( (60)
        case 120: return firebirdCoord(58)                  // F2 -> ) (58)
        case 99: return firebirdCoord(41)                   // F3 -> / (41)
        // Numpad
        case 82: return firebirdCoord(7)                    // 0
        case 83: return firebirdCoord(18)                   // 1
        case 84: return firebirdCoord(70)                   // 2
        case 85: return firebirdCoord(14)                   // 3
        case 86: return firebirdCoord(29)                   // 4
        case 87: return firebirdCoord(61)                   // 5
        case 88: return firebirdCoord(25)                   // 6
        case 89: return firebirdCoord(40)                   // 7
        case 91: return firebirdCoord(72)                   // 8
        case 92: return firebirdCoord(36)                   // 9
        case 65: return firebirdCoord(59)                   // .
        case 69: return firebirdCoord(68)                   // +
        case 78: return firebirdCoord(57)                   // -
        case 67: return firebirdCoord(52)                   // *
        case 75: return firebirdCoord(41)                   // /
        case 81: return firebirdCoord(51)                   // =
        default: break
        }

        // Option+key shortcuts (matching Alt+key in qtkeypadbridge.cpp)
        if hasOption {
            switch unmod {
            case "d": return firebirdCoord(69) // doc
            case "m": return firebirdCoord(71) // menu
            case "v": return firebirdCoord(56) // var
            case "e": return firebirdCoord(30) // ee
            case "w": return firebirdCoord(8)  // punct
            case "f": return firebirdCoord(66) // flag
            case "-": return firebirdCoord(3)  // neg
            case "q": return firebirdCoord(51) // equ
            case "t": return firebirdCoord(20) // trig
            case "p": return firebirdCoord(53) // pow
            case "2": return firebirdCoord(31) // squ (x²)
            case "x": return firebirdCoord(42) // exp (e^x)
            case "1": return firebirdCoord(21) // pow10 (10^x)
            case "o": return firebirdCoord(63) // metrix
            case "c": return firebirdCoord(62) // cat
            case "a": return firebirdCoord(52) // mult
            case "=": return firebirdCoord(68) // plus
            default: break
            }
        }

        // Direct character matches
        switch chars {
        case "0": return firebirdCoord(7)
        case "1": return firebirdCoord(18)
        case "2": return firebirdCoord(70)
        case "3": return firebirdCoord(14)
        case "4": return firebirdCoord(29)
        case "5": return firebirdCoord(61)
        case "6": return firebirdCoord(25)
        case "7": return firebirdCoord(40)
        case "8": return firebirdCoord(72)
        case "9": return firebirdCoord(36)
        case ".": return firebirdCoord(59)
        case ",": return firebirdCoord(87)
        case "=": return firebirdCoord(51)
        case "+": return firebirdCoord(68)
        case "-", "_": return firebirdCoord(57)
        case "`": return firebirdCoord(3)   // neg
        case "*": return firebirdCoord(52)
        case "/": return firebirdCoord(41)
        case "^": return firebirdCoord(53)
        case "(": return firebirdCoord(60)
        case ")": return firebirdCoord(58)
        case "[": return firebirdCoord(42)  // exp
        case "]": return firebirdCoord(21)  // pow10
        case "\\": return firebirdCoord(20) // trig
        case ";": return firebirdCoord(63)  // metrix
        case "'": return firebirdCoord(62)  // cat
        case "@": return firebirdCoord(31)  // squ
        case "<": return firebirdCoord(30)  // ee
        case "|": return firebirdCoord(19)  // pi
        case "?": return firebirdCoord(8)   // punct
        case ">": return firebirdCoord(66)  // flag
        default: break
        }

        // Alpha keys A-Z (from keymap.h)
        switch unmod {
        case "a": return firebirdCoord(50)
        case "b": return firebirdCoord(49)
        case "c": return firebirdCoord(48)
        case "d": return firebirdCoord(46)
        case "e": return firebirdCoord(45)
        case "f": return firebirdCoord(44)
        case "g": return firebirdCoord(39)
        case "h": return firebirdCoord(38)
        case "i": return firebirdCoord(37)
        case "j": return firebirdCoord(35)
        case "k": return firebirdCoord(34)
        case "l": return firebirdCoord(33)
        case "m": return firebirdCoord(28)
        case "n": return firebirdCoord(27)
        case "o": return firebirdCoord(26)
        case "p": return firebirdCoord(24)
        case "q": return firebirdCoord(23)
        case "r": return firebirdCoord(22)
        case "s": return firebirdCoord(17)
        case "t": return firebirdCoord(16)
        case "u": return firebirdCoord(15)
        case "v": return firebirdCoord(13)
        case "w": return firebirdCoord(12)
        case "x": return firebirdCoord(11)
        case "y": return firebirdCoord(6)
        case "z": return firebirdCoord(5)
        default: return nil
        }
    }
}
