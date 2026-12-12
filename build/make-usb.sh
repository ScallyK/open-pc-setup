#!/usr/bin/env bash
# Open PC Setup: prepares a Ventoy USB drive from macOS or Linux.
#
# Install Ventoy on the drive first (https://www.ventoy.net, see docs/GETTING-STARTED.md).
# Then copy build/config.example.env to build/config.env, edit it, and run one of these commands:
#
#   build/make-usb.sh all <windows.iso>     everything below, then verify (a new drive)
#   build/make-usb.sh ventoy <windows.iso>  Windows ISO, boot menu, answer file
#   build/make-usb.sh scripts               setup scripts and your Installers folder
#   build/make-usb.sh library               your Library folder (board drivers, offline installers; resumable)
#   build/make-usb.sh universal             builds INSTALLERS_DIR/Universal from your Library (needs 7-Zip)
#   build/make-usb.sh tools                 test tools from their publishers (pinned versions and checksums)
#   build/make-usb.sh gpuz <GPU-Z.exe>      a GPU-Z you downloaded by hand (its site blocks scripted downloads)
#   build/make-usb.sh linux                 the extra boot images listed in LINUX_IMAGES
#   build/make-usb.sh verify                checks the drive matches this project and your folders
#   build/make-usb.sh check-updates         compares your staged installers with the vendors' latest
#
# The script never partitions or formats anything. It only writes to a mounted Ventoy data partition on an external drive that passes the checks in check_ventoy.

# Stop on the first failing command, on unset variables, and on a failure anywhere inside a pipeline.
set -euo pipefail

# The project folder (one level above build/), so the script works from any current folder.
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Darwin on macOS, Linux on Linux. A few tools (stat, disk info) take different options on each.
OPERATING_SYSTEM="$(uname -s)"

# Sent with every download, so publishers can see what is downloading their files.
DOWNLOAD_USER_AGENT="open-pc-setup (+https://github.com/; build script)"

# Your settings live in build/config.env. Without it, the example settings are used so the script still runs.
CONFIG_FILE="$PROJECT_ROOT/build/config.env"

if [ -f "$CONFIG_FILE" ]; then

  # shellcheck source=/dev/null
  . "$CONFIG_FILE"

else

  echo "note: build/config.env not found, using build/config.example.env (copy it and edit for your shop)"

  # shellcheck source=build/config.example.env
  . "$PROJECT_ROOT/build/config.example.env"

fi

# Defaults for every setting, used when config.env leaves one out.
# Empty folders mean "skip this part".
LIBRARY_DIR="${LIBRARY_DIR:-}"
INSTALLERS_DIR="${INSTALLERS_DIR:-}"
VENTOY_MOUNT="${VENTOY_MOUNT:-}"

# The size range a target drive must be in, as a guard against writing to the wrong drive.
DRIVE_MIN_GB="${DRIVE_MIN_GB:-16}"
DRIVE_MAX_GB="${DRIVE_MAX_GB:-4096}"

# Values filled into the Windows answer file.
TIME_ZONE="${TIME_ZONE:-UTC}"
LOCALE="${LOCALE:-en-US}"
INPUT_LOCALE="${INPUT_LOCALE:-0409:00000409}"
EDITION_KEY="${EDITION_KEY:-YTMG3-N6DKC-DKB77-7M9GH-8HVX7}"

# Which extra boot images the linux command downloads.
LINUX_IMAGES="${LINUX_IMAGES:-memtest}"

# y-cruncher is only downloaded when you confirm its licence allows your use.
YCRUNCHER_ACCEPT_LICENSE="${YCRUNCHER_ACCEPT_LICENSE:-no}"


# Portable helpers (macOS and Linux)

# Prints when a file was last changed. macOS and Linux stat take different options for this.
file_modified_seconds() {

  if [ "$OPERATING_SYSTEM" = Darwin ]; then
    stat -f %m "$1"

  else
    stat -c %Y "$1"

  fi

}


# Prints a file's size in bytes. macOS and Linux stat take different options for this.
file_size_in_bytes() {

  if [ "$OPERATING_SYSTEM" = Darwin ]; then
    stat -f %z "$1"

  else
    stat -c %s "$1"

  fi

}


# Prints a file's SHA-256 checksum. Linux has sha256sum, and macOS has shasum.
sha256_of_file() {

  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1

  else
    shasum -a 256 "$1" | cut -d' ' -f1
    
  fi

}


# Stops the script with a message saying why it refused to continue.
die() {

  echo "REFUSED: $*"
  exit 1

}


# Says where the script stopped when a command fails unexpectedly. Without this, "set -e" would end the script with no message of its own.
report_unexpected_failure() {

  local exit_code="$1" failed_command="$2" line_number="$3"

  # A failure inside a subshell is often expected and handled by the code that started it, so only the main script reports one.
  if [ "$BASH_SUBSHELL" != 0 ]; then
    return 0
  fi

  # While "set +e" is on (check-updates uses it), failures are allowed and the script carries on.
  case "$-" in

    *e*)
      ;;

    *)
      return 0
      ;;

  esac

  # A function that returns a failure on purpose has already printed why.
  case "$failed_command" in

    return*)
      return 0
      ;;

  esac

  {
    echo
    echo "STOPPED: the '${requested_command:-}' step did not finish, because a command failed. Any message just above is from that command."
    echo "  Command: ${failed_command%%$'\n'*}"
    echo "  Exit code: $exit_code, at line $line_number of make-usb.sh"
    echo "  What to do: check that the drive is still plugged in and is not full, and that this computer is online. Then run the step again, which is safe."
  } >&2

}

set -o errtrace
trap 'report_unexpected_failure "$?" "$BASH_COMMAND" "$LINENO"' ERR


# Says what a curl exit code means, for error messages.
curl_problem() {

  local meaning

  case "$1" in

    6) meaning="the website's address could not be found. Check the internet connection" ;;
    7) meaning="the website could not be reached. Check the internet connection, and whether a firewall is blocking it" ;;
    18 | 56) meaning="the connection was cut off partway" ;;
    22) meaning="the website refused the download, or the file is no longer there" ;;
    23) meaning="the file could not be saved. The drive may be full, unplugged or write-protected" ;;
    28) meaning="the connection timed out" ;;
    33) meaning="the website cannot carry on a part-finished download. Delete the .part or .download file on the drive first" ;;
    35) meaning="the secure connection failed. Check this computer's date and time" ;;
    60) meaning="the website's security certificate was not trusted. Check this computer's date and time" ;;
    *) meaning="curl gives no plain reason for this one" ;;

  esac

  echo "$meaning (curl exit code $1)"

}


