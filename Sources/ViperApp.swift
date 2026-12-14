import AppKit
import ServiceManagement
import SwiftUI

enum StatusBarDisplay: String, CaseIterable, Identifiable {
    case battery
    case dpi
    case both

    var id: String { rawValue }

    var label: String {
        switch self {
        case .battery: return "Battery"
        case .dpi: return "DPI"
        case .both: return "Battery & DPI"
        }
    }
}

enum SideButtonSelection: Hashable {
    case action(SideButtonAction)
    case custom
}

private enum ViperDefaults {
    static let statusBarDisplay = "statusBarDisplay"
}

final class RazerMouse: ObservableObject {
    @Published var reading = MouseReading()
    @Published var access: HIDAccess = .unknown
    @Published var busy = false
    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var statusBarDisplay: StatusBarDisplay

    let hid = RazerHID()
    var onChange: (() -> Void)?

    init() {
        let raw = UserDefaults.standard.string(forKey: ViperDefaults.statusBarDisplay)
        statusBarDisplay = StatusBarDisplay(rawValue: raw ?? "") ?? .battery
    }

    func setStatusBarDisplay(_ mode: StatusBarDisplay) {
        guard mode != statusBarDisplay else { return }
        statusBarDisplay = mode
        UserDefaults.standard.set(mode.rawValue, forKey: ViperDefaults.statusBarDisplay)
        onChange?()
    }

    func refreshAccess() {
        access = HIDAccess.current()
    }

    func requestAccess() {
        _ = hid.requestAccess()
        access = HIDAccess.current()
        if access == .granted {
            refresh()
        }
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        let hid = hid
        Task.detached {
            let reading = hid.read()
            await MainActor.run {
                self.reading = reading
                self.busy = false
                self.onChange?()
            }
        }
    }

    func setDPI(_ dpi: Int) {
        run { $0.setDPI(dpi) }
    }

    func setPollingRate(_ hertz: Int) {
        guard hertz != reading.pollHertz else { return }
        run { $0.setPollingRate(hertz) }
    }

    func setLogo(red: UInt8, green: UInt8, blue: UInt8) {
        run { $0.setLogo(red: red, green: green, blue: blue) }
    }

    func setSpectrum() {
        run { $0.setSpectrum() }
    }

    func setLightsOff() {
        run { $0.setLightsOff() }
    }

    func setBrightness(_ brightness: Int) {
        run { $0.setBrightness(brightness) }
    }

    func setSideButton(_ id: UInt8, _ action: SideButtonAction) {
        guard reading.sideButtons.first(where: { $0.id == id })?.action != action else { return }
        run { $0.setSideButton(id, action) }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            opensAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            reading.message = error.localizedDescription
        }
    }

    private func run(_ work: @escaping (RazerHID) -> MouseReading) {
        guard !busy else { return }
        busy = true
        let hid = hid
        Task.detached {
            let reading = work(hid)
            await MainActor.run {
                self.reading = reading
                self.busy = false
                self.onChange?()
            }
        }
    }
}

