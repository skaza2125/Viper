import Foundation
import IOKit
import IOKit.hid

struct MouseReading: Sendable {
    var name: String = "Razer Viper Ultimate"
    var connected = false
    var dpiX = 800
    var dpiY = 800
    var batteryPercent: Int?
    var charging: Bool?
    var pollHertz: Int?
    var brightness: Int?
    var sideButtons: [SideButtonMapping] = []
    var message: String?
}

struct SideButtonMapping: Sendable, Equatable, Identifiable {
    var id: UInt8
    var action: SideButtonAction?
    var title: String { RazerProtocol.sideButtonTitle(id) }
}

enum HIDAccess {
    case granted
    case denied
    case unknown

    static func current() -> HIDAccess {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: return .granted
        case kIOHIDAccessTypeDenied: return .denied
        default: return .unknown
        }
    }
}

final class RazerHID {
    private let runner = HIDRunner()
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private let logURL = URL(fileURLWithPath: "/tmp/viper.log")

    func requestAccess() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    func read() -> MouseReading {
        runner.sync { self.readOnQueue() }
    }

    func setDPI(_ dpi: Int) -> MouseReading {
        runner.sync {
            _ = self.transact(RazerProtocol.setDPI(dpi))
            return self.readOnQueue()
        }
    }

    func setPollingRate(_ hertz: Int) -> MouseReading {
        runner.sync {
            _ = self.transact(RazerProtocol.setPollingRate(hertz))
            return self.readOnQueue()
        }
    }

    func setLogo(red: UInt8, green: UInt8, blue: UInt8) -> MouseReading {
        runner.sync {
            _ = self.transact(RazerProtocol.staticLogo(red: red, green: green, blue: blue))
            return self.readOnQueue()
        }
    }

    func setSpectrum() -> MouseReading {
        runner.sync {
            _ = self.transact(RazerProtocol.spectrumLogo())
            return self.readOnQueue()
        }
    }

    func setLightsOff() -> MouseReading {
        runner.sync {
            _ = self.transact(RazerProtocol.lightsOff())
            return self.readOnQueue()
        }
    }

    func exercise() -> String {
        runner.sync { self.exerciseOnRunner() }
    }

    func setBrightness(_ brightness: Int) -> MouseReading {
        runner.sync {
            _ = self.transact(RazerProtocol.setBrightness(brightness))
            return self.readOnQueue()
        }
    }

    func setSideButton(_ id: UInt8, _ action: SideButtonAction) -> MouseReading {
        runner.sync {
            do {
                try self.openDevice()
                let block = RazerProtocol.functionBlock(action: action, id: id)
                guard let current = self.transact(RazerProtocol.getButtonFunction(id: id)),
                      let original = RazerProtocol.functionBlock(from: current, id: id) else {
                    var reading = self.readOnQueue()
                    reading.message = "Could not read that side button before changing it."
                    return reading
                }
                if original == block {
                    return self.readOnQueue()
                }
                _ = self.transact(RazerProtocol.setButtonFunction(id: id, block: block))
                if let after = self.transact(RazerProtocol.getButtonFunction(id: id)),
                   RazerProtocol.functionBlock(from: after, id: id) == block {
                    self.log("side button \(String(format: "0x%02x", id)) \(action.rawValue)")
                    return self.readOnQueue()
                }
                _ = self.transact(RazerProtocol.setButtonFunction(id: id, block: original))
                let checked = self.transact(RazerProtocol.getButtonFunction(id: id))
                    .flatMap { RazerProtocol.functionBlock(from: $0, id: id) }
                let restored = checked == Optional(original)
                self.log("side button \(String(format: "0x%02x", id)) rejected restored=\(restored)")
                var reading = self.readOnQueue()
                reading.message = restored
                    ? "That mapping did not stick. The previous one is still on the mouse."
                    : "That mapping did not stick, and the previous one could not be restored."
                return reading
            } catch {
                var reading = MouseReading()
                reading.message = error.localizedDescription
                self.log(error.localizedDescription)
                return reading
            }
        }
    }

