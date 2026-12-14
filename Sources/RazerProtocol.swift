import Foundation

enum RazerProtocol {
    static let vendorID = 0x1532
    static let viperUltimateWired = 0x007A
    static let viperUltimateWireless = 0x007B
    static let reportLength = 90
    static let logoLED: UInt8 = 0x04
    static let stored: UInt8 = 0x01
    static let settingsTransaction: UInt8 = 0xFF
    static let lightingTransaction: UInt8 = 0x3F

    static let preferredProducts = [viperUltimateWireless, viperUltimateWired]

    static func report(transaction: UInt8, commandClass: UInt8, commandID: UInt8, arguments: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: reportLength)
        bytes[1] = transaction
        bytes[5] = UInt8(min(arguments.count, 80))
        bytes[6] = commandClass
        bytes[7] = commandID
        for (offset, byte) in arguments.enumerated() where offset < 80 {
            bytes[8 + offset] = byte
        }
        var checksum: UInt8 = 0
        for index in 2..<88 {
            checksum ^= bytes[index]
        }
        bytes[88] = checksum
        return bytes
    }

    static func getDPI() -> [UInt8] {
        report(transaction: settingsTransaction, commandClass: 0x04, commandID: 0x85, arguments: [0x00, 0, 0, 0, 0, 0, 0])
    }

    static func setDPI(_ dpi: Int) -> [UInt8] {
        let snapped = snapDPI(dpi)
        let high = UInt8((snapped >> 8) & 0xFF)
        let low = UInt8(snapped & 0xFF)
        return report(
            transaction: settingsTransaction,
            commandClass: 0x04,
            commandID: 0x05,
            arguments: [stored, high, low, high, low, 0x00, 0x00]
        )
    }

    static func getBattery() -> [UInt8] {
        report(transaction: settingsTransaction, commandClass: 0x07, commandID: 0x80, arguments: [0x00, 0x00])
    }

    static func getCharging() -> [UInt8] {
        report(transaction: settingsTransaction, commandClass: 0x07, commandID: 0x84, arguments: [0x00, 0x00])
    }

    static func getPollingRate() -> [UInt8] {
        report(transaction: settingsTransaction, commandClass: 0x00, commandID: 0x85, arguments: [0x00])
    }

    static func setPollingRate(_ hertz: Int) -> [UInt8] {
        let code: UInt8
        switch hertz {
        case 1000: code = 0x01
        case 500: code = 0x02
        case 125: code = 0x08
        default: code = 0x01
        }
        return report(transaction: settingsTransaction, commandClass: 0x00, commandID: 0x05, arguments: [code])
    }

    static func staticLogo(red: UInt8, green: UInt8, blue: UInt8) -> [UInt8] {
        report(
            transaction: lightingTransaction,
            commandClass: 0x0F,
            commandID: 0x02,
            arguments: [stored, logoLED, 0x01, 0x00, 0x00, 0x01, red, green, blue]
        )
    }

    static func spectrumLogo() -> [UInt8] {
        report(
            transaction: lightingTransaction,
            commandClass: 0x0F,
            commandID: 0x02,
            arguments: [stored, logoLED, 0x03, 0x00, 0x00, 0x00]
        )
    }

    static func lightsOff() -> [UInt8] {
        report(
            transaction: lightingTransaction,
            commandClass: 0x0F,
            commandID: 0x02,
            arguments: [stored, logoLED, 0x00, 0x00, 0x00, 0x00]
        )
    }

    static func getBrightness() -> [UInt8] {
        report(transaction: lightingTransaction, commandClass: 0x0F, commandID: 0x84, arguments: [stored, logoLED, 0x00])
    }

    static func setBrightness(_ brightness: Int) -> [UInt8] {
        let value = UInt8(min(255, max(0, brightness)))
        return report(
            transaction: lightingTransaction,
            commandClass: 0x0F,
            commandID: 0x04,
            arguments: [stored, logoLED, value]
        )
    }

    static func snapDPI(_ value: Int) -> Int {
        let clamped = min(20_000, max(100, value))
        return (clamped / 50) * 50
    }

    static func dpi(from report: [UInt8]) -> (Int, Int)? {
        guard report.count >= 13 else { return nil }
        let x = (Int(report[9]) << 8) | Int(report[10])
        let y = (Int(report[11]) << 8) | Int(report[12])
        guard (100...20_000).contains(x) else { return nil }
        return (x, y)
    }

    static func batteryPercent(from report: [UInt8]) -> Int? {
        guard report.count >= 10 else { return nil }
        let raw = Int(report[9])
        return Int((Double(raw) * 100.0 / 255.0).rounded())
    }

    static func isCharging(from report: [UInt8]) -> Bool? {
        guard report.count >= 10 else { return nil }
        return report[9] == 0x01
    }

    static func pollingRate(from report: [UInt8]) -> Int? {
        guard report.count >= 9 else { return nil }
        switch report[8] {
        case 0x01: return 1000
        case 0x02: return 500
        case 0x08: return 125
        default: return nil
        }
    }

    static func brightness(from report: [UInt8]) -> Int? {
        guard report.count >= 11 else { return nil }
        return Int(report[10])
    }

    /// Thumb buttons, then the pair on the other side. Confirmed by command 0x02/0x84 on this mouse.
    static let sideButtonIDs: [UInt8] = [0x04, 0x05, 0x06, 0x07]

    static func sideButtonTitle(_ id: UInt8) -> String {
        switch id {
        case 0x04: return "Back"
        case 0x05: return "Forward"
        case 0x06: return "Right 6"
        case 0x07: return "Right 7"
        default: return "Button \(id)"
        }
    }

    /// Profile slot 1, base layer. Class 0x02, id 0x8C, 10 argument bytes.
    static func getButtonFunction(id: UInt8) -> [UInt8] {
        var arguments = [UInt8](repeating: 0, count: 10)
        arguments[0] = stored
        arguments[1] = id
        return report(transaction: settingsTransaction, commandClass: 0x02, commandID: 0x8C, arguments: arguments)
    }

    /// Same entry, written with class 0x02, id 0x0C. The 7-byte function starts at argument 3.
    static func setButtonFunction(id: UInt8, block: [UInt8]) -> [UInt8] {
        var arguments = [UInt8](repeating: 0, count: 10)
        arguments[0] = stored
        arguments[1] = id
        for (offset, byte) in block.prefix(7).enumerated() {
            arguments[3 + offset] = byte
        }
        return report(transaction: settingsTransaction, commandClass: 0x02, commandID: 0x0C, arguments: arguments)
    }

    /// Reply arguments 3–9. Requires the button id to be echoed.
    static func functionBlock(from report: [UInt8], id: UInt8) -> [UInt8]? {
        guard report.count >= 18,
              report[6] == 0x02,
              report[7] == 0x8C || report[7] == 0x0C,
              report[9] == id else {
            return nil
        }
        return Array(report[11..<18])
    }

    static func functionBlock(action: SideButtonAction, id: UInt8) -> [UInt8] {
        switch action {
        case .default:
            switch id {
            case 0x06: return mediaFunction(0x00B6)
            case 0x07: return mediaFunction(0x00B5)
            default: return mouseFunction(id)
            }
        case .off:
            return [0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00]
        case .copy:
            return keyFunction(modifiers: 0x08, usage: 0x06)
        case .paste:
            return keyFunction(modifiers: 0x08, usage: 0x19)
        case .missionControl:
            return keyFunction(modifiers: 0x01, usage: 0x52)
        case .browserBack:
            return keyFunction(modifiers: 0x08, usage: 0x2F)
        case .browserForward:
            return keyFunction(modifiers: 0x08, usage: 0x30)
        case .mouseBack:
            return mouseFunction(0x04)
        case .mouseForward:
            return mouseFunction(0x05)
        case .previousTrack:
            return mediaFunction(0x00B6)
        case .nextTrack:
            return mediaFunction(0x00B5)
        }
    }

    private static func mouseFunction(_ button: UInt8) -> [UInt8] {
        [0x01, 0x01, button, 0x00, 0x00, 0x00, 0x00]
    }

    private static func keyFunction(modifiers: UInt8, usage: UInt8) -> [UInt8] {
        [0x02, 0x02, modifiers, usage, 0x00, 0x00, 0x00]
    }

    private static func mediaFunction(_ usage: UInt16) -> [UInt8] {
        [0x0A, 0x02, UInt8((usage >> 8) & 0xFF), UInt8(usage & 0xFF), 0x00, 0x00, 0x00]
    }
}

