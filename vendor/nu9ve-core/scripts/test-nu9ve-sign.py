#!/usr/bin/env python3
"""Tests of scripts/nu9ve_sign.py: identity choice, order and commands with a fake runner, the release pass with a fake
runner that writes what the tools would, and on macOS a real ad-hoc signature of a throwaway bundle and a real .dmg
and .zip of it. Nothing touches the keychain or the network.

    python3 -I scripts/test-nu9ve-sign.py
"""

import hashlib
import json
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import nu9ve_sign as sign  # noqa: E402

DEV_A = 'A' * 40
DEV_B = 'B' * 40
DIST = 'C' * 40
LISTING_ONE = '''  1) %s "Apple Development: Ana Pérez (TEAM123456)"
  2) %s "Developer ID Application: Ana Pérez (TEAM123456)"
     2 valid identities found
''' % (DEV_A, DIST)
LISTING_TWO = LISTING_ONE + '  3) %s "Apple Development: Ana Pérez (OTHER12345)"\n' % DEV_B
failures = []


def check(name, got, want):
    if got != want:
        failures.append('%s: got %r, want %r' % (name, got, want))


class Runner:
    def __init__(self, authority=''):
        self.calls = []
        self.authority = authority

    def __call__(self, command, check=False, capture_output=False, text=False):
        self.calls.append(command)
        return subprocess.CompletedProcess(command, 0, stdout='', stderr=self.authority)


class Packer(Runner):
    """A runner that writes the file ditto -c, hdiutil create or ditto (a copy) would, so the release goes on."""

    def __init__(self, authority='Authority=Developer ID Application: x\n', fail=None):
        Runner.__init__(self, authority)
        self.fail = fail

    def __call__(self, command, check=False, capture_output=False, text=False):
        result = Runner.__call__(self, command, check, capture_output, text)
        tool = Path(command[0]).name
        if self.fail and self.fail in command:
            if tool == 'hdiutil':
                Path(command[-1]).write_bytes(b'partial')
            raise subprocess.CalledProcessError(1, command)
        if tool == 'hdiutil' or (tool == 'ditto' and '-c' in command):
            Path(command[-1]).write_bytes(('packed by ' + tool).encode())
        elif tool == 'ditto':
            Path(command[-1]).mkdir(parents=True)
        return result


def bundle(root, info=None):
    app = Path(root) / 'QA.app'
    for folder in ('Contents/MacOS', 'Contents/Helpers', 'Contents/Resources/runtime/lib/deep'):
        (app / folder).mkdir(parents=True)
    for target in ('Contents/MacOS/QA', 'Contents/Helpers/qa-engine', 'Contents/Resources/runtime/lib/a.dylib',
                   'Contents/Resources/runtime/lib/deep/b.dylib'):
        shutil.copyfile('/usr/bin/true', app / target)  # copy2 would copy the system's restricted flags
        (app / target).chmod(0o755)
    (app / 'Contents/Resources/runtime/lib/notes.txt').write_text('not Mach-O')
    with open(app / 'Contents/Info.plist', 'wb') as handle:
        plistlib.dump(dict({'CFBundleExecutable': 'QA', 'CFBundleIdentifier': 'xyz.nu9ve.qa.sign',
                            'CFBundlePackageType': 'APPL', 'CFBundleName': 'QA'}, **(info or {})), handle)
    return app


RELEASABLE = {'CFBundleShortVersionString': '1.2.0', 'CFBundleVersion': '42', 'LSMinimumSystemVersion': '14.0',
              'Nu9veBuildDate': '2026-12-14T09:30:00Z', 'Nu9veBuildID': 'abc1234'}


