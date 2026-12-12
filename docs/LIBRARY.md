# Your library of drivers and installers

Setup works without any of this: drivers come from Windows Update and apps from winget. A local library makes builds faster, works offline, and gets network drivers in before the PC is online.

## Where to put things

Once the USB drive is built, copy files onto it or add apps in the Shop settings window.

| To add | Put it in | What setup does |
|---|---|---|
| Motherboard drivers | `Library/Motherboards/<Vendor>/<Board>/` | Matches the folder name to the PC's motherboard. Zips can stay zipped |
| A graphics driver | `Installers/NVIDIA/`, `Installers/AMD/` or `Installers/Intel/` | Installs the one for the PC's graphics card |
| An installer for a listed app | Shop settings, **Software**, **Add installer...** | Copies it to the right folder, where setup tries it before winget |
| Another app from winget | Shop settings, **Software** | Adds it to the setup window |
| Any other app | `Library/Apps/Extra/` | Lists it under Optional, unticked |

Erasing the drive deletes these files, so keep the originals on your computer if you want them on your next drive. Set `LIBRARY_DIR` and `INSTALLERS_DIR` in `config.env` to the folders you keep them in.

## Library (`LIBRARY_DIR` → `Library/` on the drive)

```
Library/
  Motherboards/
    Asus/ROG STRIX B650-A GAMING WIFI/      driver folders or zips from the board's support page
    MSI/MSI PRO Z890-S WiFi/
    Gigabyte/X870E AORUS MASTER/
  Apps/
    steam/, 3dmark/, ...                    each app's own installer, named by its id in apps.json (see below)
    Extra/                                  any other installers to offer in the setup window (see below)
```

- **Vendor folders:** name each one after the board maker, such as `Asus`, `MSI`, `Gigabyte`, `ASRock`, `Acer` or `NZXT`. Other makers work too, for example `Biostar`.

- **Board folders:** name each one after the board's model, as it appears on the box or the support page. The setup window matches the PC's motherboard by the words in the name: 60% or more is picked automatically, and the technician can pick another.

- **What goes in a board folder:** everything from the vendor's support page except the BIOS and utilities. Zips can stay zipped. Setup picks the newest version of each driver, unpacks it, installs network drivers first, then the rest with `pnputil`.

### Adding and removing boards

Setup reads the board folders on the drive every time it starts, so there's no board list to rebuild.

- **Add a board:** put its folder in `LIBRARY_DIR` and run `build/make-usb.sh library` (`build\make-usb.ps1 library` on Windows). Or copy the folder straight onto the drive, into `Library/Motherboards/<Vendor>/`, from any computer. The next PC you set up offers it.
- **Remove a board:** delete its folder from the drive and from `LIBRARY_DIR`. The `library` command only adds and updates files, so a board still in `LIBRARY_DIR` comes back the next time you run it.
- **Update a board's drivers:** add the new files or zips to its folder. Setup installs the newest version of each driver, so the older ones can stay.

Treat `LIBRARY_DIR` as your master copy and the drive as a copy of it. A board you copy only onto the drive works, but your next drive won't have it unless you copy it into `LIBRARY_DIR` too.

### Apps on the drive

Each app in `apps.json` has its own folder, `Library/Apps/<id>/`, named by its `id` (for example `Library/Apps/3dmark/` or `Library/Apps/steam/`). An installer in that folder is used before winget, so the app installs offline and at the version you chose. The file name doesn't matter; with several versions in the folder, the newest is used.

- **Apps with a winget package** fill their own folders. After winget installs one, setup saves the same installer and its winget manifest into the app's folder (settings.json `saveWingetDownloads`), so the next PC installs it from the drive and, when it's online, updates it with winget. An installer you copied in yourself stays at the version you chose. Copy those folders into `LIBRARY_DIR` to keep them in your master copy.
- **Apps without one** (3DMark, Ryzen Master, HYTE Nexus, DeepCool, G.SKILL, KANALI and others) need their installer copied in once, from the maker's site. The Software section of the Shop settings window lists the ones still missing, with a button for each maker's download page and one that copies the downloaded file (or unpacks a .zip) into the right folder. `apps.json` already has the silent switches for most of them.
- **Silent switches** come from the saved winget manifest when there is one, then from `args` in `apps.json`, then Windows Installer's standard switches for an `.msi`. An installer with none of these, or one that fails, falls back to winget.

### Extra software

To offer an app that isn't in `apps.json`, copy its installer (`.msi` or `.exe`) into `Library/Apps/Extra/`, in `LIBRARY_DIR` or straight onto the drive. It appears in the setup window under Optional, named after the file and unticked, for the technician to pick. To stop offering it, delete the file, the same way as boards.

- **`.msi` installers** install silently.
- **`.exe` installers** have no standard silent switch. Type theirs into the Software section of the Shop settings window ([BRANDING.md](BRANDING.md)) and they install silently. Without switches, a ticked one is added to the "Your turn" checklist with a button that runs it, and the technician clicks through it there.

Name the file the way you want it shown, for example `Shop Remote Support.msi`. To add a winget app, use the Software section of the Shop settings window.

## Installers (`INSTALLERS_DIR` → `Installers/` on the drive)

```
Installers/
  NVIDIA/          NVIDIA driver .exe (setup unpacks and installs it silently)
  NVIDIA-App/      NVIDIA app installer
  NVIDIA-Legacy/   optional 580-series NVIDIA driver .exe, used for GTX 900 and 10 series cards, which newer drivers no longer support
  AMD/             AMD Software installer
  Intel/           Intel Arc graphics driver (gfx_win_<version>.exe)
  Chipset/AMD/     amd_chipset_software_<version>.exe
  Chipset/Intel/   SetupChipset_<version>.exe
  Boards/Motherboards/<Vendor>/<Board>/   extra vendor downloads for boards whose Library folder is incomplete
  VCRedist/        vc_redist.x64.exe and vc_redist.x86.exe from Microsoft (used when winget isn't available)
  Universal/       built by 'build/make-usb.sh universal' (see below)
  googlechromestandaloneenterprise64.msi  optional: Chrome during Windows setup
  SteamSetup.exe                          optional: Steam during Windows setup
```

`build/make-usb.sh check-updates` compares these with the vendors' latest releases.

## Universal driver pack

Board makers ship the same network and platform chips' drivers (Intel and Realtek Ethernet; Intel, MediaTek, Realtek and Qualcomm Wi-Fi and Bluetooth; Intel ME and Serial IO) in every board package. `build/make-usb.sh universal` reads the `.inf` files inside every package in your Library (folders, zips, rars, 7z and self-extracting exes, through 7-Zip), keeps the newest version of each of those drivers, and writes them to `INSTALLERS_DIR/Universal/` with a `manifest.json` listing each driver, its version and where it came from. Run `build/make-usb.sh scripts` afterwards to copy it to the drive.

Setup uses it on PCs with no internet: its network drivers go in before the setup window opens (so you can connect to Wi-Fi in Windows) and again if the board's own drivers didn't get the PC online, and the rest when any device is left without a driver. Windows only applies a driver where a device ID matches, so boards with no Library folder still get online. It needs 7-Zip on the build machine (`brew install sevenzip` on macOS, `p7zip-full` on Linux, or the installer from [7-zip.org](https://www.7-zip.org) on Windows) and Python 3. Rebuild it after adding boards.

Licences: drivers and installers you download are licensed to you by their vendors. Keep them on your own drive, and don't commit them to a public repository.