#!/usr/bin/env python3
"""Build a reviewable .app: the native window, the Rust engine and the suite agent. No Python since F5 (g)."""
import argparse
import datetime
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

# Signing is the suite's (nu9ve/core scripts/nu9ve_sign.py, practices §2.1), from the pinned copy. No __pycache__ in
# vendor/: sync-core.sh --check would refuse it.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'vendor' / 'nu9ve-core' / 'scripts'))
import nu9ve_sign  # noqa: E402

VERSION = '0.2.0'

# What the core's make-icons.py needs (its header): two Python modules in *this* interpreter, since it runs with
# sys.executable, and two Homebrew tools. Checked before building so a missing piece fails in a second with a
# clear message, not at the end of a release build. Several python3 live on a Mac (the repo's .venv, Xcode's
# /usr/bin/python3, Homebrew, Miniforge, pyenv) and not all have them; this happened more than once (2026-12-08).
ICON_MODULES = {'PIL': 'Pillow', 'fontTools': 'fonttools'}
ICON_TOOLS = {'rsvg-convert': 'librsvg', 'magick': 'imagemagick'}


def icon_tool_problems(find_spec=importlib.util.find_spec, which=shutil.which, python=sys.executable, others=None):
    """Plain sentences on what make-icons.py lacks here; empty when everything is in place."""
    problems = []
    modules = [package for module, package in ICON_MODULES.items() if find_spec(module) is None]
    if modules:
        candidates = others if others is not None else other_pythons(python)
        line = python + ' lacks ' + ' and '.join(modules) + '. '
        if candidates: line += 'This python3 on PATH has them: run the script with ' + candidates[0] + '. '
        line += 'Or install them in this one: ' + python + ' -m pip install ' + ' '.join(modules) + '.'
        problems.append(line)
    for tool, formula in ICON_TOOLS.items():
        if which(tool) is None:
            problems.append(tool + ' is not on PATH (brew install ' + formula + ').')
    return problems


def other_pythons(current):
    """python3 on PATH, in PATH order, other than this one, that have the icon modules."""
    seen, found = {Path(current).resolve()}, []
    for folder in os.environ.get('PATH', '').split(os.pathsep):
        candidate = Path(folder) / 'python3'
        if not candidate.is_file() or not os.access(candidate, os.X_OK): continue
        resolved = candidate.resolve()
        if resolved in seen: continue
        seen.add(resolved)
        probe = subprocess.run([str(candidate), '-I', '-c', 'import ' + ', '.join(ICON_MODULES)], capture_output=True)
        if probe.returncode == 0: found.append(str(candidate))
    return found


