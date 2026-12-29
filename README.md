# kb1

A lightweight macOS menu bar utility for customizing the **FiiO KB1** (3-key + 1-knob USB multimedia keypad, `VID 0x8089 / PID 0x0004`) with per-application key mappings and live RGB lighting control.

## Features

- **Menu bar only**: Launches silently with no Dock icon (`LSUIElement = true`) and no initial window. Click the menu bar icon to check device status, switch quick lighting presets, pause/resume interception, or open the configuration window.
- **Native Liquid Glass UI**: Designed for macOS 26+ using `NavigationSplitView`, `.glassEffect`, `GlassEffectContainer`, and an interactive white FiiO KB1 hardware preview (with graceful fallback on macOS 14–15).
- **Per-app profiles + Global Default fallback**: Override any subset of the 6 physical inputs (Left/Middle/Right keys, Knob CCW/CW/Press) per foreground app while inheriting unconfigured controls from the Global Default profile.
- **Supported action types**:
  - System Media, Volume, and Screen Brightness
  - Keyboard Shortcut (with live interactive shortcut recorder)
  - Mouse Scroll (vertical/horizontal, configurable line count, optional modifier keys such as `⌘` for zoom)
  - Shell Command (`/bin/zsh -lc`)
  - Launch / Switch Application
  - Disabled (swallow input)
- **RGB lighting control**: Speaks the SayoDevice HID `Report ID 0x02` protocol (auto-detecting `v2 0x10` and `v1 0x07` lighting commands and LED count) to read hardware LEDs, adjust modes/colors/brightness/speed/key triggers live in RAM, optionally switch lighting per foreground app, or commit changes to onboard Flash (`cmd 0x04`).
- **Non-destructive interception & sleep/wake recovery**: Exclusively seizes FiiO KB1 Interface 1 (`IOHIDManager` + `kIOHIDOptionsTypeSeizeDevice`) without altering onboard keymaps, automatically reconnects across macOS sleep/wake, and restores factory default behavior immediately when paused or quit.
- **Live hardware diagram & event log**: Press physical keys or twist the knob while the configuration window is open to preview inputs and inspect resolved actions in real time.

## Requirements

- macOS 14.0+ (macOS 26+ recommended for native Liquid Glass)
- Swift 6 / Xcode Command Line Tools
- FiiO KB1 (`VID 0x8089`, `PID 0x0004`) running default Consumer Control key mappings

## Build, Test & Install

Run core unit tests:

```bash
swift test
```

Build and ad-hoc sign `dist/kb1.app`, then install to `/Applications`:

```bash
./scripts/build-app.sh
rm -rf /Applications/kb1.app && cp -R dist/kb1.app /Applications/
open /Applications/kb1.app
```

## Permissions

On first launch, grant two macOS permissions in **System Settings → Privacy & Security**:

1. **Input Monitoring**: Required to exclusively seize FiiO KB1 (`0x8089:0x0004`) and communicate over HID `Report ID 0x02` / `0x04`.
2. **Accessibility**: Required to synthesize keyboard shortcuts, scroll wheel events, and system media keys.

The local build script signs `dist/kb1.app` with a stable bundle-identifier designated requirement (`designated => identifier "com.kb1.app"`), so rebuilding and replacing `/Applications/kb1.app` preserves both permissions.

## Configuration

Settings and per-application profiles are stored as JSON at:

```text
~/.config/kb1/config.json
```
