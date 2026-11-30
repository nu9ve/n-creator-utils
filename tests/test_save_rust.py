"""`nu9ve save` on the Rust engine (`nuun-engine save`, F5 g): media/save.py's flow over fake disks.

The engine is the fixture build (tests/nuun_fixture.py), so the card, MEDIA and EDICION are temporary folders.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from nuun_fixture import EngineFixture, available  # noqa: E402

REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(available(), 'needs cargo to build the fixture engine')
class SaveTests(unittest.TestCase):
    def setUp(self):
        self.fixture = EngineFixture()
        self.addCleanup(self.fixture.close)

    def save(self, *args, through_nu9ve=False):
        env = self.fixture.environment()
        if through_nu9ve:
            env['NUUN_ENGINE'] = str(self.fixture.engine)
            command = [sys.executable, str(REPO / 'nu9ve.py'), 'save', '--state-dir', str(self.fixture.home), *args]
        else:
            command = self.fixture.command('save', *args)
        # stdin is not a terminal: nothing is asked, as when another program runs save.
        return subprocess.run(command, capture_output=True, text=True, timeout=120, env=env, stdin=subprocess.DEVNULL)

    def test_dry_run_prints_the_plan_and_changes_nothing(self):
        result = self.save(str(self.fixture.source), 'mx', 'intro', '--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        plan = json.loads(result.stdout)
        self.assertEqual((plan['archive_id'] is not None, plan['source']), (True, str(self.fixture.source)))
        self.assertTrue(plan['digest'])
        self.assertEqual(list(self.fixture.archive.rglob('*.JPG')), [])
        self.assertTrue((self.fixture.source / 'DCIM/photo.JPG').exists())

    def test_without_yes_or_a_terminal_nothing_is_copied(self):
        result = self.save(str(self.fixture.source), 'mx', 'intro')
        self.assertEqual(result.returncode, 1)
        self.assertIn('confirmation_required', result.stderr)
        self.assertIn('archivos', result.stdout)  # the plan was shown first
        self.assertEqual(list(self.fixture.archive.rglob('*.JPG')), [])

    def test_yes_copies_verifies_releases_the_card_and_keeps_the_defaults(self):
        result = self.save(str(self.fixture.source), 'mx', 'intro', '--yes', through_nu9ve=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        job = json.loads(result.stdout.strip().splitlines()[-1])
        self.assertEqual(job['state'], 'completed')
        self.assertEqual(len(list(self.fixture.archive.rglob('*.JPG'))), 1)
        self.assertFalse((self.fixture.source / 'DCIM/photo.JPG').exists())
        defaults = self.fixture.call('defaults')
        # As media/save.py: the archive chosen because it is the only one is kept by its id.
        self.assertEqual((defaults['project'], defaults['country'], defaults['archive']),
                         ('intro', 'mx', self.fixture.volume('MEDIA')['id']))

    def test_keep_source_and_refusals(self):
        kept = self.save(str(self.fixture.source), '--project', 'intro', '--keep-source', '--yes')
        self.assertEqual(kept.returncode, 0, kept.stderr)
        self.assertIn('Conservar origen', kept.stdout)
        self.assertTrue((self.fixture.source / 'DCIM/photo.JPG').exists())
        missing = self.save('/missing-source', 'mx', 'intro', '--yes')
        self.assertEqual(missing.returncode, 1)
        self.assertNotIn('Traceback', missing.stderr)
        usage = self.save(str(self.fixture.source), 'mx')
        self.assertEqual(usage.returncode, 2)

    def test_no_archive_registered_is_refused(self):
        bare = EngineFixture(register=False)
        self.addCleanup(bare.close)
        result = subprocess.run(bare.command('save', str(bare.source), 'mx', 'intro', '--yes'), capture_output=True,
                                text=True, timeout=120, env=bare.environment(), stdin=subprocess.DEVNULL)
        self.assertEqual(result.returncode, 1)
        self.assertIn('archive_required', result.stderr)


if __name__ == '__main__':
    unittest.main()
