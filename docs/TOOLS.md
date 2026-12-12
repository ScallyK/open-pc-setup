# Test tools and licences

The `tools` command (`build/make-usb.sh tools`, or `build\make-usb.ps1 tools` on Windows) downloads these from their publishers into `Tools/` on the drive. They run from the drive during setup and are not installed on customers' PCs. The exception is PawnIO, which stays only when Fan Control is chosen.

**This summary is not legal advice.** Licences change, so read each one yourself, especially if you build PCs for sale.

| Tool | Used for | Source | Licence (summary) | Commercial use |
|---|---|---|---|---|
| 7-Zip | Unpacking driver archives | github.com/ip7z/7zip | LGPL-2.1 with unRAR restriction | Yes |
| LibreHardwareMonitor | CPU and GPU temperatures | github.com/LibreHardwareMonitor | MPL-2.0 | Yes |
| PawnIO | Driver LibreHardwareMonitor and ZenTimings use to read sensors | github.com/namazso/PawnIO.Setup | Open source (see its repository) | Yes |
| DiskSpd | SSD speed test | github.com/microsoft/diskspd | MIT | Yes |
| ZenTimings | RAM timings check on AMD | github.com/irusanov/ZenTimings | See its repository | Check |
| FurMark 2 | GPU stress test | geeks3d.com/furmark | Freeware. Its EULA says "free for any use (private or commercial)" | Yes |
| Cinebench 2026 | CPU score | maxon.net | Maxon freeware EULA | Check the EULA |
| **y-cruncher** | CPU and RAM stress test | numberworld.org | **Free for non-commercial and academic use. Commercial use needs a licence from the author** | **No, without a licence.** Off by default (`YCRUNCHER_ACCEPT_LICENSE`). |
| GPU-Z | Graphics card report | techpowerup.com (download it yourself) | Freeware; "free for personal and commercial usage", not to be redistributed in a commercial package | Yes (not redistributed) |
| Memtest86+ | RAM test from the boot menu | memtest.org | GPL-2.0 | Yes |
| Ventoy | Boot menu | ventoy.net (install it yourself) | GPL-3.0 | Yes |

## Pinned versions

Every tool is pinned to a version and a SHA-256 checksum in `build/make-usb.sh` and `build/make-usb.ps1`, which must list the same versions. A file that doesn't match is refused. To update a tool, change its URL and checksum in both scripts, taking the checksum from the publisher's release page, not from the file you downloaded. Cinebench and y-cruncher publish none, so check a download against the MD5 the publisher's server reports (`curl -sI` shows it as `content-md5` or `etag`), then pin its SHA-256.

## Apps installed on customers' PCs

Apps come from winget, the Microsoft Store or each vendor's site, under the vendor's own terms; Open PC Setup only automates installing them. Some, such as 3DMark Advanced, OCCT, HWiNFO and AIDA64, are licensed for personal use only. If your shop runs them commercially, buy the commercial edition.

## Without y-cruncher

Without y-cruncher, setup skips the CPU and RAM stress test and says so in the report. It doesn't count as a problem, so the build sheet is still put on the desktop. Cinebench, the GPU stress test, temperatures and every other check still run. Contributions of a CPU stress backend with a licence that allows commercial use are welcome.