    private func readOnQueue() -> MouseReading {
        var reading = MouseReading()
        do {
            try openDevice()
            reading.connected = true
            reading.name = deviceName()
            if let report = transact(RazerProtocol.getDPI()), let dpi = RazerProtocol.dpi(from: report) {
                reading.dpiX = dpi.0
                reading.dpiY = dpi.1
            } else {
                reading.message = "The mouse answered, but the DPI value was not usable."
            }
            if let report = transact(RazerProtocol.getBattery()) {
                reading.batteryPercent = RazerProtocol.batteryPercent(from: report)
            }
            if let report = transact(RazerProtocol.getCharging()) {
                reading.charging = RazerProtocol.isCharging(from: report)
            }
            if let report = transact(RazerProtocol.getPollingRate()) {
                reading.pollHertz = RazerProtocol.pollingRate(from: report)
            }
            if let report = transact(RazerProtocol.getBrightness()) {
                reading.brightness = RazerProtocol.brightness(from: report)
            }
            reading.sideButtons = RazerProtocol.sideButtonIDs.compactMap { id in
                guard let report = transact(RazerProtocol.getButtonFunction(id: id)),
                      let block = RazerProtocol.functionBlock(from: report, id: id) else {
                    return nil
                }
                return SideButtonMapping(id: id, action: SideButtonAction.matching(block, id: id))
            }
        } catch {
            reading.connected = false
            reading.message = error.localizedDescription
            log(error.localizedDescription)
        }
        return reading
    }

    private func exerciseOnRunner() -> String {
        var lines: [String] = []
        do {
            try openDevice()
            lines.append("opened \(deviceName())")
            guard let before = transact(RazerProtocol.getDPI()), let original = RazerProtocol.dpi(from: before) else {
                lines.append("dpi read failed \(hex(transact(RazerProtocol.getDPI()) ?? []))")
                return lines.joined(separator: "\n")
            }
            lines.append("dpi before \(original.0)x\(original.1)")
            let trial = original.0 == 800 ? 1600 : 800
            let setReport = transact(RazerProtocol.setDPI(trial))
            let after = transact(RazerProtocol.getDPI()).flatMap(RazerProtocol.dpi(from:))
            _ = transact(RazerProtocol.setDPI(original.0))
            let restored = transact(RazerProtocol.getDPI()).flatMap(RazerProtocol.dpi(from:))
            lines.append("dpi set \(trial) status=\(statusByte(setReport)) readback=\(after.map { "\($0.0)" } ?? "nil") restored=\(restored.map { "\($0.0)" } ?? "nil")")
            if let battery = transact(RazerProtocol.getBattery()) {
                lines.append("battery raw=\(battery.count > 9 ? Int(battery[9]) : -1) percent=\(RazerProtocol.batteryPercent(from: battery).map(String.init) ?? "nil") \(hex(battery))")
            } else {
                lines.append("battery failed")
            }
            if let charge = transact(RazerProtocol.getCharging()) {
                lines.append("charging=\(String(describing: RazerProtocol.isCharging(from: charge))) \(hex(charge))")
            } else {
                lines.append("charge failed")
            }
            let color = transact(RazerProtocol.staticLogo(red: 0x00, green: 0xFF, blue: 0x00))
            lines.append("logo green status=\(statusByte(color)) \(hex(color ?? []))")
        } catch {
            lines.append("exercise error: \(error.localizedDescription)")
        }
        return lines.joined(separator: "\n")
    }

