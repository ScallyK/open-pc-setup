"""Tests for build/gen-universal.py, which builds the universal driver pack: the newest network, Bluetooth and Intel platform drivers from every board in the Library.

Run them with: python3 -m unittest discover -s tests -p 'test_*.py'
tests/run-tests.ps1 runs them too. The tests that build a whole pack need 7-Zip (7z) on the PATH, as the generator does, and are skipped without it."""

import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from unittest import mock

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GENERATOR_PATH = os.path.join(PROJECT_ROOT, 'build', 'gen-universal.py')

# The generator's file name has a dash in it, so it is loaded from its path instead of imported by name.
generator_spec = importlib.util.spec_from_file_location('gen_universal', GENERATOR_PATH)
gen_universal = importlib.util.module_from_spec(generator_spec)
generator_spec.loader.exec_module(gen_universal)


def make_inf_text(driver_class, driver_date, driver_version, device_id):

    """Returns the text of a small .inf file holding the parts the generator reads: the class, the DriverVer line and a device ID."""

    return ('[Version]\r\n'
            f'Class={driver_class}\r\n'
            f'DriverVer={driver_date},{driver_version}\r\n'
            '\r\n'
            '[Models.NTamd64]\r\n'
            f'%DeviceName%=Install,{device_id}\r\n')


def write_text_file(file_path, file_text):

    """Writes a text file, creating its folders first."""

    os.makedirs(os.path.dirname(file_path), exist_ok=True)

    with open(file_path, 'w', newline='') as text_file:
        text_file.write(file_text)


class ReadingInfFiles(unittest.TestCase):

    """The generator reads each .inf's text, whatever its encoding, and pulls out the class, date, version and device IDs."""

    def test_utf16_with_byte_order_mark(self):

        self.assertEqual(gen_universal.decode('Class=Net'.encode('utf-16')), 'Class=Net')


    def test_utf16_without_byte_order_mark(self):

        self.assertEqual(gen_universal.decode('Class=Net'.encode('utf-16-le')), 'Class=Net')


    def test_utf8(self):

        self.assertEqual(gen_universal.decode(b'Class=Net'), 'Class=Net')


    def test_reads_class_date_version_and_device(self):

        driver_info = gen_universal.inf_info(make_inf_text('Net', '03/15/2025', '1.2.30.4', 'PCI\\VEN_8086&DEV_125C'))

        self.assertEqual(driver_info['class'], 'Net')
        self.assertEqual(driver_info['date'], (2025, 3, 15))
        self.assertEqual(driver_info['version'], (1, 2, 30, 4))
        self.assertEqual(driver_info['ids'], {'PCI\\VEN_8086&DEV_125C'})


    def test_class_names_are_made_consistent(self):

        # Vendors write the same class in different cases; the pack's folders use one spelling.
        self.assertEqual(gen_universal.inf_info(make_inf_text('NET', '1/1/2025', '1.0', 'PCI\\VEN_10EC&DEV_8125'))['class'], 'Net')
        self.assertEqual(gen_universal.inf_info(make_inf_text('bluetooth', '1/1/2025', '1.0', 'USB\\VID_8087&PID_0033'))['class'], 'Bluetooth')


    def test_device_ids_are_upper_cased(self):

        driver_info = gen_universal.inf_info(make_inf_text('Net', '1/1/2025', '1.0', 'pci\\ven_10ec&dev_8125'))

        self.assertEqual(driver_info['ids'], {'PCI\\VEN_10EC&DEV_8125'})


    def test_inf_without_a_driver_version_is_ignored(self):

        self.assertIsNone(gen_universal.inf_info('[Version]\r\nClass=Net\r\n'))


