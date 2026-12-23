> **Archived:** This repository has moved to **[tabspacecoder/smartwatts](https://github.com/tabspacecoder/smartwatts)** (multi-device lights, smart plugs, live telemetry & hourly electricity monitoring).

# 💡 LightMenu

A native macOS menu-bar app for your **Wipro (Tuya) smart bulb** — colour wheel, white temperature, brightness, scenes, and a **Screen Sync** mode that makes the bulb follow the dominant colour of your display (ambilight-style).

![LightMenu](app-icon.svg)

Built as a pure-AppKit popover with the Tuya **LAN protocol (v3.5)** underneath — bulbs respond in **20–50 ms**, locally, with no cloud round-trip and no quota.

Also included: `lightctl.py`, a small Python CLI over the same LAN protocol (`lightctl status | on | off | colour red | white 3000K 70`), handy for scripts and shortcuts.

---

## Download

Grab **`LightMenu-1.0.dmg`** from [Releases](../../releases) and drag the app into Applications.

| | |
|---|---|
| Mac | macOS 14 (Sonoma) or newer, Apple Silicon or Intel |
| Bulb | Any Wipro/Tuya colour bulb (*Wipro Next 12.5W B22* is what this was built on) |
| Network | Bulb on the **2.4 GHz** band, Mac on the same LAN/subnet |
| One-time key hunt | ~15 min with the free Tuya cloud (Python needed once, at setup only) |

The app itself has no runtime dependency on Python — the key hunt is the only step that needs it.

> The app is ad-hoc/dev-signed, not notarised. If macOS complains on first open:
> `xattr -dr com.apple.quarantine /Applications/LightMenu.app`, or right-click → Open.
> **Siri/App Shortcuts actions** additionally require signing with your own Apple
> Development identity (free Apple ID):
> `codesign -f -s "Apple Development: <your name>" /Applications/LightMenu.app`

---

## Setup

### 1. Pair the bulb (skip if already in Smart Life / Tuya app)

Pair the bulb into **Tuya Smart**, **Smart Life**, or the **Wipro Next** app over **2.4 GHz** WiFi (the usual 3× wall-switch blink-pairing ritual).

> ⚠️ The Wipro app's own account-link QR is known to be broken — pair with **Smart Life** if the QR link fails below.

### 2. Run the Tuya key wizard (once, ~15 min)

Tuya devices encrypt LAN traffic with a per-device **local key**. The supported way to read it: link your phone app account to a free Tuya cloud project.

1. Create a free account at **iot.tuya.com** → *Cloud → Create Cloud Project*.
   - **Data Center: India** (match it to where your phone app account lives, or you get a zero-device list).
   - Enable **IoT Core**, **Authorization**, and **Smart Home Scene Linkage** APIs.
   - Save the **Access ID / Access Secret**.
2. In the project: *Devices → Link App Account → Add App Account* → a QR appears → scan it with the **Smart Life** app.
3. In a terminal:

```bash
python3 -m venv ~/.lightctl-venv
~/.lightctl-venv/bin/pip install tinytuya
~/.lightctl-venv/bin/python -m tinytuya wizard    # enter Access ID, Access Secret, region 'in'
```

The wizard writes `devices.json` with each device's **`id`** and **`key`**.

4. Find the bulb's LAN IP:

```bash
~/.lightctl-venv/bin/python -m tinytuya scan
```

More detail (screenshot-level granularity) in [`tuya-keys-ref.md`](tuya-keys-ref.md).

### 3. Write the bulb's config

Create `~/.config/lightctl/bulb.json` (create the folder too):

```json
{
  "name": "Wipro Bulb 12.5W",
  "id": "<id from devices.json>",
  "ip": "192.168.1.2",
  "key": "<key from devices.json>",
  "version": "3.5"
}
```

> `version` is `3.5` for recent firmware. `ip` changes with DHCP — update it if the bulb ever stops responding.
> Set `LIGHTCTL_CONFIG` to point at a config in a custom location.

### 4. Launch

Click the 💡 icon in the menu bar. First launch asks for **Local Network** permission — allow it. The bulb answers in well under 100 ms.

For auto-start at login, a LaunchAgent works well:

```bash
cat > ~/Library/LaunchAgents/com.<you>.lightmenubar.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.you.lightmenubar</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/open</string><string>-a</string><string>/Applications/LightMenu.app</string>
  </array>
  <key>RunAtLoad</key><true/>
</dict></plist>
EOF
launchctl load ~/Library/LaunchAgents/com.<you>.lightmenubar.plist
```

---

## Using the app

- **Color tab** — hue/saturation wheel + brightness; scenes (Romantic, Party, Gaming, Developer).
- **White tab** — temperature 2000–6500 K; scenes (Reading, Focus, Relax, Night).
- **Right-click the 💡** — Open / Quit.
- The app remembers how you left it and reopens in the same tab.

## Screen Sync

The Screen tab turns the bulb into an ambilight for the chosen display:

- **Preview** — live thumbnail of the display, the resulting colour swatch, and its hex.
- **Display** — pick which screen drives the bulb.
- **Mode**
  - **Dominant** *(default)* — hue-histogram weighted by saturation/brightness: a small vivid patch beats a large grey expanse — like the eye does. Falls back to boosted on colourless screens.
  - **Average** — plain pixel mean: stable, but mixed content goes muddy grey.
  - **Boosted** — the mean pushed toward full saturation: livelier, less accurate.
- **Brightness stays manual** during sync; the bulb keeps its own brightness and follows screen *colour*.
- **Near-black frame** (lock screen / DRM video) → the bulb goes dark.
- **Power efficiency**: capture decays from **5 fps → 2 fps** ~1.5 s after content stops changing, pauses when the display or system sleeps, and skips sends when colour barely moved — static screens cost near-zero CPU (~1 % of one core worst case).
- First activation asks for **Screen Recording** permission. Grant it, and the app restarts itself to pick it up.

## Siri & Shortcuts

The app ships App Intents (macOS 14+): **Turn On Light, Turn Off Light, Toggle Light, Set Light Brightness, Set Light Colour** — one-shot LAN commands that work even when the app isn't running.

- In the **Shortcuts app**: Add Action → search **LightMenu** (brightness takes a %, colour takes names like `red`, `warm`, `deep blue`, or a `#ff8800` hex).
- **Siri phrases**: *"Turn on the LightMenu light"*, *"Turn off the LightMenu light"*, *"Toggle the LightMenu light"* — phrase discovery may need a logout/login after the first launch.
- Reliable fallback: name your shortcuts **"lights on"** / **"lights off"** — Siri always runs shortcuts by name.

---

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Wizard returns zero devices | Wrong data center — the project's region must match your app account (India for Indian accounts) |
| `wrong key` / `unexpected payload` | Stale local key — it regenerates every time the bulb is re-paired; re-run the wizard and update `bulb.json` |
| Bulb unreachable | `ip` drifted (DHCP) or bulb off 2.4 GHz; re-scan and update `bulb.json` |
| Colours washed out | Switch Screen sync to **Dominant** mode |
| Sync lags behind | Don't raise the rate on a flooded bulb — that queues worse. Confirm bulb is on a 2.4 GHz band the Mac can reach |
| Screen-sync never starts | Screen Recording permission toggle is off for LightMenu (System Settings → Privacy & Security → Screen Recording) |
| No bulb config in status line | `bulb.json` missing/non-decodable — recreate it (step 3) |

## Security

`bulb.json` contains the bulb's **local key** — treat it like a password: the key decrypts the bulb's LAN protocol. Keep it out of git, screenshots, and chat.

## Building from source

```bash
git clone https://github.com/tabspacecoder/lightctl.git && cd lightctl/swift
swift build -c release
```

Then either wrap `swift/.build/out/Products/Release/LightMenu` in an `.app` bundle or run the binary directly (it drives the bulb fine from a terminal too).

### Repository layout

```
lightctl/
├── swift/                 # the menu-bar app (SwiftPM package)
│   ├── Sources/TuyaKit/   #   Tuya LAN protocol v3.5 (AES-GCM session, frames, heartbeat)
│   ├── Sources/LightMenu/ #   AppKit popover UI + screen-sync engine + App Intents
│   ├── Sources/lightctl/  #   Swift CLI (same TuyaKit)
│   └── ui_design/         #   design docs the UI was built from
├── lightctl.py            # Python CLI (tinytuya, no cloud)
├── bulbctl.py             # tiny wrapper the Python CLI uses
├── scan_listen.py         # UDP broadcast listener (helps find devices)
├── tuya-keys-ref.md       # detailed local-key walkthrough
└── app-icon.svg           # the icon source
```

## License

MIT — see [LICENSE](LICENSE).
