<img src="docs/icon.png" width="96" alt="">

# DisplayDeck

Controls every display on your Mac from the menu bar: brightness, resolution,
refresh rate, arrangement and virtual screens. It also shows exactly what it has
changed on each one.

![Overview: how displays are arranged and what is applied to each](docs/screenshots/overview.png)

| | |
|---|---|
| ![One display](docs/screenshots/display.png) | ![Virtual screens](docs/screenshots/virtual.png) |
| **Display**: live controls, what's applied and full hardware details. | **Virtual screens**: extra displays at any size, with or without HiDPI. |
| ![Activity](docs/screenshots/activity.png) | <img src="docs/screenshots/menu.png" width="300" alt="Menu bar panel"> |
| **Activity**: every change made since launch. | **Menu bar**: the same controls, one click away. |

<sub>Screenshots use demo mode (`DisplayDeck.app/Contents/MacOS/DisplayDeck --demo`): invented displays.
Demo mode never changes your real ones.</sub>

## What it does

| | |
|---|---|
| Brightness | The monitor's own backlight over DDC, or software dimming when it doesn't support DDC |
| Extra dimming | Goes below the monitor's minimum |
| Contrast, volume, input, standby | Over DDC, on monitors that support them |
| Resolution and refresh rate | Every mode macOS offers, HiDPI included |
| Flexible HiDPI | Renders a monitor at 2× through a virtual screen, for sharper text |
| Virtual screens | Create, switch off and remove |
| Arrangement | Main display, mirroring, rotation, disconnect and reconnect |
| Keyboard | Brightness and volume keys control the display under the cursor, or brightness on all of them |

## Install

Requires macOS 14+ and Xcode. DDC controls need an Apple Silicon Mac.

```bash
git clone https://github.com/stephenmolnar/displaydeck.git && cd displaydeck
cp local.conf.example local.conf   # optional: signing identity, bundle ID
./deploy.sh                        # builds and installs /Applications/DisplayDeck.app
```

To use the brightness and volume keys, allow DisplayDeck in System Settings →
Privacy & Security → Accessibility. Without `SIGN_IDENTITY` the app is ad-hoc signed,
and macOS asks for that again after each rebuild.

## Good to know

- Software dimming is undone when DisplayDeck quits. Changes to resolution, arrangement and mirroring stay.
- A display you disconnected can be turned back on under **Disabled displays** in the menu bar panel.
- Not every monitor answers DDC, and some docks and adapters block it. The display's page shows whether yours works.
- DDC, rotation, disconnecting displays and virtual screens use private macOS APIs, so a macOS update can break them.
- `DisplayDeck --diagnose` prints what it detects. The output includes your displays' serial numbers.

It makes no network connections and collects nothing.

## License

[MIT](LICENSE)
