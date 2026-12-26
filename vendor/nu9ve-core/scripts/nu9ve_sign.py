"""Signing, notarizing and releasing a macOS app of the suite, as nüün, nove and Stalker each did on their own.

Standard library only and Python 3.9, so an app runs its pinned copy with the system Python:

    python3 -I vendor/nu9ve-core/scripts/nu9ve_sign.py identity
    python3 -I vendor/nu9ve-core/scripts/nu9ve_sign.py sign dist/App.app --inner Contents/Helpers/app-engine \\
        --entitlements packaging/App.entitlements
    python3 -I vendor/nu9ve-core/scripts/nu9ve_sign.py notarize dist/App.app --profile app-notary
    python3 -I vendor/nu9ve-core/scripts/nu9ve_sign.py release dist/App.app --product app --profile app-notary \\
        --out releases --inner Contents/Helpers/app-engine --entitlements packaging/App.entitlements

or imports it (sys.dont_write_bytecode = True first: a __pycache__ in vendor/ fails sync-core.sh --check).

The rules (docs/practices.md §2.1):

- Identity, in this order: --ad-hoc; the explicit one (the app's own variable, passed as --identity); NU9VE_SIGN_IDENTITY;
  the only valid «Apple Development» identity in the keychain (the only «Developer ID Application» one with
  --distribution); ad hoc. Two candidates are ambiguous and fall back to ad hoc, saying so. The log shows a SHA-1
  prefix, never a certificate name, because the name carries the person's.
- Signing goes inside out: every Mach-O under --nested (deepest first), then --inner in the order given, then the app.
  Always hardened runtime. A secure timestamp only with --distribution, since it needs the network.
- --team-requirement <path> (an --inner path or `.` for the app) signs that code again with a designated requirement
  by team instead of codesign's default, which pins the certificate's name: `identifier "<its identifier>" and anchor
  apple generic and certificate leaf[subject.OU] = "<its team>"`. The keychain and TCC trust code by that requirement,
  so a renewed certificate, another Mac's Apple Development or a Developer ID of the same team keep their grants. Ad
  hoc has no team and keeps the default.
- Then `codesign --verify --deep --strict`.
- Notarizing refuses an app not signed with Developer ID, zips it with ditto outside the bundle's folder, submits it
  with a notarytool keychain profile and waits, staples the ticket and asks Gatekeeper.
- Releasing takes an .app already built and stamped (Nu9veBuildDate in its Info.plist), signs it with --distribution,
  notarizes and staples it, packs it in a .dmg (signed, notarized and stapled too) or a .zip, and writes next to it
  `<file>.sha256` and `<product>-<version>-macos.json`, the manifest, last. It refuses to overwrite a release of the same
  version, so the previous ones stay.
"""

import argparse
import datetime
import hashlib
import importlib.util
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

AD_HOC = '-'
MACHO_MAGICS = {
    b'\xfe\xed\xfa\xce', b'\xfe\xed\xfa\xcf', b'\xce\xfa\xed\xfe', b'\xcf\xfa\xed\xfe',  # thin, both byte orders
    b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca',  # universal
}
ARCHES = {0x0100000c: 'arm64', 0x01000007: 'x64'}  # cputype of a Mach-O
KINDS = {'development': 'Apple Development', 'distribution': 'Developer ID Application'}


TEAM = re.compile(r'^[A-Z0-9]{10}$')
IDENTIFIER = re.compile(r'^[A-Za-z0-9][A-Za-z0-9._-]*$')
PRODUCT = re.compile(r'^[a-z0-9][a-z0-9-]*$')
VERSION = re.compile(r'^[0-9][0-9A-Za-z.+-]*$')
DAY = re.compile(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})')
FORMATS = ('dmg', 'zip')
MANIFEST_VERSION = 1


class SignError(Exception):
    pass


def identities(listing, kind):
    """SHA-1 of each valid identity of `kind` in `security find-identity -v -p codesigning` output."""
    label = '"' + KINDS[kind] + ':'
    found = []
    for line in listing.splitlines():
        parts = line.split()
        if label in line and len(parts) > 2 and len(parts[1]) == 40:
            found.append(parts[1])
    return found


