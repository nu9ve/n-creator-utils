"""Publishing an open app's release on GitHub from files each machine already built and signed.

Standard library only and Python 3.9, so an app runs its pinned copy with the system Python (`py -3 -I` on Windows).
GitHub goes through the `gh` command, signed in by the person: this script never sees a token.

    # On Windows, after packing: the .sha256 and the manifest beside the file (nu9ve_sign.py release does it on a Mac)
    py -3 -I nu9ve_release.py windows App-1.2.0-windows-x64.zip --product app --signature public --msix App.msix

    # On each machine, from the app's repo at the released commit: one draft per version, that nobody else sees
    python3 -I nu9ve_release.py upload --repo owner/app releases/app-1.2.0-macos.json --notes-file notes.md

    # On the Mac: download the draft and check it, then the same and make it public
    python3 -I nu9ve_release.py check   --repo owner/app --version 1.2.0 --platform macos --platform windows
    python3 -I nu9ve_release.py publish --repo owner/app --version 1.2.0 --platform macos --platform windows

The rules (docs/practices.md §2.2):

- One release per version, tag `v<version>`, with a file, its `.sha256` and its manifest per platform. Every file comes
  from the commit the tag will name: `upload` refuses a manifest whose build_id is of another one.
- `upload` writes only to a draft. A release that is already public takes a new platform only with --published, since
  its files are public at once. A file already there is never replaced without --replace.
- `check` and `publish` download what GitHub holds and compare it with the manifests: exactly the platforms named, the
  same product and version, the size and the SHA-256. On a Mac, Gatekeeper also has to accept the Mac file.
- `publish` refuses a private repo (nobody could download it), empty notes, a Mac file not notarized and a Windows file
  not signed by a public authority.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ElementTree
import zipfile
from pathlib import Path

MANIFEST_VERSION = 1
PLATFORMS = ('macos', 'windows')
SIGNATURES = ('public', 'development', 'none')
ARCHES = ('arm64', 'x64', 'universal')
PRODUCT = re.compile(r'^[a-z0-9][a-z0-9-]*$')
VERSION = re.compile(r'^[0-9][0-9A-Za-z.+-]*$')
REPO = re.compile(r'^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+$')
FILE = re.compile(r'^[A-Za-z0-9][A-Za-z0-9._+-]*$')
DIGEST = re.compile(r'^[0-9a-f]{64}$')
COMMIT = re.compile(r'^[0-9a-f]{40}$')
SHORT = re.compile(r'^[0-9a-f]{7,40}$')
FIELDS = 'isDraft,isPrerelease,targetCommitish,body,assets,url'


class ReleaseError(Exception):
    pass


def sha256(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for block in iter(lambda: handle.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def manifest_name(product, version, platform):
    return '%s-%s-%s.json' % (product, version, platform)


def read_manifest(path):
    """A manifest with every field the release needs, or ReleaseError."""
    path = Path(path)
    try:
        shown = json.loads(path.read_text(encoding='utf-8'))
    except (OSError, ValueError) as error:
        raise ReleaseError('%s cannot be read: %s' % (path.name, error))
    if not isinstance(shown, dict) or shown.get('manifest') != MANIFEST_VERSION:
        raise ReleaseError('%s is not a manifest of version %d' % (path.name, MANIFEST_VERSION))
    for name, pattern in (('product', PRODUCT), ('version', VERSION), ('file', FILE), ('sha256', DIGEST)):
        if not isinstance(shown.get(name), str) or not pattern.match(shown[name]):
            raise ReleaseError('%s: %s is missing or has another form' % (path.name, name))
    for name, values in (('platform', PLATFORMS), ('arch', ARCHES), ('signature', SIGNATURES)):
        if shown.get(name) not in values:
            raise ReleaseError('%s: %s must be one of %s' % (path.name, name, ', '.join(values)))
    if type(shown.get('size')) is not int or shown['size'] < 1:
        raise ReleaseError('%s: size is missing or not a positive integer' % path.name)
    if type(shown.get('notarized')) is not bool:
        raise ReleaseError('%s: notarized must be true or false' % path.name)
    if shown.get('build_id') is not None and not isinstance(shown['build_id'], str):
        raise ReleaseError('%s: build_id must be text or null' % path.name)
    if path.name != manifest_name(shown['product'], shown['version'], shown['platform']):
        raise ReleaseError('%s should be named %s' % (
            path.name, manifest_name(shown['product'], shown['version'], shown['platform'])))
    return shown


def files_of(shown):
    """What a platform adds to the release, the manifest last."""
    return [shown['file'], shown['file'] + '.sha256',
            manifest_name(shown['product'], shown['version'], shown['platform'])]


def check_files(folder, shown):
    """The file and its .sha256 in `folder` are the ones the manifest describes."""
    artifact, checksum = Path(folder) / shown['file'], Path(folder) / (shown['file'] + '.sha256')
    for path in (artifact, checksum):
        if not path.is_file():
            raise ReleaseError('%s is missing' % path.name)
    if artifact.stat().st_size != shown['size'] or sha256(artifact) != shown['sha256']:
        raise ReleaseError('%s is not the file its manifest describes' % shown['file'])
    if checksum.read_text(encoding='utf-8').split() != [shown['sha256'], shown['file']]:
        raise ReleaseError('%s does not match the manifest' % checksum.name)


# --- The Windows file -------------------------------------------------------------------------------------------------

def msix_facts(path):
    """Identity, version, architecture and minimum Windows from a package's AppxManifest.xml."""
    try:
        with zipfile.ZipFile(path) as package:
            root = ElementTree.fromstring(package.read('AppxManifest.xml'))
    except (OSError, KeyError, zipfile.BadZipFile, ElementTree.ParseError) as error:
        raise ReleaseError('%s is not a readable package: %s' % (Path(path).name, error))
    identity = root.find('{*}Identity')
    target = root.find('{*}Dependencies/{*}TargetDeviceFamily')
    if identity is None:
        raise ReleaseError('%s has no Identity' % Path(path).name)
    build = identity.get('Version') or ''
    if not re.match(r'^\d+\.\d+\.\d+\.\d+$', build):
        raise ReleaseError('%s: the package version must have four numbers: %r' % (Path(path).name, build))
    return {
        'version': build.rsplit('.', 1)[0],  # the fourth is the packing revision, not the release
        'build': build,
        'bundle_id': identity.get('Name') or '',
        'arch': (identity.get('ProcessorArchitecture') or '').lower(),
        'minimum_system': target.get('MinVersion') if target is not None else None,
    }


