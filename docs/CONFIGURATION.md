# Configuration

Most shops only need the Shop settings window ([BRANDING.md](BRANDING.md)). It covers the common settings below and saves its changes to `shop.json`, so these files keep the defaults.

| File | What it controls |
|---|---|
| `build/config.env` | Region, Windows edition, folders, drive guard, boot images, y-cruncher opt-in ([GETTING-STARTED.md](GETTING-STARTED.md)) |
| `build/shop/shop.json`, or `PCSetup/shop/shop.json` on the drive | Your shop settings, laid over the files below. Saved by the Shop settings window ([BRANDING.md](BRANDING.md)) |
| `payload/PCSetup/config/branding.json` | Company, support details, logo, colours ([BRANDING.md](BRANDING.md)) |
| `payload/PCSetup/config/settings.json` | Behaviour: stress test thresholds, drive health limits, restore point, Windows Update driver policy |
| `payload/PCSetup/config/apps.json` | The software list |
| `payload/PCSetup/config/rgb-detect.json` | Which RGB and peripheral apps are suggested for which hardware |
| `payload/PCSetup/config/removal.json` | Built-in Windows apps that are removed |
| `payload/PCSetup/config/machine-tweaks.json`, `user-tweaks.json` | Registry settings (privacy, Start menu, taskbar, theme) |
| `payload/PCSetup/config/start-folders.json` | Start menu folders |

## settings.json

| Setting | Default | Meaning |
|---|---|---|
| `stress.minutes` | 10 | CPU and RAM test length (the setup window offers 10, 20 or 30). y-cruncher's 8 tests share it. A tool still running 2 minutes past its time is stopped |
| `stress.clockDropFail` | 0.15 | Fail when CPU clocks fall this much from the start of the test to the end (throttling) while the CPU stays below `cpuTempWarnC`. A drop at the temperature limit is only a warning: y-cruncher's BKT and BBP tests are the worst-case load, and a CPU running at 95 C and up under them does not hold back the build sheet |
| `stress.cpuTempWarnC`, `gpuTempWarnC`, `gpuHotspotWarnC` | 95, 85, 100 | Temperature warnings. They never fail a test on their own |
| `stress.gpuMinutes` | 5 | GPU test length |
| `stress.nvmeReadWarnMBps` | 1500 | Warn when an NVMe system drive reads slower than this |
| `drive.maxWearPct`, `drive.maxPowerOnHours` | 5, 200 | A new drive over these limits is flagged as used or refurbished |
| `installerTimeoutMinutes` | 30 | Longest any single installer may run before setup stops it and moves on |
| `updatePasses` | 6 | Most Windows Update passes (search, download, install) before setup moves on |
| `updatePassTimeoutMinutes` | 90 | Longest one Windows Update pass may run. A pass past this is stopped and noted in the report |
| `blockWindowsUpdateDrivers` | true | Stop Windows Update replacing the installed drivers |
| `restorePoint` | true | Create a restore point at the end |
| `welcomeOnDesktop` | true | Put the build sheet on the desktop (only when nothing needs review) |
| `threeDMarkKeyFile` | "" | Optional path, inside the Library, to a text file holding your 3DMark key, which adds a "Copy license key" button. Wildcards work, for example `Apps/3dmark/3DM-*.txt` |
| `saveWingetDownloads` | true | After winget installs an app whose folder in `Library/Apps/` is empty, save the installer there, so the next build installs it from the drive |
| `gpu.nvidiaLegacyDriverGlob` | "Installers/NVIDIA-Legacy/*.exe" | Older NVIDIA driver (580 series) for GTX 900 and 10 series cards, which current drivers no longer support |
| `libraryFolder` | "Library" | The Library's folder name on the drive. Change it only for a drive that already keeps its drivers and installers under another name. The builders use it too |
| `checklist.malwarebytes`, `defenderScan`, `threeDMark`, `samsungOverProvisioning`, `zenTimings`, `chromeDefault` | true | Which built-in steps the "Your turn" checklist shows. `false` leaves a step out. Over-provisioning is still set when its step is off |

## apps.json

One entry per app:

```json
{"id":"vlc","name":"VLC","group":"utility","default":false,"winget":"VideoLAN.VLC"}
```

| Field | Meaning |
|---|---|
| `id`, `name` | Internal ID and the name shown in the setup window |
| `group` | `core` and `gaming` and `utility` (shown as toggles), `rgb` (suggested from hardware), `amd`/`intel`/`samsung` (ticked from the detected hardware) |
| `default` | `false` puts the app in the "Optional" row, unticked |
| `always` | `true` installs the app without showing it in the setup window |
| `winget` | winget package ID (used when online) |
| `wingetSource` | `msstore` for Microsoft Store apps (`winget` is the ID, e.g. `9MV0B5HZVK9Z`) |
| `wingetLocation` | Install folder passed to winget, for packages that won't install without one (Battle.net) |
| `usb`, `args` | Offline installer path inside the Library, and its silent switches. Without `usb`, the newest installer in `Library/Apps/<id>/` is used. Drive copies are tried before winget |
| `boardFile` | Regex to find the installer inside the motherboard's Library folder, when the app's own folder has none |
| `url` | Official download page, offered in the checklist when nothing else works |
| `interactive`, `interactiveFallback` | Needs (or may need) a technician to click through: listed in the checklist |
| `startOnly` | With `interactive`: setup opens the drive copy's installer and moves on without waiting, and adds nothing to the checklist (Riot's VALORANT installer). `args` are passed to it |
| `unelevated` | Must install without admin rights (e.g. Spotify) |
| `installedName` | Regex that matches the app's name in Windows' installed programs or Start menu. At the end, a selected app with no match is reported as not installed. Leave it out to skip the check |
| `keep` | Regex of startup entries to leave enabled when the app is installed |
| `closeWindow` | Program name (without `.exe`) whose window setup closes after installing, for apps that open themselves when their installer finishes. Separate several with `\|` |

For a quick addition without editing this file, copy an installer into `Library/Apps/Extra/` ([LIBRARY.md](LIBRARY.md#extra-software)).

Chrome, Steam, .NET, the Visual C++ runtimes and DirectX have `"always": true`, so they're installed without asking. The Software section of the Shop settings window can change that for any app.

## rgb-detect.json

```json
{ "usb":   [ { "vid": "1B1C", "app": "icue", "why": "Corsair USB device found" } ],
  "board": [ { "vendor": "ASUS", "app": "armoury", "why": "ASUS motherboard" } ],
  "ram":   [ { "regex": "^F[3-6]-", "app": "gskill", "why": "G.Skill RAM" } ] }
```

`vid` is the USB vendor ID, `vendor` the motherboard maker, and `regex` matches the RAM part number. `why` is shown next to each suggestion.

## The "Your turn" checklist

The manual steps (Malwarebytes, Defender, 3DMark, Samsung Magician, default browser, ZenTimings, and installers that need clicks) are built in `Step-Manual` in `Main.ps1`. Turn the built-in steps on or off with `checklist` in `settings.json`, or in the Checklist section of the Shop settings window. To change a step's wording, edit the text in `Step-Manual`.