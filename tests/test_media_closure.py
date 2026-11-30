"""Real local CLIs, generated media, disposable catalog/volumes and HOME only."""
import contextlib
import copy
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import unittest
import uuid
from unittest import mock

from test_media_engine import MediaFixture
from media import clipper
from media.common import MediaError, canonical
from media.library import handoff, sources, resolve
from media.revisions import publish_revision
from media.service import Service

REPO = Path(__file__).resolve().parents[1]
CLIPPER = REPO.parents[1] / 'ai/clipper'
STALKER = REPO.parents[1] / 'ai/stalker'
BINARY = STALKER / '.build/debug/stalker-session'
PYTHON = CLIPPER / '.venv/bin/python'


class StandaloneTests(MediaFixture):
    def test_standalone_and_known_offline(self):
        with mock.patch('media.clipper.executable', side_effect=MediaError('clipper_unavailable', 'absent')), mock.patch('pathlib.Path.home', return_value=self.root), mock.patch.dict(os.environ, {'CLIPPER_PROJECTS_ROOT':str(self.root/'projects')}):
            service = Service(self.catalog, self.backend)
            self.assertFalse(service.call('integration_capabilities')['clipper']['available'])
            self.run_plan(self.plan(cleanup=False))
            asset = self.catalog.search()[0]
            self.assertTrue(handoff(self.catalog, self.backend, [asset['id']]))
            self.assertEqual(clipper.dependencies(self.catalog)['integration'], 'never_configured')
            self.catalog.set('clipper-known', True)
            with self.assertRaises(MediaError): clipper.dependencies(self.catalog)
            self.assertFalse(service.call('integration_capabilities')['clipper']['available'])
            self.catalog.set('clipper-known', False)
            with mock.patch('media.clipper.executable', return_value=str(self.root/'disappeared-clipper')):
                with self.assertRaises(MediaError): clipper.dependencies(self.catalog)
            self.assertTrue(self.catalog.get('clipper-known'))
            with self.assertRaises(MediaError): clipper.dependencies(self.catalog)


