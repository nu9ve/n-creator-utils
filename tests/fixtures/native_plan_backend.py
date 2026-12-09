"""Fixture-only RPC for Swift plan/apply transport tests (native/Nuun/Tests ProtocolTests.swift); all state lives
under --state-dir.

Since F5 (g) it is nüün's Rust engine on fake disks (tests/nuun_fixture.py, the `fixture` feature), not media/: the
card's root inode is 2**64 - 1, and `plan_document` adds unknown compatible metadata with exact numbers (1.0 vs 1,
a long fraction, 1e-7, 2**64 - 1) and its digest, so the app must carry the reviewed document byte for byte.
Every other method goes to the engine's one-shot `rpc` as it is.
"""
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from nuun_fixture import MANIFEST, canonical, engine_path  # noqa: E402

state = Path(sys.argv[sys.argv.index('--state-dir') + 1]).resolve()
home = state / 'catalog'
source = state / 'card'
for folder in ('card', 'archive', 'work'):
    (state / folder).mkdir(parents=True, exist_ok=True)
home.mkdir(exist_ok=True)
if not (source / 'photo.JPG').exists():
    (source / 'photo.JPG').write_bytes(b'fixture-photo')
(home / MANIFEST).write_text(json.dumps({'roots': [str(state / f) for f in ('card', 'archive', 'work')],
                                         'overrides': {str(source): {'root_inode': 2**64 - 1}}}))
engine = [str(engine_path()), '--state-dir', str(home), 'rpc']
environment = {'PATH': '/usr/bin:/bin', 'HOME': str(state)}


def call(method, params=None):
    reply = subprocess.run(engine, input=json.dumps({'id': 1, 'method': method, 'params': params or {}}),
                           capture_output=True, text=True, env=environment)
    return json.loads(reply.stdout)


if not call('volumes').get('data'):
    # The library's own defaults, as the app saves them; the planner has none of its own.
    call('defaults', {'profile': 'canal-a', 'country': 'mx', 'city': 'oaxaca'})
    for name, role, folder, prefix in [('MEDIA', 'archive', 'archive', '001_raw'), ('EDICION', 'work', 'work', '001_proyectos')]:
        call('register_volume', {'name': name, 'role': role, 'root': str(state / folder), 'prefix': prefix})

raw = sys.stdin.read()
request = json.loads(raw)
if request['method'] == 'plan_document':
    reply = call('plan', request.get('params'))
    if reply.get('ok'):
        plan = reply['data']
        # Unknown compatible metadata exercises exact numeric transport, including 1.0 vs 1.
        plan['numeric_transport_fixture'] = {'integral_float': 1.0, 'fraction': 0.12345678901234568,
                                             'small': 1e-7, 'unsigned': 2**64 - 1}
        plan.pop('digest')
        plan['digest'] = hashlib.sha256(canonical(plan)).hexdigest()
        # Since R1 (2026-12-08) `apply` takes only a plan the catalog reviewed with that digest: the fixture changed
        # the document after `plan`, so it records the review of the changed one, as `plan` would have.
        with sqlite3.connect(home / 'catalog.sqlite3') as db:
            key = f"reviewed-plan:{plan['id']}"
            reviewed = json.loads(db.execute('SELECT value FROM metadata WHERE key=?', (key,)).fetchone()[0])
            reviewed['digest'] = plan['digest']
            db.execute('UPDATE metadata SET value=? WHERE key=?', (canonical(reviewed).decode(), key))
        reply = {'ok': True, 'data': canonical(plan).decode()}
    print(json.dumps(reply))
else:
    result = subprocess.run(engine, input=raw, capture_output=True, text=True, env=environment)
    print(result.stdout.strip())
