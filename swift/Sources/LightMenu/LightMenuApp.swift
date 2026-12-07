import AppKit
import Foundation
import TuyaKit

/// 💡 LightMenu — menu-bar popover built to ui_design/DESIGN.md (dark, 360 wide).
/// Wheel / temperature capsule / brightness capsule / scene swatches, NSPopover chrome,
/// TuyaKit LAN 3.5 underneath. Pure AppKit (CLT Swift has no SwiftUI macro plugins).
@main
final class LightMenuApp: NSObject, NSApplicationDelegate, @unchecked Sendable {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count {
            Snapshot.renderBoth(to: args[i + 1])
            exit(0)
        }

        let app = NSApplication.shared
        let delegate = LightMenuApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var controller: PopoverController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Register App Shortcuts with the system (Apple's Accelerating App Interactions pattern).
        LightMenuShortcuts.updateAppShortcutParameters()
        controller = PopoverController(bridge: LightBridge(), statusUpdate: { [weak self] state, syncing in
            self?.paintIcon(state, syncing: syncing)
        })
        popover.contentViewController = controller
        popover.delegate = self
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentSize = NSSize(width: D.popoverWidth, height: 480)

        // .transient is unreliable while our app is background: explicitly close on any
        // click outside our own windows (other apps, desktop, menu bar elsewhere).
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
        }

        let button = statusItem.button!
        installRightClickMenu()
        button.image = MenuBarIcon.image(isOn: false, dotColour: nil)
        button.target = self
        button.action = #selector(togglePopover(_:))
        controller?.connectAndRefresh()
    }

    /// Right-click on the 💡 → quick menu: open / quit.
    private func installRightClickMenu() {
        _ = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] ev in
            guard let self, let button = self.statusItem.button,
                  let win = button.window, ev.window === win else { return ev }
            let loc = win.convertPoint(fromScreen: NSEvent.mouseLocation)
            guard button.bounds.contains(loc) else { return ev }
            if self.popover.isShown { self.popover.performClose(self) }

            let menu = NSMenu()
            let open = NSMenuItem(title: "Open LightMenu", action: #selector(self.togglePopover(_:)), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
            menu.addItem(.separator())
            let quit = NSMenuItem(title: "Quit LightMenu", action: #selector(self.quitApp), keyEquivalent: "q")
            quit.target = self
            menu.addItem(quit)
            menu.popUp(positioning: nil, at: NSPoint(x: 2, y: win.frame.height), in: button)
            return nil // swallow: this was ours
        }
    }

    @objc func quitApp() { NSApp.terminate(nil) }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            controller?.connectAndRefresh()
        }
        controller?.popoverVisible = popover.isShown
    }

    private func paintIcon(_ state: LightUIState, syncing: Bool) {
        let dot = state.isOn ? lightDisplayColour(state) : nil
        statusItem.button?.image = MenuBarIcon.image(isOn: state.isOn, dotColour: dot, syncing: syncing)
    }
}

// MARK: - Device bridge

final class LightBridge {
    private(set) var connection: TuyaConnection?
    private var lastSend = Date.distantPast
    private var pending: DPS?
    private var pendingTask: Task<Void, Never>?

    init() {
        guard let config = try? BulbConfig.load() else { return }
        connection = try? config.makeConnection()
    }

    /// Drag-path sends: at most ~8/s (HANDOFF says bulbs choke when flooded); final value on drag end.
    func sendCoalesced(_ dps: DPS, maxInterval: TimeInterval = 0.12) {
        pending = dps
        let elapsed = Date().timeIntervalSince(lastSend)
        if elapsed >= maxInterval {
            flushPending()
        } else if pendingTask == nil {
            let wait = maxInterval - elapsed
            pendingTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                self?.flushPending()
            }
        }
    }

    private func flushPending() {
        pendingTask?.cancel()
        pendingTask = nil
        guard let dps = pending else { return }
        pending = nil
        lastSend = Date()
        set(dps)
    }

    func set(_ dps: DPS) {
        guard let connection else { return }
        Task {
            do {
                try await connection.set(dps)
            } catch {
                try? await connection.connect()
                do { try await connection.set(dps) } catch {}
            }
        }
    }
}

// MARK: - Snapshot dev aid

enum Snapshot {
    static func renderBoth(to path: String) {
        let bridge = LightBridge()
        let views: [(String, NSView, NSSize)] = [
            ("colour", PopoverController(bridge: bridge, statusUpdate: { _, _ in }, initialMode: .colour)),
            ("white", PopoverController(bridge: bridge, statusUpdate: { _, _ in }, initialMode: .white)),
            ("screen", PopoverController(bridge: bridge, statusUpdate: { _, _ in }, initialMode: .screen)),
        ].map { name, vc in
            _ = vc.view
            AutoLayoutForce.forceLayout(vc.view, height: vc.idealHeight())
            return (name, vc.view, NSSize(width: D.popoverWidth, height: vc.idealHeight()))
        }
        let sizes = views.map { $0.2 }
        func pngOf(_ view: NSView, _ size: NSSize) -> NSImage? {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: NSRect(origin: .zero, size: size)) else { return nil }
            view.cacheDisplay(in: NSRect(origin: .zero, size: size), to: rep)
            return NSImage(data: rep.representation(using: .png, properties: [:]) ?? Data())
        }
        let height = sizes.reduce(24, { $0 + $1.height + 24 })
        let img = NSImage(size: NSSize(width: D.popoverWidth, height: height))
        img.lockFocus()
        D.surface.setFill()
        NSRect(x: 0, y: 0, width: D.popoverWidth, height: height).fill()
        var y = height - 24
        for (_, v, size) in views {
            let png = pngOf(v, size)
            png?.draw(in: NSRect(x: 0, y: y - size.height, width: size.width, height: size.height))
            y -= size.height + 24
        }
        img.unlockFocus()
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { exit(2) }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}