    private func statusByte(_ report: [UInt8]?) -> String {
        guard let status = report?.first else { return "none" }
        return String(format: "0x%02x", status)
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.prefix(16).map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    private func openDevice() throws {
        if device != nil { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: RazerProtocol.vendorID] as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        _ = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.2, false)

        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            throw HIDError.notFound
        }
        let ranked = devices
            .filter { featureSize($0) >= RazerProtocol.reportLength }
            .sorted { lhs, rhs in
                productRank(productID(lhs)) < productRank(productID(rhs))
            }
        guard let target = ranked.first else { throw HIDError.notFound }
        let opened = IOHIDDeviceOpen(target, IOOptionBits(kIOHIDOptionsTypeNone))
        guard opened == kIOReturnSuccess else { throw HIDError.openFailed(opened) }
        device = target
        log("opened \(deviceName()) pid=\(String(format: "0x%04x", productID(target)))")
    }

    @discardableResult
    private func transact(_ request: [UInt8]) -> [UInt8]? {
        guard let device else { return nil }
        let setResult = request.withUnsafeBufferPointer { pointer -> IOReturn in
            guard let base = pointer.baseAddress else { return kIOReturnError }
            return IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0, base, request.count)
        }
        guard setResult == kIOReturnSuccess else {
            log("set report failed \(String(format: "0x%08x", setResult))")
            return nil
        }

        for _ in 0..<8 {
            CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.07, false)
            var response = [UInt8](repeating: 0, count: RazerProtocol.reportLength)
            var length = CFIndex(response.count)
            let getResult = response.withUnsafeMutableBufferPointer { pointer -> IOReturn in
                guard let base = pointer.baseAddress else { return kIOReturnError }
                return IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0, base, &length)
            }
            guard getResult == kIOReturnSuccess else {
                log("get report failed \(String(format: "0x%08x", getResult))")
                return nil
            }
            if length > 0 && length < response.count {
                response.removeLast(response.count - length)
            }
            let status = response.first ?? 0xFF
            log("status \(String(format: "0x%02x", status)) \(response.prefix(16).map { String(format: "%02x", $0) }.joined(separator: " "))")
            if status == 0x02 { return response }
            if status == 0x03 || status == 0x05 { return nil }
        }
        return nil
    }

    private func deviceName() -> String {
        guard let device else { return "Razer Viper Ultimate" }
        return IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Razer Viper Ultimate"
    }

    private func productID(_ device: IOHIDDevice) -> Int {
        IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
    }

    private func featureSize(_ device: IOHIDDevice) -> Int {
        IOHIDDeviceGetProperty(device, kIOHIDMaxFeatureReportSizeKey as CFString) as? Int ?? 0
    }

    private func productRank(_ product: Int) -> Int {
        if let index = RazerProtocol.preferredProducts.firstIndex(of: product) { return index }
        return 100
    }

    private func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: logURL.path) {
                if let handle = try? FileHandle(forWritingTo: logURL) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                }
            } else {
                try? data.write(to: logURL)
            }
        }
    }
}

private final class HIDRunner {
    private var thread: Thread?
    private var loop: RunLoop?
    private let started = DispatchSemaphore(value: 0)

    func sync<T>(_ work: @escaping () -> T) -> T {
        if thread == nil {
            let thread = Thread { [self] in
                self.loop = RunLoop.current
                RunLoop.current.add(Port(), forMode: .default)
                self.started.signal()
                RunLoop.current.run()
            }
            thread.name = "viper.hid"
            self.thread = thread
            thread.start()
            started.wait()
        }
        var result: T!
        let done = DispatchSemaphore(value: 0)
        loop?.perform {
            result = work()
            done.signal()
        }
        done.wait()
        return result
    }
}

private enum HIDError: LocalizedError {
    case notFound
    case openFailed(IOReturn)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "Plug in the Viper Ultimate dongle, then click the menu bar icon again."
        case .openFailed(let code) where code == kIOReturnNotPermitted:
            return "macOS blocked the mouse. Allow RazerMacOS under Input Monitoring, then click the menu bar icon again."
        case .openFailed(let code) where code == kIOReturnExclusiveAccess:
            return "Razer’s driver currently has exclusive access to the mouse."
        case .openFailed(let code):
            return String(format: "Could not open the mouse (0x%08x).", code)
        }
    }
}