def keychain_listing():
    try:
        return subprocess.run(['/usr/bin/security', 'find-identity', '-v', '-p', 'codesigning'],
                              capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return ''


def choose_identity(explicit=None, env=None, ad_hoc=False, distribution=False, listing=None):
    """(identity, note). `identity` is what codesign gets; `note` is safe for a build log."""
    env = os.environ if env is None else env
    if ad_hoc:
        return AD_HOC, 'ad hoc (asked)'
    if explicit:
        return explicit, 'the identity the app passed'
    if env.get('NU9VE_SIGN_IDENTITY'):
        return env['NU9VE_SIGN_IDENTITY'], 'NU9VE_SIGN_IDENTITY'
    kind = 'distribution' if distribution else 'development'
    found = identities(keychain_listing() if listing is None else listing, kind)
    if len(found) == 1:
        return found[0], '%s (%s…)' % (KINDS[kind], found[0][:8])
    if found:
        return AD_HOC, ('ad hoc: %d «%s» identities in the keychain; choose one with NU9VE_SIGN_IDENTITY'
                        % (len(found), KINDS[kind]))
    return AD_HOC, 'ad hoc: no «%s» identity in the keychain' % KINDS[kind]


def is_macho(path):
    try:
        with open(path, 'rb') as handle:
            return handle.read(4) in MACHO_MAGICS
    except OSError:
        return False


def signing_order(app, inner=(), nested=()):
    """Paths to sign, inside out, each once: Mach-O files under `nested` (deepest first), `inner`, then the app."""
    app = Path(app)
    order = []
    for folder in nested:
        root = app / folder
        if not root.is_dir():
            raise SignError('nested folder not found: %s' % folder)
        files = [p for p in root.rglob('*') if p.is_file() and not p.is_symlink() and is_macho(p)]
        order += sorted(files, key=lambda p: (-len(p.parts), str(p)))
    for item in inner:
        path = app / item
        if not path.exists():
            raise SignError('inner path not found: %s' % item)
        order.append(path)
    order.append(app)
    seen, unique = set(), []
    for path in order:
        if path not in seen:
            seen.add(path)
            unique.append(path)
    return unique


def codesign_command(path, identity, distribution=False, entitlements=None):
    command = ['/usr/bin/codesign', '--force', '--options', 'runtime', '--sign', identity,
               '--timestamp' if distribution and identity != AD_HOC else '--timestamp=none']
    if entitlements:
        command += ['--entitlements', str(entitlements)]
    return command + [str(path)]


def team_requirement(identifier, team):
    """The designated requirement by team: the same code of the same team, whatever certificate signed it."""
    if not IDENTIFIER.match(identifier or ''):
        raise SignError('not a code signing identifier: %r' % identifier)
    if not TEAM.match(team or ''):
        raise SignError('not a team identifier: %r' % team)
    return ('designated => identifier "%s" and anchor apple generic and certificate leaf[subject.OU] = "%s"'
            % (identifier, team))


def signed_fields(path, run=subprocess.run):
    """(identifier, team) of signed code, from `codesign -dvv`; team is None when ad hoc."""
    shown = run(['/usr/bin/codesign', '-dvv', str(path)], capture_output=True, text=True)
    fields = {}
    for line in ((shown.stderr or '') + (shown.stdout or '')).splitlines():
        key, _, value = line.partition('=')
        fields.setdefault(key.strip(), value.strip())
    team = fields.get('TeamIdentifier')
    return fields.get('Identifier'), (None if team in (None, '', 'not set') else team)


def sign(app, identity, inner=(), nested=(), entitlements=None, distribution=False, team_requirement_paths=(),
         run=subprocess.run):
    """Signs inside out and verifies. Entitlements go only on the app itself. Each of `team_requirement_paths` (an
    `inner` path or `.`) is signed again with the requirement by team, right after its first signature, so whatever
    contains it seals the final one."""
    if distribution and identity == AD_HOC:
        raise SignError('a distribution build needs a Developer ID identity, not ad hoc')
    app = Path(app)
    by_team = set()
    for item in team_requirement_paths:
        if item not in ('.',) and item not in inner:
            raise SignError('--team-requirement must name an --inner path or `.`: %s' % item)
        by_team.add(app if item == '.' else app / item)
    for path in signing_order(app, inner, nested):
        command = codesign_command(path, identity, distribution, entitlements if path == app else None)
        run(command, check=True)
        if path in by_team and identity != AD_HOC:
            identifier, team = signed_fields(path, run)
            if team is None:
                raise SignError('signed without a team, so no requirement by team: %s' % path.name)
            run(command[:-1] + ['-r=' + team_requirement(identifier, team), command[-1]], check=True)
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)], check=True)


