# What setup does, step by step

Setup runs 17 steps in this order. Its progress window shows the current one.

## How a run works

Setup records each finished step on the PC, so after a restart it carries on with the next one. Until the last step, it keeps the PC and its screen from going to sleep.

If something fails, setup logs it, moves on and lists it on the Finished screen and in the report. Only step 1 can stop the run, because setup needs your answers from the setup window. Installers and Windows Update passes have time limits, so a stuck one can't hold up the build. You can change the limits in `settings.json` ([Configuration](CONFIGURATION.md)).

With **Run unattended** on, your manual steps wait until step 16. With it off, setup pauses for them at step 11.

## Before you run it on a used PC

`PC Setup.cmd` runs these steps on a PC that already has Windows. They're meant for new PCs, so back up first. Setup will:

- Forget the Wi-Fi networks joined during setup, unless you untick that in the setup window. Networks already saved on the PC are kept.
- Uninstall OneDrive and block its file sync, and remove the apps listed in step 3.
- Turn off most startup programs, change the wallpaper and rename the PC.

It keeps the files on the desktop and in the Recycle Bin.

## Before step 1

### Windows installs

**What it does:** The boot menu starts the Windows installer with an answer file, which fills in the language, region and edition. You pick the disk. Before anyone signs in, setup removes the bloat apps and OneDrive, applies the privacy and Start menu settings, and installs Chrome and Steam if their installers are in the drive's `Installers` folder.

**Why:** Doing this before the first sign-in means the desktop is already clean when it first appears. You pick the disk so that setup can't erase the wrong one.

### First sign-in

**What it does:** Copies setup from the drive to `C:\ProgramData\PCSetup`, limits that folder to administrators and the setup account, and adds a task that starts setup at every sign-in.

**Why:** The task lets setup continue after a restart. The folder is locked because it briefly holds the Windows key.

## Start

### 1. Waiting for your selections

**What it does:** Reads the hardware and opens the setup window. There you enter the PC owner's details, check the software and confirm the motherboard. The window suggests RGB apps for the parts it finds and warns about:

- RAM running below its rated speed
- Secure Boot or TPM turned off
- A graphics card running on fewer PCIe lanes than it supports
- A BIOS older than the one in the motherboard's folder

If the PC is offline, setup first installs network drivers from the drive and joins the Wi-Fi network remembered on it, if there is one.

**Why:** With every question asked up front, you can walk away afterward. Most of the warnings mean a trip to the BIOS or inside the case, which is better done before hours of installing.

### 2. Getting online

**What it does:** Unpacks the newest version of each driver from the motherboard's folder and installs the network ones. If the PC is still offline, it tries the universal driver pack. If something you ticked has to be downloaded, it waits for a connection.

**Why:** Windows often has no driver for a new board's Wi-Fi or Ethernet. Later steps need a connection for downloads and updates.

## Clean and install

### 3. Removing Windows bloat

**What it does:** Removes the preinstalled apps and OneDrive, and turns off ads, suggestions, widgets and Copilot. It also limits the diagnostic data Windows sends and applies the Start menu, taskbar and dark theme settings. The apps it removes are:

- Clipchamp, Movies & TV, Solitaire
- Copilot, Cortana
- Outlook, Mail and Calendar, People, To Do, the Microsoft 365 app
- News, Maps, Family, Feedback Hub, Quick Assist, Power Automate

To keep one, take it out of `removal.json` ([Configuration](CONFIGURATION.md)).

**Why:** On a new PC, most of this was done before the first sign-in, and running it again catches anything Windows added for the new user. On a PC that already had Windows, this is the first cleanup.

### 4. Installing core software

**What it does:** Installs Chrome, Steam, .NET, the Visual C++ runtimes and DirectX, then the main apps you left ticked, such as Discord and Malwarebytes. Each app installs from the drive if it has a copy there, otherwise from winget.

**Why:** Many games and tools need the runtimes, so they go in before step 7. Copies on the drive work offline and stay at the version you chose, so setup tries them first.

### 5. Installing motherboard drivers

**What it does:** Installs every driver unpacked in step 2, plus the newest chipset package on the drive. If a device still has no driver, or the board has no folder, it tries the universal driver pack.

**Why:** Most drivers are installed through Windows' own driver tool, which adds the driver without the maker's extra software. The chipset package is separate because the copy in a board's folder is often old or missing.

### 6. Installing GPU driver

**What it does:** Installs the newest NVIDIA, AMD or Intel driver on the drive. GTX 900 and 10 series cards get the older NVIDIA driver they need. If the driver doesn't install, it goes on your checklist.