def describe_windows(artifact, product, signature, facts, built_at, build_id=None):
    """Writes `<file>.sha256` and the manifest beside a Windows file. Returns the manifest's path."""
    artifact = Path(artifact)
    if not artifact.is_file():
        raise ReleaseError('there is no file at %s' % artifact)
    if not PRODUCT.match(product or ''):
        raise ReleaseError('the product key is lowercase letters, digits and dashes: %r' % product)
    if not VERSION.match(facts.get('version') or ''):
        raise ReleaseError('the version is missing or not a version: %r' % facts.get('version'))
    try:
        day = datetime.date(*(int(part) for part in re.match(r'^(\d{4})-(\d\d)-(\d\d)(T\S+)?$', built_at).groups()[:3]))
    except (AttributeError, ValueError):
        raise ReleaseError('the build date is not an ISO 8601 date: %r' % built_at)
    digest = sha256(artifact)
    described = artifact.parent / manifest_name(product, facts['version'], 'windows')
    Path(str(artifact) + '.sha256').write_bytes(('%s  %s\n' % (digest, artifact.name)).encode())
    partial = Path(str(described) + '.partial')
    partial.write_bytes((json.dumps({
        'manifest': MANIFEST_VERSION,
        'product': product,
        'version': facts['version'],
        'build': facts.get('build') or '',
        'bundle_id': facts.get('bundle_id') or '',
        'build_date': day.isoformat(),
        'built_at': built_at,
        'build_id': build_id or None,
        'platform': 'windows',
        'arch': facts.get('arch') or 'x64',
        'minimum_system': facts.get('minimum_system') or None,
        'file': artifact.name,
        'size': artifact.stat().st_size,
        'sha256': digest,
        'signature': signature,
        'notarized': False,
    }, indent=2, ensure_ascii=False) + '\n').encode())
    os.replace(str(partial), str(described))
    return described


# --- GitHub -----------------------------------------------------------------------------------------------------------

