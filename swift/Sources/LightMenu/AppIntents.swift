import AppIntents
import Foundation
import TuyaKit

// MARK: - Siri / Shortcuts support (macOS 14+ App Intents)
//
// Each intent is a one-shot LAN command through TuyaKit, so Siri works even when the
// menu-bar app isn't running. The app's persistent listener picks the new state up on
// its next open/query (the bulb is the source of truth).

@available(macOS 14, *)
private func withBulb(_ mutate: (TuyaConnection) async throws -> Void) async throws {
    guard let cfg = try? BulbConfig.load() else {
        throw IntentError("bulb.json missing — create ~/.config/lightctl/bulb.json")
    }
    let conn = try cfg.makeConnection()
    defer { Task { await conn.disconnect() } }
    try await conn.connect()
    try await mutate(conn)
}

@available(macOS 14, *)
struct IntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

@available(macOS 14, *)
struct TurnOnLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn On Light"
    static let description = IntentDescription("Turns your Wipro bulb on.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await withBulb { try await $0.set(BulbCommand.power(true)) }
        return .result(dialog: "Light is on 💡")
    }
}

@available(macOS 14, *)
struct TurnOffLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Off Light"
    static let description = IntentDescription("Turns your Wipro bulb off.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await withBulb { try await $0.set(BulbCommand.power(false)) }
        return .result(dialog: "Light is off")
    }
}

@available(macOS 14, *)
struct ToggleLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Light"
    static let description = IntentDescription("Toggles your Wipro bulb.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Tuya bulbs expose no toggle DP; flip from the app's last-known state
        // (synced live while the menu-bar app runs, persisted in its defaults).
        let on = UserDefaults.standard.bool(forKey: "ui.isOn")
        try await withBulb { try await $0.set(BulbCommand.power(!on)) }
        return .result(dialog: !on ? "Light is on 💡" : "Light is off")
    }
}

@available(macOS 14, *)
struct SetLightBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Light Brightness"
    static let description = IntentDescription("Sets your Wipro bulb's brightness.")

    @Parameter(title: "Percent", inclusiveRange: (0, 100))
    var percent: Int

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await withBulb { try await $0.set([BulbDP.brightness: .int(percent * 10)]) }
        return .result(dialog: "Brightness set to \(percent)%")
    }
}

@available(macOS 14, *)
struct SetLightColourIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Light Colour"
    static let description = IntentDescription("Sets your Wipro bulb to a colour, e.g. red, warm, or a hex code.")

    @Parameter(title: "Colour")
    var colour: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let hex = try Self.resolve(colour)
        try await withBulb {
            try await $0.set([BulbDP.mode: .string("colour"), BulbDP.colour: .string(hex)])
        }
        return .result(dialog: "Light set to \(colour)")
    }

    /// Named colours + a few friendly aliases ("warm", "cool", "white") + #rrggbb.
    static func resolve(_ input: String) throws -> String {
        let named: [String: (Int, Double, Double)] = [
            "red": (0, 1.0, 1.0), "green": (120, 1.0, 1.0), "blue": (230, 1.0, 1.0),
            "yellow": (55, 1.0, 1.0), "orange": (30, 1.0, 1.0), "pink": (330, 0.9, 1.0),
            "purple": (280, 0.9, 1.0), "cyan": (185, 1.0, 1.0), "teal": (170, 0.9, 0.9),
            "sky": (200, 0.8, 1.0), "warm": (36, 0.55, 1.0), "cool": (220, 0.35, 1.0),
            "deep blue": (240, 1.0, 0.85), "romantic": (349, 0.80, 0.75),
        ]
        let key = input.trimmingCharacters(in: .whitespaces).lowercased()
        if let hit = named[key] {
            return HSV(h: hit.0, s: Int(hit.1 * 1000), v: Int(hit.2 * 1000)).hex
        }
        if key.hasPrefix("#"), key.count == 7 {
            var value: UInt64 = 0
            Scanner(string: String(key.dropFirst())).scanHexInt64(&value)
            let rgb = HSV(r: Double((value >> 16) & 0xFF), g: Double((value >> 8) & 0xFF),
                          b: Double(value & 0xFF), brightness: 1000)
            return rgb.hex
        }
        throw IntentError("I don't know the colour \(input) — try red, green, blue, warm, or a #hex code")
    }
}

@available(macOS 14, *)
struct LightMenuShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TurnOnLightIntent(),
                    phrases: ["Turn on the \(.applicationName) light", "Turn on \(.applicationName) light"],
                    shortTitle: "Light On", systemImageName: "lightbulb")
        AppShortcut(intent: TurnOffLightIntent(),
                    phrases: ["Turn off the \(.applicationName) light", "Turn off \(.applicationName) light"],
                    shortTitle: "Light Off", systemImageName: "lightbulb.slash")
        AppShortcut(intent: ToggleLightIntent(),
                    phrases: ["Toggle the \(.applicationName) light"],
                    shortTitle: "Toggle Light", systemImageName: "switch.2")
        AppShortcut(intent: SetLightBrightnessIntent(),
                    phrases: ["Set \(.applicationName) light brightness"],
                    shortTitle: "Brightness", systemImageName: "sun.max")
        AppShortcut(intent: SetLightColourIntent(),
                    phrases: ["Set \(.applicationName) light colour"],
                    shortTitle: "Light Colour", systemImageName: "paintpalette")
    }
}