# Stops before the drive is touched when a command needs programs that are not installed, naming each one and how to install it.
# Without this check, the first missing program would stop the script partway through a step and leave the drive half updated.
check_tools() {

  local missing_tools=()
  local package_names=()
  local tool_name

  for tool_name in "$@"; do

    local tool_is_missing=0

    if ! command -v "$tool_name" >/dev/null 2>&1; then
      tool_is_missing=1
    fi

    # macOS always has /usr/bin/python3, but it only works once the Command Line Tools are installed (running it before that opens an install dialog).
    if [ "$tool_name" = python3 ] && [ "$OPERATING_SYSTEM" = Darwin ] && [ "$(command -v python3)" = /usr/bin/python3 ] && ! xcode-select -p >/dev/null 2>&1; then
      tool_is_missing=1
    fi

    if [ "$tool_is_missing" = 0 ]; then
      continue
    fi

    missing_tools+=("$tool_name")

    # bunzip2 is installed by the package named bzip2. Every other program here has a package of the same name.
    if [ "$tool_name" = bunzip2 ]; then
      package_names+=(bzip2)
    else
      package_names+=("$tool_name")
    fi

  done

  if [ "${#missing_tools[@]}" = 0 ]; then
    return 0
  fi

  echo "REFUSED: this command needs ${missing_tools[*]}, and the drive was not changed. Install the missing programs, then run it again:"
  echo "  macOS:            brew install ${package_names[*]}"

  # On macOS, Apple's Command Line Tools are the other way to get python3.
  case " ${missing_tools[*]} " in

    *" python3 "*)
      echo "                    (or get python3 with Apple's Command Line Tools: xcode-select --install)"
      ;;

  esac

  echo "  Debian or Ubuntu: sudo apt install ${package_names[*]}"
  echo "  Fedora:           sudo dnf install ${package_names[*]}"
  exit 1

}


# Prints where the Ventoy data partition is mounted, or fails when no candidate folder exists.
# VENTOY_MOUNT from config.env is tried first, then the usual mount points on macOS and Linux.
find_ventoy() {

  local candidate_folder

  for candidate_folder in "$VENTOY_MOUNT" /Volumes/Ventoy "/media/${USER:-}/Ventoy" "/run/media/${USER:-}/Ventoy"; do

    if [ -n "$candidate_folder" ] && [ -d "$candidate_folder" ]; then
      echo "$candidate_folder"
      return 0
    fi

  done

  return 1

}

# Found once at start-up. Empty when no drive is mounted, and check_ventoy then refuses to continue.
VENTOY_DATA_FOLDER="$(find_ventoy || true)"


