"""tests/nuun_fixture.py: nüün's Rust engine on fake disks, without nüün's Python (F5 g)."""
import json
from pathlib import Path
import subprocess
import unittest

from nuun_fixture import EngineError, EngineFixture, available, canonical


@unittest.skipUnless(available(), 'requires cargo or NUUN_FIXTURE_ENGINE')
class EngineFixtureTests(unittest.TestCase):
    def setUp(self):
        self.fixture = EngineFixture()
        self.addCleanup(self.fixture.close)

    def test_ingest_on_fake_disks_and_handoff(self):
        f = self.fixture
        self.assertEqual({v['name'] for v in f.call('volumes')}, {'MEDIA', 'EDICION'})
        self.assertEqual(f.volume('MEDIA')['identity']['mode'], 'fixture')
        result = f.run_plan(f.plan(cleanup=False))
        self.assertEqual(result['state'], 'source_retained', 'without cleanup the card keeps its files')
        assets = f.search()
        self.assertEqual(len(assets), 1)
        self.assertEqual(f.search(project='intro')[0]['id'], assets[0]['id'])
        self.assertEqual(f.search(project='otro'), [])
        doc = f.handoff([assets[0]['id']], f.volume('EDICION')['id'])
        self.assertTrue(doc['schema'].startswith('creator-media-handoff/'))
        self.assertEqual(doc['assets'][0]['asset_id'], assets[0]['id'])
        self.assertTrue((f.source / 'DCIM/photo.JPG').exists(), 'no cleanup without asking')
        with f.db() as db:
            self.assertEqual(db.execute('SELECT count(*) FROM assets').fetchone()[0], 1)

    def test_a_disconnected_or_replaced_disk_is_seen_on_the_next_request(self):
        f = self.fixture
        f.set_offline(f.archive)
        with self.assertRaises(EngineError) as raised:
            f.run_plan(f.plan(cleanup=False))
        self.assertEqual(raised.exception.code, 'volume_offline')
        f.set_offline(f.archive, False)
        f.set_replaced(f.work)
        with self.assertRaises(EngineError):
            f.run_plan(f.plan(cleanup=False))
        f.set_replaced(f.work, False)
        self.assertEqual(f.run_plan(f.plan(cleanup=False))['state'], 'source_retained')

    def test_same_physical_disk_is_not_two_copies(self):
        f = self.fixture
        f.set_physical(f.work, str(f.archive))
        with self.assertRaisesRegex(EngineError, 'physical'):
            f.plan()

    def test_serve_answers_what_clipper_asks(self):
        f = self.fixture
        f.run_plan(f.plan(cleanup=False))
        asset = f.search()[0]
        env = f.clipper_env()
        command = [env['CLIPPER_NU9VE'], '--state-dir', env['CLIPPER_NU9VE_STATE_DIR'], 'serve']
        requests = [{'id': 1, 'method': 'engine_info'}, {'id': 2, 'method': 'volumes'},
                    {'id': 3, 'method': 'sources', 'params': {'project': 'intro', 'purpose': 'edit'}},
                    {'id': 4, 'method': 'resolve', 'params': {'asset_id': asset['id']}}]
        result = subprocess.run(command, input=''.join(json.dumps(r) + '\n' for r in requests),
                                capture_output=True, text=True, timeout=60)
        replies = {r['id']: r for r in map(json.loads, result.stdout.splitlines())}
        self.assertTrue(all(r['ok'] for r in replies.values()), replies)
        self.assertEqual(len(replies[2]['data']), 2)
        self.assertEqual(len(replies[3]['data']['sources']), 1)
        self.assertTrue(replies[4]['data']['locations'])

    def test_serve_answers_what_stalker_asks(self):
        f = self.fixture
        library = f.root / 'stalker-library'; library.mkdir()
        command = [str(f.engine), '--state-dir', str(f.home), 'serve']
        requests = [{'id': 1, 'method': 'captures', 'params': {'root': str(library)}},
                    {'id': 2, 'method': 'retitle_operations'},
                    {'id': 3, 'method': 'retitle_capture', 'params': {}},
                    {'id': 4, 'method': 'apply', 'params': {}}]
        result = subprocess.run(command, input=''.join(json.dumps(r) + '\n' for r in requests),
                                capture_output=True, text=True, timeout=60, env=f.environment())
        replies = {r['id']: r for r in map(json.loads, result.stdout.splitlines())}
        self.assertTrue(replies[1]['ok'] and replies[2]['ok'], replies)
        # The retitle write reaches its own checks (empty params) instead of `read_only`; other writes do not.
        self.assertNotEqual(replies[3]['error']['code'], 'read_only')
        self.assertEqual(replies[4]['error']['code'], 'read_only')

    def test_a_broken_manifest_never_reaches_real_disks(self):
        f = self.fixture
        (f.home / 'fixture-volumes.json').write_text('{')
        with self.assertRaisesRegex(EngineError, 'Fixture manifest'):
            f.plan()

    def test_canonical_is_the_suite_json(self):
        self.assertEqual(canonical({'b': 1, 'a': 'ñ'}), '{"a":"ñ","b":1}'.encode())


class ReleaseBuildTests(unittest.TestCase):
    def test_the_app_build_has_no_fixture_feature(self):
        repo = Path(__file__).resolve().parents[1]
        build = (repo / 'scripts/build_media_app.py').read_text()
        self.assertNotIn('fixture', build)
        self.assertIn("'cargo', 'build', '--release'", build)

    def test_the_app_icons_come_from_the_core_generator(self):
        # nu9ve-icon-v1 §4: generated when packaging, from the pinned copy, into a temporary folder; never in git.
        repo = Path(__file__).resolve().parents[1]
        build = (repo / 'scripts/build_media_app.py').read_text()
        self.assertIn("vendor/nu9ve-core/brand/scripts/make-icons.py'), 'nuun'", build)
        self.assertIn("'CFBundleIconFile': 'AppIcon.icns'", build)
        self.assertIn("'AppIconOriginal.icns'", build)
        tracked = subprocess.run(['git', 'ls-files', '*.icns'], cwd=repo, capture_output=True, text=True).stdout
        self.assertEqual(tracked, '')

    def test_the_agent_is_signed_by_team(self):
        # Practices §2.1 --team-requirement: the keychain trusts the agent by team, so a renewed certificate or
        # another Mac's Apple Development never asks for the device key again.
        build = (Path(__file__).resolve().parents[1] / 'scripts/build_media_app.py').read_text()
        self.assertIn("team_requirement_paths=[str(agent.relative_to(output))]", build)


if __name__ == '__main__':
    unittest.main()
