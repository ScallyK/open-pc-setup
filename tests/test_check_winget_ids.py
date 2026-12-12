"""Tests for build/check-winget-ids.py, which checks the app list's winget IDs against winget's public catalog. These test the parts that need no network.

Run them with: python3 -m unittest discover -s tests -p 'test_*.py'"""

import importlib.util
import json
import os
import tempfile
import unittest

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# The script's file name has dashes in it, so it is loaded from its path instead of imported by name.
checker_spec = importlib.util.spec_from_file_location('check_winget_ids', os.path.join(PROJECT_ROOT, 'build', 'check-winget-ids.py'))
check_winget_ids = importlib.util.module_from_spec(checker_spec)
checker_spec.loader.exec_module(check_winget_ids)


class WingetIdCheckTests(unittest.TestCase):

    def test_catalog_folder_from_the_id(self):

        self.assertEqual(check_winget_ids.manifest_folder('MedalB.V.Medal'), 'manifests/m/MedalB/V/Medal')

    def test_a_folder_with_versions_is_a_package(self):

        self.assertTrue(check_winget_ids.is_package_listing(['4.2309.0', '2.6.0.890']))

    def test_a_folder_of_other_packages_is_not(self):

        # RazerInc.RazerInstaller holds the Synapse3 and Synapse4 packages and is not a package itself.
        self.assertFalse(check_winget_ids.is_package_listing(['Synapse3', 'Synapse4']))

    def test_store_ids_are_left_out_and_shop_apps_added(self):

        with tempfile.TemporaryDirectory() as test_folder:

            apps_path = os.path.join(test_folder, 'apps.json')
            shop_path = os.path.join(test_folder, 'shop.json')

            with open(apps_path, 'w', encoding='utf-8') as apps_file:
                json.dump([{'id': 'a', 'winget': 'Valve.Steam'}, {'id': 'b', 'winget': '9MV0B5HZVK9Z', 'wingetSource': 'msstore'}, {'id': 'c'}], apps_file)

            with open(shop_path, 'w', encoding='utf-8') as shop_file:
                json.dump({'extraApps': [{'name': 'VLC', 'winget': 'VideoLAN.VLC'}]}, shop_file)

            self.assertEqual(check_winget_ids.winget_ids(apps_path, shop_path), ['Valve.Steam', 'VideoLAN.VLC'])


if __name__ == '__main__':
    unittest.main()