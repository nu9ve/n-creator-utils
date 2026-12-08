import importlib.util
from pathlib import Path
import plistlib
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock

spec = importlib.util.spec_from_file_location('media_installer', Path(__file__).resolve().parents[1] / 'scripts/install_media_app.py')
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


builder = installer.build_media_app


class IconToolPreflightTests(unittest.TestCase):
    def test_everything_in_place_says_nothing(self):
        self.assertEqual(builder.icon_tool_problems(find_spec=lambda _: object(), which=lambda _: '/bin/x', others=[]), [])

    def test_missing_modules_name_the_interpreter_and_a_python_that_has_them(self):
        problems = builder.icon_tool_problems(find_spec=lambda module: None if module == 'PIL' else object(),
                                              which=lambda _: '/bin/x', python='/usr/bin/python3', others=['/opt/py/bin/python3'])
        self.assertEqual(len(problems), 1)
        self.assertIn('/usr/bin/python3 lacks Pillow', problems[0])
        self.assertIn('run the script with /opt/py/bin/python3', problems[0])

    def test_missing_tools_say_how_to_install_them(self):
        problems = builder.icon_tool_problems(find_spec=lambda _: object(), which=lambda tool: None if tool == 'magick' else '/bin/x', others=[])
        self.assertEqual(problems, ['magick is not on PATH (brew install imagemagick).'])


class AppInstallTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.app = self.root / 'build/New.app'
        (self.app / 'Contents').mkdir(parents=True)
        (self.app / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'app.nu9ve.media', 'Nu9veBuildID': 'new'}))
        self.destination = self.root / 'Applications/Nu9ve Media.app'

    def test_upgrade_keeps_previous_bundle_outside_launcher_directory(self):
        (self.destination / 'Contents').mkdir(parents=True)
        (self.destination / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'app.nu9ve.media', 'Nu9veBuildID': 'old'}))
        with mock.patch.object(installer.subprocess, 'run', return_value=SimpleNamespace(stdout='')):
            installer.install(self.app, self.destination)
        self.assertEqual(plistlib.loads((self.destination / 'Contents/Info.plist').read_bytes())['Nu9veBuildID'], 'new')
        backups = list((self.root / 'Library/Application Support/n-creator-utils/app-backups').glob('*.app'))
        self.assertEqual(len(backups), 1)
        self.assertEqual(plistlib.loads((backups[0] / 'Contents/Info.plist').read_bytes())['Nu9veBuildID'], 'old')
        self.assertEqual(list(self.destination.parent.glob('.Nu9veMedia*')), [])

    def test_running_app_is_never_replaced(self):
        with mock.patch.object(installer.subprocess, 'run', return_value=SimpleNamespace(stdout='/Users/a/Applications/Nu9ve Media.app/Contents/MacOS/MediaMenu\n')):
            with self.assertRaisesRegex(RuntimeError, 'Close Media'):
                installer.install(self.app, self.destination)
        self.assertFalse(self.destination.exists())

    def test_failed_swap_restores_previous_bundle(self):
        (self.destination / 'Contents').mkdir(parents=True)
        (self.destination / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'app.nu9ve.media', 'Nu9veBuildID': 'old'}))
        rename = Path.rename
        def fail_staged(path, target):
            if path.name.startswith('.Nu9veMedia-install-'):
                raise OSError('simulated install failure')
            return rename(path, target)
        with mock.patch.object(installer.subprocess, 'run', return_value=SimpleNamespace(stdout='')), mock.patch.object(Path, 'rename', fail_staged):
            with self.assertRaisesRegex(OSError, 'simulated'):
                installer.install(self.app, self.destination)
        self.assertEqual(plistlib.loads((self.destination / 'Contents/Info.plist').read_bytes())['Nu9veBuildID'], 'old')
        self.assertEqual(list(self.destination.parent.glob('.Nu9veMedia*')), [])

    def test_rename_migrates_old_app_without_launcher_duplicate(self):
        (self.destination / 'Contents').mkdir(parents=True)
        (self.destination / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'app.nu9ve.media', 'Nu9veBuildID': 'old'}))
        renamed = self.destination.parent / 'n creator utils.app'
        with mock.patch.object(installer.subprocess, 'run', return_value=SimpleNamespace(stdout='')):
            installer.install(self.app, renamed)
        self.assertTrue(renamed.exists())
        self.assertFalse(self.destination.exists())

    def test_nuun_rename_preserves_current_app_and_registers_search_keywords(self):
        previous = self.destination.parent / 'n creator utils.app'
        (previous / 'Contents').mkdir(parents=True)
        (previous / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'app.nu9ve.media', 'Nu9veBuildID': 'old'}))
        renamed = self.destination.parent / 'nuun.app'
        with mock.patch.object(installer.subprocess, 'run', return_value=SimpleNamespace(stdout='')) as run:
            installer.install(self.app, renamed)
        self.assertTrue(renamed.exists())
        self.assertFalse(previous.exists())
        self.assertTrue(any(call.args[0][:3] == ['/usr/bin/xattr', '-wx', 'com.apple.metadata:kMDItemKeywords'] for call in run.call_args_list))


if __name__ == '__main__': unittest.main()
