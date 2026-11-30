"""nüün's real engine on fake disks, for integration tests here and in other apps (Clipper, Kyū, Stalker).

It replaced `MediaFixture` and `FixtureVolumes` of tests/test_media_engine.py, gone with nüün's Python (`media/`) in F5 (g).
Only the standard library: it runs `nuun-engine` built with the `fixture` feature, which reads the fake disks from
`fixture-volumes.json` in the catalog's folder (engine/crates/nuun-media/src/volumes.rs `fixture_backend`). The app
never has that feature (scripts/build_media_app.py builds without it).

    from nuun_fixture import EngineFixture
    fixture = EngineFixture()               # card/, archive/ (MEDIA) and work/ (EDICION) in a temporary folder
    fixture.run_plan(fixture.plan(cleanup=False))
    asset = fixture.search()[0]
    doc = fixture.call('handoff', {'asset_ids': [asset['id']]})
    env = fixture.clipper_env()             # CLIPPER_NU9VE and CLIPPER_NU9VE_STATE_DIR: Clipper launches `serve`
    fixture.close()

The engine: `NUUN_FIXTURE_ENGINE=<path>`, or built once with cargo from this checkout into
engine/target/fixture (`cargo build -p nuun-engine --features fixture --target-dir engine/target/fixture`).
"""
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile

REPO = Path(__file__).resolve().parents[1]
TARGET = REPO / 'engine/target/fixture'
MANIFEST = 'fixture-volumes.json'
LIBRARY_DEFAULTS = {'profile': 'canal-a', 'country': 'mx', 'city': 'oaxaca'}
_built = None


def canonical(value):
    """The suite's canonical JSON (nu9ve-json-v1): sorted keys, no spaces, UTF-8."""
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode('utf-8')


class EngineError(Exception):
    def __init__(self, code, message):
        super().__init__(f'{code}: {message}')
        self.code, self.message = code, message


def _toolchain_environment():
    """cargo and rustup find their toolchain under the person's real home, also when a test runner isolates HOME
    (Clipper's conftest.py does): CARGO_HOME and RUSTUP_HOME point there unless they are set already."""
    import pwd
    real = Path(pwd.getpwuid(os.getuid()).pw_dir)
    env = dict(os.environ)
    env.setdefault('CARGO_HOME', str(real / '.cargo'))
    env.setdefault('RUSTUP_HOME', str(real / '.rustup'))
    return env


def engine_path(build=True):
    """The fixture engine, built once per process when `NUUN_FIXTURE_ENGINE` does not name one."""
    global _built
    if os.environ.get('NUUN_FIXTURE_ENGINE'):
        return Path(os.environ['NUUN_FIXTURE_ENGINE'])
    binary = TARGET / 'debug/nuun-engine'
    if _built is None and build and shutil.which('cargo'):
        subprocess.run(['cargo', 'build', '-q', '--offline', '-p', 'nuun-engine', '--features', 'fixture',
                        '--manifest-path', str(REPO / 'engine/Cargo.toml'), '--target-dir', str(TARGET)],
                       check=True, capture_output=True, env=_toolchain_environment())
        _built = binary
    return binary


def available():
    """Whether the fixture engine exists or can be built here (for `skipUnless`)."""
    return bool(os.environ.get('NUUN_FIXTURE_ENGINE')) or (TARGET / 'debug/nuun-engine').is_file() or bool(shutil.which('cargo'))