@main
enum ViperMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let mouse = RazerMouse()
    private var statusItem: NSStatusItem!
    private var panel: NSPanel!
    private var hosting: NSHostingController<ViperPanel>!
    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "RazerMacOS")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(togglePanel)
        }

        mouse.onChange = { [weak self] in
            self?.updateStatusTitle()
            self?.placePanel()
        }

        hosting = NSHostingController(rootView: ViperPanel(mouse: mouse))
        hosting.sizingOptions = .preferredContentSize
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentViewController = hosting

        mouse.refreshAccess()
        if mouse.access != .granted {
            mouse.requestAccess()
            mouse.refreshAccess()
        }
        updateStatusTitle()
        launchLog("launched access=\(mouse.access)")
        DispatchQueue.main.async { [weak self] in
            self?.showPanel()
            guard let self, CommandLine.arguments.contains("--self-test") else { return }
            if self.mouse.access != .granted {
                self.mouse.requestAccess()
            }
            let hid = self.mouse.hid
            DispatchQueue.global(qos: .userInitiated).async {
                let report = hid.exercise()
                DispatchQueue.main.async {
                    self.launchLog(report)
                }
            }
        }
    }

    @objc private func togglePanel() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        mouse.refreshAccess()
        mouse.refresh()
        placePanel()
        panel.orderFrontRegardless()
        watchForOutsideClicks()
        launchLog("panel visible=\(panel.isVisible) frame=\(NSStringFromRect(panel.frame)) access=\(mouse.access)")
    }

    private func hidePanel() {
        panel.orderOut(nil)
        stopWatchingForOutsideClicks()
    }

    private func watchForOutsideClicks() {
        stopWatchingForOutsideClicks()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.hidePanel()
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            if self.clickIsOutsidePanel(event) {
                self.hidePanel()
            }
            return event
        }
    }

    private func stopWatchingForOutsideClicks() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    private func clickIsOutsidePanel(_ event: NSEvent) -> Bool {
        if event.window == panel {
            return false
        }
        if let button = statusItem.button, event.window == button.window {
            let point = button.convert(event.locationInWindow, from: nil)
            if button.bounds.contains(point) {
                return false
            }
        }
        return true
    }

    private func placePanel() {
        hosting.view.layoutSubtreeIfNeeded()
        var size = hosting.preferredContentSize
        if size.width < 200 || size.height < 80 {
            size = NSSize(width: 320, height: 420)
        }
        size.width = max(size.width, 300)
        let screen = statusItem.button?.window?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        var origin = NSPoint(x: visible.maxX - size.width - 12, y: visible.maxY - size.height - 8)
        if let button = statusItem.button, let buttonWindow = button.window {
            let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let anchor = NSPoint(x: buttonFrame.midX, y: buttonFrame.midY)
            if visible.insetBy(dx: -20, dy: -20).contains(anchor) {
                origin.x = min(max(buttonFrame.maxX - size.width, visible.minX + 8), visible.maxX - size.width - 8)
                origin.y = buttonFrame.minY - size.height - 6
                if origin.y < visible.minY {
                    origin.y = visible.maxY - size.height - 8
                }
            }
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func launchLog(_ message: String) {
        NSLog("Viper: %@", message)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/viper.log")
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path), let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private func updateStatusTitle() {
        guard let button = statusItem?.button else { return }
        let mouseImage = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "RazerMacOS")
        mouseImage?.isTemplate = true
        button.image = mouseImage

        guard mouse.reading.connected else {
            button.title = ""
            button.imagePosition = .imageLeading
            return
        }

        let reading = mouse.reading
        let charging = reading.charging == true
        var title = ""

        switch mouse.statusBarDisplay {
        case .battery:
            if let percent = reading.batteryPercent {
                title = charging ? " \(percent)% ⚡" : " \(percent)%"
            }
        case .dpi:
            title = " \(reading.dpiX)"
        case .both:
            var parts: [String] = []
            if let percent = reading.batteryPercent {
                parts.append(charging ? "\(percent)%⚡" : "\(percent)%")
            }
            parts.append("\(reading.dpiX)")
            title = " " + parts.joined(separator: " · ")
        }

        button.title = title
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
    }
}

struct ViperPanel: View {
    @ObservedObject var mouse: RazerMouse
    @State private var dpiDraft: Double = 800
    @State private var brightnessDraft: Double = 255
    @State private var draggingDPI = false
    @State private var draggingBrightness = false

