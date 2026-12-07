# Tuya key extraction for the Wipro 12W RGB bulb (one-time, ~15 min)

The Wipro Next Smart Home app is a rebranded Tuya app, and the bulb speaks the Tuya LAN
protocol. The only supported way to read the bulb's per-device **local key** is via a free
Tuya developer project — this needs your phone (Wipro app) and any browser.

## 1. Create the developer project (browser)
1. Go to https://iot.tuya.com and sign up (separate account from your Wipro app login).
2. Cloud → Development → **Create Cloud Project**
   - Industry: **Smart Home**
   - Development method: **Smart Home**
   - Data Center: **India** ← must match where your Wipro account is; wrong DC = empty device list
3. Open the project → **Service API / Authorization** tab → enable (free):
   - IoT Core
   - Authorization
   - Smart Home Scene Linkage
4. Project Overview tab → copy **Access ID (Client ID)** and **Access Secret (Client Secret)**.

## 2. Link your Wipro app account (QR)
1. In the project: **Devices → Link App Account → Add App Account**. A QR appears; it expires
   within a minute or two, so have the phone ready first.
2. Open the **Wipro Next Smart Home app**, tap the scanner icon (top-right of the home
   screen — the in-app Tuya scanner, not the phone camera), scan the QR, and confirm.
3. The bulb should now appear under the project's device list. Note its **Device ID**.

## 3. Store the credentials on disk (do NOT paste them into chat)
```bash
cd ~/Documents/Projects/lightctl
# create tuya-creds.json with your real values:
# {"api_id": "...", "api_secret": "...", "region": "in"}
```
Then say "creds are in" and I'll run the wizard, pull the local key, and flash the bulb
as a smoke test. The files in this folder are gitignored — the key never leaves the Mac.

## Troubleshooting
- **No devices after linking** → wrong Data Center (try India first, then Central Europe /
  Western America), or the link didn't confirm in the app.
- **Wrong DC fix** → you can't change a project's DC; create a new project with the right one.
- **Fallback (last resort)**: if the Wipro account refuses to link, the alternative is pairing
  the bulb afresh in the **Smart Life** app (India region) and linking that — this removes the
  device from the Wipro app, so try it only if the QR route fails.
- **Key stops working later** → the local key is regenerated when the bulb is re-paired; rerun
  the wizard after any reset.