class ChoosingDrivers(unittest.TestCase):

    """Only 64-bit network, Bluetooth and Intel platform drivers from 2015 on go into the pack."""

    def make_driver_info(self, driver_class, driver_year, device_ids):

        """Returns driver details as inf_info gives them."""

        return {'class': driver_class, 'date': (driver_year, 1, 1), 'version': (1, 0), 'ids': set(device_ids)}


    def test_network_driver_is_kept(self):

        self.assertTrue(gen_universal.wanted(self.make_driver_info('Net', 2025, ['PCI\\VEN_8086&DEV_125C']), 'e2f.inf'))


    def test_network_driver_for_no_device_is_skipped(self):

        # For example Intel's teaming driver, which no device matches.
        self.assertFalse(gen_universal.wanted(self.make_driver_info('Net', 2025, []), 'iansminiport.inf'))


    def test_32_bit_driver_is_skipped(self):

        self.assertFalse(gen_universal.wanted(self.make_driver_info('Net', 2025, ['PCI\\VEN_8086&DEV_125C']), 'e1d32.inf'))


    def test_driver_older_than_2015_is_skipped(self):

        self.assertFalse(gen_universal.wanted(self.make_driver_info('Net', 2012, ['PCI\\VEN_8086&DEV_125C']), 'e1c.inf'))


    def test_intel_platform_driver_is_kept(self):

        self.assertTrue(gen_universal.wanted(self.make_driver_info('System', 2025, ['PCI\\VEN_8086&DEV_7A68']), 'heci.inf'))


    def test_other_system_driver_is_skipped(self):

        self.assertFalse(gen_universal.wanted(self.make_driver_info('System', 2025, ['ACPI\\AMDI0030']), 'amdgpio.inf'))


    def test_graphics_driver_is_skipped(self):

        self.assertFalse(gen_universal.wanted(self.make_driver_info('Display', 2025, ['PCI\\VEN_8086&DEV_A780']), 'iigd_dch.inf'))


class SyncingWithoutRsync(unittest.TestCase):

    """Windows has no rsync, so the pack is put in place by the generator's own copy, which must do what rsync -rt --delete does."""

    def setUp(self):

        self.test_folder = tempfile.mkdtemp(prefix='sync-tests-')
        self.source_folder = os.path.join(self.test_folder, 'source')
        self.target_folder = os.path.join(self.test_folder, 'target')


    def tearDown(self):

        shutil.rmtree(self.test_folder, ignore_errors=True)


    def sync_without_rsync(self):

        """Runs the sync as it runs on Windows, with rsync hidden."""

        with mock.patch.object(gen_universal.shutil, 'which', return_value=None):
            gen_universal.sync_into_place(self.source_folder, self.target_folder)


    def test_copies_changes_and_removes_what_is_gone(self):

        write_text_file(os.path.join(self.source_folder, 'Net', 'e2f', 'e2f.inf'), 'new driver')
        write_text_file(os.path.join(self.source_folder, 'unchanged.txt'), 'same')
        write_text_file(os.path.join(self.target_folder, 'Net', 'e2f', 'e2f.inf'), 'old')
        write_text_file(os.path.join(self.target_folder, 'Net', 'stale', 'stale.inf'), 'from a board that was removed')
        write_text_file(os.path.join(self.target_folder, 'stale.txt'), 'gone from the source')

        self.sync_without_rsync()

        with open(os.path.join(self.target_folder, 'Net', 'e2f', 'e2f.inf')) as synced_file:
            self.assertEqual(synced_file.read(), 'new driver')

        self.assertTrue(os.path.isfile(os.path.join(self.target_folder, 'unchanged.txt')))
        self.assertFalse(os.path.exists(os.path.join(self.target_folder, 'Net', 'stale')))
        self.assertFalse(os.path.exists(os.path.join(self.target_folder, 'stale.txt')))


    def test_leaves_unchanged_files_alone(self):

        write_text_file(os.path.join(self.source_folder, 'unchanged.txt'), 'same')
        self.sync_without_rsync()

        # The copy's access time is set to an hour ago. Copying the file again would replace it with the source's access time (copy2 copies both times), so a file left alone keeps the hour-old one.
        target_file = os.path.join(self.target_folder, 'unchanged.txt')
        hour_old_access_time = time.time() - 3600
        os.utime(target_file, (hour_old_access_time, os.stat(os.path.join(self.source_folder, 'unchanged.txt')).st_mtime))

        self.sync_without_rsync()

        self.assertAlmostEqual(os.stat(target_file).st_atime, hour_old_access_time, delta=2)


