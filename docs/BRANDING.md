# Branding and shop settings

You don't need to set anything up. Without shop settings, setup uses the defaults described here and in [CONFIGURATION.md](CONFIGURATION.md).

## The Shop settings window

To make setup your shop's own without editing files, open **Shop settings**. It runs on Windows, from any of these:

- **Build USB.cmd** in the project folder, with the **Shop settings...** button. This edits `build/shop`, and the scripts step copies it to every drive you build.
- **PC Toolbox.cmd** on the drive. This edits the drive's own settings.
- The setup window, which has a **Shop settings...** button at the bottom. It also edits the drive's settings. The PC being set up keeps the settings it started with, and changes apply from the next PC.

In the window you can set:

- **Your shop:** name, tagline, model name, support phone, email, hours and website, the build sheet's file name, your logo, and your colours. Pick a colour scheme, or choose **Custom** and pick your own.
- **Software:** for each app, whether it's installed without asking (Always), shown ticked or unticked in the setup window (Ticked, Offered), or never installed (Hidden). You can also add any app from winget by its ID, type silent switches for each `.exe` in `Library/Apps/Extra` so it installs without clicks, and add the installers for apps that have no winget package (each listed with its download page).
- **Setup:** stress test lengths, Windows Update passes, the installer time limit, the restore point, the build sheet on the desktop, and whether Windows Update may replace drivers.
- **Windows region and edition:** time zone, language, keyboard, and Home or Pro. Blank values use `build/config.env`.
- **Checklist:** which of the "Your turn" steps setup shows at the end.

**Save** writes `shop.json` to the shop folder (`PCSetup\shop` on the drive, or `build/shop` in the project). It holds only what you changed, so later versions of this project can still improve the defaults. Your logo and the boot menu art are saved next to it. When the window runs from the drive, Save also updates the drive's boot menu art and answer file, so the change works without rebuilding the drive.

**Export** copies the saved settings to another folder, and **Import** copies them back in. Use them to move settings between drives, or to copy the settings you made on a drive back into the project's `build/shop`.

### Which copy wins

`build/make-usb.sh scripts` (or `make-usb.ps1 scripts`, or the scripts step in Build USB) copies `build/shop` to the drive when it exists. If the drive's settings were saved after the project's, the drive keeps its own and the script prints a note. Export them to `build/shop` to keep them in the project. Without a `build/shop`, the drive's settings are never touched.

### By hand, on macOS or Linux

The window needs Windows, but `shop.json` is plain JSON. Create `build/shop/shop.json` with only the values you want to change:

```json
{
  "branding": { "company": "Example Computers", "logo": "logo.png", "support": { "phone": "555-0100" }, "colors": { "accent1": "#22C55E" } },
  "settings": { "stress": { "minutes": 20 }, "checklist": { "threeDMark": false } },
  "apps": { "chrome": "offered", "steam": "hidden", "obs": "ticked" },
  "extraApps": [ { "name": "Notepad++", "winget": "Notepad++.Notepad++" } ],
  "region": { "timeZone": "GMT Standard Time", "locale": "en-GB", "inputLocale": "0809:00000809" }
}
```

- `branding` and `settings` use the same names as `branding.json` and `settings.json`.
- `apps` maps an app ID from `apps.json` to `always`, `ticked`, `offered` or `hidden`.
- `region` uses the formats of `TIME_ZONE`, `LOCALE`, `INPUT_LOCALE` and `EDITION_KEY` in `config.env`.

Put the logo in `build/shop` too, then run `python3 build/make-theme.py` to draw the boot menu art into `build/shop/theme`, and `build/make-usb.sh scripts` to copy it all to the drive.

## branding.json: the defaults

`payload/PCSetup/config/branding.json` holds the defaults that shop settings change. Every field is optional, and empty fields are left out.

```json
{
  "company": "Example Computers",
  "tagline": "Custom PCs, built locally",
  "productName": "PC Setup",
  "model": "Custom Gaming PC",
  "logo": "logo.png",
  "support": { "phone": "555-0100", "email": "help@example.com", "hours": "Mon-Fri 9am-6pm", "url": "https://example.com/support" },
  "sheetFileName": "Welcome to your new PC.pdf",
  "restorePointName": "Factory setup",
  "colors": { "background": "#0E1016", "accent1": "#3B82F6", "accent2": "#6366F1", "accent3": "#8B5CF6", "sheetAccent": "#4F46E5" }
}
```

| Field | Used for |
|---|---|
| `company` | Windows' About page (manufacturer), the build sheet header and footer |
| `tagline` | Build sheet footer |
| `productName` | Window titles ("PC Setup is running") |
| `model` | Windows' About page (model) |
| `logo` | File name of a PNG or JPG in the shop folder or `payload/PCSetup/assets/`. Used in the setup windows, the build sheet, Windows' About page (scaled to 120 x 120) and the boot menu. A wide logo on a transparent or dark background works best. |
| `support` | Windows' About page and the build sheet. The sheet adds a QR code for `url`. |
| `sheetFileName`, `restorePointName` | What the PC owner sees on their desktop and in System Restore |
| `bootMenuName` | The Windows entry's name in the drive's boot menu. Defaults to "Windows 11 Automated Setup". The Shop settings window writes it to the drive when it saves there. Otherwise, `make-usb` writes it the next time it copies the boot menu. |
| `colors` | The theme. All values are `#RRGGBB`, and anything else is ignored. Keys: `background`, `panel`, `surface`, `border`, `field`, `fieldBorder`, `text`, `textSecondary`, `muted`, `accent1`-`accent3` (the gradient), `sheetAccent` (headings on the printed sheet). |

If you change the logo or colours in `branding.json` itself, redraw the boot menu art and copy it to the drive (the Shop settings window does this for you):

```bash
python3 build/make-theme.py
build/make-usb.sh ventoy ~/Downloads/Win11_English_x64.iso
```

The other boot menu entry names are in `boot/ventoy/ventoy.json` (`menu_alias`).

Your logo and company name are your trademarks. If you publish a fork, use only branding you own.