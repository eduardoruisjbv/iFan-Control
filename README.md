![Blue fan icon](Fan.png)

# iFan Control

A small SwiftUI menu bar utility for the 16-inch MacBook Pro with M2 Pro (Mac14,10). Show only the peak sensor temperature or hide the menu item and reopen the app through Spotlight. MIT licensed.

**Experimental hardware control.** The app starts in monitoring mode. Manual control replaces automatic fan management for the session. Stay nearby and verify both RPM readings. Quit other fan tools before starting.

## Download for Mac

[Download the Apple silicon beta](https://github.com/eduardoruisjbv/iFan-Control/releases/tag/v0.1.0-beta.1) for macOS 26 or later. Open the DMG, drag the app to Applications, eject the image and launch from Applications. Fan control is experimental and restricted to Mac14,10. Start in monitoring mode. Manual sessions request local administrator approval. Stop the session before quitting or updating.

This community build is ad-hoc signed and has no Apple notarization. Gatekeeper may block the first launch. Verify the published SHA-256 checksum. If in doubt, build from source.

## Build and run

On macOS 26 or later with Xcode 26 or later selected, run

```sh
zsh build.sh
open "iFan Control.app"
```

The build compiles the editable Icon Composer project, runs read-only checks for interpolation, app selection and sensors, then signs the app locally. There is no notarized release.

## Game profiles

For game-only operation, enable **Control fans only while a listed game is running** and start a session. A running game uses the selected profile, or its own profile when **Use each game's own profile** is on. The helper stays authorized between matches, asks macOS to resume automatic fan management when the last matching process exits and checks fan modes before each new match. Sleep, quitting the app or stopping the session ends authorization. Reopening the app does not grant administrator privileges.

By default iFan controls the fans for the whole session: the selected profile drives them, and while World of Warcraft or a League match (the same titles iGameMode recognizes) is running, that game's own profile takes over. For continuous manual control, leave game-only operation off. Choose a fallback such as Studio. Click **Add game…** to select a game application and edit its curve. Enable **Use each game's own profile**, then click **Start session** and authorize locally. The first matching running game in list order wins, even in the background. Quitting it restores the fallback if no other game matches. For League, detection targets the match executable. Stop the session before editing curves.

| Profile | 45°C | 55°C | 65°C | 75°C | 85°C |
|---|---:|---:|---:|---:|---:|
| Optimized | 40% | 70% | 100% | 100% | 100% |
| Studio | 26% | 34% | 50% | 72% | 100% |
| League of Legends | 30% | 48% | 70% | 88% | 100% |
| World of Warcraft | 38% | 60% | 82% | 96% | 100% |

Optimized reaches full speed at 65°C to keep the hottest reading near or below 70°C; expect full fan noise under load. Profile files store it as "Gaming". The others are starting points, pending sustained gameplay benchmarks. WoW ramps up earlier. Percentages scale to each fan's maximum. The helper interpolates between points using the hottest selected CPU or GPU reading. Sensor labels are inferred and may differ across tools.

## Moving profiles to another Mac

Edits are saved locally. Choose **Export…** and select one profile or the whole library. Save the JSON file on a USB drive. On the other Mac, stop any active session, then drag the file onto the window or click **Import…**. Check the replacement count before confirming. Importing leaves unrelated profiles intact and never starts fan control.

Version 1 stores the five Celsius points, percentages, names and game bundle identifiers. It excludes machine-specific RPM, paths and authorization. Profiles match by game identifier or built-in name. Files must contain 1–256 unique profiles and fit in 512 KiB. Importing on another Mac does not enable hardware control on unsupported models.

Existing saved curves stay intact after updates. Use **Reset profile** to apply the updated preset to a previously saved built-in profile.

## Safety and limitations

Closing the window keeps the session running. Choose **Stop and restore auto** before quitting. The helper checks the model and both fan limits (5349 and 5777 RPM), requests manual mode and checks reported targets. It attempts to restore automatic mode on session end, stale heartbeat, sensor failure or critical thermal pressure. Every curve reaches 100% at 85°C, so higher readings keep both fans at full speed instead of ending the session.

The helper runs with administrator privileges from the app bundle. Only run trusted builds from a location protected against modification. A killed helper or failed reset could leave manual mode enabled. Stop workloads and restart the Mac if automatic mode does not return. The private AppleSMC interface may change with macOS updates. See [community SMC research](https://github.com/agoodkind/macos-smc-fan/blob/main/docs/research.md).

## Open at login

Move the app to its permanent location before enabling **Open at login**. macOS starts it in the background when you sign in. Turn the switch off to remove the login item. If approval is pending, choose **Review in Settings…**. Fan control still requires a manually authorized session.