**Why:** The full driver has to be in before setup can set the monitor's best mode in step 9 or test the card in step 15.

### 7. Installing games, tools and RGB

**What it does:** Installs the launchers, monitoring tools and RGB apps you ticked, plus Ryzen Master, Intel XTU or Samsung Magician if you chose them. Apps that need clicks go on your checklist.

**Why:** These come after the drivers, so RGB and tuning apps can find the hardware they control.

### 8. Removing reinstalled apps

**What it does:** Runs step 3 again.

**Why:** Windows can bring removed apps back while setup is working.

### 9. Applying your settings

**What it does:**

- Sets the dark theme and wallpaper, and the main monitor's highest resolution and refresh rate
- Sorts the Start menu into folders, clears the desktop and empties the Recycle Bin (on a new PC only)
- Turns off startup programs, except security, Realtek audio, and any RGB apps, Fan Control, Riot Vanguard or EA app you chose
- Formats blank extra drives you ticked in the setup window, after checking again that they're blank
- Sets the best performance power mode, names the PC and activates Windows if you entered a key

**Why:** Installers leave shortcuts and startup programs behind, so this waits until the apps are in. It comes before the updates because the new PC name needs a restart, and step 13 provides one.

## Update

### 10. Installing Windows updates

**What it does:** Searches, downloads and installs until Windows Update has nothing left to offer, or until it reaches the pass or time limit. An update that fails is reported and skipped.

**Why:** Some updates only appear once others are installed, so one pass isn't enough. The limits keep a stuck update from stalling the build.

### 11. Waiting for your manual steps

**What it does:** With **Run unattended** off, setup pauses and shows the "Your turn" checklist. With it on, this step is skipped and the checklist comes at step 16.

**Why:** Some jobs need a person, such as starting the Malwarebytes trial or clicking through an installer. If you're at the bench, you can do them now.

### 12. Finishing Windows updates

**What it does:** Checks Windows Update again.

**Why:** Updates can become available while setup waits for you at step 11.

### 13. Restarting

**What it does:** Restarts the PC. Setup puts Windows first in the boot order and turns on automatic sign-in.

**Why:** Updates, drivers and the new PC name need a restart to finish. The boot order keeps the PC from starting the drive's installer again. Automatic sign-in uses a blank password, so if the account has one, sign in yourself and setup carries on.

### 14. Checking for more updates

**What it does:** Checks Windows Update again. If an update needs another restart, setup restarts and repeats this step, up to four times.

**Why:** Some updates are only offered after the restart.

## Prove it

### 15. Stress testing CPU and memory

**What it does:** Runs these in order, if you left the stress test ticked:

1. Cinebench for a CPU score, and DiskSpd for SSD speed
2. y-cruncher, which loads the CPU and RAM (10 minutes by default)
3. FurMark, which loads the graphics card (5 minutes by default)

A test fails if it crashes, Windows logs a hardware error, y-cruncher finds a wrong result, the CPU slows down under load or the graphics driver stops responding. High temperatures get a warning.

**Why:** A bad cooler mount, unstable RAM or a weak power supply shows up under full load, and it's better to find it at the bench. The scores come first, while the PC is cool. If the PC crashes mid-test, setup records a failure after the restart and doesn't run the test again.

y-cruncher is off unless you opt in, because its license is for non-commercial use ([Test tools](TOOLS.md)). Without it, the report says the CPU test didn't run.

### 16. Waiting for your manual steps

**What it does:** This is the same step as step 11, with the same "Your turn" checklist. Each run stops for it once: here with **Run unattended** on, or at step 11 with it off.

**Why:** Waiting until everything else has run means you only have to come back once.

### 17. Final cleanup

**What it does:**

- Removes bloat apps one last time, clears the desktop (on a new PC only) and checks the monitor's mode again
- Forgets saved Wi-Fi networks (unless you unticked that in the setup window), turns off automatic sign-in, removes the test tools' drivers and turns sleep back on
- Stops Windows Update from replacing your drivers, and adds your support details to Windows' About page
- Looks for missing apps and drivers, unhealthy or used SSDs, a fake graphics card, Resizable BAR turned off and a monitor plugged into the motherboard
- Creates a restore point
- Makes the build sheet and report, and copies them and the logs to the drive
- Shows the Finished screen, then removes setup's own scripts

**Why:** The PC should leave without your Wi-Fi password or setup's scripts on it. The test drivers are removed because they have deep access to Windows. The restore point gives the owner a working state to go back to.

The build sheet goes on the desktop only if nothing needs review. Otherwise `SETUP NEEDS REVIEW.txt` goes there instead, so a PC with a problem isn't handed over by mistake.