enum SideButtonAction: String, CaseIterable, Identifiable, Sendable {
    case `default`
    case off
    case copy
    case paste
    case missionControl
    case browserBack
    case browserForward
    case mouseBack
    case mouseForward
    case previousTrack
    case nextTrack

    var id: String { rawValue }

    func label(for button: UInt8) -> String {
        switch self {
        case .default:
            switch button {
            case 0x04: return "Default (back)"
            case 0x05: return "Default (forward)"
            case 0x06: return "Default (previous)"
            case 0x07: return "Default (next)"
            default: return "Default"
            }
        case .off: return "Off"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .missionControl: return "Mission Control"
        case .browserBack: return "Browser Back"
        case .browserForward: return "Browser Forward"
        case .mouseBack: return "Mouse Back"
        case .mouseForward: return "Mouse Forward"
        case .previousTrack: return "Previous Track"
        case .nextTrack: return "Next Track"
        }
    }

    static func options(for button: UInt8) -> [SideButtonAction] {
        let factory = RazerProtocol.functionBlock(action: .default, id: button)
        return allCases.filter { action in
            action == .default || RazerProtocol.functionBlock(action: action, id: button) != factory
        }
    }

    static func matching(_ block: [UInt8], id: UInt8) -> SideButtonAction? {
        options(for: id).first { RazerProtocol.functionBlock(action: $0, id: id) == block }
    }
}