def identity_cases():
    check('ad hoc wins', sign.choose_identity('X', {'NU9VE_SIGN_IDENTITY': 'Y'}, ad_hoc=True, listing=LISTING_ONE)[0], '-')
    check('explicit before the variable', sign.choose_identity('X', {'NU9VE_SIGN_IDENTITY': 'Y'}, listing=LISTING_ONE)[0], 'X')
    check('the variable before the keychain', sign.choose_identity(None, {'NU9VE_SIGN_IDENTITY': 'Y'}, listing=LISTING_ONE)[0], 'Y')
    identity, note = sign.choose_identity(None, {}, listing=LISTING_ONE)
    check('the only Apple Development', identity, DEV_A)
    check('the note has no name', 'Ana' in note, False)
    check('distribution takes Developer ID', sign.choose_identity(None, {}, distribution=True, listing=LISTING_ONE)[0], DIST)
    identity, note = sign.choose_identity(None, {}, listing=LISTING_TWO)
    check('two are ambiguous', identity, '-')
    check('and the note says how many', '2 «Apple Development»' in note, True)
    check('none', sign.choose_identity(None, {}, listing='     0 valid identities found\n')[0], '-')
    check('a revoked line without a hash is skipped', sign.identities('  1) "Apple Development: x"\n', 'development'), [])


def command_cases():
    check('development build', sign.codesign_command('/a.app', DEV_A),
          ['/usr/bin/codesign', '--force', '--options', 'runtime', '--sign', DEV_A, '--timestamp=none', '/a.app'])
    check('distribution build', sign.codesign_command('/a.app', DIST, distribution=True, entitlements='e.plist'),
          ['/usr/bin/codesign', '--force', '--options', 'runtime', '--sign', DIST, '--timestamp',
           '--entitlements', 'e.plist', '/a.app'])
    try:
        sign.sign('/nowhere.app', '-', distribution=True, run=Runner())
        failures.append('distribution with ad hoc was accepted')
    except sign.SignError:
        pass