def signed_with_developer_id(app, run=subprocess.run):
    shown = run(['/usr/bin/codesign', '-dvv', str(app)], capture_output=True, text=True)
    return 'Authority=Developer ID Application:' in (shown.stderr or '') + (shown.stdout or '')


def submit(path, profile, run=subprocess.run):
    """notarytool submit --wait: returns when Apple accepted it, fails (non-zero) when it did not."""
    run(['/usr/bin/xcrun', 'notarytool', 'submit', str(path), '--keychain-profile', profile, '--wait'], check=True)


def notarize(app, profile, run=subprocess.run):
    """Submits, waits, staples and asks Gatekeeper. The zip lives in a temporary folder and is removed."""
    app = Path(app)
    if not signed_with_developer_id(app, run):
        raise SignError('notarization needs an app signed with Developer ID Application')
    with tempfile.TemporaryDirectory(prefix='nu9ve-notary-') as folder:
        archive = Path(folder) / (app.stem + '.zip')
        run(['/usr/bin/ditto', '-c', '-k', '--keepParent', str(app), str(archive)], check=True)
        submit(archive, profile, run)
    run(['/usr/bin/xcrun', 'stapler', 'staple', str(app)], check=True)
    run(['/usr/sbin/spctl', '--assess', '--type', 'execute', '--verbose', str(app)], check=True)


def bundle_facts(app):
    """What a release says about the app, from its Info.plist. The build date is the day of Nu9veBuildDate, the one
    a license compares with updates_until, so a release without it is refused."""
    try:
        with open(Path(app) / 'Contents' / 'Info.plist', 'rb') as handle:
            info = plistlib.load(handle)
    except (OSError, plistlib.InvalidFileException, ValueError) as error:
        raise SignError('cannot read Contents/Info.plist: %s' % error)
    version = str(info.get('CFBundleShortVersionString') or '')
    if not VERSION.match(version):
        raise SignError('CFBundleShortVersionString is missing or not a version: %r' % version)
    stamped = str(info.get('Nu9veBuildDate') or '')
    day = DAY.match(stamped)
    if not day or not valid_day(*(int(part) for part in day.groups())):
        raise SignError('Nu9veBuildDate is missing or not an ISO 8601 date: %r (the install script stamps it)'
                        % stamped)
    return {
        'version': version,
        'build': str(info.get('CFBundleVersion') or ''),
        'bundle_id': str(info.get('CFBundleIdentifier') or ''),
        'build_date': day.group(0),
        'built_at': stamped,
        'build_id': info.get('Nu9veBuildID') or None,
        'arch': architecture(Path(app) / 'Contents/MacOS' / str(info.get('CFBundleExecutable') or '')),
        'minimum_system': info.get('LSMinimumSystemVersion') or None,
    }


def valid_day(year, month, day):
    try:
        datetime.date(year, month, day)
        return True
    except ValueError:
        return False


def architecture(executable):
    """`arm64`, `x64` or `universal` (both), from the Mach-O header of the app's executable."""
    with open(executable, 'rb') as handle:
        header = handle.read(4096)
    order = 'big' if header[:4] in (b'\xca\xfe\xba\xbe', b'\xfe\xed\xfa\xcf') else 'little'
    word = lambda at: int.from_bytes(header[at:at + 4], order)
    if header[:4] == b'\xca\xfe\xba\xbe':
        kinds = {word(8 + 20 * index) for index in range(min(word(4), 16))}
    elif header[:4] in MACHO_MAGICS:
        kinds = {word(4)}
    else:
        raise SignError('%s is not a Mach-O executable' % Path(executable).name)
    names = {ARCHES[kind] for kind in kinds if kind in ARCHES}
    if not names:
        raise SignError('%s is for neither arm64 nor x64' % Path(executable).name)
    return 'universal' if len(names) == 2 else names.pop()


def file_stem(app, version):
    """`<App>-<version>`, with anything but letters, digits, dot, dash and underscore made a dash."""
    return re.sub(r'[^A-Za-z0-9._-]+', '-', Path(app).stem).strip('-') + '-' + version


def release_paths(out, app, product, version, fmt):
    """(artifact, its .sha256, the manifest)."""
    out = Path(out)
    artifact = out / ('%s.%s' % (file_stem(app, version), fmt))
    return artifact, Path(str(artifact) + '.sha256'), out / ('%s-%s-macos.json' % (product, version))


