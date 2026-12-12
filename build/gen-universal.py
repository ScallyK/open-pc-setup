#!/usr/bin/env python3
"""Builds a universal driver pack from every board's drivers in your library.

    python3 build/gen-universal.py <output folder> <source folder> [<source folder> ...]
    e.g. python3 build/gen-universal.py ~/PCSetup/Installers/Universal ~/PCSetup/Library ~/PCSetup/Installers/Boards
    (build/make-usb.sh universal runs this with LIBRARY_DIR and INSTALLERS_DIR from config.env)

Board makers ship the same chip drivers (Intel and Realtek Ethernet; Intel, MediaTek, Realtek and Qualcomm Wi-Fi and Bluetooth; Intel ME and Serial IO) inside their board packages.
This reads the .inf inside every package (folders, .zip, .rar, .7z and self-extracting .exe, via 7-Zip), keeps the newest version of each driver of those kinds, and copies just that driver's folder into <output>/<Class>/.
Setup installs the network drivers from it before going online, and the rest on PCs with missing drivers, so boards without their own folder still work.
A manifest.json lists what is in the pack and where each driver came from.

Needs 7-Zip on the PATH as 7z (macOS: brew install p7zip or sevenzip; Linux: p7zip-full).
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ARCHIVES = ('.zip', '.rar', '.7z', '.exe', '.cab')
SKIP = re.compile(r'(?i)bios|utility|^mb_utility|AIDA64|CPU_?Z|Control ?Center|ArmouryCrate|MSI-Center|DriverHub|firmware|\.pdf$|^\._')
KEEP_CLASSES = {'net', 'bluetooth'}
KEEP_SYSTEM = re.compile(r'(?i)^(heci|mei|iaLPSS|ialpss2|iagpio|iaio|iaserialio|serialio|ipf|dtt|gna|iigd|intelpmax)')      # Intel platform drivers that leave yellow-bang devices on Intel boards when missing.
MAX_EXE_BYTES = 600 * 1024 * 1024   # bigger .exe files are app installers, not driver packages
MIN_YEAR = 2015     # older drivers predate the boards this pack is for
X86_INF = re.compile(r'(?i)(32|x86)\.inf$')     # Windows 11 is 64-bit only

def decode(raw):
    
    """Reads .inf bytes as text: UTF-16 with a byte order mark, UTF-16 without one (a zero second byte), or UTF-8."""

    if raw[:2] in (b'\xff\xfe', b'\xfe\xff'):
        return raw.decode('utf-16')
    
    if len(raw) > 3 and raw[1:2] == b'\x00':
        return raw.decode('utf-16-le', 'replace')
    
    return raw.decode('utf-8', 'replace')

def inf_info(text):
    
    """Class, DriverVer (date, version tuple) and the device IDs an .inf declares."""
    
    cls = re.search(r'(?im)^\s*Class\s*=\s*"?([A-Za-z]+)', text)
    ver = re.search(r'(?im)^\s*DriverVer\s*=\s*([0-9/]+)\s*,\s*([0-9.]+)', text)
    
    if not cls or not ver:
        return None
    
    # DriverVer dates are month/day/year; missing parts count as 0.
    month, day, year = (ver.group(1).split('/') + ['0', '0', '0'])[:3]
    date = (int(year or 0), int(month or 0), int(day or 0))
    version = tuple(int(version_part) for version_part in ver.group(2).split('.') if version_part.isdigit())

    # PCI, USB and ACPI hardware IDs, which say which devices the driver is for.
    ids = set(device_id.upper() for device_id in re.findall(r'(?i)((?:PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})|(?:USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})|(?:ACPI\\[A-Z0-9]{4,8}))', text))
    canon = {'net': 'Net', 'bluetooth': 'Bluetooth', 'system': 'System'}
    
    return {'class': canon.get(cls.group(1).lower(), cls.group(1)), 'date': date, 'version': version, 'ids': ids}


def seven_zip_list(path):
    
    """The .inf files inside an archive, or none when 7-Zip cannot open it in two minutes."""

    try:
        out = subprocess.run(['7z', 'l', '-slt', '-ba', path], capture_output=True, text=True, timeout=120).stdout
        
    except (OSError, subprocess.TimeoutExpired):
        return []
    
    return [line[7:] for line in out.splitlines() if line.startswith('Path = ') and line.lower().endswith('.inf')]


def seven_zip_read(path, member):
    
    """One file's bytes from inside an archive, or nothing when 7-Zip fails."""

    try:
        return subprocess.run(['7z', 'e', '-so', path, member], capture_output=True, timeout=120).stdout
    
    except (OSError, subprocess.TimeoutExpired):
        return b''


