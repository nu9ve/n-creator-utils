"""Real Clipper and Stalker CLIs with nüün's Rust engine on fake disks (tests/nuun_fixture.py), without nüün's Python.

The port of tests/test_media_closure.py `RealClosureTests` (F5 g): the same flows through the engine's methods.
Left in that file, and gone with `media/`: what reaches into Python's internals (a crash hook in
`publish_revision`, a mocked Stalker capability answer, a mocked Clipper relink answer).
"""
import contextlib
import copy
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import unittest
import uuid
from unittest import mock

from nuun_fixture import EngineError, EngineFixture, available, canonical

REPO = Path(__file__).resolve().parents[1]
CLIPPER = REPO.parents[1] / 'ai/clipper'
STALKER = REPO.parents[1] / 'ai/stalker'
BINARY = STALKER / '.build/debug/stalker-session'
PYTHON = CLIPPER / '.venv/bin/python'


@unittest.skipUnless(available() and PYTHON.is_file() and BINARY.is_file() and shutil.which('ffmpeg'),
                     'requires the fixture engine, local Clipper/Stalker CLIs and ffmpeg')
class EngineClosureTests(unittest.TestCase):
    def setUp(self):
        self.f = EngineFixture()
        self.addCleanup(self.f.close)
        self.root, self.source, self.archive, self.work = self.f.root, self.f.source, self.f.archive, self.f.work
        stack = contextlib.ExitStack(); self.addCleanup(stack.close)
        env = {'CLIPPER_PROJECTS_ROOT': str(self.root / 'projects'), 'CLIPPER_CACHE_ROOT': str(self.root / '.cache/clipper'),
               'CLIPPER_PROFILES_ROOT': str(self.root / 'profiles'), 'CLIPPER_LIBRARY_PROJECTS_ROOT': str(self.root / 'editor/{profile}'),
               'CLIPPER_RENDER_TEMP_ROOT': str(self.root / 'render-temp'), 'STALKER_RETITLE_FIXTURE_ROOT': str(self.root),
               'PYTHONDONTWRITEBYTECODE': '1', **self.f.clipper_env()}
        stack.enter_context(mock.patch.dict(os.environ, env))
        self.cli = self.root / 'clipper'
        self.cli.write_text(f'#!{PYTHON}\nfrom pathlib import Path\nPath.home=classmethod(lambda cls:Path({str(self.root)!r}))\nfrom clipper_tui.cli import app\napp()\n')
        self.cli.chmod(0o700)
        self.f.call('integration_settings', {'clipper_executable': str(self.cli), 'stalker_executable': str(BINARY)})
        for path in (self.source / 'DCIM').iterdir():
            path.unlink()
        self.a, self.w = self.f.volume('MEDIA'), self.f.volume('EDICION')

    def command(self, *args, ok=True):
        result = subprocess.run([str(self.cli), *map(str, args)], capture_output=True, text=True, timeout=90)
        if ok:
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout)
        return json.loads(result.stdout) if result.returncode == 0 else result

    def video(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'color=s=64x64:d=1:r=10', '-c:v', 'libx264', str(path)],
                       check=True, capture_output=True)

    def exported(self, asset, volume_id=None, name='handoff.json'):
        doc = self.f.handoff([asset['id']], volume_id)
        path = self.root / name; path.write_bytes(canonical(doc))
        return path, doc

    def delivery(self):
        self.video(self.source / 'a/first.mp4'); self.video(self.source / 'b/second.mp4')
        (self.source / 'notes.txt').write_text('fixture auxiliary')
        self.f.run_plan(self.f.plan(source_kind='delivery', cleanup=False))
        return self.f.search()[0]

    def session(self):
        root = self.source / 'original.stalker'; root.mkdir()
        self.video(root / 'screen.mov')
        (root / 'sources').mkdir()
        for name in ('mic.wav', 'sources/mic.mov', 'sources/system.mov'):
            subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i', 'sine=duration=1', '-c:a', 'pcm_s16le', str(root / name)],
                           check=True, capture_output=True)
        manifest = json.loads((STALKER / 'Tests/Fixtures/retitle/stalker-v3.json').read_bytes())
        manifest['sessionID'] = str(uuid.uuid4()).upper()
        for track in manifest['tracks']:
            track.update(acceptedSamples=2, firstPTS={'value': 0, 'timescale': 1}, lastEndPTS={'value': 1, 'timescale': 1})
        manifest['project'] = {'version': 1, 'name': 'old', 'country': 'mx'}
        manifest['outputs'] = {'voice': 'mic.wav'}
        (root / 'manifest.json').write_bytes(canonical(manifest))
        (root / 'events.ndjson').write_text('')
        self.f.run_plan(self.f.plan(source_kind='stalker', cleanup=False))
        return self.f.search()[0]

    def test_project_closeout_uses_real_clipper_relink_and_preserves_editable(self):
        self.video(self.source / 'raw.mp4')
        self.f.run_plan(self.f.plan(cleanup=False))
        asset = self.f.search()[0]
        with mock.patch.dict(os.environ, {'CLIPPER_LIBRARY_PROJECTS_ROOT': str(self.work / '001_proyectos/{profile}')}):
            self.command('library', 'import', 'intro', '--json')
        deps = self.command('library', 'deps', '--json')
        editor = Path(deps['projects'][0]['clipper_root'])
        renders = editor.parent / 'renders'; renders.mkdir(exist_ok=True)
        (renders / 'intermediate.mov').write_bytes(b'regenerable')
        final = self.archive / '002_finales/canal-a/2026/intro.mov'
        final.parent.mkdir(parents=True); final.write_bytes(b'published')
        self.f.call('closure_save', {'project_id': asset['project_id'], 'required': ['horizontal'], 'no_more': True,
                                     'published': True, 'finals': [{'volume_id': self.a['id'],
                                                                    'path': str(final.relative_to(self.archive)), 'role': 'horizontal'}]})
        plan = self.f.call('closure_plan', {'project_id': asset['project_id'], 'archive': 'MEDIA', 'work': 'EDICION'})
        self.assertTrue(plan['consumers']['relinks'])
        result = self.f.call('closure_apply', {'plan_id': plan['id'], 'digest': plan['digest'], 'confirm_discard': True})
        self.assertEqual(result['state'], 'completed')
        self.assertFalse((renders / 'intermediate.mov').exists())
        self.assertTrue((editor / 'clipper-project.json').exists())

    def test_delivery_complete_queue_relink_ack_release_and_retry(self):
        asset = self.delivery()
        # Explicitly differing member names/folders in the archive, persisted in real receipts.
        db = sqlite3.connect(self.f.home / 'catalog.sqlite3'); self.addCleanup(db.close)
        rows = [json.loads(r[0]) for r in db.execute('SELECT payload FROM copies WHERE job_id=? AND volume_id=?', (asset['job_id'], self.a['id']))]
        for c in rows:
            old = self.archive / c['destination']
            c['destination'] = '002_finales/renamed/' + str(uuid.uuid4()) + old.suffix
            dest = self.archive / c['destination']; dest.parent.mkdir(parents=True, exist_ok=True); old.rename(dest)
            with db:
                db.execute('UPDATE copies SET payload=? WHERE job_id=? AND volume_id=? AND relative_path=?',
                           (canonical(c).decode(), asset['job_id'], self.a['id'], c['path']))
        receipt = self.archive / '.ncreator/receipts' / f"{asset['job_id']}.json"
        data = json.loads(receipt.read_bytes())
        data['files'] = [json.loads(r[0]) for r in db.execute('SELECT payload FROM copies WHERE job_id=? AND volume_id=?', (asset['job_id'], self.a['id']))]
        receipt.write_bytes(canonical(data))
        db.close()
        entry = self.f.call('sources', {'project': 'intro'})['sources'][0]
        self.assertEqual(len(entry['media_members']), 3)
        path, doc = self.exported(asset)
        self.assertEqual(len(doc['assets'][0]['members']), 3)
        imported = self.command('library', 'import', 'intro', '--json')
        self.assertEqual(len(imported['added']), 1)
        report = self.command('library', 'handoff', path, '--json')
        project = report['project_root']
        self.assertTrue(self.command('library', 'handoff', path, '--json')['idempotent'])
        for member in entry['media_members']:
            if member['original_path'].endswith('.mp4'):
                self.command('app-service', 'analyze-item', '--project', project, '--item', member['path'], '--json')
        self.command('export-queue', '--enqueue', project)
        # Release only media according to the existing raw-folder policy; auxiliary stays on work.
        folder = str(Path(entry['path']).parent.parent.relative_to(self.work))
        plan = self.f.call('plan_release', {'archive': 'MEDIA', 'work': 'EDICION', 'path': folder, 'project': 'intro'})
        self.assertTrue(plan['consumers']['blockers'])
        with self.assertRaises(EngineError):
            self.f.call('apply_release', {'plan_id': plan['id'], 'digest': plan['digest']})
        self.command('export-queue', '--clear')
        result = self.f.call('relink_release', {'plan_id': plan['id'], 'digest': plan['digest']})
        ack = result['acks'][0]
        self.assertEqual(len(ack['member_targets']), 3)
        self.assertTrue(all(Path(p).is_relative_to(self.archive) for p in ack['member_targets'].values()))
        self.assertTrue(all((self.work / e['path']).exists() for e in plan['entries']))
        # Asked again, the same answer: the relink is idempotent.
        self.assertEqual(self.f.call('relink_release', {'plan_id': plan['id'], 'digest': plan['digest']})['acks'][0], ack)
        self.assertEqual(self.f.call('apply_release', {'plan_id': plan['id'], 'digest': plan['digest']})['state'], 'completed')
        self.assertTrue((self.source / 'notes.txt').exists())

    def test_delivery_partial_hash_offline_and_retry(self):
        asset = self.delivery()
        path, doc = self.exported(asset, self.w['id'])
        partial = copy.deepcopy(doc)
        partial['assets'][0]['members'] = partial['assets'][0]['members'][:1]
        partial['assets'][0]['locations'][0]['members'] = partial['assets'][0]['members']
        path.write_bytes(canonical(partial))
        self.command('library', 'handoff', path, '--json', ok=False)
        path.write_bytes(canonical(doc))
        member = self.work / doc['assets'][0]['locations'][0]['members'][-1]['volume_relative_path']
        before = member.read_bytes(); member.write_bytes(b'x' * len(before))
        self.command('library', 'handoff', path, '--json', ok=False)
        member.write_bytes(before)
        missing = member.with_suffix('.offline'); member.rename(missing)
        self.command('library', 'handoff', path, '--json', ok=False)
        missing.rename(member)
        self.assertEqual(len(self.command('library', 'handoff', path, '--json')['added']), 1)
        bad = copy.deepcopy(doc); bad['schema'] = 'creator-media-handoff/99'
        path.write_bytes(canonical(bad)); self.command('library', 'handoff', path, '--json', ok=False)

    def test_real_publication_adoption_preserves_old_queue_and_history(self):
        asset = self.session()
        path, _ = self.exported(asset)
        project = self.command('library', 'handoff', path, '--json')['project_root']
        resolved = self.f.call('resolve', {'asset_id': asset['id']})
        work_location = next(l for l in resolved['locations'] if l['role'] == 'work')
        screen = next(f['local_path'] for f in work_location['files'] if f['path'].endswith('/screen.mov'))
        self.command('app-service', 'analyze-item', '--project', project, '--item', screen, '--json')
        self.command('export-queue', '--enqueue', project)
        before = {f['local_path']: Path(f['local_path']).read_bytes() for l in resolved['locations'] for f in l['files']}
        req = dict(operation_id=str(uuid.uuid4()), asset_id=asset['id'], expected_revision=asset['revision'],
                   project={'version': 1, 'name': 'corrected', 'country': 'mx'}, archive='MEDIA')
        result = self.f.call('publish_revision', req)
        self.assertEqual(result['state'], 'published')
        self.assertEqual(self.f.call('publish_revision', req), result)
        new = result['asset']; self.assertNotEqual(new['revision'], asset['revision'])
        self.assertEqual(len(self.f.call('asset_revisions', {'asset_id': asset['id']})), 2)
        for old, data in before.items():
            self.assertEqual(Path(old).read_bytes(), data)
        path, _ = self.exported(new, self.a['id'], 'revision.json')
        plan = self.command('library', 'adopt-revision', project, asset['id'], path, '--from-revision', asset['revision'])
        self.assertEqual(plan['status'], 'planned')
        ack = self.command('library', 'adopt-revision', project, asset['id'], path, '--from-revision', asset['revision'],
                           '--apply', '--operation-id', plan['operation_id'])
        self.assertEqual(ack['status'], 'applied'); self.assertTrue(ack['still_pinned'])
        self.command('export-queue', '--clear')
        self.assertTrue(self.f.call('resolve', {'asset_id': asset['id'], 'revision': asset['revision']})['locations'])
        delivered = self.f.call('deliver_work', {'asset_ids': [asset['id']], 'work': 'EDICION'})
        self.assertEqual(delivered['delivered'], [asset['id']])
        self.assertEqual(len(self.f.call('resolve', {'asset_id': asset['id']})['locations']), 2)

    def test_publication_offline_failure_keeps_old(self):
        asset = self.session()
        req = dict(operation_id=str(uuid.uuid4()), asset_id=asset['id'], expected_revision=asset['revision'],
                   project={'version': 1, 'name': 'new', 'country': 'mx'}, archive='MEDIA')
        self.f.set_offline(self.archive)
        with self.assertRaises(EngineError):
            self.f.call('publish_revision', req)
        self.f.set_offline(self.archive, False)
        self.assertEqual(self.f.search()[0]['revision'], asset['revision'])
        self.assertEqual(self.f.call('publish_revision', req)['state'], 'published')


if __name__ == '__main__':
    unittest.main()