# The target must be a mounted Ventoy data partition on an external drive (with Ventoy's VTOYEFI partition), within DRIVE_MIN_GB..DRIVE_MAX_GB, and not the drive holding your Library or this project.
check_ventoy() {

  if [ -z "$VENTOY_DATA_FOLDER" ]; then
    die "no Ventoy drive found. This looks for a drive named Ventoy, the name Ventoy gives a drive when you install it. Plug the drive in, and if it is new, install Ventoy on it first (https://www.ventoy.net). If you renamed the drive, set VENTOY_MOUNT in build/config.env to the folder it is mounted at."
  fi

  local partition_device disk_device disk_size_bytes partition_list

  if [ "$OPERATING_SYSTEM" = Darwin ]; then

    # On macOS the partition is like /dev/disk4s1, and its whole disk is /dev/disk4.
    partition_device=$(df "$VENTOY_DATA_FOLDER" | awk 'NR==2{print $1}')
    disk_device=${partition_device%s*}

    local disk_info
    disk_info="$(diskutil info "$disk_device")"

    if ! grep -qE 'Device Location: +External' <<<"$disk_info"; then
      die "$disk_device is not an external drive. It looks like a drive inside this computer. Nothing was changed. Plug the Ventoy drive in by USB, and check VENTOY_MOUNT in build/config.env if you set it."
    fi

    disk_size_bytes=$(sed -nE 's/.*Disk Size:.*\(([0-9]+) Bytes\).*/\1/p' <<<"$disk_info")
    partition_list="$(diskutil list "$disk_device")"

  else

    # On Linux, lsblk names the whole disk that holds the partition.
    partition_device=$(findmnt -n -o SOURCE --target "$VENTOY_DATA_FOLDER")
    disk_device="/dev/$(lsblk -no PKNAME "$partition_device" | head -1)"

    # A USB drive is either hot-pluggable or connected over USB. One of the two must be true.
    local is_hot_pluggable connection_type
    is_hot_pluggable="$(lsblk -dno HOTPLUG "$disk_device" | tr -d ' ')"
    connection_type="$(lsblk -dno TRAN "$disk_device" | tr -d ' ')"

    if [ "$is_hot_pluggable" != 1 ] && [ "$connection_type" != usb ]; then
      die "$disk_device is not an external drive. It looks like a drive inside this computer. Nothing was changed. Plug the Ventoy drive in by USB, and check VENTOY_MOUNT in build/config.env if you set it."
    fi

    if [ "$(findmnt -n -o SOURCE /)" = "$partition_device" ]; then
      die "$disk_device holds this computer's system. Nothing was changed. Check VENTOY_MOUNT in build/config.env, and use a separate USB drive."
    fi

    disk_size_bytes=$(lsblk -bdno SIZE "$disk_device" | tr -d ' ')
    partition_list="$(lsblk -no LABEL "$disk_device")"

  fi

  # Ventoy always creates a small partition named VTOYEFI. Without it, this is not a Ventoy drive.
  if ! grep -q VTOYEFI <<<"$partition_list"; then
    die "$disk_device has no VTOYEFI partition, so Ventoy is not installed on it, or the install did not finish. Nothing was changed. Install Ventoy on the drive (https://www.ventoy.net). That erases it, so copy anything you need off it first."
  fi

  if ! (( disk_size_bytes >= DRIVE_MIN_GB * 1000000000 && disk_size_bytes <= DRIVE_MAX_GB * 1000000000 )); then
    die "$disk_device is $((disk_size_bytes / 1000000000)) GB, outside DRIVE_MIN_GB..DRIVE_MAX_GB ($DRIVE_MIN_GB to $DRIVE_MAX_GB GB). Nothing was changed. The limits stop the wrong drive being written to. If this is the right drive, change them in build/config.env."
  fi

  # Never write to the drive this project or your Library is stored on.
  case "$PROJECT_ROOT/" in

    "$VENTOY_DATA_FOLDER"/*)
      die "this project is on the target drive ($VENTOY_DATA_FOLDER), and copying a drive onto itself could damage the project. Nothing was changed. Move the project ($PROJECT_ROOT) to this computer and run it from there."
      ;;

  esac

  if [ -n "$LIBRARY_DIR" ]; then

    case "$LIBRARY_DIR/" in

      "$VENTOY_DATA_FOLDER"/*)
        die "LIBRARY_DIR is on the target drive ($VENTOY_DATA_FOLDER), and copying a drive onto itself could damage your Library. Nothing was changed. Set LIBRARY_DIR in build/config.env to your master Library on this computer or another drive. It is now $LIBRARY_DIR."
        ;;

    esac

  fi

  echo "Ventoy drive: $disk_device ($((disk_size_bytes / 1000000000)) GB) mounted at $VENTOY_DATA_FOLDER"

}


# macOS leaves ._ metadata files on non-Mac drives. They confuse Windows driver scans and Ventoy menus, so they are removed after every copy.
remove_mac_metadata_files() {

  if command -v dot_clean >/dev/null 2>&1; then
    dot_clean -m "$VENTOY_DATA_FOLDER" 2>/dev/null || true
  fi

  find "$VENTOY_DATA_FOLDER" -name '._*' -type f -delete 2>/dev/null || true

}


# Fills the answer file template from config.env and writes it to the path given as the first argument.
# Values are validated so they can't break the XML.
render_answer_file() {

  python3 -I - "$PROJECT_ROOT/boot/autounattend.template.xml" "$1" "$TIME_ZONE" "$LOCALE" "$INPUT_LOCALE" "$EDITION_KEY" "$VENTOY_DATA_FOLDER/PCSetup/shop/shop.json" <<'PY'
import json, os, re, sys, xml.dom.minidom

# The arguments come from the shell function above, in this order.
template_path, answer_file_path, time_zone, locale_name, input_locale, edition_key, shop_settings_path = sys.argv[1:8]

# The region and edition the shop set in the drive's shop.json ("region") replace config.env's. Blank values keep config.env's.
if os.path.isfile(shop_settings_path):

    try:
        shop_region = json.load(open(shop_settings_path, encoding='utf-8-sig')).get('region') or {}

    except ValueError as read_problem:
        sys.exit(f"the drive's shop.json could not be read: {read_problem}. The answer file was not written, because it might have lost the region set there. Open Shop settings on the drive and save again, or delete PCSetup/shop/shop.json to go back to the defaults")

    time_zone = shop_region.get('timeZone') or time_zone
    locale_name = shop_region.get('locale') or locale_name
    input_locale = shop_region.get('inputLocale') or input_locale
    edition_key = shop_region.get('editionKey') or edition_key

# Each placeholder, its value, and the pattern the value must match. The patterns only allow characters that are safe inside XML.
placeholder_checks = {
    'TIME_ZONE': (time_zone, r'[A-Za-z0-9 ().+\-]{2,64}'),
    'LOCALE': (locale_name, r'[a-z]{2,3}-[A-Za-z]{2,4}(-[A-Za-z]+)?'),
    'INPUT_LOCALE': (input_locale, r'[0-9A-Fa-f]{4}:[0-9A-Fa-f]{8}(;[0-9A-Fa-f]{4}:[0-9A-Fa-f]{8})*'),
    'EDITION_KEY': (edition_key, r'[A-Z0-9]{5}(-[A-Z0-9]{5}){4}'),
}

answer_file_text = open(template_path, encoding='utf-8').read()

for placeholder_name, (placeholder_value, allowed_pattern) in placeholder_checks.items():

    if not re.fullmatch(allowed_pattern, placeholder_value):
        sys.exit(f'config.env or shop.json: {placeholder_name}={placeholder_value!r} is not valid. Nothing was written to the answer file. Correct it in Shop settings (Windows region and edition) or in build/config.env. build/config.example.env shows what each value should look like')

    answer_file_text = answer_file_text.replace('{{' + placeholder_name + '}}', placeholder_value)

# Any placeholder still left was not filled in, so the template and this script don't match.
if '{{' in answer_file_text:
    sys.exit('the answer file template (boot/autounattend.template.xml) has an unknown placeholder. The template and this script do not match. Download the project again, or undo any change made to the template')

# Parsing fails (and stops the script) if the finished file is not valid XML.
xml.dom.minidom.parseString(answer_file_text)

open(answer_file_path, 'w', encoding='utf-8').write(answer_file_text)
PY

}


# Copies the shop's own boot menu art (drawn by the Shop settings window or make-theme.py into PCSetup/shop/theme) over the default theme on the drive.
copy_shop_boot_art() {

  if [ -d "$VENTOY_DATA_FOLDER/PCSetup/shop/theme" ]; then
    rsync -rt --exclude '._*' --exclude '.DS_Store' "$VENTOY_DATA_FOLDER/PCSetup/shop/theme"/ "$VENTOY_DATA_FOLDER/ventoy/theme"/
  fi

  set_boot_menu_name

}


# Names the Windows entry in the drive's boot menu: the shop's "bootMenuName" from the drive's shop.json, or branding.json's default ("Windows 11 Automated Setup").
# payload/PCSetup/lib/Shop.ps1 (Set-WindowsMenuName) and build/make-usb.ps1 do the same; keep the three in step.
set_boot_menu_name() {

  if [ ! -f "$VENTOY_DATA_FOLDER/ventoy/ventoy.json" ]; then
    return 0
  fi

  python3 -I - "$VENTOY_DATA_FOLDER/ventoy/ventoy.json" "$PROJECT_ROOT/payload/PCSetup/config/branding.json" "$VENTOY_DATA_FOLDER/PCSetup/shop/shop.json" <<'PY'
import json, os, re, sys

boot_menu_path, branding_path, shop_settings_path = sys.argv[1:4]

boot_menu_name = json.load(open(branding_path, encoding='utf-8')).get('bootMenuName', '')

if os.path.exists(shop_settings_path):
    try:
        shop_branding = json.load(open(shop_settings_path, encoding='utf-8-sig')).get('branding') or {}
        boot_menu_name = shop_branding.get('bootMenuName') or boot_menu_name
    except ValueError as read_error:
        print('shop.json could not be read, so the boot menu keeps its default name:', read_error)

safe_name = re.sub(r'["\\]', '', str(boot_menu_name)).strip()

if safe_name:
    boot_menu_text = open(boot_menu_path, encoding='utf-8').read()
    windows_entry_pattern = r'("image"\s*:\s*"/ISO/1-Windows11\.iso"\s*,\s*"alias"\s*:\s*")[^"]*(")'
    boot_menu_text = re.sub(windows_entry_pattern, lambda entry_match: entry_match.group(1) + safe_name + entry_match.group(2), boot_menu_text)
    open(boot_menu_path, 'w', encoding='utf-8').write(boot_menu_text)
PY

}


# Copies the project's shop settings (build/shop) to the drive. The drive keeps its own when they are newer, so changes made in the Shop settings window on the drive are not lost.
copy_shop_settings() {

  local project_shop_settings="$PROJECT_ROOT/build/shop/shop.json"
  local drive_shop_settings="$VENTOY_DATA_FOLDER/PCSetup/shop/shop.json"

  if [ ! -f "$project_shop_settings" ]; then
    return 0
  fi

  if [ -f "$drive_shop_settings" ] && [ "$(file_modified_seconds "$drive_shop_settings")" -gt "$(( $(file_modified_seconds "$project_shop_settings") + 2 ))" ]; then
    echo "the shop settings on the drive are newer than build/shop, so they were kept (use Export in the Shop settings window to copy them back)"
    return 0
  fi

  rsync -rt --exclude '._*' --exclude '.DS_Store' "$PROJECT_ROOT/build/shop"/ "$VENTOY_DATA_FOLDER/PCSetup/shop"/

}


# Copies the Windows ISO and the boot menu to the drive, and writes the answer file.
cmd_ventoy() {

  local windows_iso="${1:-}"

  if [ ! -f "$windows_iso" ]; then
    echo "usage: make-usb.sh ventoy <windows.iso>"
    exit 1
  fi

  check_ventoy

  mkdir -p "$VENTOY_DATA_FOLDER/ISO" "$VENTOY_DATA_FOLDER/ventoy"

  # The ISO is only copied when it is missing or a different size, because copying takes several minutes.
  # It is copied to a .part file first, so an interrupted copy never looks finished.
  local iso_on_drive="$VENTOY_DATA_FOLDER/ISO/1-Windows11.iso"

  if [ ! -s "$iso_on_drive" ] || [ "$(file_size_in_bytes "$windows_iso")" != "$(file_size_in_bytes "$iso_on_drive")" ]; then
    echo "copying Windows ISO"
    cp "$windows_iso" "$iso_on_drive.part" && mv "$iso_on_drive.part" "$iso_on_drive"
  fi

  rsync -rt --exclude '._*' --exclude '.DS_Store' "$PROJECT_ROOT/boot/ventoy"/ "$VENTOY_DATA_FOLDER/ventoy"/

  copy_shop_boot_art

  render_answer_file "$VENTOY_DATA_FOLDER/ventoy/autounattend.xml"

  remove_mac_metadata_files

  echo "boot menu and answer file ready"

}


# Copies the setup scripts, the drive-root launchers and your Installers folder to the drive.
cmd_scripts() {

  check_ventoy

  # Saved Wi-Fi passwords (config/wifi.json) stay on this computer and are never copied.
  rsync -rt --exclude 'config/wifi.json' --exclude '._*' --exclude '.DS_Store' "$PROJECT_ROOT/payload/PCSetup"/ "$VENTOY_DATA_FOLDER/PCSetup"/

  # The shop's settings, logo and boot art live in PCSetup/shop, which the project never ships, so the copy above leaves them alone.
  copy_shop_settings

  # "PC Setup.cmd" and "PC Toolbox.cmd" in the drive's root, for opening the drive in Windows.
  rsync -rt --exclude '._*' --exclude '.DS_Store' "$PROJECT_ROOT/payload/root"/ "$VENTOY_DATA_FOLDER"/

  if [ -n "$INSTALLERS_DIR" ]; then

    if [ ! -d "$INSTALLERS_DIR" ]; then
      die "INSTALLERS_DIR ($INSTALLERS_DIR) does not exist. If it is on another drive, plug that drive in. Otherwise correct INSTALLERS_DIR in build/config.env, or leave it empty if you have no Installers folder."
    fi

    rsync -rt --exclude '._*' --exclude '.DS_Store' "$INSTALLERS_DIR"/ "$VENTOY_DATA_FOLDER/Installers"/

  fi

  # Every build report names the version that set the PC up.
  local setup_version
  setup_version=$(git -C "$PROJECT_ROOT" describe --tags --always --dirty 2>/dev/null || echo unversioned)

  echo "$setup_version ($(date '+%Y-%m-%d'))" > "$VENTOY_DATA_FOLDER/PCSetup/version.txt"

  # Boot menu config and theme too, so menu fixes reach the drive with the scripts.
  # Skipped when the ventoy command has never been run on this drive.
  if [ -d "$VENTOY_DATA_FOLDER/ventoy" ]; then
    rsync -rt --exclude '._*' --exclude '.DS_Store' "$PROJECT_ROOT/boot/ventoy"/ "$VENTOY_DATA_FOLDER/ventoy"/
    copy_shop_boot_art
    render_answer_file "$VENTOY_DATA_FOLDER/ventoy/autounattend.xml"
  fi

  remove_mac_metadata_files

  echo "scripts copied, version $setup_version"

}


# Universal driver pack: the newest network, Bluetooth and Intel platform drivers from every board's packages, for boards that have no Library folder of their own.
# Rebuild it after adding boards, then run 'scripts'.
cmd_universal() {

  if [ -z "$LIBRARY_DIR" ] || [ ! -d "$LIBRARY_DIR" ]; then
    die "LIBRARY_DIR must point at your Library folder, which the driver pack is built from. It is now '$LIBRARY_DIR'. Set it in build/config.env, and plug the drive in if the Library is on one."
  fi

  if [ -z "$INSTALLERS_DIR" ]; then
    die "INSTALLERS_DIR must be set in build/config.env, because the driver pack is written to INSTALLERS_DIR/Universal. Set it to a folder on this computer, then run this again."
  fi

  # Driver packages are read from the Library, plus the extra board packages in Installers/Boards when there are any.
  local driver_source_folders=("$LIBRARY_DIR")

  if [ -d "$INSTALLERS_DIR/Boards" ]; then
    driver_source_folders+=("$INSTALLERS_DIR/Boards")
  fi

  python3 -I "$PROJECT_ROOT/build/gen-universal.py" "$INSTALLERS_DIR/Universal" "${driver_source_folders[@]}"

}


# Copies your Library folder (board drivers and offline installers) to the drive.
# --partial keeps half-copied files, so an interrupted copy resumes where it stopped.
# The drive folder for the Library: settings.json "libraryFolder", or "Library" when it is not set.
library_folder_name() {

  python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get("libraryFolder") or "Library")' "$PROJECT_ROOT/payload/PCSetup/config/settings.json"

}

cmd_library() {

  check_ventoy

  if [ -z "$LIBRARY_DIR" ]; then
    echo "LIBRARY_DIR is empty in config.env, so there is nothing to copy (that's fine if you don't keep offline drivers)"
    return 0
  fi

  if [ ! -d "$LIBRARY_DIR" ]; then
    die "LIBRARY_DIR ($LIBRARY_DIR) does not exist. If it is on another drive, plug that drive in. Otherwise correct LIBRARY_DIR in build/config.env, or leave it empty if you have no Library."
  fi

  mkdir -p "$VENTOY_DATA_FOLDER/$(library_folder_name)"

  rsync -rt --partial --exclude '._*' --exclude '.DS_Store' --exclude '.Spotlight-V100' --exclude '.Trashes' --exclude '.fseventsd' --exclude 'System Volume Information' "$LIBRARY_DIR"/ "$VENTOY_DATA_FOLDER/$(library_folder_name)"/

  remove_mac_metadata_files

  echo "library copied"

}


# Downloads a file straight to the drive. Downloads resume if interrupted.
# A file that is already there is kept, and the download goes to a .part file until it finishes.
fetch() {

  local download_url="$1" output_path="$2"

  # An image that could not be checked last time is put back, so it is checked again instead of downloaded again.
  if [ -s "$output_path.unverified" ]; then
    mv -f "$output_path.unverified" "$output_path"
  fi

  if [ -s "$output_path" ]; then
    echo "have $(basename "$output_path")"
    return 0
  fi

  echo "downloading $(basename "$output_path")"

  local curl_exit_code=0
  curl -fL --retry 5 -C - -A "$DOWNLOAD_USER_AGENT" -o "$output_path.part" "$download_url" || curl_exit_code=$?

  if [ "$curl_exit_code" != 0 ]; then
    echo "download of $(basename "$output_path") failed: $(curl_problem "$curl_exit_code"). Run this again to carry on from where it stopped. Address: $download_url"
    return 1
  fi

  mv "$output_path.part" "$output_path"

}


# Checks a downloaded image against its published checksum.
# An image that fails is renamed to .bad, so Ventoy no longer lists it. One whose checksum cannot be read is renamed to .unverified until it can.
check_sum() {

  local image_path="$1" expected_sha256="$2" image_name
  image_name=$(basename "$1")

  if [ -z "$expected_sha256" ]; then
    mv -f "$image_path" "$image_path.unverified"
    echo "$image_name NOT CHECKED: its published checksum could not be read. Renamed to $image_name.unverified; run this again to check it"
    return 1
  fi

  if [ "$(sha256_of_file "$image_path")" = "$expected_sha256" ]; then
    echo "$image_name checksum ok"
    return 0
  fi

  local actual_sha256
  actual_sha256=$(sha256_of_file "$image_path")

  mv -f "$image_path" "$image_path.bad"
  echo "$image_name CHECKSUM FAILED: the download is damaged, or is not the file its publisher released. Renamed to $image_name.bad so it is not on the boot menu. Delete it and run this again. Expected $expected_sha256, got $actual_sha256"
  return 1

}


# Memtest86+ (GPL, free RAM tester). Version and checksum pinned from memtest.org/download/<v>/sha256sum.txt.
MEMTEST_VERSION=9.00
MEMTEST_SHA256=55d378c0d7d2e1a99edb6a1ff4bd5c78c179801b1f7cfe5893786c397bc19702

# Downloads Memtest86+, checks it, and unpacks its ISO onto the drive.
# The installed version is recorded in ventoy/memtest-version.txt, so a new pinned version replaces the old one.
install_memtest() {

  local iso_folder="$VENTOY_DATA_FOLDER/ISO" memtest_zip="$VENTOY_DATA_FOLDER/ISO/memtest.zip" iso_inside_zip

  if [ -s "$iso_folder/6-memtest86plus.iso" ] && [ "$(cat "$VENTOY_DATA_FOLDER/ventoy/memtest-version.txt" 2>/dev/null)" = "$MEMTEST_VERSION" ]; then
    echo "have Memtest86+ $MEMTEST_VERSION"
    return 0
  fi

  rm -f "${memtest_zip:?}"

  fetch "https://memtest.org/download/v$MEMTEST_VERSION/mt86plus_${MEMTEST_VERSION}_x86_64.iso.zip" "$memtest_zip" || return 1

  if [ "$(sha256_of_file "$memtest_zip")" != "$MEMTEST_SHA256" ]; then
    echo "MEMTEST86+ CHECKSUM FAILED, not installed. The download is damaged, or the publisher has changed the file. It was deleted. Run this again; if it keeps failing, update Open PC Setup. Expected $MEMTEST_SHA256, got $(sha256_of_file "$memtest_zip")"
    rm -f "${memtest_zip:?}"
    return 1
  fi

  iso_inside_zip=$(unzip -Z1 "$memtest_zip" | grep -iE '\.iso$' | head -1)

  if [ -z "$iso_inside_zip" ]; then
    echo "no ISO inside the Memtest86+ zip"
    rm -f "${memtest_zip:?}"
    return 1
  fi

  unzip -p "$memtest_zip" "$iso_inside_zip" > "$iso_folder/6-memtest86plus.iso.part" && mv "$iso_folder/6-memtest86plus.iso.part" "$iso_folder/6-memtest86plus.iso"

  echo "$MEMTEST_VERSION" > "$VENTOY_DATA_FOLDER/ventoy/memtest-version.txt"

  rm -f "${memtest_zip:?}"

  echo "memtest86+ $MEMTEST_VERSION checksum ok"

}


# Downloads the extra boot images named in LINUX_IMAGES. Each one is checked against its published checksum where one exists.
# The number at the start of each file name sets its place in the boot menu.
cmd_linux() {

  check_ventoy

  local iso_folder="$VENTOY_DATA_FOLDER/ISO" any_failed=0 published_sha256 image_name

  mkdir -p "$iso_folder" "$VENTOY_DATA_FOLDER/ventoy"

  for image_name in $LINUX_IMAGES; do

    case "$image_name" in

      ubuntu)

        local ubuntu_iso_name=ubuntu-26.04.1-desktop-amd64.iso

        fetch "https://releases.ubuntu.com/26.04/$ubuntu_iso_name" "$iso_folder/2-$ubuntu_iso_name"

        published_sha256=$(curl -fsL -A "$DOWNLOAD_USER_AGENT" "https://releases.ubuntu.com/26.04/SHA256SUMS" | grep -E " [*]?$ubuntu_iso_name\$" | cut -d' ' -f1 || true)

        check_sum "$iso_folder/2-$ubuntu_iso_name" "$published_sha256" || any_failed=1
        ;;

      bazzite)

        # Bazzite has two images: one for AMD or Intel graphics, and one for NVIDIA graphics.
        local bazzite_image menu_position

        for bazzite_image in bazzite-stable-amd64 bazzite-nvidia-open-stable-amd64; do

          if [ "$bazzite_image" = bazzite-stable-amd64 ]; then
            menu_position=3
          else
            menu_position=4
          fi

          fetch "https://download.bazzite.gg/$bazzite_image.iso" "$iso_folder/$menu_position-$bazzite_image.iso"

          published_sha256=$(curl -fsL -A "$DOWNLOAD_USER_AGENT" "https://download.bazzite.gg/$bazzite_image.iso-CHECKSUM" | grep -oE '[0-9a-f]{64}' | head -1 || true)

          check_sum "$iso_folder/$menu_position-$bazzite_image.iso" "$published_sha256" || any_failed=1

        done
        ;;

      steamos)

        # SteamOS comes compressed. It is unpacked to a .part file first, so an interrupted unpack never looks finished.
        if [ ! -s "$iso_folder/5-steamos-repair.img" ]; then
          fetch https://steamdeck-images.steamos.cloud/recovery/steamdeck-repair-latest.img.bz2 "$iso_folder/steamos-repair.img.bz2"
          bunzip2 -c "$iso_folder/steamos-repair.img.bz2" > "$iso_folder/5-steamos-repair.img.part" && mv "$iso_folder/5-steamos-repair.img.part" "$iso_folder/5-steamos-repair.img" && rm -f "$iso_folder/steamos-repair.img.bz2"
        else
          echo "have 5-steamos-repair.img"
        fi
        echo "5-steamos-repair.img: Valve publishes no checksum, so it was not checked"
        ;;

      memtest)
        install_memtest || any_failed=1
        ;;

      *)
        echo "unknown image in LINUX_IMAGES: $image_name (use ubuntu, bazzite, steamos, memtest)"
        any_failed=1
        ;;

    esac

  done

  remove_mac_metadata_files

  if [ "$any_failed" != 0 ]; then
    echo "SOME IMAGES FAILED and were taken off the boot menu. The lines above say which, and why. Everything else is on the drive. Run this again: it only downloads what is missing."
    exit 1
  fi

}


# Test tools, unpacked into Tools/<name>/ on the drive. They are never installed on customers' PCs (PawnIO only while testing, or for good when Fan Control is chosen).
# Versions and checksums are pinned.
#
# Arguments, in order:
#   1. the tool's name, which is also its folder name on the drive
#   2. the download URL
#   3. the SHA-256 checksum
#   4. the package type: zip (unpacked, the default), file or msi (copied as they are)
install_tool() {

  local tool_name="$1" download_url="$2" expected_sha256="$3" package_type="${4:-zip}"
  local tools_folder="$VENTOY_DATA_FOLDER/Tools" download_path

  mkdir -p "$tools_folder"

  # source.txt records which URL the installed copy came from. The same URL means this version is already installed.
  if [ "$(cat "$tools_folder/$tool_name/source.txt" 2>/dev/null)" = "$download_url" ]; then
    echo "have $tool_name"
    return 0
  fi

  download_path="$tools_folder/$tool_name.download"

  echo "downloading $tool_name"

  local curl_exit_code=0
  curl -fL --retry 5 -C - -A "$DOWNLOAD_USER_AGENT" -o "$download_path" "$download_url" || curl_exit_code=$?

  if [ "$curl_exit_code" != 0 ]; then
    echo "$tool_name DOWNLOAD FAILED: $(curl_problem "$curl_exit_code"). Address: $download_url"
    return 1
  fi

  if [ "$(sha256_of_file "$download_path")" != "$expected_sha256" ]; then
    echo "$tool_name CHECKSUM FAILED, not installed. The download is damaged, or the publisher has changed the file. It was deleted. Run this again; if it keeps failing, update Open PC Setup. Expected $expected_sha256, got $(sha256_of_file "$download_path"). Address: $download_url"
    rm -f "${download_path:?}"
    return 1
  fi

  echo "$tool_name checksum ok"

  # Replace any older version completely, so no files from it are left behind.
  rm -rf "${tools_folder:?}/${tool_name:?}"
  mkdir -p "$tools_folder/$tool_name"

  if [ "$package_type" = zip ]; then

    # Python unpacks the zip because macOS's unzip stops partway at file names with special characters, such as the ones in y-cruncher.
    # Python also checks every file against the checksum stored in the zip.
    # A failed unpack is removed and reported, so a half-unpacked tool is never recorded as installed.
    if ! python3 -I -m zipfile -e "$download_path" "$tools_folder/$tool_name"; then
      echo "$tool_name UNPACKING FAILED, not installed. Python's message above says why. The drive may be full. The part-unpacked copy was removed, so run this again."
      rm -rf "${tools_folder:?}/${tool_name:?}"
      rm -f "${download_path:?}"
      return 1
    fi

    rm -f "${download_path:?}"

  else
    # The file keeps the name from its URL, without any ?query part.
    mv "$download_path" "$tools_folder/$tool_name/$(basename "${download_url%%\?*}")"
  fi

  echo "$download_url" > "$tools_folder/$tool_name/source.txt"

}


# Installs every test tool. Returns 1 when any of them failed, after trying all of them.
install_all_tools() {

  local any_failed=0

  install_tool 7-Zip https://github.com/ip7z/7zip/releases/download/26.06/7z2606-x64.msi 6dc822569e777d9a3ecd5ffcbc22b55600af87e6c5d9810a64e8566cf5a4af9f msi || any_failed=1
  install_tool LibreHardwareMonitor https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip 086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001 || any_failed=1
  install_tool PawnIO https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe 1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032 file || any_failed=1
  install_tool DiskSpd https://github.com/microsoft/diskspd/releases/download/v2.3/DiskSpd.ZIP 18609981e8b04b4f645f1fd182ad0541615fe71722de36a9a933c54f747218a3 || any_failed=1
  install_tool ZenTimings https://github.com/irusanov/ZenTimings/releases/download/v142.713/ZenTimings_v142.713.zip c49f5a4a66a2c438d8b2bddfde5338df67ad8bed835a5f2e3ad421b21c4d76a0 || any_failed=1
  install_tool FurMark https://geeks3d.com/dl/get/842 668ee78ff358ca164c43c86df84796ab48dd34e694b5c9904cd68cb7697f412f || any_failed=1

  # Maxon and y-cruncher publish no SHA-256 checksum, so theirs were taken from downloads that matched the MD5 each publisher's server reports.
  install_tool Cinebench https://mx-app-blob-prod.maxon.net/mx-package-production/website/windows/maxon/cinebench/Cinebench2026_win_x86_64.zip 199b2f5eeb663cf94455dda02041f1a4426e80423d45b4beeda6a1a6184a6bb6 || any_failed=1

  # y-cruncher's licence allows free use for non-commercial and academic purposes only (numberworld.org/y-cruncher/license.html).
  if [ "$YCRUNCHER_ACCEPT_LICENSE" = yes ]; then
    install_tool y-cruncher "https://cdn.numberworld.org/y-cruncher-downloads/y-cruncher%20v0.8.7.9547b.zip" 3be696c1cc44907f2ea73aac35de4a5d45048255308f34ed4410a743163a4f87 || any_failed=1
  else
    echo "y-cruncher skipped (licence: non-commercial use only). The CPU stress test needs it. If your use qualifies, set YCRUNCHER_ACCEPT_LICENSE=yes."
  fi

  gpuz_check

  return $any_failed

}


# Installs the test tools, then lists how much space each one takes on the drive.
cmd_tools() {

  check_ventoy

  local any_failed=0

  install_all_tools || any_failed=1

  remove_mac_metadata_files

  du -sh "$VENTOY_DATA_FOLDER/Tools"/* 2>/dev/null || true

  if [ "$any_failed" != 0 ]; then
    echo "SOME TOOLS FAILED. The lines above say which, and why. The other tools are on the drive and work. Run this again: it only downloads what is missing."
    exit 1
  fi

}


# TechPowerUp's download page has a bot check, so GPU-Z is downloaded by hand.
# This only reports whether a copy is on the drive, and how to add one when it isn't.
gpuz_check() {

  local gpuz_program

  for gpuz_program in "$VENTOY_DATA_FOLDER/Tools/GPU-Z"/GPU-Z*.exe; do

    if [ -f "$gpuz_program" ]; then
      echo "have GPU-Z (${gpuz_program##*/})"
      return 0
    fi

  done

  echo "GPU-Z not on the drive (optional): download it from https://www.techpowerup.com/download/techpowerup-gpu-z/ and run: build/make-usb.sh gpuz <file>"

}