@unittest.skipUnless(PYTHON.is_file() and BINARY.is_file() and shutil.which('ffmpeg'), 'requires local Clipper/Stalker CLIs and ffmpeg')
class RealClosureTests(MediaFixture):
    """What reaches into Python's internals; the flows through the engine are in tests/test_engine_closure.py."""
    def setUp(self):
        super().setUp()
        self.stack = contextlib.ExitStack(); self.addCleanup(self.stack.close)
        self.stack.enter_context(mock.patch('pathlib.Path.home', return_value=self.root))
        env = {'CLIPPER_PROJECTS_ROOT':str(self.root/'projects'), 'CLIPPER_CACHE_ROOT':str(self.root/'.cache/clipper'),
               'CLIPPER_PROFILES_ROOT':str(self.root/'profiles'), 'CLIPPER_LIBRARY_PROJECTS_ROOT':str(self.root/'editor/{profile}'),
               'CLIPPER_RENDER_TEMP_ROOT':str(self.root/'render-temp'), 'STALKER_RETITLE_FIXTURE_ROOT':str(self.root),
               'CLIPPER_NU9VE_STATE_DIR':str(self.catalog.home), 'PYTHONDONTWRITEBYTECODE':'1'}
        # Clipper finds nüün by the registry and talks to its `serve` (lines, registry §10; Clipper ebd27293).
        # CLIPPER_NU9VE replaces the installed engine: `[--state-dir DIR] serve`. This one answers each method
        # with the matching order of the CLI on the fixture catalog, as Clipper's tests/test_media_handoff.py does.
        launcher = self.root/'nuun-serve.py'
        launcher.write_text(f'''import contextlib, io, json, sys
sys.path[:0]=[{str(REPO)!r}, {str(REPO/'tests')!r}]
from test_media_engine import FixtureVolumes
import media.service
media.service.VolumeBackend=FixtureVolumes
from media.cli import main
args = sys.argv[1:]
assert args[-1] == 'serve', args
prefix = args[:-1]
orders = {{'projects': lambda p: ['projects'], 'volumes': lambda p: ['volumes', 'list'],
          'resolve': lambda p: ['resolve', p['asset_id']],
          'sources': lambda p: ['sources', '--project', p['project'], '--purpose', p.get('purpose') or 'edit']}}
for line in sys.stdin:
    request = json.loads(line)
    if request['method'] == 'engine_info':
        reply = {{'ok': True, 'data': {{'contract': 'nu9ve-engine/1', 'engine': 'fixture'}}}}
    elif request['method'] not in orders:
        reply = {{'ok': False, 'error': {{'code': 'method_not_found', 'message': request['method']}}}}
    else:
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            try: main(prefix + orders[request['method']](request.get('params') or {{}}))
            except SystemExit: pass
        reply = json.loads(out.getvalue())
    print(json.dumps({{**reply, 'id': request['id']}}), flush=True)
''')
        env['CLIPPER_NU9VE'] = f'{sys.executable} {launcher}'
        self.stack.enter_context(mock.patch.dict(os.environ, env))
        self.cli = self.root/'clipper'
        self.cli.write_text(f'#!{PYTHON}\nfrom pathlib import Path\nPath.home=classmethod(lambda cls:Path({str(self.root)!r}))\nfrom clipper_tui.cli import app\napp()\n')
        self.cli.chmod(0o700)
        self.catalog.set('clipper-executable', str(self.cli))
        self.catalog.set('stalker-executable', str(BINARY))
        for path in (self.source/'DCIM').iterdir(): path.unlink()
        self.old_files = {}

    def command(self, *args, ok=True):
        result = subprocess.run([str(self.cli), *map(str,args)], capture_output=True, text=True, timeout=90)
        if ok: self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        else: self.assertNotEqual(result.returncode, 0, result.stdout)
        return json.loads(result.stdout) if result.returncode == 0 else result

    def video(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(['ffmpeg','-v','error','-f','lavfi','-i','color=s=64x64:d=1:r=10','-c:v','libx264',str(path)],check=True,capture_output=True)

    def exported(self, asset, volume=None, name='handoff.json'):
        doc = handoff(self.catalog, self.backend, [asset['id']], volume)
        path = self.root/name; path.write_bytes(canonical(doc))
        return path, doc

    def delivery(self):
        self.video(self.source/'a/first.mp4'); self.video(self.source/'b/second.mp4')
        (self.source/'notes.txt').write_text('fixture auxiliary')
        plan = self.plan(source_kind='delivery', cleanup=False)
        self.run_plan(plan)
        return self.catalog.search()[0]

    def session(self):
        root = self.source/'original.stalker'; root.mkdir()
        self.video(root/'screen.mov')
        (root/'sources').mkdir()
        for name in ('mic.wav','sources/mic.mov','sources/system.mov'):
            subprocess.run(['ffmpeg','-v','error','-f','lavfi','-i','sine=duration=1','-c:a','pcm_s16le',str(root/name)],check=True,capture_output=True)
        manifest = json.loads((STALKER/'Tests/Fixtures/retitle/stalker-v3.json').read_bytes())
        manifest['sessionID'] = str(uuid.uuid4()).upper()
        for track in manifest['tracks']:
            track.update(acceptedSamples=2, firstPTS={'value':0,'timescale':1}, lastEndPTS={'value':1,'timescale':1})
        manifest['project'] = {'version':1,'name':'old','country':'mx'}
        manifest['outputs'] = {'voice':'mic.wav'}
        (root/'manifest.json').write_bytes(canonical(manifest))
        (root/'events.ndjson').write_text('')
        plan = self.plan(source_kind='stalker',cleanup=False)
        self.run_plan(plan)
        return self.catalog.search()[0]

    def test_publication_crash_retries_real_producer_and_coordinator(self):
        asset = self.session()
        for index, stage in enumerate(('copy_verified','producer_applied','receipt_durable','published','manifest')):
            with self.subTest(stage=stage):
                asset = self.catalog.search()[0]
                req = dict(operation_id=str(uuid.uuid4()),asset_id=asset['id'],expected_revision=asset['revision'],
                           project={'version':1,'name':f'retry-{index}','country':'mx'},archive='MEDIA')
                worker = self.root/'publication-worker.py'
                worker.write_text(f'''import sys,os
sys.path[:0]=[{str(REPO)!r},{str(REPO/'tests')!r}]
from pathlib import Path
Path.home=classmethod(lambda cls:Path({str(self.root)!r}))
from media.catalog import Catalog
from test_media_engine import FixtureVolumes
from media.revisions import publish_revision
catalog=Catalog({str(self.catalog.home)!r})
def crash(stage):
    if stage=={stage!r}:os._exit(97)
publish_revision(catalog,FixtureVolumes(),**{req!r},hook=crash)
''')
                env = os.environ.copy()
                if stage == 'manifest':env['STALKER_RETITLE_FIXTURE_CRASH']='manifest'
                result = subprocess.run([sys.executable,str(worker)],env=env,capture_output=True,text=True,timeout=60)
                self.assertNotEqual(result.returncode,0,result.stdout)
                op = self.catalog.get('revision-publication:'+req['operation_id'])
                self.assertEqual(op['state'],'published' if stage=='published' else 'pending')
                before = resolve(self.catalog,self.backend,asset['id'],asset['revision'])
                published = publish_revision(self.catalog,self.backend,**req)
                self.assertEqual(published['state'],'published')
                self.assertEqual(publish_revision(self.catalog,self.backend,**req),published)
                for loc in before['locations']:
                    self.assertTrue(all(Path(f['local_path']).is_file() for f in loc['files']))
                conflict = dict(req,project={'version':1,'name':'different','country':'mx'})
                with self.assertRaisesRegex(MediaError,'payload'):publish_revision(self.catalog,self.backend,**conflict)
        from media.catalog import Catalog
        from media.recovery import recover_catalog
        recovered = Catalog(self.root/'recovered'); self.addCleanup(recovered.close)
        recovered.register('MEDIA','archive',self.archive,self.a['identity'],self.a['prefix'])
        recover_catalog(recovered,self.backend,'MEDIA')
        self.assertEqual(recovered.search()[0]['revision'],published['asset']['revision'])
        self.assertEqual(recovered.db.execute('SELECT count(*) FROM asset_revisions').fetchone()[0],6)

    def test_publication_capability_and_offline_failures_keep_old(self):
        asset = self.session()
        req = dict(operation_id=str(uuid.uuid4()),asset_id=asset['id'],expected_revision=asset['revision'],
                   project={'version':1,'name':'new','country':'mx'},archive='MEDIA')
        for response in ({'schema':'stalker-capabilities/99','capabilities':['stalker-coordinated-retitle/1']},
                         {'schema':'stalker-capabilities/1','capabilities':[]}):
            with mock.patch('media.revisions.producer', return_value=response):
                with self.assertRaises(MediaError):publish_revision(self.catalog,self.backend,**req)
        self.assertIsNone(self.catalog.get('revision-publication:'+req['operation_id']))
        self.backend.offline.add(str(self.archive))
        with self.assertRaises(MediaError):publish_revision(self.catalog,self.backend,**req)
        self.backend.offline.clear()
        self.assertEqual(self.catalog.search()[0]['revision'],asset['revision'])
        self.assertEqual(publish_revision(self.catalog,self.backend,**req)['state'],'published')