class GitHub:
    """The few `gh` commands a release needs, on one repo."""

    def __init__(self, repo, run=subprocess.run):
        if not REPO.match(repo or ''):
            raise ReleaseError('the repo is owner/name: %r' % repo)
        self.repo, self.run = repo, run

    def call(self, *command):
        try:
            return self.run(('gh',) + command, capture_output=True, text=True, encoding='utf-8')
        except FileNotFoundError:
            raise ReleaseError('gh is not installed: https://cli.github.com')

    def ask(self, *command):
        result = self.call(*command)
        if result.returncode:
            raise ReleaseError('gh %s: %s' % (' '.join(command[:2]), result.stderr.strip()))
        return result.stdout

    def signed_in(self):
        if self.call('auth', 'status', '--hostname', 'github.com').returncode:
            raise ReleaseError('gh has no session on this machine: run `gh auth login` yourself, once')

    def release(self, tag):
        """The release of that tag, a draft too, or None."""
        result = self.call('release', 'view', tag, '--repo', self.repo, '--json', FIELDS)
        if result.returncode:
            if 'release not found' in result.stderr:
                return None
            raise ReleaseError('gh release view: ' + result.stderr.strip())
        return json.loads(result.stdout)

    def commit(self, name):
        """The commit a tag or a hash names on GitHub, or None."""
        result = self.call('api', 'repos/%s/commits/%s' % (self.repo, name), '--jq', '.sha')
        if result.returncode:
            if 'HTTP 422' in result.stderr or 'HTTP 404' in result.stderr:
                return None
            raise ReleaseError('gh api commits: ' + result.stderr.strip())
        return result.stdout.strip()

    def is_public(self):
        return json.loads(self.ask('repo', 'view', self.repo, '--json', 'visibility'))['visibility'] == 'PUBLIC'


def released_commit(github, tag, release):
    """The commit of a release: a draft keeps it as its target, a public one has its tag."""
    commit = release['targetCommitish'] if release['isDraft'] else github.commit(tag)
    if not COMMIT.match(commit or ''):
        raise ReleaseError('%s does not name an exact commit (%s): delete the draft and upload again' % (tag, commit))
    return commit


def check_build(shown, commit):
    """The manifest was built from `commit`. Without a build_id nobody can tell, and it is said."""
    build = shown.get('build_id')
    if not build:
        return '%s carries no build_id: nothing shows it was built from %s' % (shown['file'], commit[:7])
    if not SHORT.match(build):
        raise ReleaseError('%s was not built from a clean commit: %s' % (shown['file'], build))
    if not commit.startswith(build):
        raise ReleaseError('%s was built from %s and the release is of %s' % (shown['file'], build[:7], commit[:7]))
    return None


def upload(github, paths, commit, title=None, notes_file=None, replace=False, published=False):
    """Adds each manifest's files to the version's draft, creating it if needed. Returns (url, warnings)."""
    manifests = [(Path(path).parent, read_manifest(path)) for path in paths]
    if len({(shown['product'], shown['version']) for _, shown in manifests}) != 1:
        raise ReleaseError('one release is one product and one version')
    if len({shown['platform'] for _, shown in manifests}) != len(manifests):
        raise ReleaseError('two manifests of the same platform')
    if not COMMIT.match(commit or ''):
        raise ReleaseError('the commit must be a full hash: %r' % commit)
    warnings = []
    for folder, shown in manifests:
        check_files(folder, shown)
        warnings.append(check_build(shown, commit))
    tag = 'v' + manifests[0][1]['version']

    github.signed_in()
    if github.commit(commit) != commit:
        raise ReleaseError('%s is not on GitHub: push it first' % commit[:7])
    release = github.release(tag)
    if release is None:
        tagged = github.commit(tag)
        if tagged not in (None, commit):
            raise ReleaseError('the tag %s already names %s, not %s' % (tag, tagged[:7], commit[:7]))
        notes = ['--notes-file', str(notes_file)] if notes_file else ['--notes', '']
        github.ask('release', 'create', tag, '--repo', github.repo, '--draft', '--target', commit,
                   '--title', title or tag, *notes)
        release = github.release(tag)
        if release is None or not release['isDraft']:
            raise ReleaseError('GitHub did not keep %s as a draft' % tag)
    else:
        if not release['isDraft'] and not published:
            raise ReleaseError('%s is already public: --published adds these files, public at once' % tag)
        existing = released_commit(github, tag, release)
        if existing != commit:
            raise ReleaseError('%s is of %s, not %s: every platform is built from the same commit'
                               % (tag, existing[:7], commit[:7]))
        edits = (['--title', title] if title else []) + (['--notes-file', str(notes_file)] if notes_file else [])
        if edits:
            github.ask('release', 'edit', tag, '--repo', github.repo, *edits)

    held = {asset['name']: asset for asset in release['assets']}
    pending = []
    for folder, shown in manifests:
        for name in files_of(shown):
            path = Path(folder) / name
            asset = held.get(name)
            if asset and asset.get('digest') == 'sha256:' + sha256(path):
                continue
            if asset and not replace:
                raise ReleaseError('%s already has another %s: --replace overwrites it' % (tag, name))
            pending.append(str(path))
    for path in pending:  # one at a time and the manifest last, so it is only there once its file is
        github.ask('release', 'upload', tag, path, '--repo', github.repo, *(['--clobber'] if replace else []))
    return release['url'], [warning for warning in warnings if warning]