# Copies a GPU-Z you downloaded by hand to the drive, after checking it is really GPU-Z.
cmd_gpuz() {

  local gpuz_download="${1:-}"

  check_ventoy

  if [ ! -f "$gpuz_download" ]; then
    echo "usage: make-usb.sh gpuz <path to GPU-Z.x.y.z.exe>"
    exit 1
  fi

  case "$(basename "$gpuz_download")" in

    GPU-Z*.exe)
      ;;

    *)
      die "expected a file named GPU-Z<version>.exe (such as GPU-Z.2.71.0.exe), but got $(basename "$gpuz_download"). Download GPU-Z from https://www.techpowerup.com/download/techpowerup-gpu-z/ and keep its name."
      ;;

  esac

  # Every Windows program starts with the two letters MZ.
  if [ "$(head -c2 "$gpuz_download")" != MZ ]; then
    die "not a Windows program: $(basename "$gpuz_download"). The download may have saved a web page instead of the program. Download it again."
  fi

  # Known releases are checked against the checksum in Microsoft's winget catalog.
  local known_sha256=''

  if [ "$(basename "$gpuz_download")" = GPU-Z.2.71.0.exe ]; then
    known_sha256=a2412d6720e091f65925622561c3f274a25ecd0b9fb0f50ab3b910918f01dee9
  fi

  if [ -n "$known_sha256" ] && [ "$(sha256_of_file "$gpuz_download")" != "$known_sha256" ]; then
    die "checksum does not match the published one for $(basename "$gpuz_download"), so the file is damaged or is not the real one. It was not copied. Delete it and download it again from https://www.techpowerup.com/download/techpowerup-gpu-z/"
  fi

  if [ -n "$known_sha256" ]; then
    echo "checksum matches the published one"
  else
    echo "note: no pinned checksum for this version. Check it came from techpowerup.com"
  fi

  # Any older GPU-Z is removed first, so only one version is on the drive.
  rm -rf "${VENTOY_DATA_FOLDER:?}/Tools/GPU-Z"
  mkdir -p "$VENTOY_DATA_FOLDER/Tools/GPU-Z"
  cp "$gpuz_download" "$VENTOY_DATA_FOLDER/Tools/GPU-Z/"

  echo "GPU-Z copied: $(basename "$gpuz_download"), sha256 $(sha256_of_file "$gpuz_download")"

  remove_mac_metadata_files

}