def order_and_run_cases(root):
    app = bundle(root)
    order = [str(p.relative_to(app.parent)) for p in
             sign.signing_order(app, inner=['Contents/Helpers/qa-engine'], nested=['Contents/Resources/runtime'])]
    check('inside out, deepest first, each once', order, [
        'QA.app/Contents/Resources/runtime/lib/deep/b.dylib', 'QA.app/Contents/Resources/runtime/lib/a.dylib',
        'QA.app/Contents/Helpers/qa-engine', 'QA.app'])
    runner = Runner()
    sign.sign(app, DEV_A, inner=['Contents/Helpers/qa-engine'], entitlements='e.plist', run=runner)
    check('entitlements only on the app', [('--entitlements' in c) for c in runner.calls], [False, True, False])
    check('verify last', runner.calls[-1], ['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)])
    try:
        sign.signing_order(app, inner=['Contents/Helpers/missing'])
        failures.append('a missing inner path was accepted')
    except sign.SignError:
        pass

    try:
        sign.notarize(app, 'qa', run=Runner(authority='Authority=Apple Development: x\n'))
        failures.append('notarized an app without Developer ID')
    except sign.SignError:
        pass
    runner = Runner(authority='Authority=Developer ID Application: x\n')
    sign.notarize(app, 'qa-profile', run=runner)
    steps = [c[1] if c[0] == '/usr/bin/xcrun' else Path(c[0]).name for c in runner.calls]
    check('notarize steps', steps, ['codesign', 'ditto', 'notarytool', 'stapler', 'spctl'])
    check('zip outside the bundle folder', Path(runner.calls[1][-1]).parent != app.parent, True)
    return app


def team_cases(root):
    app = bundle(Path(root) / 'team')
    runner = Runner(authority='Identifier=xyz.nu9ve.qa.engine\nTeamIdentifier=TEAM123456\n')
    sign.sign(app, DEV_A, inner=['Contents/Helpers/qa-engine'], team_requirement_paths=['Contents/Helpers/qa-engine'],
              run=runner)
    engine = str(app / 'Contents/Helpers/qa-engine')
    signs = [c for c in runner.calls if '--sign' in c]
    check('the engine is signed twice, then the app', [c[-1] for c in signs], [engine, engine, str(app)])
    check('the second has the requirement by team', signs[1][-2],
          '-r=designated => identifier "xyz.nu9ve.qa.engine" and anchor apple generic and '
          'certificate leaf[subject.OU] = "TEAM123456"')
    check('the app keeps the default', any(a.startswith('-r=') for a in signs[2]), False)
    runner = Runner()
    sign.sign(app, '-', inner=['Contents/Helpers/qa-engine'], team_requirement_paths=['.'], run=runner)
    check('ad hoc keeps the default', any(a.startswith('-r=') for c in runner.calls for a in c), False)
    for name, paths, shown in (
            ('a path that is not inner', ['Contents/MacOS/QA'], 'TeamIdentifier=TEAM123456\n'),
            ('signed without a team', ['.'], 'Identifier=xyz.nu9ve.qa.sign\nTeamIdentifier=not set\n')):
        try:
            sign.sign(app, DEV_A, inner=['Contents/Helpers/qa-engine'], team_requirement_paths=paths,
                      run=Runner(authority=shown))
            failures.append('accepted: ' + name)
        except sign.SignError:
            pass
    for identifier, team in (('a"b', 'TEAM123456'), ('xyz.nu9ve.agent', 'team'), ('', 'TEAM123456')):
        try:
            sign.team_requirement(identifier, team)
            failures.append('accepted requirement fields %r %r' % (identifier, team))
        except sign.SignError:
            pass
    check('fields of codesign -dvv', sign.signed_fields('x', Runner(
        authority='Executable=/x\nIdentifier=xyz.nu9ve.agent\nTeamIdentifier=CL6T53DD56\n')),
          ('xyz.nu9ve.agent', 'CL6T53DD56'))


def facts_cases(root):
    facts = sign.bundle_facts(bundle(Path(root) / 'facts', RELEASABLE))
    check('build date is the day of Nu9veBuildDate', facts['build_date'], '2026-12-14')
    check('version and build', (facts['version'], facts['build']), ('1.2.0', '42'))
    for name, info in (('no build date', {'CFBundleShortVersionString': '1.2.0'}),
                       ('a date that does not exist', dict(RELEASABLE, Nu9veBuildDate='2026-02-30T00:00:00Z')),
                       ('no version', {'Nu9veBuildDate': '2026-12-14T09:30:00Z'}),
                       ('a version with a slash', dict(RELEASABLE, CFBundleShortVersionString='1/2'))):
        try:
            sign.bundle_facts(bundle(Path(root) / ('facts-' + name.replace(' ', '-')), info))
            failures.append('accepted: ' + name)
        except sign.SignError:
            pass
    def macho(name, data):
        path = Path(root) / name
        path.write_bytes(data)
        return path
    thin = lambda kind: b'\xcf\xfa\xed\xfe' + kind.to_bytes(4, 'little')
    fat = lambda *kinds: b'\xca\xfe\xba\xbe' + len(kinds).to_bytes(4, 'big') + b''.join(
        kind.to_bytes(4, 'big') + bytes(16) for kind in kinds)
    check('arm64', sign.architecture(macho('arm', thin(0x0100000c))), 'arm64')
    check('x64', sign.architecture(macho('intel', thin(0x01000007))), 'x64')
    check('universal', sign.architecture(macho('both', fat(0x01000007, 0x0100000c))), 'universal')
    try:
        sign.architecture(macho('script', b'#!/bin/sh\n'))
        failures.append('a script has an architecture')
    except sign.SignError:
        pass
    check('file stem', sign.file_stem('/x/Sound Bender QA.app', '1.2.0'), 'Sound-Bender-QA-1.2.0')


def tools(calls):
    return [c[1] if c[0] == '/usr/bin/xcrun' else Path(c[0]).name for c in calls]


def release_cases(root):
    app = bundle(Path(root) / 'release', RELEASABLE)
    out = Path(root) / 'releases'
    runner = Packer()
    artifact, described = sign.release(app, 'qa', 'qa-profile', out, DIST, inner=['Contents/Helpers/qa-engine'],
                                       entitlements='e.plist', run=runner)
    check('dmg release steps', tools(runner.calls), [
        'codesign', 'codesign', 'codesign',  # engine, app, verify
        'codesign', 'ditto', 'notarytool', 'stapler', 'spctl',  # the app notarized and stapled
        'ditto', 'hdiutil', 'codesign',  # packed and the .dmg signed
        'notarytool', 'stapler', 'spctl'])  # the .dmg notarized and stapled
    check('signed with a secure timestamp', '--timestamp' in runner.calls[1], True)
    check('the dmg is signed by the same identity', runner.calls[10][-4:], ['--sign', DIST, '--timestamp', str(artifact)])
    check('the dmg is assessed to open', runner.calls[-1][:4], ['/usr/sbin/spctl', '--assess', '--type', 'open'])
    check('artifact name', artifact.name, 'QA-1.2.0.dmg')
    digest = hashlib.sha256(artifact.read_bytes()).hexdigest()
    check('sha256 file', (out / 'QA-1.2.0.dmg.sha256').read_text(), digest + '  QA-1.2.0.dmg\n')
    shown = json.loads(described.read_text())
    check('manifest', shown, {
        'manifest': 1, 'product': 'qa', 'version': '1.2.0', 'build': '42', 'bundle_id': 'xyz.nu9ve.qa.sign',
        'build_date': '2026-12-14', 'built_at': '2026-12-14T09:30:00Z', 'build_id': 'abc1234',
        'platform': 'macos', 'arch': sign.architecture('/usr/bin/true'), 'minimum_system': '14.0',
        'file': 'QA-1.2.0.dmg', 'size': artifact.stat().st_size, 'sha256': digest, 'signature': 'public',
        'notarized': True})
    check('manifest name', described.name, 'qa-1.2.0-macos.json')

    runner = Packer()
    try:
        sign.release(app, 'qa', 'qa-profile', out, DIST, run=runner)
        failures.append('overwrote a release of the same version')
    except sign.SignError:
        pass
    check('nothing runs when the version exists', runner.calls, [])

    runner = Packer()
    artifact, _ = sign.release(app, 'qa', 'qa-profile', Path(root) / 'zips', DIST, fmt='zip', run=runner)
    check('zip release steps', tools(runner.calls)[-2:], ['spctl', 'ditto'])
    check('zip is made with ditto -c -k', runner.calls[-1][:3], ['/usr/bin/ditto', '-c', '-k'])
    check('zip artifact', artifact.name, 'QA-1.2.0.zip')

    failing = Path(root) / 'failing'
    try:
        sign.release(app, 'qa', 'qa-profile', failing, DIST, run=Packer(fail='notarytool'))
        failures.append('a failed notarization went on')
    except subprocess.CalledProcessError:
        pass
    runner = Packer(fail='-format')
    try:
        sign.release(app, 'qa', 'qa-profile', failing, DIST, run=runner)
        failures.append('a failed hdiutil went on')
    except subprocess.CalledProcessError:
        pass
    check('a failed pack leaves nothing', sorted(p.name for p in failing.iterdir()), [])

    # --window: the folder is read before anything is signed or sent, and only a .dmg has one.
    for name, args in (('a window that does not exist', {}), ('a window in a zip', dict(fmt='zip'))):
        runner = Packer()
        try:
            sign.release(app, 'qa', 'p', Path(root) / 'refused', DIST, run=runner, window=str(Path(root) / 'none'), **args)
            failures.append('released: ' + name)
        except ValueError:
            pass
        except sign.SignError:
            pass
        check(name + ': nothing ran', runner.calls, [])

    # Reading the window leaves no __pycache__ beside the pinned scripts: sync-core.sh --check would refuse it.
    pinned = Path(root) / 'pinned'
    pinned.mkdir()
    for script in ('nu9ve_sign.py', 'nu9ve_dmg.py'):
        (pinned / script).write_bytes((Path(sign.__file__).resolve().parent / script).read_bytes())
    code = 'import runpy, sys; runpy.run_path(sys.argv[1])["window_tool"]()'
    ran = subprocess.run([sys.executable, '-I', '-c', code, str(pinned / 'nu9ve_sign.py')], capture_output=True, text=True)
    check('the window tool leaves nothing behind', (ran.stderr, sorted(p.name for p in pinned.iterdir())),
          ('', ['nu9ve_dmg.py', 'nu9ve_sign.py']))

    for name, args in (('ad hoc', dict(identity='-')), ('a product with capitals', dict(product='QA')),
                       ('a format that is not dmg or zip', dict(fmt='pkg')),
                       ('an app without Developer ID', dict(run=Packer(authority='Authority=Apple Development: x\n')))):
        call = dict(app=app, product='qa', profile='p', out=Path(root) / 'refused', identity=DIST, run=Packer())
        call.update(args)
        try:
            sign.release(**call)
            failures.append('released: ' + name)
        except sign.SignError:
            pass


def real_pack(app, root):
    """hdiutil and ditto themselves, ad hoc: a .dmg that mounts with the app and the link, and a .zip."""
    dmg = Path(root) / 'QA-0.0.0.dmg'
    sign.pack(app, dmg, 'dmg', '-')
    shown = subprocess.run(['/usr/bin/hdiutil', 'imageinfo', str(dmg)], capture_output=True, text=True)
    check('real: the dmg is an image', (shown.returncode, 'UDZO' in shown.stdout), (0, True))
    archive = Path(root) / 'QA-0.0.0.zip'
    sign.pack(app, archive, 'zip', '-')
    listed = subprocess.run(['/usr/bin/zipinfo', '-1', str(archive)], capture_output=True, text=True).stdout
    check('real: the zip keeps the bundle folder', 'QA.app/Contents/Info.plist' in listed.splitlines(), True)


def real_requirement_compiles():
    """csreq compiles the requirement by team, so codesign will accept it."""
    text = sign.team_requirement('xyz.nu9ve.agent', 'CL6T53DD56')
    with tempfile.TemporaryDirectory(prefix='nu9ve-sign-req-') as folder:
        out = Path(folder) / 'req.bin'
        made = subprocess.run(['/usr/bin/csreq', '-r=' + text, '-b', str(out)], capture_output=True, text=True)
        check('real: csreq compiles it', (made.returncode, made.stderr), (0, ''))
        shown = subprocess.run(['/usr/bin/csreq', '-r', str(out), '-t'], capture_output=True, text=True).stdout
        check('real: it reads back by team', 'leaf[subject.OU] = CL6T53DD56' in shown, True)


def real_ad_hoc(app):
    """codesign itself, ad hoc: the order and flags are accepted and the bundle verifies."""
    sign.sign(app, '-', inner=['Contents/Helpers/qa-engine'], nested=['Contents/Resources/runtime'])
    shown = subprocess.run(['/usr/bin/codesign', '-dvv', str(app)], capture_output=True, text=True).stderr
    check('real: ad hoc', 'Signature=adhoc' in shown, True)
    check('real: hardened runtime', 'runtime' in shown, True)


def main():
    identity_cases()
    command_cases()
    with tempfile.TemporaryDirectory(prefix='nu9ve-sign-test-') as root:
        app = order_and_run_cases(root)
        team_cases(root)
        facts_cases(root)
        release_cases(root)
        if sys.platform == 'darwin':
            real_ad_hoc(app)
            real_pack(app, root)
            real_requirement_compiles()
    if failures:
        print('\n'.join(failures), file=sys.stderr)
        return 1
    print('nu9ve_sign: all cases pass' + ('' if sys.platform == 'darwin' else ' (no real codesign off macOS)'))
    return 0


if __name__ == '__main__':
    sys.exit(main())
