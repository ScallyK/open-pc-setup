<div align="center">

<a href="https://openpcsetup.com"><img src="https://openpcsetup.com/assets/hero-icon.png" alt="Open PC Setup" width="180"></a>

# Open PC Setup

**Automated Windows 11 setup for PC builders.**

Boot a new PC from the drive and it installs Windows, drivers and selected software. It also stress-tests the hardware, checks for common build mistakes and hands over a one-page build sheet.

[![Website](https://img.shields.io/badge/website-openpcsetup.com-3b82f6?style=for-the-badge)](https://openpcsetup.com)
[![Release](https://img.shields.io/github/v/release/ScallyK/open-pc-setup?style=for-the-badge&color=8b5cf6)](https://github.com/ScallyK/open-pc-setup/releases/latest)
[![Tests](https://img.shields.io/github/actions/workflow/status/ScallyK/open-pc-setup/tests.yml?branch=master&style=for-the-badge&label=tests)](https://github.com/ScallyK/open-pc-setup/actions/workflows/tests.yml)
[![License](https://img.shields.io/github/license/ScallyK/open-pc-setup?style=for-the-badge&color=6366f1)](LICENSE)

![Windows 11](https://img.shields.io/badge/Windows%2011-x64%20UEFI%20%2B%20TPM%202.0-0078D4?style=flat-square)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?style=flat-square)
![Builds on](https://img.shields.io/badge/builds%20on-macOS%20%7C%20Linux%20%7C%20Windows-555?style=flat-square)

**[Website](https://openpcsetup.com)** · **[Getting started](docs/GETTING-STARTED.md)** · **[What setup does](docs/SETUP-STEPS.md)** · **[Sample build sheet](https://openpcsetup.com/samples/build-sheet.html)** · **[Download](https://github.com/ScallyK/open-pc-setup/releases/latest)**

</div>

<br>

## What it does

- **Boot menu (Ventoy):** Windows 11 with automated setup, plus optional Ubuntu, Bazzite, SteamOS and Memtest86+. After a 15-second countdown it boots the Windows already installed on the PC, so restarts during setup don't land back in the installer.

- **Debloated Windows setup:** a local account, no bloat apps, dark theme, sensible privacy and power settings, every Windows update, and restarts  automatically until done.

- **GUI setup window:** one screen at the start for the PC owner's name, software choices, RGB suggestions and Windows key (Optional). After that it runs unattended.

- **Driver install:** your offline motherboard drivers, a universal pack of network and platform drivers for boards without a folder, chipset and GPU drivers, then Windows Update.

- **Software:** about 50 apps, all switchable, including launchers, RGB suites detected from the hardware, and tuning tools. Each installs from its own folder on the drive when there's a copy there, otherwise from winget, and winget downloads are saved to the drive for the next build. To offer another app, copy its installer into the drive's `Library/Apps/Extra` folder.

- **Build checks:**
  - RAM below its rated speed (EXPO/XMP off), an outdated BIOS, Secure Boot or TPM off;
  - the GPU in a slow slot, Resizable BAR off, the monitor plugged into the motherboard;
  - used or failing SSDs, and fake graphics cards.

- **Stress tests:** CPU and RAM (y-cruncher), GPU (FurMark 2), real temperatures (LibreHardwareMonitor), plus Cinebench and SSD speed scores.

- **Toolbox:** `PC Toolbox.cmd` on the drive shows any PC's hardware and setup record, rebuilds the build sheet, and re-runs the stress tests, health checks, driver install and Windows Update. It also opens Shop settings. `PC Setup.cmd` runs the full setup on a PC that already has Windows.

- **Handoff:** a build sheet PDF, optional shop support details in Windows' About page, a factory restore point, a per-build report and an order log (CSV).

## Quick start

1. Install [Ventoy](https://www.ventoy.net) on a USB drive (64 GB minimum, 256 GB or larger recommended) (Fast USB drive or NVME is reccomended but not required).
2. Copy `build/config.example.env` to `build/config.env` and set your time zone and folders.
3. If you like, set your shop's name, logo, colours and software in the **Shop settings** window, opened from Build USB.cmd, the PC Toolbox or the setup window. Without it, setup uses the defaults ([docs/BRANDING.md](docs/BRANDING.md)).
4. With your Windows 11 ISO downloaded from Microsoft, run this on macOS or Linux:
   ```bash
   build/make-usb.sh all ~/Downloads/Win11_English_x64.iso
   ```
   On Windows, double-click **Build USB.cmd** in the project folder, pick the ISO and click **Start**. Or run this in PowerShell:
   ```powershell
   powershell -ExecutionPolicy Bypass -File build\make-usb.ps1 all $HOME\Downloads\Win11_English_x64.iso
   ```
5. Boot the new PC from the drive and pick **Windows 11 - automated setup**.

> [!TIP]
> The full walkthrough is in [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md), and on the website at [openpcsetup.com](https://openpcsetup.com/docs/getting-started.html).

## Documentation

| Guide | What's in it |
| ------------------------------------------ | ------------------------------------------------------- |
| [Getting started](docs/GETTING-STARTED.md) | Preparing the drive, first build, Secure Boot           |
| [What setup does](docs/SETUP-STEPS.md)     | All 17 steps, what each one does and why                |
| [Configuration](docs/CONFIGURATION.md)     | Every setting, the app list, RGB rules, checklist       |
| [Branding and shop settings](docs/BRANDING.md) | The Shop settings window: your name, logo, colours, software and checklist |
| [Library](docs/LIBRARY.md)                 | Offline drivers and installers, adding your own boards and apps |
| [Test tools](docs/TOOLS.md)                | What is downloaded, from where, and each tool's licence |
| [Security and privacy](SECURITY.md)        | What is stored where, and reporting vulnerabilities     |

The same guides are on the website at [openpcsetup.com](https://openpcsetup.com).

## Requirements

- **To build the drive:** macOS or Linux with `bash`, `curl`, `rsync`, `unzip` and `python3`, or Windows 10 or 11 with nothing extra. Ventoy's installer doesn't run on a Mac, so you'll need a PC for that step ([instructions](docs/GETTING-STARTED.md#on-a-mac)). `build/make-usb.ps1` uses the PowerShell and `curl.exe` that come with Windows. On Windows, Python 3 is needed only for the `universal` command and the SteamOS image. Pillow is needed only to redraw the boot menu art.
- **Target PCs:** x64 with UEFI and TPM 2.0 (Windows 11's requirements). The setup scripts run in Windows PowerShell 5.1 which is built into Windows.
- **Windows licence:** a valid licence for each PC you build. This project does not include or provide Windows or any licence key. The generic keys in the config only pick the edition Windows Setup installs.

## Third-party software

This repository contains only its own code, plus one small MIT-licensed library ([THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)). The build script downloads everything else from each publisher at build time, at pinned versions with checksums.

> [!IMPORTANT]
> Some of those tools limit commercial use. y-cruncher in particular is free for non-commercial use only, so it's off unless you opt in. Read [docs/TOOLS.md](docs/TOOLS.md) before using this in a business.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Contributions are accepted under the Developer Certificate of Origin (sign off your commits with `git commit -s`).

## Licence and trademarks

Licensed under the [Apache License, Version 2.0](LICENSE).

Open PC Setup is an independent project. It is not affiliated with or endorsed by Microsoft, Ventoy, NVIDIA, AMD, Intel or any other company named here. Windows is a trademark of Microsoft Corporation, and all other product names are trademarks of their owners, used only to describe compatibility.

> [!WARNING]
> The software is provided "as is", without warranty of any kind (see the licence). Stress tests run hardware at full load, so watch the first runs on new hardware.