# Every problem verify found and how to fix it, one per line, listed at the end.
VERIFY_PROBLEMS=''

add_verify_problem() {

  VERIFY_PROBLEMS="$VERIFY_PROBLEMS  - $1"$'\n'

}


# Prints how many files differ and the first ten of their names, and notes the problem when there are any.
#
# Arguments, in order:
#   1. what the files are
#   2. rsync's list of the files that differ
#   3. how to fix it
report_differences() {

  local label="$1" file_list="$2" how_to_fix="$3" file_count

  file_count=$(grep -c . <<<"$file_list" || true)

  echo "$label missing/different: $file_count"

  if [ "$file_count" = 0 ]; then
    return 0
  fi

  # rsync puts a code such as >f+++++++ before each name, which is taken off.
  head -10 <<<"$file_list" | sed -E 's/^[^ ]+ +/    /'

  if [ "$file_count" -gt 10 ]; then
    echo "    ...and $((file_count - 10)) more"
  fi

  add_verify_problem "$file_count file(s) under '$label' are missing from the drive or differ from yours. $how_to_fix"

}


# Checks that the drive matches this project and your folders, without changing anything.
# rsync -n (a dry run) lists every file that would be copied, so each list is the missing or different files.
cmd_verify() {

  check_ventoy

  local different_files

  if [ -n "$LIBRARY_DIR" ] && [ ! -d "$LIBRARY_DIR" ]; then

    echo "Library not compared: your Library folder was not found"
    add_verify_problem "Your Library ($LIBRARY_DIR) was not found, so the drive's copy could not be compared with it. The drive itself may be fine. Plug in the drive your Library is on and run verify again, or correct LIBRARY_DIR in build/config.env."

  elif [ -n "$LIBRARY_DIR" ]; then

    different_files=$(rsync -rtn --itemize-changes --exclude '._*' --exclude '.DS_Store' --exclude '.Spotlight-V100' --exclude '.Trashes' --exclude '.fseventsd' --exclude 'System Volume Information' "$LIBRARY_DIR"/ "$VENTOY_DATA_FOLDER/$(library_folder_name)"/ 2>&1 | grep -v '/$' || true)

    report_differences "Library files" "$different_files" "Run: build/make-usb.sh library"

  fi

  if [ -n "$INSTALLERS_DIR" ] && [ ! -d "$INSTALLERS_DIR" ]; then

    echo "Installers not compared: your Installers folder was not found"
    add_verify_problem "Your Installers folder ($INSTALLERS_DIR) was not found, so the drive's copy could not be compared with it. Correct INSTALLERS_DIR in build/config.env, or plug in the drive it is on."

  elif [ -n "$INSTALLERS_DIR" ]; then

    different_files=$(rsync -rtn --itemize-changes --exclude '._*' --exclude '.DS_Store' "$INSTALLERS_DIR"/ "$VENTOY_DATA_FOLDER/Installers"/ 2>&1 | grep -v '/$' || true)

    report_differences "Installers" "$different_files" "Run: build/make-usb.sh scripts"

  fi

  # version.txt, logs and reports are written on the drive itself, so they are expected to differ.
  different_files=$(rsync -rtn --itemize-changes --exclude 'config/wifi.json' --exclude '._*' --exclude '.DS_Store' "$PROJECT_ROOT/payload/PCSetup"/ "$VENTOY_DATA_FOLDER/PCSetup"/ 2>&1 | grep -v '/$' | grep -vE 'version.txt|logs/|Reports/' || true)

  report_differences "PCSetup files" "$different_files" "Run: build/make-usb.sh scripts"

  different_files=$(rsync -rtn --itemize-changes --exclude '._*' --exclude '.DS_Store' "$PROJECT_ROOT/payload/root"/ "$VENTOY_DATA_FOLDER"/ 2>&1 | grep -v '/$' || true)

  report_differences "Root launchers" "$different_files" "Run: build/make-usb.sh scripts"

  # The boot menu config and the answer file must both still parse.
  if python3 -I -c "import json,sys;json.load(open(sys.argv[1]))" "$VENTOY_DATA_FOLDER/ventoy/ventoy.json"; then
    echo "ventoy.json valid"
  else
    add_verify_problem "The boot menu file (ventoy/ventoy.json) is missing or damaged, so the drive's menu may not appear. Python's message above says where. Run: build/make-usb.sh ventoy <windows.iso>"
  fi

  if python3 -I -c "import sys,xml.dom.minidom as d;d.parse(sys.argv[1])" "$VENTOY_DATA_FOLDER/ventoy/autounattend.xml"; then
    echo "answer file valid"
  else
    add_verify_problem "The Windows answer file (ventoy/autounattend.xml) is missing or damaged, so Windows would not install by itself. Python's message above says where. Run: build/make-usb.sh ventoy <windows.iso>"
  fi

  # Winget IDs change without notice, and a wrong one only shows up during a build as an app that failed to install.
  if ! python3 -I "$PROJECT_ROOT/build/check-winget-ids.py" "$PROJECT_ROOT/payload/PCSetup/config/apps.json" "$VENTOY_DATA_FOLDER/PCSetup/shop/shop.json"; then
    add_verify_problem "The app IDs check failed. The lines above name each app winget no longer lists, which would fail to install. Find its new ID with: winget search <name>. Then change it in payload/PCSetup/config/apps.json, or in Shop settings if you added the app there."
  fi

  if [ -f "$VENTOY_DATA_FOLDER/ISO/1-Windows11.iso" ]; then
    echo "Windows ISO present"
  else
    echo "WINDOWS ISO MISSING"
    add_verify_problem "There is no Windows ISO on the drive (ISO/1-Windows11.iso), so it cannot install Windows. Run: build/make-usb.sh ventoy <windows.iso>"
  fi

  # Only a note: a saved Wi-Fi password is allowed, but you should know it is on the drive.
  if [ -e "$VENTOY_DATA_FOLDER/PCSetup/config/wifi.json" ]; then
    echo "note: saved Wi-Fi password present (PCSetup/config/wifi.json)"
  fi

  echo "version on drive: $(cat "$VENTOY_DATA_FOLDER/PCSetup/version.txt" 2>/dev/null || echo none)"

  if [ -z "$VERIFY_PROBLEMS" ]; then
    echo "VERIFY OK"
  else
    echo
    echo "VERIFY FOUND PROBLEMS:"
    printf '%s' "$VERIFY_PROBLEMS"
    exit 1
  fi

}


