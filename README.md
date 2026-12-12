![Blue fan icon](Fan.png)

# iFan Control

A small SwiftUI menu bar utility for the 16-inch MacBook Pro with M2 Pro (Mac14,10). Show only the peak sensor temperature or hide the menu item and reopen the app through Spotlight. MIT licensed.

**Experimental hardware control.** The app starts in monitoring mode. Manual control replaces automatic fan management for the session. Stay nearby and verify both RPM readings. Quit other fan tools before starting.

## Build and run

On macOS 26 or later with Xcode 26 or later selected, run

```sh
zsh build.sh
open "iFan Control.app"
```

The build compiles the editable Icon Composer project, runs read-only checks for interpolation, app selection and sensors, then signs the app locally. There is no notarized release.

## Game profiles

Choose a fallback such as Studio. Click **Add game…** to select a game application and edit its curve. Enable **Switch profiles when games are running**, then click **Start session** and authorize locally. The first matching running game in list order wins, even in the background. Quitting it restores the fallback if no other game matches. For League, detection targets the match executable. Stop the session before editing curves.

| Profile | 45°C | 55°C | 65°C | 75°C | 85°C |
|---|---:|---:|---:|---:|---:|
| Gaming | 35% | 50% | 70% | 90% | 100% |
| Studio | 26% | 32% | 45% | 65% | 100% |
| League of Legends | 30% | 44% | 62% | 84% | 100% |
| World of Warcraft | 38% | 55% | 75% | 95% | 100% |

These are starting points, pending sustained gameplay benchmarks. WoW ramps up earlier. Percentages scale to each fan's maximum. The helper interpolates between points using the hottest selected CPU or GPU reading. Sensor labels are inferred and may differ across tools.

## Safety and limitations

Closing the window keeps the session running. Choose **Stop and restore auto** before quitting. The helper checks the model and both fan limits (5349 and 5777 RPM), requests manual mode and checks reported targets. It attempts to restore automatic mode on session end, stale heartbeat, sensor failure, serious thermal pressure or a reading of 94°C or higher. This cutoff is an experimental choice.

The helper runs with administrator privileges from the app bundle. Only run trusted builds from a location protected against modification. A killed helper or failed reset could leave manual mode enabled. Stop workloads and restart the Mac if automatic mode does not return. The private AppleSMC interface may change with macOS updates. See [community SMC research](https://github.com/agoodkind/macos-smc-fan/blob/main/docs/research.md).
