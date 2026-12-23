"""Stalker de otra Mac (docs/features/stalker-other-mac.md, E2) end to end: two QA machines in a temporary folder,
each with the suite agent's real `nu9ve agent serve` on 127.0.0.1 (Bonjour off) and nüün's fixture engine on fake
disks. The M4 offers its finished session through its agent; the M1 sees it, plans it to MEDIA and EDICION, copies
it through the channel (TLS between the two agents, the link socket to the engine) and publishes the signed receipt
in its exchange. Nothing touches the person's agent, keychain, disks or network beyond the loopback.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from nuun_fixture import REPO, EngineFixture, _toolchain_environment, available  # noqa: E402

AGENT = REPO / 'engine/target/debug/nu9ve'
SESSION = 'A2C64750-8DE8-4A62-8658-0637980AE443'


def agent_binary():
    if os.environ.get('NUUN_TEST_AGENT'):
        return Path(os.environ['NUUN_TEST_AGENT'])
    subprocess.run(['cargo', 'build', '-q', '--offline', '-p', 'nu9ve-mcp', '--bin', 'nu9ve',
                    '--manifest-path', str(REPO / 'engine/Cargo.toml')],
                   check=True, capture_output=True, env=_toolchain_environment())
    return AGENT


class Machine:
    """One Mac: its agent folder, device, registry and exchange, and nüün's engine on its own fake disks."""

    def __init__(self, root, name, binary):
        self.root, self.name, self.binary = root / name, name, binary
        (self.root / 'engines').mkdir(parents=True)
        self.exchange = self.root / 'exchange'
        self.env = {**os.environ, 'NU9VE_AGENT_DIR': str(self.root / 'agent'),
                    'NU9VE_DEVICE_FILE': str(self.root / 'device.json'),
                    'NU9VE_ENGINES_DIR': str(self.root / 'engines'),
                    'NU9VE_VOLUMES_DIR': str(self.root / 'volumes'),
                    'NU9VE_LINK_BIND': '127.0.0.1:0', 'NU9VE_LINK_BONJOUR': '0',
                    'NU9VE_AGENT_EVERY_SECS': '3600'}
        init = self.agent('init')
        self.id, self.shown = init['device_id'], init['shown']
        self.agent('name', name)
        self.agent('exchange', str(self.exchange))
        self.agent('publish')
        self.serving = None
        self.nuun = EngineFixture(root=self.root / 'nuun')
        env = {**self.nuun.environment(), **{k: v for k, v in self.env.items() if k.startswith('NU9VE_')}}
        self.nuun.environment = lambda: env

    def agent(self, *args):
        out = subprocess.run([str(self.binary), 'agent', *args], env=self.env, capture_output=True, text=True,
                             timeout=60)
        if out.returncode != 0:
            raise AssertionError(f'{args}: {out.stderr}')
        return json.loads(out.stdout) if out.stdout.strip() else None

    def call(self, method, arguments):
        return self.agent('call', method, json.dumps(arguments))

    def pair(self, other):
        to = self.exchange / 'devices' / other.id
        to.mkdir(parents=True, exist_ok=True)
        shutil.copy(other.exchange / 'devices' / other.id / 'device.json', to / 'device.json')
        self.agent('pair', other.id, other.shown)

    def serve(self):
        self.serving = subprocess.Popen([str(self.binary), 'agent', 'serve'], env=self.env,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        listen = self.root / 'agent/link/listen.json'
        deadline = time.time() + 30
        while time.time() < deadline:
            if listen.is_file() and (self.root / 'engines/suite.json').is_file():
                try:
                    return json.loads(listen.read_text())['port']
                except (ValueError, KeyError):
                    pass
            time.sleep(0.1)
        raise AssertionError(f'the agent of {self.name} did not start')

    def close(self):
        if self.serving is not None:
            self.serving.send_signal(signal.SIGTERM)
            try:
                self.serving.wait(10)
            except subprocess.TimeoutExpired:
                self.serving.kill()
        self.nuun.close()


@unittest.skipUnless(sys.platform == 'darwin' and available() and shutil.which('cargo'),
                     'needs macOS and cargo for the agent and the fixture engine')
class TwoMacsTest(unittest.TestCase):
    def setUp(self):
        binary = agent_binary()
        self._temp = tempfile.TemporaryDirectory()
        root = Path(self._temp.name).resolve()
        self.m4, self.m1 = Machine(root, 'M4', binary), Machine(root, 'M1', binary)
        self.m1.pair(self.m4)
        self.m4.pair(self.m1)
        port, back = self.m4.serve(), self.m1.serve()
        self.m1.call('link_address', {'device': self.m4.id, 'address': f'127.0.0.1:{port}'})
        self.m4.call('link_address', {'device': self.m1.id, 'address': f'127.0.0.1:{back}'})

    def tearDown(self):
        self.m1.close()
        self.m4.close()
        self._temp.cleanup()

    def session(self):
        bundle = self.m4.nuun.source / 'clase.stalker'
        bundle.mkdir()
        manifest = {'producer': 'stalker', 'schemaVersion': 3, 'status': 'completed', 'sessionID': SESSION,
                    'createdAt': '2026-12-18T17:00:00Z', 'title': 'Clase en la M4',
                    'tracks': [{'id': 'screen', 'relativePath': 'screen.mov'}],
                    'project': {'version': 1, 'name': 'intro', 'country': 'mx'}}
        (bundle / 'manifest.json').write_text(json.dumps(manifest))
        screen = bytes(i * 7 % 251 for i in range(3 * 1024 * 1024 + 5))
        (bundle / 'screen.mov').write_bytes(screen)
        return bundle, screen

    def test_a_finished_session_of_the_m4_lands_verified_on_the_m1(self):
        bundle, screen = self.session()
        published = self.m4.nuun.call('capture_offers_publish', {'override': str(self.m4.nuun.source)})
        self.assertEqual(len(published['published']), 1, published)
        offers = self.m4.call('link_offers', {'app': 'nuun'})['offers']
        self.assertEqual(sorted(f['path'] for f in offers[0]['files']),
                         ['clase.stalker/manifest.json', 'clase.stalker/screen.mov'])

        seen = self.m1.nuun.call('remote_captures')
        device = next(d for d in seen['devices'] if d['device_id'] == self.m4.id)
        self.assertTrue(device['online'], seen)
        self.assertEqual(device['name_untrusted'], 'M4')
        [shown] = device['sessions']
        self.assertEqual((shown['title_untrusted'], shown['imported']), ('Clase en la M4', False))
        self.assertEqual((shown['preview_path'], shown['preview_bytes']), ('clase.stalker/screen.mov', len(screen)))

        plan = self.m1.nuun.call('remote_capture_plan', {
            'device': self.m4.id, 'offer_id': shown['offer_id'], 'archive': 'MEDIA', 'work': 'EDICION',
            'project': 'intro', 'profile': 'canal-a'})
        self.assertEqual(plan['origin']['mode'], 'move')
        job = self.m1.nuun.call('apply', {'plan': plan, 'digest': plan['digest']})
        self.assertEqual(job['state'], 'source_retained', job)
        self.assertEqual(job['exchange_receipt']['state'], 'published', job)

        want = hashlib.sha256(screen).hexdigest()
        for root, key, prefix in ((self.m1.nuun.archive, 'archive', '001_raw'),
                                  (self.m1.nuun.work, 'work', '001_proyectos')):
            copy = root / prefix / plan['layout']['clase.stalker/screen.mov'][key]
            self.assertEqual(hashlib.sha256(copy.read_bytes()).hexdigest(), want, copy)
            self.assertFalse(list(root.rglob('*.ncpartial')))
            receipt = json.loads((root / f'.ncreator/receipts/{plan["id"]}.json').read_text())
            self.assertEqual(receipt['origin']['device_id'], self.m4.id)
        # The signed receipt, read on the M4 through the channel's `exchange`.
        self.m4.call('link_sync', {'device': self.m1.id})
        rows = self.m4.call('app_read', {'app': 'nuun', 'file': f'link-receipt-{plan["id"]}.json'})
        [row] = [r for r in rows['files'] if r['device_id'] == self.m1.id]
        body = row['body_untrusted']
        self.assertEqual(body['origin']['manifest_sha256'], plan['origin']['manifest_sha256'])
        screen_row = next(f for f in body['files'] if f['path'] == 'clase.stalker/screen.mov')
        self.assertEqual((screen_row['sha256'], len(screen_row['verified'])), (want, 2))
        # Seen again on the M1: already here. The M4 keeps its original until E3 frees it.
        again = self.m1.nuun.call('remote_captures')
        device = next(d for d in again['devices'] if d['device_id'] == self.m4.id)
        self.assertTrue(device['sessions'][0]['imported'])
        self.assertEqual((bundle / 'screen.mov').read_bytes(), screen)

    def test_an_offline_m4_is_said_and_nothing_is_planned(self):
        self.session()
        self.m4.nuun.call('capture_offers_publish', {'override': str(self.m4.nuun.source)})
        offer = self.m4.call('link_offers', {'app': 'nuun'})['offers'][0]['offer_id']
        self.m4.close()
        self.m4.serving = None
        seen = self.m1.nuun.call('remote_captures')
        device = next(d for d in seen['devices'] if d['device_id'] == self.m4.id)
        self.assertFalse(device['online'], seen)
        with self.assertRaises(Exception) as caught:
            self.m1.nuun.call('remote_capture_plan', {'device': self.m4.id, 'offer_id': offer,
                                                      'archive': 'MEDIA', 'work': 'EDICION', 'project': 'intro'})
        self.assertIn(getattr(caught.exception, 'code', ''), {'unreachable', 'refused', 'peer_unreachable'})


if __name__ == '__main__':
    unittest.main()
