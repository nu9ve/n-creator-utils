"""F5 (d) and (f): `nuun-engine media mcp` answers the conversation `nu9ve.py media mcp` (media/mcp.py) answered.

One conversation (initialize, tools/list, every tool, bad calls, notifications, parse errors; scripts/media_answers.py)
on two catalogs of the golden file, against Python's responses frozen in
tests/fixtures/engine-golden/media-answers.json. The `text` of a tool result is JSON and is compared parsed, since
Rust sorts keys. Also: `nu9ve.py media mcp` hands the process to Rust.
Skipped when the engine is not built (`cargo build -p nuun-engine`).
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from tests.test_engine_examples import rust_engine
from tests.test_media_cli_rust import A

REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(rust_engine(), 'cargo build -p nuun-engine')
class MediaMcpTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.saved = json.loads(A.TARGET.read_text(encoding='utf-8'))['mcp']
        cls.homes = A.homes()

    def mcp(self, argv, home, **env):
        return subprocess.run([*argv, '--state-dir', str(home), 'mcp'], input=A.LINES, capture_output=True, text=True,
                              cwd=REPO, env=dict(A.environment(), **env), timeout=120)

    def test_the_conversation_python_answered(self):
        for case, home in self.homes.items():
            with self.subTest(case=case):
                rust = self.mcp([rust_engine(), 'media'], home)
                self.assertEqual(rust.returncode, 0, rust.stderr)
                ours, theirs = A.mcp_answers(rust.stdout), self.saved[case]['responses']
                self.assertEqual(len(ours), len(theirs))
                self.maxDiff = None
                for mine, expected in zip(ours, theirs):
                    self.assertEqual(mine, expected)
                # Tools answered something real, not only errors.
                self.assertFalse(ours[4]['result']['isError'])
                self.assertFalse(ours[7]['result']['isError'])

    def test_only_reads(self):
        tools = A.mcp_answers(self.mcp([rust_engine(), 'media'], self.homes['reads']).stdout)[3]['result']['tools']
        # Eight reads and `show_in_app` (nu9ve-mcp-v1 §2 «Mostrar»): none of them stores anything. Since the loop is
        # nu9ve-mcp-server (2026-12-08), Read and Show carry `readOnlyHint` and `openWorldHint: false` (§2.1).
        self.assertEqual(len(tools), 9)
        self.assertEqual(tools[-1]['name'], 'show_in_app')
        self.assertTrue(all(t['annotations']['readOnlyHint'] and not t['annotations'].get('destructiveHint') for t in tools))

    def test_show_in_app_opens_only_the_apps_urls(self):
        """`show_in_app` opens `nuun://show?…` with `open`; here a script stands in for it, so no app launches."""
        with tempfile.TemporaryDirectory() as folder:
            opened = Path(folder) / 'opened'
            opener = Path(folder) / 'open'
            opener.write_text(f'#!/bin/sh\nprintf "%s\\n" "$1" >> "{opened}"\n', encoding='utf-8')
            opener.chmod(0o755)
            calls = [{'view': 'disks', 'target': 'w1', 'path': '001_proyectos/terra 6'},
                     {'view': 'home', 'note': 'Tu cola de hoy'}, {'view': 'trash'},
                     {'view': 'home', 'query': 'x'}, {'view': 'files', 'path': 'a'},
                     {'view': 'home', 'note': 'a\u202eb'}, {'view': 'home', 'note': 'x' * 301}]
            lines = [{'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {}}] + [
                {'jsonrpc': '2.0', 'id': 2 + i, 'method': 'tools/call', 'params': {'name': 'show_in_app', 'arguments': a}}
                for i, a in enumerate(calls)]
            run = subprocess.run([rust_engine(), 'media', '--state-dir', str(self.homes['reads']), 'mcp'],
                                 input='\n'.join(json.dumps(line) for line in lines) + '\n', capture_output=True,
                                 text=True, cwd=REPO, env=dict(A.environment(), NUUN_SHOW_OPENER=str(opener)), timeout=60)
            answers = [json.loads(line) for line in run.stdout.splitlines()]
            url = 'nuun://show?view=disks&target=w1&path=001_proyectos%2Fterra%206'
            noted = 'nuun://show?view=home&note=Tu%20cola%20de%20hoy'
            self.assertEqual(answers[1]['result']['structuredContent'], {'data': {'shown': 'disks', 'url': url}})
            # §2.1: `note` goes with any view, visible and at most 300 characters.
            self.assertEqual(answers[2]['result']['structuredContent'], {'data': {'shown': 'home', 'url': noted}})
            self.assertEqual([a['error']['code'] for a in answers[3:]], [-32602] * 5)
            # Only the valid requests reached `open`.
            self.assertEqual(opened.read_text(encoding='utf-8').splitlines(), [url, noted])

    def test_the_library_arrives_in_pages(self):
        """`media_library_search` answers pages of `limit` assets; `next_cursor` walks them all, once each."""
        def ask(calls):
            lines = [{'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {}}] + [
                {'jsonrpc': '2.0', 'id': 2 + i, 'method': 'tools/call',
                 'params': {'name': 'media_library_search', 'arguments': a}} for i, a in enumerate(calls)]
            run = subprocess.run([rust_engine(), 'media', '--state-dir', str(self.homes['reads']), 'mcp'],
                                 input='\n'.join(json.dumps(line) for line in lines) + '\n', capture_output=True,
                                 text=True, cwd=REPO, env=A.environment(), timeout=60)
            return [json.loads(line) for line in run.stdout.splitlines()][1:]

        whole = ask([{}])[0]['result']['structuredContent']['data']
        self.assertGreater(whole['total'], 1)
        seen, cursor = [], None
        while True:
            page = ask([{'limit': 1} if cursor is None else {'limit': 1, 'cursor': cursor}])[0]
            data = page['result']['structuredContent']['data']
            self.assertEqual(data['total'], whole['total'])
            seen += [asset['id'] for asset in data['assets']]
            cursor = data['next_cursor']
            if cursor is None:
                break
        self.assertEqual(seen, [asset['id'] for asset in whole['assets']])
        self.assertEqual(seen, sorted(seen))
        bad = ask([{'limit': 0}, {'limit': 501}, {'limit': '5'}, {'cursor': 3}])
        self.assertEqual([a['error']['code'] for a in bad], [-32602] * 4)

    def test_nu9ve_py_hands_the_mcp_to_rust(self):
        home = self.homes['reads']
        nu9ve = [sys.executable, '-S', str(REPO / 'nu9ve.py'), 'media']
        handed = subprocess.run([*nu9ve, '--state-dir', str(home), 'mcp'], input=A.LINES, capture_output=True, text=True,
                                cwd=REPO, env=dict(A.environment(), NUUN_ENGINE=rust_engine()), timeout=120).stdout
        self.assertTrue(handed.startswith('{"error"'), handed[:80])  # Rust sorts keys: `error` first
        ids = [response.get('id') for response in self.saved['reads']['responses']]
        self.assertEqual([r.get('id') for r in A.mcp_answers(handed)], ids)


if __name__ == '__main__':
    unittest.main()