# Sets up a new drive from start to finish: every command in turn, then verify.
cmd_all() {

  local windows_iso="${1:-}"

  if [ ! -f "$windows_iso" ]; then
    echo "usage: make-usb.sh all <windows.iso>"
    exit 1
  fi

  check_ventoy

  cmd_ventoy "$windows_iso"
  cmd_scripts
  cmd_library
  cmd_tools
  cmd_linux
  cmd_verify

}


# Compares staged installers in INSTALLERS_DIR with the vendors' current releases. Downloads nothing.
cmd_check-updates() {

  local installers_folder="$INSTALLERS_DIR" version_on_drive latest_version

  if [ -z "$installers_folder" ] || [ ! -d "$installers_folder" ]; then
    echo "INSTALLERS_DIR is not set in build/config.env, or the folder it names does not exist. This command compares the installers in that folder with the newest versions. Set it, and plug its drive in if it is on one."
    exit 1
  fi


  # Prints the names of the files in a folder, skipping macOS ._ metadata files.
  list_file_names() {

    local file_path

    for file_path in "$1"/*; do

      if [ ! -f "$file_path" ]; then
        continue
      fi

      case "${file_path##*/}" in

        ._*)
          ;;

        *)
          echo "${file_path##*/}"
          ;;

      esac

    done

  }


  # A vendor page that can't be read must not stop the other checks, so failures are allowed from here on.
  set +e


  # Prints the newest version named on a vendor's page.
  # Arguments: the page URL, then a pattern that matches a version on it.
  find_latest_version() {

    curl -fsL --max-time 30 -A "$DOWNLOAD_USER_AGENT" "$1" 2>/dev/null | grep -oE "$2" | sort -uV | tail -1

  }


  # Prints one line of the report.
  # Arguments: the product name, the version on the drive, the latest version (empty when it couldn't be found), and its download page.
  print_version_report() {

    local product_name="$1" staged_version="$2" newest_version="$3" download_page="$4"

    if [ -z "$newest_version" ]; then
      printf '%-20s have %-24s check by hand: %s\n' "$product_name" "${staged_version:-none}" "$download_page"
    elif [ "$staged_version" = "$newest_version" ]; then
      printf '%-20s %-29s up to date\n' "$product_name" "$staged_version"
    else
      printf '%-20s have %-24s NEWER: %s  ->  %s\n' "$product_name" "${staged_version:-none}" "$newest_version" "$download_page"
    fi

  }


  # NVIDIA app: the version is in the installer's file name, after a v.
  version_on_drive=$(list_file_names "$installers_folder/NVIDIA-App" | grep -oE 'v[0-9.]+[0-9]' | head -1)
  version_on_drive=${version_on_drive#v}

  latest_version=$(find_latest_version https://www.nvidia.com/en-us/software/nvidia-app/ 'NVIDIA_app_v[0-9.]+[0-9]')
  latest_version=${latest_version#NVIDIA_app_v}

  print_version_report "NVIDIA app" "$version_on_drive" "$latest_version" https://www.nvidia.com/en-us/software/nvidia-app/

  # AMD Adrenalin: the version follows "edition-" in the installer's file name.
  version_on_drive=$(list_file_names "$installers_folder/AMD" | grep -oE 'edition-[0-9.]+[0-9]' | head -1)
  version_on_drive=${version_on_drive#edition-}

  latest_version=$(find_latest_version https://www.amd.com/en/support/download/drivers.html 'adrenalin-edition-[0-9]+\.[0-9]+\.[0-9]+')
  latest_version=${latest_version#adrenalin-edition-}

  print_version_report "AMD Adrenalin" "$version_on_drive" "$latest_version" https://www.amd.com/en/support/download/drivers.html

  # AMD chipset: a four-part version number in the installer's file name.
  version_on_drive=$(list_file_names "$installers_folder/Chipset/AMD" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | head -1)

  latest_version=$(find_latest_version https://www.amd.com/en/support/downloads/drivers.html/chipsets/am5/x870e.html 'amd_chipset_software_[0-9.]+[0-9]')
  latest_version=${latest_version#amd_chipset_software_}

  print_version_report "AMD chipset" "$version_on_drive" "$latest_version" https://www.amd.com/en/support/downloads/drivers.html/chipsets/am5/x870e.html

  # These two have no automatic version check, so the report always says to check them by hand.
  print_version_report "Intel graphics" "$(list_file_names "$installers_folder/Intel" | grep -oE 'gfx_win_[0-9.]+[0-9]' | head -1)" "" https://www.intel.com/content/www/us/en/download/785597/intel-arc-graphics-windows.html
  print_version_report "Intel chipset" "$(list_file_names "$installers_folder/Chipset/Intel" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | head -1)" "" https://www.intel.com/content/www/us/en/download/19347/chipset-inf-utility.html

}


# Prints the usage text: the comment block at the top of this file, from line 2 to the first line that isn't a comment.
print_usage() {

  awk 'NR == 1 { next } /^#/ { print; next } { exit }' "$0"

}


# The first argument names the command to run, and the rest are passed on to it.
requested_command="${1:-}"

if [ -z "$requested_command" ]; then
  print_usage
  exit 1
fi

shift

# Every command is a function named cmd_<command>.
if ! declare -F "cmd_$requested_command" >/dev/null; then
  echo "unknown command: $requested_command"
  print_usage
  exit 1
fi

# The programs each command needs are checked before it starts. "all" runs every drive step, so it needs all of them. gpuz needs nothing extra.
case "$requested_command" in

  ventoy | scripts | verify)
    check_tools rsync python3
    ;;

  library)
    check_tools rsync python3
    ;;

  universal)
    check_tools python3
    ;;

  tools)
    check_tools curl python3
    ;;

  linux)
    check_tools curl unzip bunzip2
    ;;

  check-updates)
    check_tools curl
    ;;

  all)
    check_tools rsync python3 curl unzip bunzip2
    ;;

esac

"cmd_$requested_command" "$@"