def gatekeeper(artifact, run=subprocess.run):
    """macOS accepts the downloaded file: its ticket is stapled and Gatekeeper opens it."""
    def ask(*command):
        result = run(command, capture_output=True, text=True)
        if result.returncode:
            raise ReleaseError('macOS refuses %s: %s' % (artifact.name, (result.stderr or result.stdout).strip()))

    if artifact.suffix == '.dmg':
        ask('/usr/bin/xcrun', 'stapler', 'validate', str(artifact))
        ask('/usr/sbin/spctl', '--assess', '--type', 'open', '--context', 'context:primary-signature', str(artifact))
        return
    with tempfile.TemporaryDirectory(prefix='nu9ve-release-app-') as folder:
        ask('/usr/bin/ditto', '-x', '-k', str(artifact), folder)
        apps = sorted(Path(folder).glob('*.app'))
        if len(apps) != 1:
            raise ReleaseError('%s must hold one .app' % artifact.name)
        ask('/usr/bin/xcrun', 'stapler', 'validate', str(apps[0]))
        ask('/usr/sbin/spctl', '--assess', '--type', 'execute', str(apps[0]))


def check(github, version, platforms, system=sys.platform, run=subprocess.run):
    """Downloads the release and checks it whole. Returns (release, manifests, warnings, reasons not to publish)."""
    if not VERSION.match(version or ''):
        raise ReleaseError('not a version: %r' % version)
    tag, wanted = 'v' + version, sorted(set(platforms))
    github.signed_in()
    release = github.release(tag)
    if release is None:
        raise ReleaseError('there is no release %s in %s' % (tag, github.repo))
    commit = released_commit(github, tag, release)
    with tempfile.TemporaryDirectory(prefix='nu9ve-release-') as folder:
        if release['assets']:
            github.ask('release', 'download', tag, '--repo', github.repo, '--dir', folder)
        manifests = [read_manifest(path) for path in sorted(Path(folder).glob('*.json'))]
        found = sorted(shown['platform'] for shown in manifests)
        if found != wanted:
            raise ReleaseError('%s has %s and you asked for %s' % (tag, ', '.join(found) or 'no platform', ', '.join(wanted)))
        if {shown['version'] for shown in manifests} != {version} or len({shown['product'] for shown in manifests}) != 1:
            raise ReleaseError('the manifests of %s are not of one product and that version' % tag)
        extra = {path.name for path in Path(folder).iterdir()} - {name for shown in manifests for name in files_of(shown)}
        if extra:
            raise ReleaseError('%s has files no manifest names: %s' % (tag, ', '.join(sorted(extra))))
        warnings, reasons = [], []
        for shown in manifests:
            check_files(folder, shown)
            warnings.append(check_build(shown, commit))
            if shown['signature'] != 'public':
                reasons.append('%s is not signed for the public (%s)' % (shown['file'], shown['signature']))
            if shown['platform'] == 'macos':
                if not shown['notarized']:
                    reasons.append('%s is not notarized' % shown['file'])
                elif system == 'darwin':
                    gatekeeper(Path(folder) / shown['file'], run)
                else:
                    reasons.append('%s has to be checked by Gatekeeper: publish from a Mac' % shown['file'])
    if not (release['body'] or '').strip():
        reasons.append('%s has no notes: upload again with --notes-file' % tag)
    if release['isPrerelease']:
        reasons.append('%s is marked as a prerelease' % tag)
    if not github.is_public():
        reasons.append('%s is private: nobody could download it' % github.repo)
    return release, manifests, [warning for warning in warnings if warning], reasons