@unittest.skipUnless(shutil.which('7z'), '7-Zip (7z) is not installed')
class BuildingThePack(unittest.TestCase):

    """Runs the generator on a small Library with two boards, the way make-usb runs it."""

    def setUp(self):

        self.test_folder = tempfile.mkdtemp(prefix='universal-tests-')
        self.library_folder = os.path.join(self.test_folder, 'Library')
        self.pack_folder = os.path.join(self.test_folder, 'Universal')

        older_board = os.path.join(self.library_folder, 'Motherboards', 'Asus', 'Older Board')
        newer_board = os.path.join(self.library_folder, 'Motherboards', 'MSI', 'Newer Board')

        # The same Intel network driver in both boards, in two versions, with a file that ships next to it.
        write_text_file(os.path.join(older_board, 'DRV_LAN', 'e2f.inf'), make_inf_text('Net', '01/10/2024', '1.0.0.1', 'PCI\\VEN_8086&DEV_125C'))
        write_text_file(os.path.join(older_board, 'DRV_LAN', 'e2f.sys'), 'older driver file')
        write_text_file(os.path.join(newer_board, 'DRV_LAN', 'e2f.inf'), make_inf_text('Net', '05/20/2025', '1.0.0.5', 'PCI\\VEN_8086&DEV_125C'))
        write_text_file(os.path.join(newer_board, 'DRV_LAN', 'e2f.sys'), 'newer driver file')

        # Things that must stay out: a driver in a BIOS folder, a driver from 2012 and a macOS metadata file.
        write_text_file(os.path.join(newer_board, 'BIOS', 'flash.inf'), make_inf_text('Net', '05/20/2025', '9.9.9.9', 'PCI\\VEN_8086&DEV_15F3'))
        write_text_file(os.path.join(older_board, 'DRV_OLD', 'e1c.inf'), make_inf_text('Net', '01/01/2012', '1.0', 'PCI\\VEN_8086&DEV_1502'))
        write_text_file(os.path.join(older_board, 'DRV_LAN', '._e2f.inf'), 'macOS metadata')

        # A Bluetooth driver inside a zip, as most board packages ship, to check drivers are read from and unpacked out of archives.
        zip_path = os.path.join(newer_board, 'DRV_Bluetooth.zip')

        with zipfile.ZipFile(zip_path, 'w') as driver_zip:
            driver_zip.writestr('BT/ibtusb.inf', make_inf_text('Bluetooth', '06/01/2025', '23.60.0.1', 'USB\\VID_8087&PID_0033'))
            driver_zip.writestr('BT/ibtusb.sys', 'bluetooth driver file')
            driver_zip.writestr('Readme.txt', 'not part of the driver folder')


    def tearDown(self):

        shutil.rmtree(self.test_folder, ignore_errors=True)


    def run_generator(self):

        """Runs the generator as make-usb does, and returns its manifest as a dictionary keyed by .inf name."""

        subprocess.run([sys.executable, '-I', GENERATOR_PATH, self.pack_folder, self.library_folder], check=True, capture_output=True)

        with open(os.path.join(self.pack_folder, 'manifest.json')) as manifest_file:
            return {manifest_entry['inf']: manifest_entry for manifest_entry in json.load(manifest_file)}


    def test_keeps_only_the_newest_version_of_each_driver(self):

        pack_manifest = self.run_generator()

        self.assertEqual(sorted(pack_manifest), ['e2f.inf', 'ibtusb.inf'])
        self.assertEqual(pack_manifest['e2f.inf']['version'], '1.0.0.5')
        self.assertIn('Newer Board', pack_manifest['e2f.inf']['source'])

        with open(os.path.join(self.pack_folder, 'Net', 'e2f', 'e2f.sys')) as driver_file:
            self.assertEqual(driver_file.read(), 'newer driver file')


    def test_unpacks_drivers_from_archives_with_their_folder(self):

        self.run_generator()

        bluetooth_folder = os.path.join(self.pack_folder, 'Bluetooth', 'DRV_Bluetooth', 'BT')

        self.assertTrue(os.path.isfile(os.path.join(bluetooth_folder, 'ibtusb.inf')))
        self.assertTrue(os.path.isfile(os.path.join(bluetooth_folder, 'ibtusb.sys')))
        self.assertFalse(os.path.exists(os.path.join(self.pack_folder, 'Bluetooth', 'DRV_Bluetooth', 'Readme.txt')))


    def test_removing_a_board_updates_the_pack(self):

        self.run_generator()
        shutil.rmtree(os.path.join(self.library_folder, 'Motherboards', 'MSI'))

        pack_manifest = self.run_generator()

        # The older board's driver takes over, and the Bluetooth driver that only the removed board had is gone from the pack.
        self.assertEqual(pack_manifest['e2f.inf']['version'], '1.0.0.1')
        self.assertNotIn('ibtusb.inf', pack_manifest)
        self.assertFalse(os.path.exists(os.path.join(self.pack_folder, 'Bluetooth')))


    def test_an_empty_library_leaves_the_pack_alone(self):

        self.run_generator()
        shutil.rmtree(os.path.join(self.library_folder, 'Motherboards'))

        with self.assertRaises(subprocess.CalledProcessError):
            self.run_generator()

        self.assertTrue(os.path.isfile(os.path.join(self.pack_folder, 'Net', 'e2f', 'e2f.sys')))


if __name__ == '__main__':
    unittest.main()