def sha256(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for block in iter(lambda: handle.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def window_tool():
    """nu9ve_dmg.py, next to this file: only an app with its own window needs it."""
    path = Path(__file__).resolve().parent / 'nu9ve_dmg.py'
    if not path.is_file():
        raise SignError('--window needs scripts/nu9ve_dmg.py: add it to vendor/nu9ve-core.paths and pin the core again')
    spec = importlib.util.spec_from_file_location('nu9ve_dmg', str(path))
    module = importlib.util.module_from_spec(spec)
    before, sys.dont_write_bytecode = sys.dont_write_bytecode, True  # a __pycache__ in vendor/ fails sync-core.sh --check
    try:
        spec.loader.exec_module(module)
    finally:
        sys.dont_write_bytecode = before
    return module


def pack(app, artifact, fmt, identity, run=subprocess.run, window=None):
    """The stapled app in a .zip (ditto, as Finder makes it) or a .dmg with a link to /Applications, the .dmg
    signed with the same identity (not when ad hoc). `window` is the folder nu9ve_dmg.py reads: the .dmg opens with
    the app's own picture."""
    app, artifact = Path(app), Path(artifact)
    if fmt == 'zip':
        run(['/usr/bin/ditto', '-c', '-k', '--sequesterRsrc', '--keepParent', str(app), str(artifact)], check=True)
        return
    if window:
        window_tool().build(app, artifact, window, run)
    else:
        with tempfile.TemporaryDirectory(prefix='nu9ve-dmg-') as folder:
            staging = Path(folder) / app.stem
            staging.mkdir()
            run(['/usr/bin/ditto', str(app), str(staging / app.name)], check=True)
            os.symlink('/Applications', str(staging / 'Applications'))
            run(['/usr/bin/hdiutil', 'create', '-quiet', '-volname', app.stem, '-srcfolder', str(staging), '-ov',
                 '-format', 'UDZO', str(artifact)], check=True)
    if identity != AD_HOC:
        run(['/usr/bin/codesign', '--force', '--sign', identity, '--timestamp', str(artifact)], check=True)


def notarize_disk_image(dmg, profile, run=subprocess.run):
    """The .dmg is what is downloaded, so it gets its own ticket: submit, staple and ask Gatekeeper to open it."""
    submit(dmg, profile, run)
    run(['/usr/bin/xcrun', 'stapler', 'staple', str(dmg)], check=True)
    run(['/usr/sbin/spctl', '--assess', '--type', 'open', '--context', 'context:primary-signature', '--verbose',
         str(dmg)], check=True)


def manifest(product, facts, artifact, digest):
    """The manifest a download page reads. build_date is what a license compares with updates_until."""
    return {
        'manifest': MANIFEST_VERSION,
        'product': product,
        'version': facts['version'],
        'build': facts['build'],
        'bundle_id': facts['bundle_id'],
        'build_date': facts['build_date'],
        'built_at': facts['built_at'],
        'build_id': facts['build_id'],
        'platform': 'macos',
        'arch': facts['arch'],
        'minimum_system': facts['minimum_system'],
        'file': Path(artifact).name,
        'size': Path(artifact).stat().st_size,
        'sha256': digest,
        'signature': 'public',
        'notarized': True,
    }


def release(app, product, profile, out, identity, fmt='dmg', inner=(), nested=(), entitlements=None,
            team_requirement_paths=(), run=subprocess.run, window=None):
    """Sign with Developer ID, notarize, staple, pack, hash and write the manifest. Returns (artifact, manifest)."""
    if not PRODUCT.match(product or ''):
        raise SignError('the product key is lowercase letters, digits and dashes: %r' % product)
    if fmt not in FORMATS:
        raise SignError('the format is dmg or zip: %r' % fmt)
    if identity == AD_HOC:
        raise SignError('a release needs a Developer ID Application identity, not ad hoc')
    app = Path(app)
    if window:
        if fmt != 'dmg':
            raise SignError('only a dmg has a window')
        window_tool().check(window, app.stem)  # before signing and before Apple sees anything
    facts = bundle_facts(app)
    artifact, checksum, described = release_paths(out, app, product, facts['version'], fmt)
    taken = [p.name for p in (artifact, checksum, described) if p.exists()]
    if taken:
        raise SignError('release %s already exists (%s): raise the version, or move it away yourself'
                        % (facts['version'], ', '.join(taken)))
    Path(out).mkdir(parents=True, exist_ok=True)
    sign(app, identity, inner, nested, entitlements, True, team_requirement_paths, run)
    notarize(app, profile, run)
    try:
        pack(app, artifact, fmt, identity, run, window)
        if fmt == 'dmg':
            notarize_disk_image(artifact, profile, run)
        digest = sha256(artifact)
    except BaseException:
        if artifact.exists():
            artifact.unlink()
        raise
    checksum.write_text('%s  %s\n' % (digest, artifact.name), encoding='utf-8')
    text = json.dumps(manifest(product, facts, artifact, digest), indent=2, ensure_ascii=False) + '\n'
    partial = Path(str(described) + '.partial')
    partial.write_text(text, encoding='utf-8')
    os.replace(str(partial), str(described))
    return artifact, described


def main(argv=None):
    parser = argparse.ArgumentParser(description='Sign, notarize and release a macOS app of the suite.')
    commands = parser.add_subparsers(dest='command', required=True)

    def identity_options(command):
        command.add_argument('--identity', help="the app's own identity (name or SHA-1), before NU9VE_SIGN_IDENTITY")
        command.add_argument('--ad-hoc', action='store_true', help='sign ad hoc even if an identity exists')
        command.add_argument('--distribution', action='store_true',
                             help='Developer ID and a secure timestamp, for a build to notarize')

    show = commands.add_parser('identity', help='print the identity that sign would use')
    identity_options(show)
    def layout_options(command):
        command.add_argument('app')
        command.add_argument('--inner', action='append', default=[], help='a path inside the app to sign before it')
        command.add_argument('--nested', action='append', default=[],
                             help='a folder inside the app whose Mach-O files are all signed, deepest first')
        command.add_argument('--entitlements', help='entitlements for the app itself')
        command.add_argument('--team-requirement', action='append', default=[], metavar='PATH',
                             help='an --inner path (or . for the app) to sign with a designated requirement by team')

    def profile_option(command):
        command.add_argument('--profile', required=True,
                             help='notarytool keychain profile (xcrun notarytool store-credentials)')

    signer = commands.add_parser('sign', help='sign an .app inside out and verify it')
    layout_options(signer)
    identity_options(signer)
    notary = commands.add_parser('notarize', help='notarize, staple and assess a Developer ID app')
    notary.add_argument('app')
    profile_option(notary)
    releaser = commands.add_parser('release', help='sign with Developer ID, notarize and pack a built .app')
    layout_options(releaser)
    releaser.add_argument('--identity', help="the app's own Developer ID (name or SHA-1), before NU9VE_SIGN_IDENTITY")
    releaser.add_argument('--product', required=True, help='the product key, as licenses name it (e.g. myapp)')
    profile_option(releaser)
    releaser.add_argument('--out', required=True, help='the folder for the .dmg or .zip, its .sha256 and the manifest')
    releaser.add_argument('--format', choices=FORMATS, default='dmg')
    releaser.add_argument('--window', help='a folder with window.json and its picture, for the .dmg (nu9ve_dmg.py)')
    args = parser.parse_args(argv)

    try:
        if args.command == 'notarize':
            notarize(args.app, args.profile)
            print('Notarized and stapled: ' + args.app)
            return 0
        if args.command == 'release':
            identity, note = choose_identity(args.identity, distribution=True)
            print('Signing: ' + note, file=sys.stderr)
            artifact, described = release(args.app, args.product, args.profile, args.out, identity, args.format,
                                          args.inner, args.nested, args.entitlements, args.team_requirement,
                                          window=args.window)
            print('Released: %s\nManifest: %s' % (artifact, described))
            return 0
        identity, note = choose_identity(args.identity, ad_hoc=args.ad_hoc, distribution=args.distribution)
        if args.command == 'identity':
            print(identity if identity == AD_HOC or len(identity) == 40 else 'explicit')
            print('Signing: ' + note, file=sys.stderr)
            return 0
        print('Signing: ' + note, file=sys.stderr)
        if identity == AD_HOC:
            print('Warning: ad hoc changes with every build, so macOS asks for its permissions again.', file=sys.stderr)
        sign(args.app, identity, args.inner, args.nested, args.entitlements, args.distribution, args.team_requirement)
        print('Signed and verified: ' + args.app)
        return 0
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        print('nu9ve_sign: %s' % error, file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
