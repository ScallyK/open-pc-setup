# Getting started

## 1. Prepare the USB drive

Use a fast USB SSD or stick: 64 GB minimum, 256 GB or larger recommended. An NVME SDD is best. Whatever it is it should be pretty fast. The Windows ISO, test tools and optional Linux images take about 40 GB, and your Library adds whatever your drivers need.

Install [Ventoy](https://www.ventoy.net) on it once. Its installer runs on Windows or Linux. If you're building on a Mac, do this step on a PC, then plug the drive into the Mac. If you don't have a PC with Windows or Linux, see [On a Mac](#on-a-mac).

1. Download Ventoy from its official releases page and run `Ventoy2Disk`.
2. **Option > Secure Boot Support:** on. **Option > Partition Style:** GPT.
3. Check that the selected device is your USB drive, then click **Install**. This erases the drive.

Leave the main partition's name as **Ventoy**; the build script looks for it.

### On a Mac

If you don't have a PC with Windows or Linux, you can install Ventoy from its live system, which runs from a USB stick. You'll need a spare stick and any PC, including the one you're about to build. This erases both the stick and the drive you're putting Ventoy on.

On the Mac:

1. Download `ventoy-<version>-livecd.iso` from [Ventoy's releases page](https://github.com/ventoy/Ventoy/releases).
2. Plug in the spare stick and open **Disk Utility**. Choose **View > Show All Devices**, select the stick itself (not a volume under it) and click **Erase**. Set **Format** to **MS-DOS (FAT)** and **Scheme** to **GUID Partition Map**.
3. Double-click the ISO to open it, and copy its `EFI` folder to the stick. Eject the stick.

On the PC:

4. Unplug any other drives you don't want erased by mistake. Plug in the stick and your Ventoy drive, then boot from the stick in UEFI mode. If it won't start, turn off Secure Boot in the BIOS, and turn it back on when you're done.
5. In Ventoy's window, turn on **Secure Boot Support** and set **Partition Style** to **GPT**, both under **Option**. Select your Ventoy drive, check its size so you don't erase the PC's own disk, and click **Install**. If the mouse doesn't work, press **F10** for the options, then use the arrow keys and Enter.
6. Close the window and the PC restarts. Unplug both drives, then plug the Ventoy drive into the Mac.

For more help, see Ventoy's [live system page](https://www.ventoy.net/en/doc_livecd.html).

## 2. Configure

```bash
cp build/config.example.env build/config.env
```

On Windows, copy the file in File Explorer or run `Copy-Item build\config.example.env build\config.env` in PowerShell.

Edit `build/config.env`:

- `TIME_ZONE`, `LOCALE`, `INPUT_LOCALE`: your region. The setup window can change the time zone per PC.
- `EDITION_KEY`: Home or Pro. These generic keys only choose the edition.

The Shop settings window can set the region and edition too. Any value set there replaces the one here.
- `DRIVE_MIN_GB` / `DRIVE_MAX_GB`: narrow these to your drive's size, as an extra guard against writing to the wrong drive.
- `LIBRARY_DIR` and `INSTALLERS_DIR`: your offline drivers and installers ([LIBRARY.md](LIBRARY.md)). Both optional.
- `LINUX_IMAGES`: extra boot entries.
- `YCRUNCHER_ACCEPT_LICENSE`: read [TOOLS.md](TOOLS.md) first.

Your shop's name, logo, colours, software and checklist are optional. Set them in the Shop settings window, or skip them and use the defaults ([BRANDING.md](BRANDING.md)). On Windows, open it with the **Shop settings...** button in Build USB.cmd.

## 3. Build the drive

Download the Windows 11 ISO from Microsoft, plug in the Ventoy drive, then:

```bash
build/make-usb.sh all ~/Downloads/Win11_English_x64.iso
```

It copies the ISO, boot menu, answer file, scripts and your folders, downloads the test tools and Linux images, then verifies the drive. After changing scripts or settings, `build/make-usb.sh scripts` is enough. `build/make-usb.sh verify` re-checks the drive, including that every winget ID in the app list still exists (set `GITHUB_TOKEN` if you run it more than about once an hour).

GPU-Z's site blocks scripted downloads, so if you want the graphics card report, download GPU-Z yourself and run `build/make-usb.sh gpuz ~/Downloads/GPU-Z.<version>.exe`.

### On Windows

The easiest way is the Build USB window. Double-click **Build USB.cmd** in the project folder, then:

1. Click **Browse...** and pick the Windows 11 ISO.
2. Check the **USB drive** line. It shows the Ventoy drive the builder found, or in red why it won't write to it. Plug in or fix the drive, then click **Check again**.
3. Untick any steps you don't need. To update a drive after changing scripts or settings, the scripts step on its own is enough, and it doesn't need the ISO. Leave the universal driver pack unticked unless you have a [Library](LIBRARY.md).
4. Click **Start** and watch the log. Each step runs in turn, and the build stops at the first one that fails, with the reason in the log. When a message says the USB drive is ready, eject it.

The window runs `build\make-usb.ps1` for each step, so it does the same work and the same drive checks as the command line.

To use the command line instead: `build\make-usb.ps1` takes the same commands as `make-usb.sh` and reads the same `build\config.env`. Open PowerShell in the project folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File build\make-usb.ps1 all $HOME\Downloads\Win11_English_x64.iso
```

The `-ExecutionPolicy Bypass` part is there because Windows blocks scripts downloaded from the internet by default. Everywhere these docs show `build/make-usb.sh <command>`, Windows users run `build\make-usb.ps1 <command>` the same way.

In `config.env`, write folders as Windows paths, for example `LIBRARY_DIR="D:\PC Library"`. The script finds the drive named Ventoy on its own. Set `VENTOY_MOUNT="E:"` only if it can't.

It needs nothing beyond what comes with Windows 10 and 11, with two exceptions: the `universal` command and the SteamOS boot image need [Python 3](https://www.python.org), and `universal` also needs [7-Zip](https://www.7-zip.org).

## 4. First build

1. Boot the PC from the USB drive (usually F8, F11 or F12 at power-on).

2. **Secure Boot, first time only on each motherboard:** a blue "Verification failed" screen appears. Choose **OK**, then **Enroll key from disk > VTOYEFI > ENROLL_THIS_KEY_IN_MOKMANAGER.cer > Continue > Yes > Reboot**.

3. The boot menu counts down 15 seconds. **Press any key**, pick **Windows 11 - automated setup**, then choose the disk to install to. Setup always asks.

4. Leave the PC alone through Windows' restarts. If it boots the USB drive again, the countdown ends by starting the Windows installed on the PC, so setup carries on (**F6** in the menu does the same by hand).

5. Windows installs, signs in, and opens the setup window. With no internet, setup first installs network drivers from the drive and joins the Wi-Fi network remembered on it, if there is one. If the window says the PC is not online, connect it in Windows with an Ethernet cable or Wi-Fi. Fill the window in and click **Start setup**. Setup won't start offline if anything you ticked has to be downloaded.

6. With **Run unattended** on, everything runs on its own, including restarts. A "Your turn" checklist appears at the end for the steps only a person can do.

7. **Finished** shows the build report. It's also saved to `PCSetup/Reports/` on the drive, with the build sheet PDF, and all logs are copied to `PCSetup/logs/<PC name>-<date>/` on the drive.

A full run takes 1.5 to 3 hours, mostly Windows updates and the stress tests. [What setup does, step by step](SETUP-STEPS.md) explains each step.

## On a PC that already has Windows

Back up the PC before you run the full setup, because it removes apps and changes settings ([what it changes](SETUP-STEPS.md#before-you-run-it-on-a-used-pc)).

Open the drive in File Explorer. The two launchers in its root both ask for administrator rights.

- **PC Setup.cmd** runs the full setup (setup window, drivers, apps, updates, restarts, stress tests). If setup already finished on that PC, it asks first and keeps the old record and report as copies. Steps that only happen during Windows setup (Chrome and Steam before the first sign-in, default user settings) are skipped. Files on the desktop, the Recycle Bin and the Wi-Fi networks already saved on the PC are kept. OneDrive and Windows' extra apps are removed, and most startup apps are turned off.

- **PC Toolbox.cmd** opens the toolbox:

  - **Left:** the PC (CPU, graphics card and driver, motherboard and BIOS, memory, storage, Windows and activation, Secure Boot, TPM, devices without a driver) and its setup record (status, PC owner, version, test results, problems).

  - **Right:** rebuild the build sheet; CPU and RAM, GPU, SSD speed and Cinebench tests; a health check; install missing drivers from the universal pack; Windows Update; run full setup; save logs to the drive; open Shop settings ([BRANDING.md](BRANDING.md)).

  Each action runs in its own background process, with progress and results at the bottom of the window. New test results replace the old ones in the record, so rebuild the sheet afterwards.

## Troubleshooting

- **Setup window doesn't appear:** check the drive is still plugged in, then run `PC Setup.cmd` on it (setup stops opening at sign-in once it has found no drive). The log is `C:\ProgramData\PCSetup\logs\setup.log`.

- **Stuck during Windows setup** (before the first sign-in): press **Shift+F10** for a Command Prompt and run `powershell -c "Get-Content C:\ProgramData\PCSetup\logs\setup.log -Tail 25"`. The last line names the step. Errors from that stage are logged as well.

- **The PC keeps booting the installer:** let the boot menu's countdown run out, or press **F6** and pick **Boot Windows installed on this PC**. Setup also puts Windows first in the firmware boot order.

- **Long waits:** a Windows Update pass can take 20 minutes or more, but each pass stops at `updatePassTimeoutMinutes`. Failed updates are reported and skipped.

- **"Internet needed" when you click Start setup:** the message lists what has to be downloaded. Connect the PC in Windows and click **Start setup** again, or untick those items. Apps that are always installed need a copy in their folder under `Library/Apps` to install offline.

- **No Wi-Fi in Windows:** before the window opens, setup tries the universal driver pack, then the drivers in the matched motherboard's Library folder. If the PC still has no Wi-Fi adapter or internet, it tries every network driver in the pack, which can take 9 minutes. If that doesn't work either, use an Ethernet cable or a phone's USB tethering.

- **An app can't get the PC's location:** setup turns off location prompts, so apps don't ask. Turn Location on in **Settings > Privacy & security > Location**. To let apps ask, turn on **Notify when apps request location** there too.

- **A test or check failed:** the report's **Problems** section says what to fix. The build sheet is kept off the desktop until nothing needs review.