def require_icon_tools():
    problems = icon_tool_problems()
    if problems:
        sys.exit('Cannot build the app icons (vendor/nu9ve-core/brand/scripts/make-icons.py):\n  - '
                 + '\n  - '.join(problems))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--output', required=True, help='New .app path; an existing output is never removed')
    parser.add_argument('--configuration', choices=['debug', 'release'], default='release')
    parser.add_argument('--skip-build', action='store_true')
    parser.add_argument('--identity', help='Signing identity (Apple Development or Developer ID, by name or SHA-1); ad-hoc if omitted')
    parser.add_argument('--screens', action='store_true',
                        help='The app of the screen catalog (docs/development.md): debug, no engine, no agent, its own bundle id')
    args = parser.parse_args()
    if args.screens: args.configuration = 'debug'  # the demo data is compiled only in debug
    repo = Path(__file__).resolve().parents[1]
    output = Path(args.output).absolute()
    if output.exists() or output.is_symlink(): parser.error('Output exists; choose a new artifact path')
    require_icon_tools()
    if not args.skip_build:
        subprocess.run(['swift', 'build', '--package-path', str(repo / 'native/Nuun'), '-c', args.configuration], check=True)
    result = subprocess.run(['swift', 'build', '--package-path', str(repo / 'native/Nuun'), '-c', args.configuration, '--show-bin-path'],
                            check=True, capture_output=True, text=True)
    binary = Path(result.stdout.strip()) / 'Nuun'
    if not binary.is_file(): parser.error('Build the native executable first')
    contents = output / 'Contents'
    executable_dir = contents / 'MacOS'; executable_dir.mkdir(parents=True)
    resources = contents / 'Resources'; resources.mkdir()
    # nu9ve-icon-v1 §4: the two icons come from the core's generator in the pinned copy, run here into a temporary
    # folder; nothing generated is kept in git. The bundle's icon is the Bender; the original and the menu bar
    # template go as resources (AppIconSwitcher, §6).
    with tempfile.TemporaryDirectory(prefix='nuun-icons-') as temporary:
        subprocess.run([sys.executable, '-I', str(repo / 'vendor/nu9ve-core/brand/scripts/make-icons.py'), 'nuun',
                        '--out', temporary], check=True, stdout=subprocess.DEVNULL)
        icons = Path(temporary) / 'nuun'
        shutil.copy2(icons / 'bender/AppIcon.icns', resources / 'AppIcon.icns')
        shutil.copy2(icons / 'original/AppIcon.icns', resources / 'AppIconOriginal.icns')
        shutil.copy2(icons / 'bender/template-18.png', resources / 'MenuBarTemplate.png')
        shutil.copy2(icons / 'bender/template-36.png', resources / 'MenuBarTemplate@2x.png')
        # §6: the title bar's mark, a vector template the bar tints (BrandMark in AppIcons.swift).
        shutil.copy2(icons / 'bender/mark.pdf', resources / 'WindowMark.pdf')
    shutil.copy2(binary, executable_dir / 'Nuun')
    # Spanish is the development language (keys); other languages ship as .lproj tables.
    for table in sorted((repo / 'native/Nuun/Localization').glob('*.lproj')):
        shutil.copytree(table, resources / table.name)
    if args.screens:
        # Never the installed app's identity, nor its `nuun://`: the system must not take this bundle for nüün.
        info = {'CFBundleIdentifier': 'app.nu9ve.media.screens', 'CFBundleName': 'nüün', 'CFBundleExecutable': 'Nuun',
                'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': VERSION, 'CFBundleVersion': '1',
                'LSMinimumSystemVersion': '15.0', 'CFBundleDevelopmentRegion': 'es', 'CFBundleLocalizations': ['es', 'en'],
                'LSUIElement': True, 'CFBundleIconFile': 'AppIcon.icns', 'NSHighResolutionCapable': True}
        (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
        nu9ve_sign.sign(output, nu9ve_sign.AD_HOC, inner=[], nested=[])
        print(json.dumps({'app': str(output), 'screens_only': True, 'rust_engine': False, 'suite_agent': False}, indent=2))
        return
    backend = resources / 'backend'; backend.mkdir()
    # The Rust engine answers every read and write (F5 e); the bundle carries no Python, media/ nor manager/ (F5 g).
    subprocess.run(['cargo', 'build', '--release', '--offline', '--manifest-path', str(repo / 'engine/Cargo.toml')], check=True)
    engine = backend / 'nuun-engine'
    shutil.copy2(repo / 'engine/target/release/nuun-engine', engine)
    engine.chmod(0o755)
    subprocess.run([str(engine), '--version'], check=True, capture_output=True)
    # The suite agent's binary (nu9ve-agent-v1), from the pinned core and engine/Cargo.lock. The app runs
    # `nu9ve agent install --by nuun --auto` and `agent state` at launch and, when the person asks in Settings,
    # `agent install --by nuun`; never `serve`.
    subprocess.run(['cargo', 'build', '--release', '--offline', '--manifest-path', str(repo / 'engine/Cargo.toml'),
                    '-p', 'nu9ve-mcp', '--bin', 'nu9ve'], check=True)
    agent = backend / 'nu9ve'
    shutil.copy2(repo / 'engine/target/release/nu9ve', agent)
    agent.chmod(0o755)
    subprocess.run([str(agent), '--version'], check=True, capture_output=True)
    fingerprint = hashlib.sha256()
    inputs = [repo / name for name in ['scripts/build_media_app.py', 'native/Nuun/Package.swift',
                                        'vendor/nu9ve-core/swift/Package.swift', 'vendor/nu9ve-core/brand/fonts.json']]
    inputs.extend(p for folder in ('vendor/nu9ve-core/brand/scripts', 'vendor/nu9ve-core/brand/sources')
                  for p in (repo / folder).rglob('*') if p.is_file())
    for folder in ['native/Nuun/Sources', 'native/Nuun/Localization',
                   'vendor/nu9ve-core/swift/Sources/Nu9veTheme']:
        inputs.extend(p for p in (repo / folder).rglob('*') if p.suffix in {'.swift', '.strings', '.stringsdict'})
    inputs.extend(p for p in (repo / 'engine').rglob('*') if 'target' not in p.relative_to(repo / 'engine').parts
                  and (p.suffix in {'.rs', '.json'} or p.name in {'Cargo.toml', 'Cargo.lock', 'rust-toolchain.toml'}))
    inputs.extend(p for p in (repo / 'vendor/nu9ve-core/rust').rglob('*') if p.suffix == '.rs' or p.name == 'Cargo.toml')
    for path in sorted(inputs):
        fingerprint.update(str(path.relative_to(repo)).encode()); fingerprint.update(b'\0'); fingerprint.update(path.read_bytes())
    build_id = fingerprint.hexdigest()[:12]
    info = {'CFBundleIdentifier': 'app.nu9ve.media', 'CFBundleName': 'nüün', 'CFBundleDisplayName': 'nüün',
            'CFBundleExecutable': 'Nuun', 'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': VERSION,
            'CFBundleVersion': '1', 'LSMinimumSystemVersion': '15.0', 'CFBundleDevelopmentRegion': 'es', 'CFBundleLocalizations': ['es', 'en'], 'LSUIElement': True,
            'CFBundleIconFile': 'AppIcon.icns', 'LSApplicationCategoryType': 'public.app-category.productivity',
            'NSHumanReadableCopyright': '© 2026 nu9ve',
            'LSHasLocalizedDisplayName': True, 'Nu9veSearchAliases': ['nuun', 'nun', 'creator utils'],
            'NSHighResolutionCapable': True, 'NSRemovableVolumesUsageDescription': 'Respaldar y organizar media de tus tarjetas y discos elegidos.',
            # nu9ve-mcp-v1 §2 «Mostrar»: `nuun://show?view=…` (ShowRequest.swift, docs/mcp.md).
            'CFBundleURLTypes': [{'CFBundleURLName': 'app.nu9ve.media.show', 'CFBundleURLSchemes': ['nuun']}],
            'Nu9veBuildID': build_id, 'Nu9veBuildDate': datetime.datetime.now(datetime.timezone.utc).isoformat()}
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    identity = args.identity or nu9ve_sign.AD_HOC
    # Inside out, as the core signs: the engine and the agent, then the app; hardened runtime, then
    # `codesign --verify --deep --strict`.
    inner = [str(path.relative_to(output)) for path in (engine, agent)]
    # The agent (xyz.nu9ve.agent) keeps the device key in the keychain, which trusts code by its designated
    # requirement: by team, not by certificate name, so a renewed certificate, another Mac's Apple Development or
    # Developer ID never ask again (practices §2.1, --team-requirement). Ad hoc has no team and keeps the default.
    nu9ve_sign.sign(output, identity, inner=inner, nested=[],
                    team_requirement_paths=[str(agent.relative_to(output))])
    print(json.dumps({'app': str(output), 'python': False, 'rust_engine': True, 'suite_agent': True,
                      # A stable identity may be Apple Development, which is not Developer ID: only a name says so.
                      'signed_with_identity': bool(args.identity),
                      'developer_id_signed': 'Developer ID' in (args.identity or ''),
                      'notarized': False, 'release_ready': False, 'remaining_gates': ['camera/device validation', 'GUI acceptance', 'notarization and Gatekeeper acceptance']}, indent=2))


if __name__ == '__main__': main()
