![Blue fan icon](Fan.png)

# iFan Control

A small SwiftUI menu bar utility for the 16-inch MacBook Pro with M2 Pro (Mac14,10). Show only the peak sensor temperature or hide the menu item and reopen the app through Spotlight. MIT licensed.

**Experimental hardware control.** The app starts in monitoring mode. Manual control replaces automatic fan management for the session. Stay nearby and verify both RPM readings. Quit other fan tools before starting.

## Download for Mac

[Download the Apple silicon beta](https://github.com/eduardoruisjbv/iFan-Control/releases/tag/v0.3.0-beta.1) for macOS 26 or later. Open the DMG, drag the app to Applications, eject the image and launch from Applications. Fan control is experimental and restricted to Mac14,10. Start in monitoring mode. Manual sessions request local administrator approval. Stop the session before quitting or updating.

This community build is ad-hoc signed and has no Apple notarization. Gatekeeper may block the first launch. Verify the published SHA-256 checksum. If in doubt, build from source.

## Build and run

On macOS 26 or later with Xcode 26 or later selected, run

```sh
zsh build.sh
open "iFan Control.app"
```

The build compiles the editable Icon Composer project, runs read-only checks for the control curves, profile selection, profile files and sensors, then signs the app locally. There is no notarized release.

## Profiles

Pick a **Default** for the whole session, then click **Start session** and authorize locally. Sleep, quitting the app or stopping the session ends authorization. Stop the session before editing profiles.

- **Optimized** is automatic and health-first. It follows a roughly 10-second average of the hottest CPU or GPU sensor, so brief core spikes do not pulse the fans, and aims for about 70–75 °C under sustained load while staying quiet in light use. Apple silicon does not gain clock speed from running colder; it only slows down near its thermal limit, so a cooler target mostly adds noise and fan wear. Lithium cells age faster above about 35 °C, especially when full and charging, so battery heat (TB0T–TB2T) adds airflow even when the chip is cool. Fans reach full speed only above 90 °C or with a 40 °C battery.
- **Studio** leaves the fans to macOS until the average reaches 70 °C, then applies a steady ramp for editing and long renders. macOS gets control back below 64 °C, so it never flaps at the edge. Battery heat still adds airflow.
- **New Profile** creates your own curve. Bind it to apps (**Add app…**) or process names, for games that are not app bundles. While one of them runs, that profile takes over; the first matching profile in the list wins. iFan suggests a profile when it sees a running game: World of Warcraft or a League match (the titles iGameMode recognizes), an app in a games category, or a Steam game.

| Mode | Curve (smoothed hottest CPU/GPU °C → fan %) |
|---|---|
| Optimized | 50 → 26 · 60 → 35 · 70 → 55 · 78 → 80 · 86 → 100 |
| Studio | macOS below 70, then 70 → 40 · 76 → 58 · 82 → 78 · 88 → 100 |
| Battery (all modes) | 35 → 35 · 38 → 60 · 40 → 100 |
| New Profile | 45 → 35 · 55 → 55 · 65 → 76 · 75 → 92 · 85 → 100, editable |

Fans rise by up to 10 points every 2 seconds and fall by 3, so speed changes stay smooth. Percentages scale to each fan's maximum. Sensor labels are inferred and may differ across tools. These are starting points, pending sustained benchmarks.

## Control without password

Turn on **Control without password** and allow iFan Control in System Settings › General › Login Items & Extensions. A background service from the app bundle then runs the fans for every session: sessions start with the app (with **Open at login**, at sign-in) and resume after sleep. **Stop and restore auto** pauses until you start again. The service only follows a fresh session file written by the signed-in user's own copy of iFan Control from the same bundle, and returns the fans to macOS within 10 seconds when the app quits, hangs or the Mac sleeps. Without approval, each session asks for the administrator password as before. Rebuilding or updating the app may require approving it again.

## Session log and menu bar

**Record session log** writes the time, profile, CPU, GPU and battery temperatures, both fan speeds and whether manual mode is active every 3 seconds to a CSV file in ~/Library/Logs/iFan Control. Use it to check whether a profile holds its target over a full match or render. The menu bar item shows a fan when a session runs, and its menu switches between Optimized and Studio, starts or stops the session and opens the window.

## Moving profiles to another Mac

Choose **Export…** and select one profile or all of your profiles. On the other Mac, stop any active session, then drag the file onto the window or click **Import…**. Check the replacement count before confirming. Profiles match by name, and importing never starts fan control.

Version 2 files store the five Celsius points, percentages, names and the apps or processes each profile follows. Files must contain 1–254 unique profiles and fit in 512 KiB. Version 1 files still import: their game entries become profiles bound to the game. Updating from 0.1 keeps games you added or tuned and drops the untouched League and WoW presets.

## Safety and limitations

Closing the window keeps the session running. Choose **Stop and restore auto** before quitting. The helper checks the model and both fan limits (5349 and 5777 RPM), requests manual mode and checks reported targets. It attempts to restore automatic mode on session end, stale heartbeat, sensor failure or critical thermal pressure. Heat never ends a session: every mode is at full speed by its hottest point.

The helper runs with administrator privileges from the app bundle. Only run trusted builds from a location protected against modification. A killed helper or failed reset could leave manual mode enabled. Stop workloads and restart the Mac if automatic mode does not return. The private AppleSMC interface may change with macOS updates. See [community SMC research](https://github.com/agoodkind/macos-smc-fan/blob/main/docs/research.md).

## Open at login

Move the app to its permanent location before enabling **Open at login**. macOS starts it in the background when you sign in. Turn the switch off to remove the login item. If approval is pending, choose **Review in Settings…**. Fan control still requires a manually authorized session.
