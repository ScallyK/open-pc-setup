"""Checks that every winget package ID in apps.json (and the shop's own winget apps in the drive's shop.json) still exists in winget's public catalog.

Winget IDs change without notice, and a wrong one only shows up during a build as an app that failed to install. The catalog is the microsoft/winget-pkgs repository on GitHub, read through GitHub's API.

Usage: python3 check-winget-ids.py <apps.json> [shop.json]
Prints one line per missing ID and exits 1 when any is missing. A network problem or GitHub's hourly limit only prints a note and exits 0, so it never blocks a drive check offline."""

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

API_FOLDER_URL = 'https://api.github.com/repos/microsoft/winget-pkgs/contents/'


def manifest_folder(package_id):

    """Returns the folder in winget-pkgs that holds a package: manifests/<first letter>/<ID with each dot as a folder>, for example manifests/m/MedalB/V/Medal."""

    return 'manifests/' + package_id[0].lower() + '/' + package_id.replace('.', '/')


def is_package_listing(entry_names):

    """True when a folder's entries include a version folder, so the folder is a package. A folder with only other folders in it, such as RazerInc/RazerInstaller (which holds Synapse3 and Synapse4), is a group of packages, and winget has no package by that ID.

    shortcut: version folders are told apart by starting with a digit, which nearly every package uses; a package whose versions are all named otherwise is reported missing, so check it by hand if that happens."""

    return any(name[:1].isdigit() for name in entry_names)


def winget_ids(apps_path, shop_path):

    """Returns the winget-source package IDs from apps.json and the shop's extra winget apps. Microsoft Store IDs (wingetSource "msstore") live in another catalog and are left out."""

    with open(apps_path, encoding='utf-8') as apps_file:
        apps = json.load(apps_file)

    package_ids = [app['winget'] for app in apps if app.get('winget') and app.get('wingetSource', 'winget') == 'winget']

    if shop_path and os.path.exists(shop_path):

        with open(shop_path, encoding='utf-8-sig') as shop_file:
            shop = json.load(shop_file)

        for extra_app in shop.get('extraApps') or []:

            if isinstance(extra_app, dict) and extra_app.get('winget'):
                package_ids.append(extra_app['winget'])

    return sorted(set(package_ids))


def list_folder(folder_path, token):

    """Returns the entry names in a winget-pkgs folder, or None when the folder does not exist."""

    request = urllib.request.Request(API_FOLDER_URL + urllib.parse.quote(folder_path), headers={'Accept': 'application/vnd.github+json', 'User-Agent': 'open-pc-setup-winget-check'})

    if token:
        request.add_header('Authorization', 'Bearer ' + token)

    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return [entry['name'] for entry in json.load(response)]

    except urllib.error.HTTPError as http_error:

        if http_error.code == 404:
            return None

        raise


def main():

    if len(sys.argv) < 2:
        sys.exit('usage: check-winget-ids.py <apps.json> [shop.json]')

    shop_path = sys.argv[2] if len(sys.argv) > 2 else ''
    package_ids = winget_ids(sys.argv[1], shop_path)

    # A GitHub token (GITHUB_TOKEN) raises the limit from 60 to 5000 checks an hour; without one, a full check fits about once an hour.
    token = os.environ.get('GITHUB_TOKEN', '')
    missing_ids = []

    for package_id in package_ids:

        try:
            entry_names = list_folder(manifest_folder(package_id), token)

        except (urllib.error.URLError, OSError, ValueError) as check_problem:
            print(f'note: winget IDs not checked ({check_problem}); try again later, or set GITHUB_TOKEN if GitHub\'s hourly limit was reached')
            return 0

        if entry_names is None or not is_package_listing(entry_names):
            missing_ids.append(package_id)

    for package_id in missing_ids:
        print(f'WINGET ID NOT FOUND: {package_id}')

    print(f'winget IDs missing: {len(missing_ids)} of {len(package_ids)}')

    return 1 if missing_ids else 0


if __name__ == '__main__':
    sys.exit(main())