def candidates(root):
    
    """Yields (package path, inf path inside it ('' = loose file), inf text)."""
    
    for dirpath, dirs, files in os.walk(root):
        
        # Folders for BIOS files, utilities and other non-drivers are not searched at all.
        dirs[:] = [folder_name for folder_name in dirs if not folder_name.startswith('.') and not SKIP.search(folder_name)]
        
        for name in files:
            
            if name.startswith('._') or SKIP.search(name):
                continue
            
            full = os.path.join(dirpath, name)
            low = name.lower()
            
            if low.endswith('.inf'):
                with open(full, 'rb') as inf_file:
                    yield full, '', decode(inf_file.read())
                    
            elif low.endswith(ARCHIVES):
                
                # Very large .exe files are app installers, which are slow to list and hold no drivers.
                if low.endswith('.exe') and os.path.getsize(full) > MAX_EXE_BYTES:
                    continue
                
                for member in seven_zip_list(full):
                    yield full, member, decode(seven_zip_read(full, member))





def wanted(info, inf_name):
    
    """True for 64-bit network, Bluetooth and Intel platform drivers from MIN_YEAR on."""

    driver_class = info['class'].lower()
    
    if X86_INF.search(inf_name) or info['date'][0] < MIN_YEAR:
        return False
    
    if driver_class in KEEP_CLASSES:
        return bool(info['ids'])         # e.g. Intel teaming or Thunderbolt networking match no device
    
    return driver_class == 'system' and bool(KEEP_SYSTEM.search(inf_name))


def sync_into_place(source_folder, target_folder):

    """Makes target_folder match source_folder: changed and new files are copied, and files no longer in the source are deleted.
    rsync does this where it is installed (macOS and Linux). Windows has no rsync, so the same steps are done here."""

    os.makedirs(target_folder, exist_ok=True)

    if shutil.which('rsync'):
        subprocess.run(['rsync', '-rt', '--delete', source_folder + '/', target_folder + '/'], check=True)
        return

    # Copy every file that is new, or whose size or modified time differs (the check rsync -t makes).
    for folder, _, file_names in os.walk(source_folder):

        target_subfolder = os.path.join(target_folder, os.path.relpath(folder, source_folder))
        os.makedirs(target_subfolder, exist_ok=True)

        for file_name in file_names:

            source_file = os.path.join(folder, file_name)
            target_file = os.path.join(target_subfolder, file_name)
            source_stat = os.stat(source_file)

            if os.path.isfile(target_file):

                target_stat = os.stat(target_file)

                if target_stat.st_size == source_stat.st_size and int(target_stat.st_mtime) == int(source_stat.st_mtime):
                    continue

            shutil.copy2(source_file, target_file)

    # Delete files and folders that are no longer in the source, deepest first so folders are empty when they are removed.
    for folder, folder_names, file_names in os.walk(target_folder, topdown=False):

        source_subfolder = os.path.join(source_folder, os.path.relpath(folder, target_folder))

        for file_name in file_names:

            if not os.path.isfile(os.path.join(source_subfolder, file_name)):
                os.remove(os.path.join(folder, file_name))

        for folder_name in folder_names:

            if not os.path.isdir(os.path.join(source_subfolder, folder_name)):
                shutil.rmtree(os.path.join(folder, folder_name))


