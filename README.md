<p align="center"><img src="docs/icon.png" width="128" alt="MDeck icon"></p>

<h1 align="center">MDeck</h1>

<p align="center">
A small macOS menu bar app for Apple silicon MacBooks: stay awake with the lid closed, control the fan, and limit charging.<br>
<a href="README.tr.md">Türkçe</a>
</p>

> [!WARNING]
> MDeck writes to undocumented SMC keys with root privileges. It was built and tested on **one Mac** (MacBook Pro, M2 Max, macOS 26.5.1). On other chips and macOS versions parts of it may not work, or may need changes. Read [Compatibility](#compatibility) before you install it, and use it at your own risk.

This is a personal project shared as source code, not a finished product. There is no signed download. You build it yourself, and you are encouraged to adapt it to your own Mac. The [Porting to your Mac](#porting-to-your-mac) section shows where the model-specific parts are.

<p align="center"><img src="docs/screenshots/menu-bar-panel-dark.png" alt="Menu bar panel in four states"></p>

## Features

- **Stay awake with the lid closed.** Runs `pmset -a disablesleep 1`, so the Mac and your sessions keep running with the lid closed. Optionally turns the display off when the lid closes, keeps running on battery or only when plugged in, and goes to sleep at a battery level you choose.
- **Fan control.** Auto (macOS), Manual (a fixed speed) or Full. In Manual mode the fan goes to full speed if the hottest core reaches 95°C, and back to your setting below 85°C. If the temperature can't be read, the fan goes back to macOS.
- **Charge limit.** A switch plus a 20–99% slider. At the limit charging stops and the Mac runs on the adapter, and it starts again 2 points below. "Drain to Limit" runs on battery while plugged in, and "Charge Once to Full" ignores the limit one time.
- **Desktop widget.** Shows whether the Mac stays awake and the battery level. The medium size has switches.
- **13 languages,** including right-to-left Arabic. The app follows the Mac's language, or you can pick one in the window.

| Window | Widgets | Arabic (right-to-left) |
|---|---|---|
| <img src="docs/screenshots/window.png" width="330"> | <img src="docs/screenshots/widgets.png" width="180"> | <img src="docs/screenshots/menu-bar-panel-arabic.png" width="330"> |

The menu bar icon is a gauge with an M. A bright arc means "stay awake" is on. The temperature and fan speed next to it are optional.

<img src="docs/screenshots/menu-bar-icon.png" width="252" alt="Menu bar icon, on and off">

The screenshots are rendered by the app's own self-test (`--selftest`) with sample values. They are not photos of a running Mac.

## Compatibility

### Chips

The app is built for **Apple silicon only** (`arm64-apple-macos14.0`). Intel Macs are not supported: their SMC uses different keys for charging, so building for x86 alone would not be enough.

| Feature | How it works | M2 (tested) | M1 | M3 | M4 | M5 |
|---|---|---|---|---|---|---|
| Stay awake with lid closed | `pmset disablesleep` | ✅ | Expected to work | Expected to work | Expected to work | Expected to work |
| Temperature | SMC keys in `Core/SMC.swift` | ✅ | Partly (some keys match) | ❌ none of the keys match | Partly | Partly |
| Fan control | `F0Md`, `F0Tg` | ✅ | Expected to work | Probably needs changes | Probably needs changes | Probably needs changes |
| Charge limit | `CHTE`, `CHIE` | ✅ | Depends on the macOS version (see below) | Same | Same | Same |

Notes:

- **Temperature keys change with each chip generation.** The list in `Core/SMC.swift` is the M2 one. On M3 none of them exist, so the temperature is missing and Manual fan mode falls back to Auto with an error. On M1, M4 and M5 only some keys match, so the average uses fewer cores. The [Stats](https://github.com/exelban/stats) project keeps per-generation lists in `Modules/Sensors/values.swift`.
- **Fan control on M3 and later.** Writing the fan mode directly works on this M2 Max. Stats first writes `Ftst = 1` on M1–M4 and waits for `thermalmonitord` to let go, and on some newer Macs the mode key is lowercase (`F0md`). See `SMC/smc.swift` in Stats. MDeck does neither yet.
- **Macs without a fan** (MacBook Air) have no fan to control. The fan card shows "Fan unavailable".
- **Stay awake with the lid closed** only makes sense on laptops. It uses `pmset`, which exists on every Mac, so it is not chip-specific.

### macOS versions

| macOS | Status |
|---|---|
| 14 Sonoma – 26.5 | Expected to work. Tested on 26.5.1. |
| 26.6 | Not tested. |
| 26.7 and later | **Charge limit probably broken.** [Reported](https://github.com/charlie0129/batt/issues/151) to have the same change as macOS 27. |
| 27 | **Charge limit broken.** Apple put the SMC charging keys behind a private entitlement (`com.apple.private.iokit.soc-limit`), so even a root helper can't write `CHTE`. |

On macOS 27 other tools fall back to macOS's own charge limit (PowerUIAgent). [batt](https://github.com/charlie0129/batt) v0.9.0 does this and can set 10–99%. MDeck doesn't have this fallback yet; it would be the main change for newer macOS. On a broken version MDeck shows the SMC error in the window, and the battery charges to 100%.

macOS's own charge limit (System Settings > Battery, macOS 26.4 and later) should stay at 100% while MDeck controls charging. Otherwise the lower of the two applies.

### Other known limits

- **Widget:** the build is ad-hoc signed and not notarized. On this Mac the widget registered, but it was never confirmed to appear in the Edit Widgets gallery. If it doesn't show up for you, signing it with a Developer ID or building it in Xcode may fix it.
- **Shut down:** while the Mac is shut down nothing enforces the limit, and Apple silicon charges to 100% if it is plugged in. Use sleep instead.
- **Other apps:** don't run MDeck next to AlDente, Macs Fan Control or similar tools. They fight over the same keys.

## Install

Requirements: an Apple silicon Mac, macOS 14 or later, and Xcode (tested with Xcode 26.5, Swift 6.3).

```bash
git clone https://github.com/zetkiyak/MDeck.git
cd MDeck
./build.sh
```

`build.sh` builds the app, helper and widget, installs them as `~/Applications/MDeck.app`, adds a Desktop link and opens the app. To build only: `./build.sh --yalniz-derle`. Builds go to `build.noindex/` so Spotlight doesn't register a second copy of the widget.

On first launch:

1. **Fan and charging:** click "Install…" in the window. The helper is installed once with your administrator password.
2. **Stay awake without a password (optional):** "Set Up…" under "Password for the lid setting" adds `/etc/sudoers.d/uyanik`, which allows only `pmset -a disablesleep 0` and `1` without a password.

## How it works

| Part | Folder | Runs as |
|---|---|---|
| App (menu bar, window) | `Sources/` | You |
| Fan and charge helper | `Helper/`, `Core/` | root, as a LaunchDaemon (`games.redzet.uyanik.yardimci`) |
| Widget | `Widget/`, `Shared/` | Sandboxed WidgetKit extension |
| Translations | `Localization/*.json` | Compiled into the app |

- The app talks to the helper over XPC. The helper only accepts connections from the user who installed it, and checks the fan and battery every 5 seconds.
- The helper writes to the SMC through IOKit (`Core/SMC.swift`). Before sleep it gives the fan back to macOS and stops charging if a limit is set. After wake it applies your settings again.
- The widget reads state on its own and changes settings by opening `uyanik://` links that carry a random key, so a web page can't change your settings.
- Internal names still use the app's old name, Uyanık ("awake" in Turkish): `games.redzet.uyanik`, `uyanik://`, `/etc/sudoers.d/uyanik`. Code comments are in Turkish.

SMC keys used:

| Key | Use |
|---|---|
| `FNum`, `F0Ac`, `F0Mn`, `F0Mx` | Fan count, current, minimum and maximum speed |
| `F0Md`, `F0Tg` | Fan mode (0 auto, 1 manual) and target speed |
| `Tp01`, `Tp05`, … | CPU core temperatures (M2 list) |
| `CHTE` | Stop charging (`01 00 00 00`) |
| `CHIE` | Cut the adapter so the Mac runs on battery (`08`) |
| `VD0R` | Adapter input voltage, to tell if the cable is plugged in while the adapter is cut |

## Porting to your Mac

1. **Check which keys your Mac has.** The `smc` command-line tool in [Stats](https://github.com/exelban/stats/tree/master/SMC) or in [smcFanControl](https://github.com/hholtmann/smcFanControl/tree/master/smc-command) can list keys and values. Look for `CHTE`, `CHIE`, `F0Md`/`F0md`, `Ftst` and the `Tp`/`Te`/`Tf` temperature keys.
2. **Temperature:** put your chip's core keys in `coreKeys` in `Core/SMC.swift`.
3. **Fan:** if writing `F0Md` fails, add the `Ftst` unlock (M1–M4) or the lowercase key in `Helper/main.swift` (`updateFans`, `releaseFans`).
4. **Charging on macOS 26.7 or 27:** add a native-limit fallback in `Helper/main.swift` (`updateCharging`). batt's `pkg/smc` and `pkg/powerui` folders are a good reference.
5. **When you change the helper,** bump `HelperInfo.version` in `Core/Control.swift`. The app then asks to reinstall it.
6. **Test without touching settings:**

   ```bash
   ~/Applications/MDeck.app/Contents/MacOS/MDeck --selftest /tmp/mdeck-test
   ```

   It reads the current state, runs the charge, fan and link checks, and renders the panel, window and widget in every language as PNG files.

Logs:

```bash
/usr/bin/log show --last 10m --predicate 'subsystem == "games.redzet.uyanik"'
```

Pull requests with results from other Macs are welcome. Please mention the model, chip and macOS version.

## Uninstall

1. In the window, "Remove" the helper (fan and charging go back to macOS) and the password-free setup.
2. Turn off "Stay awake" and "Open at login".
3. Remove the widget from the desktop.
4. Delete `~/Applications/MDeck.app` and the `MDeck` link on the Desktop.

## Credits

- [Stats](https://github.com/exelban/stats) for per-chip SMC sensor and fan keys.
- [batt](https://github.com/charlie0129/batt) for the research on charging keys in newer macOS versions.

## License

[MIT](LICENSE)