def publish(github, version, platforms, system=sys.platform, run=subprocess.run):
    """Checks the draft and makes it public. Returns (url, manifests, warnings)."""
    release, manifests, warnings, reasons = check(github, version, platforms, system, run)
    if reasons:
        raise ReleaseError('not published:\n  ' + '\n  '.join(reasons))
    tag = 'v' + version
    if release['isDraft']:
        github.ask('release', 'edit', tag, '--repo', github.repo, '--draft=false')
        release = github.release(tag)
        if release is None or release['isDraft']:
            raise ReleaseError('GitHub still shows %s as a draft' % tag)
    return release['url'], manifests, warnings


def head(run=subprocess.run):
    result = run(('git', 'rev-parse', 'HEAD'), capture_output=True, text=True)
    if result.returncode:
        raise ReleaseError("run it in the app's repo, or pass --commit")
    return result.stdout.strip()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Describe, upload, check and publish an open app's release.")
    commands = parser.add_subparsers(dest='command', required=True)

    windows = commands.add_parser('windows', help='write the .sha256 and the manifest of a Windows file')
    windows.add_argument('file')
    windows.add_argument('--product', required=True, help='the product key (e.g. myapp)')
    windows.add_argument('--signature', required=True, choices=SIGNATURES,
                         help='public: by an authority Windows trusts; development: self-signed')
    windows.add_argument('--msix', help='read the version, identity and minimum system from this package')
    windows.add_argument('--version', help='without --msix')
    windows.add_argument('--bundle-id', default='', help='without --msix')
    windows.add_argument('--minimum-system', help='without --msix')
    windows.add_argument('--arch', choices=ARCHES, default='x64', help='without --msix')
    windows.add_argument('--built-at', help='when the app was built, ISO 8601 (now if missing)')
    windows.add_argument('--build-id', help='the commit it was built from')

    uploader = commands.add_parser('upload', help="add files to the version's draft")
    uploader.add_argument('manifests', nargs='+', metavar='manifest', help='each beside its file and .sha256')
    uploader.add_argument('--commit', help="the released commit, a full hash (the repo's HEAD if missing)")
    uploader.add_argument('--title')
    uploader.add_argument('--notes-file')
    uploader.add_argument('--replace', action='store_true', help='overwrite files of the same name')
    uploader.add_argument('--published', action='store_true', help='add to a release that is already public')
    checker = commands.add_parser('check', help='download the release and check it, changing nothing')
    publisher = commands.add_parser('publish', help='check the draft and make it public')
    for command in (checker, publisher):
        command.add_argument('--version', required=True)
        command.add_argument('--platform', action='append', required=True, choices=PLATFORMS,
                             help='each platform the release must have, no more and no less')
    for command in (uploader, checker, publisher):
        command.add_argument('--repo', required=True, help='owner/name')
    args = parser.parse_args(argv)

    try:
        if args.command == 'windows':
            facts = msix_facts(args.msix) if args.msix else {
                'version': args.version, 'build': args.version, 'bundle_id': args.bundle_id, 'arch': args.arch,
                'minimum_system': args.minimum_system}
            built = args.built_at or datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
            print('Manifest: %s' % describe_windows(args.file, args.product, args.signature, facts, built, args.build_id))
            return 0
        github = GitHub(args.repo)
        warnings, reasons = [], []
        if args.command == 'upload':
            url, warnings = upload(github, args.manifests, args.commit or head(), args.title, args.notes_file,
                                   args.replace, args.published)
            print('Uploaded: ' + url)
        elif args.command == 'publish':
            url, manifests, warnings = publish(github, args.version, args.platform)
            print('Public: ' + url)
        else:
            release, manifests, warnings, reasons = check(github, args.version, args.platform)
            print('%s: %s' % ('Draft' if release['isDraft'] else 'Public', release['url']))
        if args.command != 'upload':
            for shown in manifests:
                print('  %s %s  %s' % (shown['platform'], shown['arch'], shown['file']))
        for line in warnings:
            print('Warning: ' + line, file=sys.stderr)
        for line in reasons:
            print('Cannot be published: ' + line, file=sys.stderr)
        return 1 if reasons else 0
    except ReleaseError as error:
        print('nu9ve_release: %s' % error, file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