def main():
    
    """Picks the newest copy of each wanted driver across all sources, copies them into the pack and prints a summary."""

    if len(sys.argv) < 3:
        sys.exit(__doc__)
        
    if not shutil.which('7z'):
        sys.exit('7z not found: install 7-Zip (brew install sevenzip, or p7zip-full on Linux)')
        
    out, roots = os.path.abspath(sys.argv[1]), sys.argv[2:]
    best = {}   # inf file name -> newest candidate
    seen = 0
    
    for root in roots:
        
        for package, member, text in candidates(root):
            
            seen += 1
            info = inf_info(text)
            inf_name = os.path.basename(member or package).lower()
            
            if not info or not wanted(info, inf_name):
                continue
            
            key = (info['class'].lower(), inf_name)
            cur = best.get(key)
            
            if cur is None or (info['version'], info['date']) > (cur['version'], cur['date']):
                best[key] = dict(info, package=package, member=member, inf=inf_name)
                
    # With no drivers found, syncing would empty the existing pack. The usual cause is a Library folder that is empty or not downloaded yet.
    if not best:
        sys.exit('no drivers found in ' + ', '.join(roots) + ', so the universal pack was left as it is')

    # Build in a temporary folder, then sync it into place with rsync --delete, so unchanged files are left alone. Deleting and recreating the folder makes iCloud-synced folders (e.g. the Desktop) leave "name 2.ext" conflict copies behind.
    final, out = out, tempfile.mkdtemp(prefix='universal-')
    manifest, done = [], set()
    
    for (cls, inf_name), driver in sorted(best.items()):
        
        rel_dir = os.path.dirname(driver['member']) if driver['member'] else ''
        stem = re.sub(r'[^A-Za-z0-9._-]+', '_', os.path.splitext(os.path.basename(driver['package']))[0])[:60]
        dest = os.path.join(out, driver['class'], stem, rel_dir.replace('\\', '/'))
        
        # Several drivers can share one folder; it is copied only once.
        if (driver['package'], rel_dir) not in done:
            
            done.add((driver['package'], rel_dir))
            os.makedirs(dest, exist_ok=True)
            
            # Drivers inside an archive are extracted with their folder; loose drivers are copied with theirs.
            if driver['member']:
                
                pattern = (rel_dir + '/*') if rel_dir else '*'
                
                with tempfile.TemporaryDirectory() as tmp:
                    
                    subprocess.run(['7z', 'x', '-y', '-o' + tmp, driver['package'], pattern, '-r'], capture_output=True, timeout=600)
                    src = os.path.join(tmp, rel_dir)
                    
                    if os.path.isdir(src):
                        shutil.copytree(src, dest, dirs_exist_ok=True)

            else:
                shutil.copytree(os.path.dirname(driver['package']), dest, dirs_exist_ok=True,
                                ignore=shutil.ignore_patterns('._*', '.DS_Store'))
                
        manifest.append({'class': driver['class'], 'inf': inf_name, 'version': '.'.join(map(str, driver['version'])),
                         'date': '%04d-%02d-%02d' % driver['date'], 'devices': len(driver['ids']),
                         'source': next((os.path.relpath(driver['package'], source_root) for source_root in roots if os.path.abspath(driver['package']).startswith(os.path.abspath(source_root) + os.sep)), driver['package'])})
        
    with open(os.path.join(out, 'manifest.json'), 'w') as manifest_file:
        json.dump(manifest, manifest_file, indent=1)
        
    sync_into_place(out, final)
    shutil.rmtree(out)
    out = final
    size = sum(os.path.getsize(os.path.join(folder, file_name)) for folder, _, file_names in os.walk(out) for file_name in file_names)
    by_class = {}
    
    for entry in manifest:
        by_class.setdefault(entry['class'], []).append(entry)
        
    print(f'read {seen} .inf files; universal pack: {len(manifest)} drivers, {size / 1e6:.0f} MB')
    
    for class_name, class_drivers in sorted(by_class.items()):
        print(f'  {class_name}: {len(class_drivers)} drivers, {sum(class_driver["devices"] for class_driver in class_drivers)} device IDs')

if __name__ == '__main__':
    main()