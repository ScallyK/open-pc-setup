# Security and privacy

## Reporting a vulnerability:

Please report security problems privately, not in a public issue! 

Use the "Report a vulnerability" button on this repository's Security tab, which sends your report privately to the maintainers. Please include the version (`PCSetup/version.txt` on the drive) and steps to reproduce.

## What the setup drive holds:

Treat the USB drive like a sensitive customer file and keep it physically secure.

| Data                              | Where                                                                               | Notes                                                                                                           |
| --------------------------------- | ----------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- |
| Saved Wi-Fi network               | `PCSetup/config/wifi.json` on the drive, only when "Remember this PC's Wi-Fi network on the USB" is ticked | Includes the password in plain text, so it can be reused on the next build. Untick the box to delete it. Never copied to customers' PCs. |
| Build reports and build sheets    | `PCSetup/Reports/` on the drive                                                     | Customer name, order number, hardware serial numbers and test results.                                          |
| Order log                         | `PCSetup/Reports/orders.csv` on the drive                                           | One row per build.                                                                                              |
| Your licence key files (optional) | your Library                                                                        | Only if you configure `threeDMarkKeyFile`.                                                                      |
| Shop settings (optional)          | `PCSetup/shop/` on the drive, and `build/shop/` in the project                      | Your shop's details, logo and choices. No passwords or customer data.                                           |

Copy reports off the drive regularly and delete any of the old ones. If you're subject to privacy law (GDPR, CCPA, etc.) you are the controller of this data, so tell customers what you keep and why.

## What stays on a customer's PC:

- `C:\ProgramData\PCSetup\`: logs, the build report, and the setup state with secrets scrubbed. Only administrators and the account that ran setup can read it.
- Your branding in Settings > System > About, and a restore point.
- The build sheet on the desktop (only when nothing needs review).

Setup removes its scripts, the saved Wi-Fi networks (on a PC that already had Windows, only the ones joined during setup) and the clipboard contents. Untick "Forget this PC's Wi-Fi networks when setup finishes" to leave the networks and their passwords on the PC. Setup also removes the kernel drivers its test tools load (PawnIO, InpOut64, and any GPU-Z or WinRing0 leftovers). PawnIO is only kept when Fan Control is installed, since Fan Control needs it.

## Security design choices:

- **No disk is erased automatically.** The answer file has no disk configuration and the build script never partitions or formats. Blank data drives are only formatted if you tick them in the setup window.

- **Pinned downloads.** Every tool is pinned to a version and checked against a SHA-256 checksum. A boot image that fails its check, or whose checksum can't be read, is taken off the boot menu. SteamOS publishes no checksum, so it isn't checked.

- **The setup folder is locked** to SYSTEM, Administrators and the setup account from the first sign-in because it briefly holds the Windows key. On a PC that already has Windows, anything another program left in that folder is removed first.

- **The setup account signs in automatically** (blank password) only between the restarts setup needs, and is turned off at the end. Set a password or hand over with a Microsoft account sign-in as your process requires.