// MARK: - Popover controller

final class PopoverController: NSViewController, CapsuleSegmentedDelegate, ColourWheelDelegate,
                               TempSliderDelegate, BrightnessDelegate, SceneDelegate {
    private let bridge: LightBridge
    private let statusUpdate: (LightUIState, Bool) -> Void
    var uiState = LightUIState()

    private var modeToggle: CapsuleSegmentedControl?
    private var wheel: ColourWheelView?
    private var tempSlider: TempCapsuleSlider?
    private var brightnessSlider: BrightnessSlider?
    private var scenesStack: NSStackView?
    private var scenesContainer: NSView?
    private var stackView: NSStackView!
    private var wheelContainer: NSView?
    private var tempContainer: NSView?
    private var powerSwitch: NSSwitch?
    private var statusDot: NSView?
    private var statusLabel: NSTextField?
    private var paused = false
    private var cycleTask: Task<Void, Never>?

    // Screen mode
    private let engine = ScreenSyncEngine()
    enum Extraction: String, CaseIterable {
        case dominant, average, boosted
        var title: String { rawValue.capitalized }
        var blurb: String {
            switch self {
            case .dominant: "Picks the most vivid colour on screen."
            case .average: "The mean of all pixels. Stable, but mixed content can look grey."
            case .boosted: "The mean, pushed toward full saturation."
            }
        }
    }
    private(set) var syncActive = false
    private var extraction: Extraction {
        get { Extraction(rawValue: UserDefaults.standard.string(forKey: "screen.extraction") ?? "") ?? .dominant }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "screen.extraction") }
    }
    private var chosenDisplayID: CGDirectDisplayID? {
        get {
            let raw = UserDefaults.standard.string(forKey: "screen.displayID")
            if let raw, let id = CGDirectDisplayID(raw) { return id }
            return nil
        }
        set {
            if let newValue { UserDefaults.standard.set("\(newValue)", forKey: "screen.displayID") }
            else { UserDefaults.standard.removeObject(forKey: "screen.displayID") }
        }
    }
    private var lastSentRGB: RGB?
    private var screenBlock: NSView?
    private var thumbImageView: NSImageView?
    private var resultCircle: NSView?
    private var hexLabel: NSTextField?
    private var displayValueLabel: NSTextField?
    private var extractionValueLabel: NSTextField?
    /// The display driving sync right now — mirrors the persisted choice.
    private var syncDisplayId: CGDirectDisplayID? { chosenDisplayID }
    /// Colour/White values frozen while syncing (entering Screen does not erase them).
    private var savedNonScreenState: (hue: Double, sat: Double, kelvin: Int, brightness: Double, sceneID: String?)?

    private func screenStatusText(_ text: String) {
        setStatusLine(text)
    }

    init(bridge: LightBridge, statusUpdate: @escaping (LightUIState, Bool) -> Void, initialMode: LightMode = .colour) {
        self.bridge = bridge
        self.statusUpdate = statusUpdate
        let d = UserDefaults.standard
        PopoverController.dbgLog("init: persisted mode=\(d.string(forKey: "ui.mode") ?? "nil")")
        // Open in the last known mode immediately; the live device query corrects within ~0.5 s.
        // Snapshot mode bypasses persistence so --snapshots is a pure function of initialMode.
        let snapshotMode = ProcessInfo.processInfo.arguments.contains("--snapshots")
        if snapshotMode {
            uiState.mode = initialMode
        } else if let raw = d.string(forKey: "ui.mode") {
            uiState.mode = LightMode(rawValue: raw) ?? initialMode
            uiState.hue = d.object(forKey: "ui.hue") as? Double ?? uiState.hue
            uiState.saturation = d.object(forKey: "ui.sat") as? Double ?? uiState.saturation
            uiState.kelvin = d.object(forKey: "ui.kelvin") as? Int ?? uiState.kelvin
            uiState.brightness = d.object(forKey: "ui.brightness") as? Double ?? uiState.brightness
            uiState.isOn = d.object(forKey: "ui.isOn") as? Bool ?? uiState.isOn
        } else {
            uiState.mode = initialMode
        }
        super.init(nibName: nil, bundle: nil)
    }

    private func persistState() {
        guard !ProcessInfo.processInfo.arguments.contains("--snapshots") else { return }
        let d = UserDefaults.standard
        d.set(uiState.mode.rawValue, forKey: "ui.mode")
        d.set(uiState.hue, forKey: "ui.hue")
        d.set(uiState.saturation, forKey: "ui.sat")
        d.set(uiState.kelvin, forKey: "ui.kelvin")
        d.set(uiState.brightness, forKey: "ui.brightness")
        d.set(uiState.isOn, forKey: "ui.isOn")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = D.surface.cgColor
        root.layer?.masksToBounds = true
        view = root

        stackView = NSStackView(views: [])
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = D.sectionGap
        stackView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: root.topAnchor, constant: D.padding),
            stackView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -D.padding),
            stackView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: D.padding),
            stackView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -D.padding),
        ])
        stackView.widthAnchor.constraint(equalToConstant: D.contentWidth).isActive = true

        buildHeader()
        buildModeToggle()
        buildModeContent()
        buildBrightness()
        buildScreenTab()
        buildScenes()
        if let main = NSScreen.main, let persisted = chosenDisplayID {
            let same = NSScreen.screens.first { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == persisted
            }
            displayValueLabel?.stringValue = same?.localizedName ?? main.localizedName
        }
        applyAll(animated: false)
    }

    private var listenerInstalled = false

    var bridgeForSync: LightBridge? { bridge.connection == nil ? nil : bridge }

    func connectAndRefresh() {
        PopoverController.dbgLog("open: connectAndRefresh begin (uiState.mode=\(uiState.mode))")
        guard let connection = bridge.connection else {
            setStatusLine("no bulb config")
            return
        }
        installListener(connection)
        Task { [weak self] in
            do {
                try await connection.connect()
                stdbg("connect ok")
                try await connection.query()   // the bulb answers on the live stream; absorbEcho fires
                stdbg("query ok isOn=\(self?.uiState.isOn ?? false) mode=\(self?.uiState.mode ?? .colour)")
                await MainActor.run { [weak self] in
                    guard let self, self.uiState.mode == .screen, self.uiState.isOn else { return }
                    self.beginScreenSyncIfPermitted()
                }
            } catch {
                // cold-launch race: the LAN stack can literally be coming up (POSIX 50).
                // Log the first failure and retry once after 2.5 s before showing an error.
                PopoverController.dbgLog("open: connect/query failed (will retry once): \(error)")
                do {
                    try await Task.sleep(nanoseconds: 2_500_000_000)
                    stdbg("retry: connecting now")
                    try await connection.connect()
                    stdbg("retry: connected, querying")
                    try await connection.query()
                    stdbg("retry: query done")
                    await MainActor.run { [weak self] in
                        guard let self, self.uiState.mode == .screen, self.uiState.isOn else { return }
                        self.beginScreenSyncIfPermitted()
                    }
                } catch {
                    await MainActor.run {
                        self?.setStatusLine("Unreachable — is the bulb on?")
                        PopoverController.dbgLog("open: connect/query failed (final): \(error)")
                    }
                }
            }
        }
    }

    /// One persistent consumer for the whole app life.
    private func installListener(_ connection: TuyaConnection) {
        guard !listenerInstalled else { return }
        listenerInstalled = true
        PopoverController.dbgLog("listener installed")
        Task { [weak self] in
            for await dps in connection.updates {
                guard let self else { return }
                if dps.count > 2 { await MainActor.run { self.absorbEcho(dps) } }
            }
        }
    }

    static func dbgLog(_ text: String) {
        print("LIGHTMENU:", text)
        fflush(stdout)
    }

    private func absorbEcho(_ dps: DPS) {
        var s = BulbState()
        s.merge(dps)
        if uiState.mode == .screen {
            // during sync our own colour writes echo back; only power/brightness matter
            if let on = s.isOn { uiState.isOn = on }
            if let b = s.brightness, !syncActive { uiState.brightness = Double(b) / 1000 }
        } else {
            if let on = s.isOn { uiState.isOn = on }
            if let m = s.mode { uiState.mode = m == .colour ? .colour : .white }
            if let b = s.brightness { uiState.brightness = Double(b) / 1000 }
            if let t = s.temperature { uiState.kelvin = Kelvin.from(temperature: t) }
            if let c = s.colour { uiState.hue = Double(c.h); uiState.saturation = Double(c.s) / 1000 }
        }
        applyAll()
        statusUpdate(uiState, syncActive && uiState.mode == .screen)
    }

    // MARK: header

    private func buildHeader() {
        let header = NSView()
        header.heightAnchor.constraint(equalToConstant: 44).isActive = true
        header.widthAnchor.constraint(equalToConstant: D.contentWidth).isActive = true

        let name = NSTextField(labelWithString: "Wipro Bulb 12.5W")
        name.font = D.font(15, .semibold)
        name.textColor = D.textPrimary
        name.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(name)

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = D.statusOk.cgColor
        dot.layer?.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(dot)

        let sl = NSTextField(labelWithString: "Connecting…")
        sl.font = D.font(12)
        sl.textColor = D.textSecondary
        sl.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(sl)

        let sw = NSSwitch()
        sw.target = self
        sw.action = #selector(powerChanged(_:))
        sw.setAccessibilityLabel("Power")
        sw.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(sw)

        statusDot = dot
        statusLabel = sl
        powerSwitch = sw

        NSLayoutConstraint.activate([
            name.topAnchor.constraint(equalTo: header.topAnchor),
            name.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            dot.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 3),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            dot.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            sl.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            sl.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 5),
            sw.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            sw.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])
        stackView.addArrangedSubview(header)
    }

    private func buildModeToggle() {
        let seg = CapsuleSegmentedControl()
        seg.titles = ["Color", "White", "Screen"]
        seg.delegate = self
        seg.widthAnchor.constraint(equalToConstant: D.contentWidth).isActive = true
        seg.heightAnchor.constraint(equalToConstant: 40).isActive = true
        modeToggle = seg
        stackView.addArrangedSubview(seg)
    }

    private func buildModeContent() {
        let wContainer = NSView()
        let wheel = ColourWheelView()
        wheel.delegate = self
        wheel.translatesAutoresizingMaskIntoConstraints = false
        wContainer.addSubview(wheel)
        NSLayoutConstraint.activate([
            wheel.widthAnchor.constraint(equalToConstant: 240),
            wheel.heightAnchor.constraint(equalToConstant: 240),
            wheel.centerXAnchor.constraint(equalTo: wContainer.centerXAnchor),
            wContainer.heightAnchor.constraint(equalToConstant: 240),
        ])
        self.wheel = wheel
        self.wheelContainer = wContainer
        stackView.addArrangedSubview(wContainer)

        let tContainer = NSView()
        let label = SectionLabel("Temperature")
        let sl = TempCapsuleSlider()
        sl.delegate = self
        for v in [label as NSView, sl as NSView] { v.translatesAutoresizingMaskIntoConstraints = false }
        tContainer.addSubview(label)
        tContainer.addSubview(sl)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: tContainer.topAnchor),
            label.leadingAnchor.constraint(equalTo: tContainer.leadingAnchor),
            sl.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            sl.leadingAnchor.constraint(equalTo: tContainer.leadingAnchor),
            sl.trailingAnchor.constraint(equalTo: tContainer.trailingAnchor),
            sl.heightAnchor.constraint(equalToConstant: 84),
            tContainer.heightAnchor.constraint(equalToConstant: 108),
        ])
        self.tempSlider = sl
        self.tempContainer = tContainer
        stackView.addArrangedSubview(tContainer)
    }

    private func buildBrightness() {
        let container = NSView()
        let label = SectionLabel("Brightness")
        let value = ValueLabel()
        value.identifier = NSUserInterfaceItemIdentifier("brightnessValue")
        let bs = BrightnessSlider()
        bs.delegate = self
        for v in [label as NSView, value as NSView, bs as NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        container.addSubview(label)
        container.addSubview(value)
        container.addSubview(bs)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: D.contentWidth),
            label.topAnchor.constraint(equalTo: container.topAnchor),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            value.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            value.widthAnchor.constraint(equalToConstant: 48),
            value.heightAnchor.constraint(equalToConstant: 16),
            value.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            bs.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            bs.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bs.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bs.heightAnchor.constraint(equalToConstant: 44),
            container.heightAnchor.constraint(equalToConstant: 66),
        ])
        self.brightnessSlider = bs
        stackView.addArrangedSubview(container)
    }

    // MARK: Screen mode (DESIGN: screen-sync/SCREEN_SYNC_DESIGN.md)

    private func buildScreenTab() {
        let block = NSView()
        block.translatesAutoresizingMaskIntoConstraints = false
        screenBlock = block

        // --- Preview box (128 high, preview-bg, radius 18)
        let preview = NSView()
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor(hex: 0x0B0B0D).cgColor
        preview.layer?.borderColor = NSColor(white: 1, alpha: 0.08).cgColor
        preview.layer?.borderWidth = 1
        preview.layer?.cornerRadius = 18
        preview.translatesAutoresizingMaskIntoConstraints = false
        block.addSubview(preview)

        let thumb = NSImageView()
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.wantsLayer = true
        thumb.layer?.backgroundColor = NSColor(hex: 0x16161A).cgColor
        thumb.layer?.cornerRadius = 8
        thumb.layer?.masksToBounds = true
        preview.addSubview(thumb)
        thumbImageView = thumb

        let arrow = NSImageView()
        arrow.image = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: "becomes")!
        arrow.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        arrow.contentTintColor = D.textSecondary
        arrow.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(arrow)

        let circle = NSView()
        circle.wantsLayer = true
        circle.layer?.cornerRadius = 26
        circle.layer?.backgroundColor = NSColor(white: 0.3, alpha: 1).cgColor
        circle.layer?.borderWidth = 1
        circle.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        circle.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(circle)
        resultCircle = circle

        let hex = NSTextField(labelWithString: "#000000")
        hex.font = D.font(13, .medium)
        hex.textColor = D.textPrimary
        hex.alignment = .center
        hex.translatesAutoresizingMaskIntoConstraints = false
        preview.addSubview(hex)
        hexLabel = hex

        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: block.topAnchor),
            preview.leadingAnchor.constraint(equalTo: block.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: block.trailingAnchor),
            preview.heightAnchor.constraint(equalToConstant: 128),

            thumb.topAnchor.constraint(equalTo: preview.topAnchor, constant: 17),
            thumb.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -17),
            thumb.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 20),
            thumb.widthAnchor.constraint(equalToConstant: 150),

            arrow.centerYAnchor.constraint(equalTo: preview.centerYAnchor),
            arrow.centerXAnchor.constraint(equalTo: preview.centerXAnchor),

            circle.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -20),
            circle.centerYAnchor.constraint(equalTo: preview.centerYAnchor, constant: -8),
            circle.widthAnchor.constraint(equalToConstant: 52),
            circle.heightAnchor.constraint(equalToConstant: 52),

            hex.topAnchor.constraint(equalTo: circle.bottomAnchor, constant: 6),
            hex.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
        ])

        // --- Display row
        let displayRow = Self.makePickerRow(labelText: "Display", valueText: NSScreen.main?.localizedName ?? "Main")
        displayValueLabel = displayRow.value
        let displayRowView = displayRow.view
        displayRowView.translatesAutoresizingMaskIntoConstraints = false
        block.addSubview(displayRowView)
        NSLayoutConstraint.activate([
            displayRowView.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 10),
            displayRowView.leadingAnchor.constraint(equalTo: block.leadingAnchor),
            displayRowView.trailingAnchor.constraint(equalTo: block.trailingAnchor),
            displayRowView.heightAnchor.constraint(equalToConstant: 44),
        ])
        let displayAction = NSClickGestureRecognizer(target: self, action: #selector(showDisplayMenu(_:)))
        displayRowView.addGestureRecognizer(displayAction)

        // --- Mode row
        let modeRow = Self.makePickerRow(labelText: "Mode", valueText: extraction.title)
        extractionValueLabel = modeRow.value
        let modeRowView = modeRow.view
        modeRowView.translatesAutoresizingMaskIntoConstraints = false
        block.addSubview(modeRowView)
        NSLayoutConstraint.activate([
            modeRowView.topAnchor.constraint(equalTo: displayRowView.bottomAnchor, constant: 10),
            modeRowView.leadingAnchor.constraint(equalTo: block.leadingAnchor),
            modeRowView.trailingAnchor.constraint(equalTo: block.trailingAnchor),
            modeRowView.heightAnchor.constraint(equalToConstant: 44),
        ])
        let modeAction = NSClickGestureRecognizer(target: self, action: #selector(showExtractionMenu(_:)))
        modeRowView.addGestureRecognizer(modeAction)

        block.widthAnchor.constraint(equalToConstant: D.contentWidth).isActive = true
        stackView.addArrangedSubview(block)
    }

    private static func makePickerRow(labelText: String, valueText: String)
            -> (view: NSView, value: NSTextField) {
        let row = NSView()
        row.wantsLayer = true
        row.layer?.backgroundColor = D.control.cgColor
        row.layer?.cornerRadius = 14
        let label = NSTextField(labelWithString: labelText)
        label.font = D.font(13)
        label.textColor = D.textSecondary
        let value = NSTextField(labelWithString: valueText)
        value.font = D.font(13, .medium)
        value.textColor = D.textPrimary
        value.lineBreakMode = .byTruncatingTail
        let chevron = NSImageView()
        chevron.image = NSImage(systemSymbolName: "chevron.up.chevron.down",
                                accessibilityDescription: nil)!
        chevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevron.contentTintColor = D.textSecondary
        for v in [label as NSView, value as NSView, chevron as NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        row.addSubview(label)
        row.addSubview(value)
        row.addSubview(chevron)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            value.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 8),
            value.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: value.trailingAnchor, constant: 6),
            chevron.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        row.setAccessibilityElement(true)
        return (row, value)
    }

    var bridgingForMenu: NSView? { view }

    @objc private func showDisplayMenu(_ sender: NSClickGestureRecognizer) {
        let menu = NSMenu()
        let main = NSScreen.main
        var ordered = NSScreen.screens
        ordered.removeAll { $0 == main }
        if let main { ordered.insert(main, at: 0) }
        for (i, screen) in ordered.enumerated() {
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let item = NSMenuItem(title: screen.localizedName,
                                  action: #selector(displayChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id ?? UInt32(i)
            item.state = (id == syncDisplayId || (syncDisplayId == nil && screen == main)) ? .on : .off
            menu.addItem(item)
        }
        guard let view = sender.view else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 10, y: view.bounds.height - 6), in: view)
    }

    @objc private func displayChosen(_ sender: NSMenuItem) {
        chosenDisplayID = sender.representedObject as? CGDirectDisplayID
        displayValueLabel?.stringValue = sender.title
        engine.setDisplay(chosenDisplayID)
        if syncActive { screenStatusText("Following screen") }
    }

    @objc private func showExtractionMenu(_ sender: NSClickGestureRecognizer) {
        let menu = NSMenu()
        for mode in Extraction.allCases {
            let item = NSMenuItem()
            item.attributedTitle = NSAttributedString(
                string: "\(mode.title)  — \(mode.blurb)",
                attributes: [
                    .font: D.font(13, extraction == mode ? .semibold : .regular),
                    .foregroundColor: NSColor.textColor,
                ])
            item.target = self
            item.action = #selector(extractionChosen(_:))
            item.representedObject = mode
            item.state = extraction == mode ? .on : .off
            menu.addItem(item)
        }
        guard let view = sender.view else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 10, y: view.bounds.height - 6), in: view)
    }

    @objc private func extractionChosen(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? Extraction else { return }
        extraction = mode
        extractionValueLabel?.stringValue = mode.title
        if syncActive { screenStatusText("Following screen") }
    }

    // MARK: screen sync lifecycle

    private var permissionPoller: Timer?
    private var stalledFrames = 0

    /// Starts capture+sync (called on entering Screen mode or reopening while in Screen).
    func beginScreenSyncIfPermitted() {
        stdbg("beginSync: mode=\(uiState.mode) isOn=\(uiState.isOn)")
        guard uiState.mode == .screen, uiState.isOn else { return }
        guard engine.preflightPermission() else {
            stdbg("beginSync: preflight=false, requesting")
            screenStatusText("Needs Screen Recording permission")
            engine.requestPermission()
            startPermissionPoll()
            return
        }
        permissionPoller?.invalidate()
        permissionPoller = nil
        guard !syncActive else { return }
        bridge.set(BulbCommand.power(true)) // sync lights the bulb
        uiState.isOn = true
        powerSwitch?.state = .on
        lastSentRGB = nil
        engine.setDisplay(chosenDisplayID)
        engine.onFrame = { [weak self] frame in self?.screenFrameArrived(frame) }
        engine.onStalled = { [weak self] in
            self?.screenStatusText("Restart LightMenu to activate screen capture")
        }
        engine.start(displayID: chosenDisplayID)
        syncActive = true
        screenStatusText("Following screen")
        stdbg("sync started (extraction=\(extraction.rawValue))")
        statusUpdate(uiState, true)
    }

    /// Screen Recording TCC only takes effect after the process relaunches; the
    /// LaunchAgent relaunches us, so poll and self-restart once the user grants it.
    private func startPermissionPoll() {
        guard permissionPoller == nil else { return }
        permissionPoller = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.engine.preflightPermission() {
                self.permissionPoller?.invalidate()
                self.permissionPoller = nil
                if self.uiState.mode == .screen, self.uiState.isOn {
                    PopoverController.dbgLog("permission granted; restarting to activate capture")
                    NSApp.terminate(nil) // LaunchAgent relaunches instantly
                }
            }
        }
    }

    func stopScreenSync(reason: String) {
        guard syncActive else { return }
        engine.stop()
        permissionPoller?.invalidate()
        permissionPoller = nil
        syncActive = false
        lastSentRGB = nil
        screenStatusText(reason)
        statusUpdate(uiState, false)
    }

    /// Popover closed ⇒ skip preview bookkeeping (engine keeps syncing the bulb).
    var popoverVisible = false

    private func screenFrameArrived(_ frame: ScreenSyncEngine.Frame) {
        guard uiState.mode == .screen, syncActive else { return }

        let rgb: RGB
        if frame.meanBrightness < 0.035 {
            // near-black frame (lock screen / DRM): go dark (user decision)
            rgb = (14, 14, 16)
        } else {
            // extract ONLY the chosen algorithm — Dominant is ~10x Average's cost
            let raw: RGB
            switch extraction {
            case .dominant: raw = ScreenSyncEngine.extractDominant(frame.sample)
            case .average:  raw = ScreenSyncEngine.extractAverage(frame.sample)
            case .boosted:  raw = ScreenSyncEngine.extractBoosted(
                ScreenSyncEngine.extractAverage(frame.sample))
            }
            // EMA smoothing (α 0.35 on RGB — reference sync.py)
            if let last = lastSentRGB {
                func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * 0.35 }
                rgb = (lerp(last.0, raw.0), lerp(last.1, raw.1), lerp(last.2, raw.2))
            } else {
                rgb = raw
            }
        }

        // threshold: skip the send when the colour barely moved (reference default 2.0)
        if let last = lastSentRGB, frame.meanBrightness >= 0.035,
           rgbDistance(last, rgb) < 2.0 {
            return  // queue idle → engine decays capture rate; nothing else to do
        }
        lastSentRGB = rgb
        engine.markActivity()

        guard popoverVisible else { return }  // no unnecessary view work while hidden
        thumbImageView?.image = frame.thumbnail

        // preview circle + glow + hex
        let colour = NSColor(calibratedRed: CGFloat(rgb.0 / 255), green: CGFloat(rgb.1 / 255),
                             blue: CGFloat(rgb.2 / 255), alpha: 1)
        resultCircle?.layer?.backgroundColor = colour.cgColor
        resultCircle?.layer?.shadowColor = colour.cgColor
        resultCircle?.layer?.shadowOpacity = 0.55
        resultCircle?.layer?.shadowRadius = 14
        resultCircle?.layer?.masksToBounds = false
        hexLabel?.stringValue = String(format: "#%02X%02X%02X",
                                       Int(rgb.0.rounded()), Int(rgb.1.rounded()), Int(rgb.2.rounded()))
        hexLabel?.setAccessibilityLabel("Whole screen reduced to one colour, \(hexLabel?.stringValue ?? "")")
        brightnessSlider?.displayColour = colour

        // send: colour datapoints only; bulb keeps its own brightness (brightness is manual)
        let v: Int
        if frame.meanBrightness < 0.035 {
            v = 30 // "go dark": near-black (user decision)
        } else {
            v = Int(min(1000, uiState.brightness * 1000))
        }
        let hex = HSV(h: Int(hueOf(rgb)), s: Int(satOf(rgb) * 1000), v: v).hex
        let payload: DPS = [
            BulbDP.mode: .string("colour"),
            BulbDP.colour: .string(hex),
        ]
        bridge.set(payload) // ≤5/s by design; threshold skips unchanged frames already
    }

    private func hueOf(_ rgb: RGB) -> Double {
        let mx = max(rgb.0, rgb.1, rgb.2), mn = min(rgb.0, rgb.1, rgb.2)
        let delta = mx - mn
        if delta <= 0 { return 0 }
        var h = 0.0
        if mx == rgb.0 { h = 60 * fmod((rgb.1 - rgb.2) / delta, 6) }
        else if mx == rgb.1 { h = 60 * ((rgb.2 - rgb.0) / delta + 2) }
        else { h = 60 * ((rgb.0 - rgb.1) / delta + 4) }
        return h < 0 ? h + 360 : h
    }

    private func satOf(_ rgb: RGB) -> Double {
        let mx = max(rgb.0, rgb.1, rgb.2)
        guard mx > 0 else { return 0 }
        return (mx - min(rgb.0, rgb.1, rgb.2)) / mx
    }

    func stdbg(_ text: String) { PopoverController.dbgLog(text) }

    private func buildScenes() {
        let container = NSView()
        let label = SectionLabel("Scenes")
        label.translatesAutoresizingMaskIntoConstraints = false
        let grid = NSStackView(views: [])
        grid.orientation = .horizontal
        grid.alignment = .top
        grid.distribution = .fillEqually
        grid.spacing = 8
        grid.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: D.contentWidth),
            label.topAnchor.constraint(equalTo: container.topAnchor),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            grid.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 12),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            grid.heightAnchor.constraint(equalToConstant: 68),
            container.heightAnchor.constraint(equalToConstant: 98),
        ])
        self.scenesStack = grid
        self.scenesContainer = container
        stackView.addArrangedSubview(container)
        fillScenes()
    }

    private func sceneSet() -> [Scene] { uiState.mode == .colour ? Scene.colourScenes : Scene.whiteScenes }

    private func fillScenes() {
        scenesStack?.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for scene in sceneSet() {
            let cell = SceneCell(scene: scene)
            cell.delegate = self
            scenesStack?.addArrangedSubview(cell)
        }
    }

    // MARK: apply state

    private func applyAll(animated: Bool = false) {
        paused = true
        modeToggle?.selectedIndex = uiState.mode.index
        wheelContainer?.isHidden = uiState.mode != .colour
        tempContainer?.isHidden = uiState.mode != .white
        scenesContainer?.isHidden = uiState.mode == .screen
        screenBlock?.isHidden = uiState.mode != .screen
        wheel?.hue = uiState.hue
        wheel?.saturation = uiState.saturation
        tempSlider?.kelvin = uiState.kelvin
        tempSlider?.setEndLabels(minValue: "2000K", maxValue: "6500K")
        brightnessSlider?.brightness = uiState.brightness
        view.layoutSubtreeIfNeeded()
        brightnessSlider?.displayColour =
            uiState.mode == .screen
            ? (lastSentRGB.map { NSColor(calibratedRed: CGFloat($0.0 / 255), green: CGFloat($0.1 / 255),
                                         blue: CGFloat($0.2 / 255), alpha: 1) } ?? lightDisplayColour(uiState))
            : lightDisplayColour(uiState)
        powerSwitch?.state = uiState.isOn ? .on : .off

        brightnessValueLabel()?.stringValue = "\(Int(round(uiState.brightness * 100)))%"
        if uiState.mode != .screen {
            setStatusLine(uiState.mode == .colour ? "Connected" : (statusLine == "Connecting…" ? "Connected" : statusLine))
        }
        for case let cell as SceneCell in scenesStack?.arrangedSubviews ?? [] {
            cell.selected = matches(cell.scene)
        }
        dimControls()
        paused = false
        persistState()
        updateSize(animated: animated)
        statusUpdate(uiState, syncActive && uiState.mode == .screen)
    }

    private func updateSize(animated: Bool) {
        var size = view.fittingSize
        size.width = D.popoverWidth
        size.height = idealHeight() // deterministic; fittingSize counts hidden wheel constraints
        func commit(_ s: NSSize) {
            preferredContentSize = s
            if let popover = presentingPopover { popover.contentSize = s }
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.allowsImplicitAnimation = true
                commit(size)
                view.layoutSubtreeIfNeeded()
            }
        } else {
            commit(size)
        }
    }

    var presentingPopover: NSPopover? {
        var responder: NSResponder? = view
        while let r = responder {
            if let p = r as? NSPopover { return p }
            responder = r.nextResponder
        }
        return nil
    }

    func idealHeight() -> CGFloat {
        // pad 20 + header 44 + gap 20 + toggle 40 + gap 20 + body 240|108 + gap 20
        // + brightness 66 + gap 20 + scenes 98 + pad 20
        let body: Int
        let withScenes: Bool
        switch uiState.mode {
        case .colour: body = 240; withScenes = true
        case .white: body = 108; withScenes = true
        case .screen: body = 128 + 10 + 44 + 10 + 44; withScenes = false
        }
        var sections: [Int] = [44, 40, body, 66]
        if withScenes { sections.append(98) }
        let content: Int = sections.reduce(0, +)
        let gapTotal: Int = 20 * (sections.count - 1) + 20 * 2
        let total: Int = content + gapTotal
        return CGFloat(total)
    }

    private func brightnessValueLabel() -> NSTextField? {
        view.findView(identifier: NSUserInterfaceItemIdentifier("brightnessValue")) as? NSTextField
    }

    private var screenSyncLabel: NSTextField? {
        view.findView(identifier: NSUserInterfaceItemIdentifier("screenSyncStatus")) as? NSTextField
    }

    private func setStatusLine(_ text: String) {
        statusLine = text
        statusLabel?.stringValue = text
        statusDot?.layer?.backgroundColor =
            text == "Connected" ? D.statusOk.cgColor
            : text == "no bulb config" ? NSColor(hex: 0xFFB020).cgColor
            : NSColor(hex: 0xFFB020).cgColor
    }
    private var statusLine: String = "Connecting…"

    /// Off state (DESIGN.md §5 proposal): controls dim to 40%, stay interactive; any touch turns on.
    private func dimControls() {
        stackView.arrangedSubviews.dropFirst().forEach {
            $0.alphaValue = uiState.isOn ? 1 : 0.4
        }
    }

    // MARK: actions

    @objc private func powerChanged(_ sender: NSSwitch) {
        uiState.isOn = sender.state == .on
        if uiState.mode == .screen {
            if uiState.isOn { beginScreenSyncIfPermitted() }
            else { stopScreenSync(reason: "Light off") }
        }
        bridge.set(BulbCommand.power(uiState.isOn))
        applyAll(animated: true)
    }

    func capsuleSegmented(_ control: CapsuleSegmentedControl, didSelect index: Int) {
        cycleTask?.cancel()
        cycleTask = nil
        let newMode: LightMode = (index == 0) ? .colour : (index == 1) ? .white : .screen
        guard newMode != uiState.mode else { return }

        if newMode == .screen {
            // freeze colour/white values; sync takes over colour only
            savedNonScreenState = (uiState.hue, uiState.saturation, uiState.kelvin, uiState.brightness, uiState.sceneID)
            uiState.mode = .screen
            fillScenes()
            applyAll(animated: true)
            beginScreenSyncIfPermitted()
            return
        }

        if uiState.mode == .screen {
            stopScreenSync(reason: "Connected")
            if let saved = savedNonScreenState {
                uiState.hue = saved.hue
                uiState.saturation = saved.sat
                uiState.kelvin = saved.kelvin
                uiState.brightness = saved.brightness
                uiState.sceneID = saved.sceneID
            }
        }
        uiState.mode = newMode
        sendModePayload()
        fillScenes()
        applyAll(animated: true)
    }

    private func sendModePayload() {
        if uiState.mode == .screen { return } // sync drives colour
        if uiState.mode == .white {
            bridge.set(BulbCommand.white(brightness: Int(uiState.brightness * 1000),
                                         temperature: Kelvin.toTemperature(uiState.kelvin)))
        } else {
            bridge.set(BulbCommand.colour(HSV(h: Int(uiState.hue), s: Int(uiState.saturation * 1000),
                                              v: Int(uiState.brightness * 1000))))
        }
    }

    func colourWheel(_ wheel: ColourWheelView, didChangeHue hue: Double, saturation sat: Double) {
        uiState.hue = hue
        uiState.saturation = sat
        ensureOn()
        bridge.sendCoalesced(BulbCommand.colour(HSV(h: Int(hue), s: Int(sat * 1000), v: Int(uiState.brightness * 1000))))
        afterManualEdit()
    }

    func colourWheelDidEndDragging(_ wheel: ColourWheelView) { sendModePayload(); afterManualEdit() }

    func tempSlider(_ slider: TempCapsuleSlider, didChangeKelvin kelvin: Int) {
        uiState.kelvin = kelvin
        ensureOn()
        bridge.sendCoalesced(BulbCommand.white(brightness: Int(uiState.brightness * 1000),
                                              temperature: Kelvin.toTemperature(kelvin)))
        afterManualEdit()
    }

    func tempSliderDidEndDragging(_ slider: TempCapsuleSlider) {
        bridge.set(BulbCommand.white(brightness: Int(uiState.brightness * 1000),
                                     temperature: Kelvin.toTemperature(uiState.kelvin)))
        afterManualEdit()
    }

    func brightnessSlider(_ slider: BrightnessSlider, didChange brightness: Double) {
        stopScreenSyncIfPausedNotScreen() // screen mode keeps syncing; brightness is manual
        uiState.brightness = brightness
        ensureOn()
        if uiState.mode == .screen {
            bridge.set([BulbDP.brightness: .int(Int(brightness * 1000))])
        } else if uiState.mode == .white {
            bridge.sendCoalesced([BulbDP.brightness: .int(Int(brightness * 1000))])
        } else {
            bridge.sendCoalesced([BulbDP.colour: .string(HSV(h: Int(uiState.hue), s: Int(uiState.saturation * 1000),
                                                             v: Int(brightness * 1000)).hex)])
        }
        afterManualEdit()
    }

    /// (No-op; Screen-mode brightness never pauses sync. Kept for symmetry.)
    private func stopScreenSyncIfPausedNotScreen() {}

    func brightnessSliderDidEndDragging(_ slider: BrightnessSlider) { afterManualEdit() }

    private func startCycleIfSelected(_ scene: Scene) {
        cycleTask?.cancel()
        cycleTask = nil
        guard scene.cycle, uiState.sceneID == scene.id, uiState.isOn, uiState.mode == .colour else { return }
        cycleTask = Task { [weak self] in
            var hue: Double = 0
            while !Task.isCancelled {
                guard let self,
                      self.uiState.sceneID == scene.id, self.uiState.isOn, self.uiState.mode == .colour
                else { return }
                self.bridge.set(BulbCommand.colour(
                    HSV(h: Int(hue), s: 1000, v: Int(self.uiState.brightness * 1000))))
                hue = hue.truncatingRemainder(dividingBy: 360) + 6
                try? await Task.sleep(nanoseconds: 200_000_000) // 5 updates/s, never floods
            }
        }
    }

    func sceneWasTapped(_ scene: Scene) {
        uiState.mode = scene.mode
        uiState.hue = scene.hue
        uiState.saturation = scene.saturation
        uiState.kelvin = scene.kelvin
        uiState.brightness = scene.brightness
        uiState.sceneID = scene.id
        ensureOn()
        if uiState.mode == .white {
            bridge.set(BulbCommand.white(brightness: Int(scene.brightness * 1000),
                                         temperature: Kelvin.toTemperature(scene.kelvin)))
        } else {
            bridge.set(BulbCommand.colour(HSV(h: Int(scene.hue), s: Int(scene.saturation * 1000),
                                              v: Int(scene.brightness * 1000))))
        }
        applyAll(animated: true)
        startCycleIfSelected(scene)
    }

    private func ensureOn() {
        guard !uiState.isOn else { return }
        uiState.isOn = true
        bridge.set(BulbCommand.power(true))
        powerSwitch?.state = .on
        dimControls()
    }

    private func afterManualEdit() {
        cycleTask?.cancel()
        cycleTask = nil
        uiState.sceneID = matching()?.id
        for case let cell as SceneCell in scenesStack?.arrangedSubviews ?? [] {
            cell.selected = cell.scene.id == uiState.sceneID
        }
        brightnessSlider?.displayColour = lightDisplayColour(uiState)
        brightnessValueLabel()?.stringValue = "\(Int(round(uiState.brightness * 100)))%"
        setStatusLine("Connected")
        statusUpdate(uiState, syncActive && uiState.mode == .screen)
        dimControls()
    }

    private func matching() -> Scene? {
        for scene in sceneSet() {
            if scene.mode == .colour {
                if abs(uiState.hue - scene.hue) <= 6, abs(uiState.saturation - scene.saturation) <= 0.08 {
                    return scene
                }
            } else if abs(uiState.kelvin - scene.kelvin) <= 60, abs(uiState.brightness - scene.brightness) <= 0.03 {
                return scene
            }
        }
        return nil
    }

    private func matches(_ scene: Scene) -> Bool { scene.id == uiState.sceneID && matching()?.id == scene.id }
}

// MARK: - Small helpers

enum AutoLayoutForce {
    static func forceLayout(_ view: NSView, height: CGFloat) {
        view.frame = NSRect(origin: .zero, size: NSSize(width: D.popoverWidth, height: height))
        view.layoutSubtreeIfNeeded()
    }
}

extension NSView {
    func findView(identifier: NSUserInterfaceItemIdentifier) -> NSView? {
        if self.identifier == identifier { return self }
        for sub in subviews {
            if let found = sub.findView(identifier: identifier) { return found }
        }
        return nil
    }
}


// MARK: popover visibility → preview work budget
extension LightMenuApp: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        controller?.popoverVisible = false
    }
}