class EngineFixture:
    """MediaFixture's setup on the Rust engine: a card with a JPG and a DNG, MEDIA (archive, `001_raw`) and EDICION
    (work, `001_proyectos`) registered with fixture identities, and the library's defaults."""

    def __init__(self, root=None, defaults=LIBRARY_DEFAULTS, register=True):
        self._temp = None
        if root is None:
            self._temp = tempfile.TemporaryDirectory()
            root = self._temp.name
        # macOS temporary folders sit under /var, a symlink the engine refuses in the catalog's path.
        self.root = Path(root).resolve()
        self.source, self.archive, self.work = (self.root / name for name in ('card', 'archive', 'work'))
        for path in (self.source, self.archive, self.work):
            path.mkdir(parents=True, exist_ok=True)
        self.home = self.root / 'state'
        self.home.mkdir(exist_ok=True)
        self.engine = engine_path()
        self.offline, self.replaced, self.low_space = set(), set(), set()
        self.physical, self.overrides = {}, {}
        self.mounted = [self.source, self.archive, self.work]
        self.write_manifest()
        if defaults:
            self.call('defaults', dict(defaults))
        if register:
            self.register('MEDIA', 'archive', self.archive, '001_raw')
            self.register('EDICION', 'work', self.work, '001_proyectos')
        (self.source / 'DCIM').mkdir(exist_ok=True)
        (self.source / 'DCIM/photo.JPG').write_bytes(b'photo-data')
        (self.source / 'DCIM/photo.DNG').write_bytes(b'raw-data')

    def close(self):
        if self._temp is not None:
            self._temp.cleanup()
            self._temp = None

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    # Fake disks: the engine reads the manifest again on every request.
    def write_manifest(self):
        doc = {'roots': [str(p) for p in self.mounted], 'offline': sorted(map(str, self.offline)),
               'replaced': sorted(map(str, self.replaced)), 'low_space': sorted(map(str, self.low_space)),
               'physical': {str(k): str(v) for k, v in self.physical.items()},
               'overrides': {str(k): v for k, v in self.overrides.items()}}
        (self.home / MANIFEST).write_text(json.dumps(doc, indent=2))

    def set_offline(self, root, offline=True):
        (self.offline.add if offline else self.offline.discard)(Path(root))
        self.write_manifest()

    def set_replaced(self, root, replaced=True):
        (self.replaced.add if replaced else self.replaced.discard)(Path(root))
        self.write_manifest()

    def set_low_space(self, root, low=True):
        (self.low_space.add if low else self.low_space.discard)(Path(root))
        self.write_manifest()

    def set_physical(self, root, disk):
        if disk is None:
            self.physical.pop(Path(root), None)
        else:
            self.physical[Path(root)] = disk
        self.write_manifest()

    def mount(self, root):
        root = Path(root)
        root.mkdir(parents=True, exist_ok=True)
        if root not in self.mounted:
            self.mounted.append(root)
            self.write_manifest()
        return root

    # The engine.
    def command(self, *args):
        """The engine's command line on this catalog (`… serve`, `… rpc`, `… media projects`)."""
        return [str(self.engine), '--state-dir', str(self.home), *args]

    def call(self, method, params=None):
        """One request through `rpc`, which answers reads and writes; its `data`, or `EngineError`."""
        request = json.dumps({'id': 1, 'method': method, 'params': params or {}})
        result = subprocess.run(self.command('rpc'), input=request, capture_output=True, text=True, timeout=120,
                                env=self.environment())
        try:
            reply = json.loads(result.stdout)
        except json.JSONDecodeError:
            raise EngineError('no_reply', (result.stderr or result.stdout).strip()) from None
        if not reply.get('ok'):
            error = reply.get('error') or {}
            raise EngineError(error.get('code', 'unknown'), error.get('message', ''))
        return reply['data']

    def environment(self):
        """The engine's environment: this process's, with HOME in the temporary folder, so what the engine finds by
        HOME (Clipper's lock in `~/.cache/clipper`, its projects, the suite's files) is never the person's."""
        return {**os.environ, 'HOME': str(self.root)}

    def register(self, name, role, root, prefix=None):
        params = {'name': name, 'role': role, 'root': str(root)}
        if prefix is not None:
            params['prefix'] = prefix
        return self.call('register_volume', params)

    def plan(self, **overrides):
        params = dict(source=str(self.source), archive='MEDIA', work='EDICION', project='intro', profile='canal-a',
                      cleanup=True)
        params.update(overrides)
        return self.call('plan', params)

    def run_plan(self, plan=None):
        plan = plan or self.plan()
        return self.call('apply', {'plan': plan, 'digest': plan['digest']})

    def search(self, project=None, work_state=None):
        """Catalog.search: every asset with its work state and projects."""
        params = {}
        if project:
            params['project'] = project
        if work_state:
            params['work_state'] = work_state
        return self.call('library', params)

    def handoff(self, asset_ids, volume_id=None):
        """The handoff document (`creator-media-handoff/1`) for these assets, from one volume or the best."""
        params = {'asset_ids': list(asset_ids)}
        if volume_id is not None:
            params['volume_id'] = volume_id
        return self.call('handoff', params)

    def volume(self, name):
        """A registered volume (`id`, `name`, `role`, `root`, `identity`, `prefix`) by name."""
        return next(v for v in self.call('volumes') if v['name'] == name)

    def db(self):
        """The catalog, read only, for what no method answers."""
        return sqlite3.connect(f'file:{self.home / "catalog.sqlite3"}?mode=ro', uri=True)

    def clipper_env(self):
        """Clipper launches `CLIPPER_NU9VE [--state-dir CLIPPER_NU9VE_STATE_DIR] serve` instead of the installed nüün."""
        return {'CLIPPER_NU9VE': str(self.engine), 'CLIPPER_NU9VE_STATE_DIR': str(self.home)}