    private let presets = [400, 800, 1600, 3200, 6400]
    private let colors: [(String, UInt8, UInt8, UInt8)] = [
        ("Green", 0x00, 0xFF, 0x00),
        ("White", 0xFF, 0xFF, 0xFF),
        ("Red", 0xFF, 0x00, 0x00),
        ("Blue", 0x00, 0x80, 0xFF),
        ("Purple", 0xB0, 0x00, 0xFF),
        ("Orange", 0xFF, 0x60, 0x00),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if mouse.reading.connected {
                battery
                dpi
                polling
                sideButtons
                lighting
            } else if mouse.busy {
                Text("Connecting to the mouse…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if mouse.access != .granted || mouse.reading.message?.contains("Input Monitoring") == true {
                permission
            } else {
                disconnected
            }
            if let message = mouse.reading.message, mouse.reading.connected || mouse.access == .granted {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear {
            dpiDraft = Double(mouse.reading.dpiX)
            brightnessDraft = Double(mouse.reading.brightness ?? 255)
        }
        .onChange(of: mouse.reading.dpiX) { _, value in
            if !draggingDPI { dpiDraft = Double(value) }
        }
        .onChange(of: mouse.reading.brightness) { _, value in
            if !draggingBrightness, let value { brightnessDraft = Double(value) }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Viper Ultimate")
                    .font(.headline)
                Text(mouse.reading.connected ? mouse.reading.name : "Not connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if mouse.busy {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("macOS has to allow RazerMacOS to talk to the mouse. That permission is called Input Monitoring. Turn RazerMacOS on in that list. This update needs the switch again if you already allowed an earlier launch. RazerMacOS uses it for DPI, the logo light, battery, and side buttons, not to record clicks.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow Input Monitoring") {
                mouse.requestAccess()
            }
            .keyboardShortcut(.defaultAction)
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private var disconnected: some View {
        Text("The Viper Ultimate dongle is not available. Plug it in and click the menu bar icon again.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var battery: some View {
        HStack {
            Label(batteryText, systemImage: batterySymbol)
            Spacer()
            if mouse.reading.charging == true {
                Text("Charging")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var batteryText: String {
        if let percent = mouse.reading.batteryPercent {
            return "\(percent)%"
        }
        return "Battery unavailable"
    }

    private var batterySymbol: String {
        guard let percent = mouse.reading.batteryPercent else { return "battery.0" }
        if mouse.reading.charging == true { return "battery.100percent.bolt" }
        switch percent {
        case 80...100: return "battery.100percent"
        case 60..<80: return "battery.75percent"
        case 40..<60: return "battery.50percent"
        case 15..<40: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private var dpi: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("DPI")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int(dpiDraft))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $dpiDraft, in: 100...20_000, step: 50) { editing in
                draggingDPI = editing
                if !editing {
                    mouse.setDPI(Int(dpiDraft))
                }
            }
            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { preset in
                    Button("\(preset)") {
                        dpiDraft = Double(preset)
                        mouse.setDPI(preset)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private var sideButtons: some View {
        Group {
            if !mouse.reading.sideButtons.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Side buttons")
                        .font(.subheadline.weight(.semibold))
                    ForEach(mouse.reading.sideButtons) { mapping in
                        HStack {
                            Text(mapping.title)
                                .font(.callout)
                            Spacer(minLength: 8)
                            Picker(mapping.title, selection: Binding(
                                get: {
                                    if let action = mapping.action {
                                        return SideButtonSelection.action(action)
                                    }
                                    return .custom
                                },
                                set: { selection in
                                    if case .action(let action) = selection {
                                        mouse.setSideButton(mapping.id, action)
                                    }
                                }
                            )) {
                                if mapping.action == nil {
                                    Text("Custom").tag(SideButtonSelection.custom)
                                }
                                ForEach(SideButtonAction.options(for: mapping.id)) { action in
                                    Text(action.label(for: mapping.id)).tag(SideButtonSelection.action(action))
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(maxWidth: 168)
                        }
                    }
                    Text("Saved on the mouse, so it keeps working after you quit RazerMacOS. Back and Forward are the thumb buttons. Right 6 and Right 7 are the other side.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var polling: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Polling")
                .font(.subheadline.weight(.semibold))
            Picker("Polling", selection: Binding(
                get: { mouse.reading.pollHertz ?? 1000 },
                set: { mouse.setPollingRate($0) }
            )) {
                Text("125 Hz").tag(125)
                Text("500 Hz").tag(500)
                Text("1000 Hz").tag(1000)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var lighting: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Logo")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                ForEach(colors, id: \.0) { color in
                    Button {
                        mouse.setLogo(red: color.1, green: color.2, blue: color.3)
                    } label: {
                        Circle()
                            .fill(Color(red: Double(color.1) / 255, green: Double(color.2) / 255, blue: Double(color.3) / 255))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(color.0)
                }
            }
            HStack {
                Button("Spectrum") { mouse.setSpectrum() }
                    .controlSize(.small)
                Button("Off") { mouse.setLightsOff() }
                    .controlSize(.small)
            }
            HStack {
                Text("Brightness")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $brightnessDraft, in: 0...255, step: 1) { editing in
                    draggingBrightness = editing
                    if !editing {
                        mouse.setBrightness(Int(brightnessDraft))
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Menu bar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Menu bar", selection: Binding(
                    get: { mouse.statusBarDisplay },
                    set: { mouse.setStatusBarDisplay($0) }
                )) {
                    ForEach(StatusBarDisplay.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
            }
            HStack {
                Toggle("Open at login", isOn: Binding(
                    get: { mouse.opensAtLogin },
                    set: { mouse.setOpensAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .controlSize(.small)
            }
        }
    }
}
