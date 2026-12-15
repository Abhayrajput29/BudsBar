<p align="center"><img src="docs/icon.png" width="128" alt="BudsBar icon"></p>

<h1 align="center">BudsBar</h1>

<p align="center">A native menu-bar / system-tray app for OnePlus, OPPO, and realme earbuds on macOS and Windows — noise control, battery, automatic in-case detection, EQ, gestures, and shortcuts.</p>

---

## Install & Run

### macOS

Requires macOS 14+ and Apple Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Abhayrajput29/BudsBar.git && cd BudsBar && ./build.sh && pkill -x BudsBar 2>/dev/null || true && rm -rf /Applications/BudsBar.app && mv build/BudsBar.app /Applications/BudsBar.app && open /Applications/BudsBar.app
```

Allow Bluetooth access when prompted, and enable **Launch at login** in **Settings** if desired.

### Windows (System Tray + Terminal CLI)

Requires Windows 10/11 (PowerShell) and earbuds paired in Windows Bluetooth Settings.

```powershell
git clone https://github.com/Abhayrajput29/BudsBar.git; cd BudsBar\windows\BudsBar; if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { winget install Microsoft.DotNet.SDK.8 --accept-package-agreements --accept-source-agreements }; dotnet publish -c Release -r win-x64 --self-contained false -o "$env:LOCALAPPDATA\BudsBar"; Start-Process "$env:LOCALAPPDATA\BudsBar\BudsBar.exe"
```

Terminal CLI example: `& "$env:LOCALAPPDATA\BudsBar\BudsBar.exe" --cli status` (or `anc`, `transparency`, `off`, `smart`, `max`, `moderate`, `mild`).

## Features

- **Noise control:** Off, Transparency, and Noise Cancellation with per-model ANC levels (Smart, Max, Moderate, Mild, Adaptive).
- **Automatic in-case detection:** Tracks left and right earbuds independently, pauses controls when both are in the case, and restores them automatically on removal.
- **Battery & More controls:** Left, right, and case battery levels; EQ presets and 6-band custom EQ; low-latency mode; find my earbuds; and per-ear touch gestures.
- **Global shortcuts & HUD:** System-wide hotkeys with an on-screen HUD (no Accessibility permission required).

## License & Credits

[MIT](LICENSE) · See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for protocol and device-catalog attributions.
