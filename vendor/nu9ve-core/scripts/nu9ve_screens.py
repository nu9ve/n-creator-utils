#!/usr/bin/env python3
"""The screens of an app: its catalog, its captures in every theme and a page to review them (contracts/nu9ve-screens-v1.md).

    nu9ve_screens.py check   [--catalog screens.json]
    nu9ve_screens.py capture --app <executable or .app> [--screens a,b] [--themes glass,win9x] [--modes light] [--no-clips]
    nu9ve_screens.py status  [--json]
    nu9ve_screens.py view    [<captures>...] [--open | --static]
    nu9ve_screens.py reference
    nu9ve_screens.py branch
    nu9ve_screens.py bring   [--remote origin]

Run it from the app's repo. Only `bring` uses the network, and nothing here pushes. Python 3.9 and git; `cwebp` for the
images and `ffmpeg` for the clips. Texts are in Spanish: a person reads them.
"""

import argparse
import datetime
import hashlib
import http.server
import json
import os
import plistlib
import re
import secrets
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import webbrowser
from pathlib import Path
from urllib.parse import quote, unquote, urlsplit

CATALOG = 'nu9ve-screens/1'
PLAN = 'nu9ve-screens-plan/1'
RESULT = 'nu9ve-screens-result/1'
INDEX = 'nu9ve-screens-index/1'
COMMENTS = 'nu9ve-screens-comments/1'

PLATFORMS = ('macos', 'windows')
MODES = ('light', 'dark')
IMPORTANCE = ('main', 'secondary', 'detail')
USES = ('reference', 'product')
UPDATE_AFTER = 4
BRANCH = 'capturas'
WIDTH = 1600
QUALITY = 82
# Per clip: a README loads its GIF whole; the web page's MP4 can be longer to load, not bigger to look at.
GIF_LIMIT = 2_000_000
MP4_LIMIT = 1_500_000

# What an app needs to open, and nothing else of who captures: a variable that points to other data, engines or
# accounts would end in the pictures. The rest comes from the catalog's `qa.env`.
ENVIRONMENT = {
    'PATH', 'HOME', 'USER', 'LOGNAME', 'SHELL', 'TMPDIR', 'LANG', 'LC_ALL', 'LC_CTYPE', '__CF_USER_TEXT_ENCODING',
    # Windows
    'SYSTEMROOT', 'SYSTEMDRIVE', 'WINDIR', 'COMSPEC', 'PATHEXT', 'TEMP', 'TMP', 'USERPROFILE', 'HOMEDRIVE', 'HOMEPATH',
    'APPDATA', 'LOCALAPPDATA', 'PROGRAMDATA', 'ALLUSERSPROFILE', 'PUBLIC', 'PROGRAMFILES', 'PROGRAMFILES(X86)',
    'PROGRAMW6432', 'COMMONPROGRAMFILES', 'COMMONPROGRAMFILES(X86)', 'COMMONPROGRAMW6432', 'USERNAME', 'USERDOMAIN',
    'COMPUTERNAME', 'OS', 'NUMBER_OF_PROCESSORS', 'PROCESSOR_ARCHITECTURE', 'PROCESSOR_IDENTIFIER', 'PSMODULEPATH',
    'DOTNET_ROOT'}

APP = re.compile(r'[a-z][a-z0-9-]{0,31}')
SCREEN = re.compile(r'(?=.{1,64}$)[a-z][a-z0-9]*([.-][a-z0-9]+)*')
THEME = re.compile(r'[A-Za-z][A-Za-z0-9]{0,31}')
VARIABLE = re.compile(r'[A-Z][A-Z0-9_]{0,63}')


class Problem(Exception):
    """Something the person has to fix; its text is the whole message."""


# ------------------------------------------------------------------------------------------------------- catalog (§1)

def _is_number(value, low, high):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and low <= value <= high


def _is_text(value, limit=120):
    return isinstance(value, str) and 0 < len(value.strip()) <= limit


def _subset(value, allowed):
    return (isinstance(value, list) and value and all(isinstance(v, str) and v in allowed for v in value)
            and len(set(value)) == len(value))


def _bad_glob(glob):
    return (not _is_text(glob, 300) or glob.startswith(('/', '~', ':', '!')) or '\\' in glob or ':' in glob
            or '..' in glob.split('/'))


def problems(catalog):
    """Every problem of a catalog as `<where>: <code>`, in order; empty when it is valid. Unknown keys are a problem:
    a person writes this file, and a misspelt key would be ignored in silence."""
    found = []

    def bad(where, code):
        found.append('%s: %s' % (where, code))

    def unknown(where, value, keys):
        for key in value:
            if key not in keys:
                bad(where + key, 'unknown_key')

    if not isinstance(catalog, dict):
        return ['catalog: not_an_object']
    if catalog.get('contract') != CATALOG:
        return ['contract: bad_contract']
    unknown('', catalog, ('contract', 'app', 'name', 'themes', 'reference', 'update_after', 'qa', 'screens'))
    if not isinstance(catalog.get('app'), str) or not APP.fullmatch(catalog['app']):
        bad('app', 'bad_id')
    if 'name' in catalog and not _is_text(catalog['name']):
        bad('name', 'bad_text')
    after = catalog.get('update_after', UPDATE_AFTER)
    if not isinstance(after, int) or not _is_number(after, 1, 1000):
        bad('update_after', 'bad_number')

    looks = set()
    themes = catalog.get('themes')
    if not isinstance(themes, list) or not themes:
        bad('themes', 'missing')
        themes = []
    seen = set()
    for i, theme in enumerate(themes):
        where = 'themes[%d].' % i
        if not isinstance(theme, dict):
            bad(where[:-1], 'not_an_object')
            continue
        unknown(where, theme, ('id', 'name', 'modes'))
        id_ = theme.get('id')
        if not isinstance(id_, str) or not THEME.fullmatch(id_):
            bad(where + 'id', 'bad_id')
            continue
        # The id names a folder, and macOS and Windows do not tell case apart.
        if id_.lower() in seen:
            bad(where + 'id', 'repeated')
        seen.add(id_.lower())
        if 'name' in theme and not _is_text(theme['name']):
            bad(where + 'name', 'bad_text')
        if 'modes' in theme and not _subset(theme['modes'], MODES):
            bad(where + 'modes', 'bad_choice')
        else:
            looks.update((id_, mode) for mode in theme.get('modes', MODES))

    if 'reference' in catalog:
        reference = catalog['reference']
        if not isinstance(reference, dict) or set(reference) != {'theme', 'mode'}:
            bad('reference', 'bad_look')
        elif looks and (str(reference['theme']), str(reference['mode'])) not in looks:
            bad('reference', 'unknown_look')

    if 'qa' in catalog:
        qa = catalog['qa']
        if not isinstance(qa, dict):
            bad('qa', 'not_an_object')
        else:
            unknown('qa.', qa, ('env', 'args'))
            env = qa.get('env', {})
            if not isinstance(env, dict) or not all(VARIABLE.fullmatch(k) and isinstance(v, str) for k, v in env.items()):
                bad('qa.env', 'bad_env')
            args = qa.get('args', [])
            if not isinstance(args, list) or not all(isinstance(a, str) for a in args):
                bad('qa.args', 'bad_args')

    screens = catalog.get('screens')
    if not isinstance(screens, list) or not screens:
        bad('screens', 'missing')
        screens = []
    ids = [s.get('id') for s in screens if isinstance(s, dict)]
    parents = {}
    for i, screen in enumerate(screens):
        where = 'screens[%d].' % i
        if not isinstance(screen, dict):
            bad(where[:-1], 'not_an_object')
            continue
        unknown(where, screen, ('id', 'name', 'parent', 'importance', 'platforms', 'files', 'size', 'real_window',
                                'clip', 'use'))
        id_ = screen.get('id')
        if not isinstance(id_, str) or not SCREEN.fullmatch(id_):
            bad(where + 'id', 'bad_id')
        elif id_ in parents:
            bad(where + 'id', 'repeated')
        else:
            parents[id_] = screen.get('parent')
        if not _is_text(screen.get('name')):
            bad(where + 'name', 'bad_text')
        if 'parent' in screen and screen['parent'] not in ids:
            bad(where + 'parent', 'unknown_screen')
        if 'importance' in screen and screen['importance'] not in IMPORTANCE:
            bad(where + 'importance', 'bad_choice')
        if 'platforms' in screen and not _subset(screen['platforms'], PLATFORMS):
            bad(where + 'platforms', 'bad_choice')
        if 'use' in screen and not _subset(screen['use'], USES):
            bad(where + 'use', 'bad_choice')
        if 'files' in screen:
            files = screen['files']
            if not isinstance(files, dict) or not files:
                bad(where + 'files', 'bad_files')
            else:
                for platform, globs in files.items():
                    if platform not in PLATFORMS:
                        bad(where + 'files.' + platform, 'unknown_key')
                    elif not isinstance(globs, list) or not globs or any(_bad_glob(g) for g in globs):
                        bad(where + 'files.' + platform, 'bad_glob')
        if 'size' in screen:
            size = screen['size']
            if not isinstance(size, list) or len(size) != 2 or not all(_is_number(n, 100, 8000) for n in size):
                bad(where + 'size', 'bad_size')
        if 'real_window' in screen and not isinstance(screen['real_window'], bool):
            bad(where + 'real_window', 'bad_bool')
        if 'clip' in screen and not _is_number(screen['clip'], 3, 6):
            bad(where + 'clip', 'bad_seconds')
    for id_ in parents:
        at, steps = id_, 0
        while isinstance(at, str) and at in parents and steps <= len(parents):
            at, steps = parents[at], steps + 1
        if steps > len(parents):
            bad(id_, 'parent_cycle')
    return found


def load_catalog(path):
    try:
        catalog = json.loads(Path(path).read_text('utf-8'))
    except FileNotFoundError:
        raise Problem('No hay catálogo en %s.' % path)
    except ValueError as error:
        raise Problem('%s no es JSON: %s' % (path, error))
    found = problems(catalog)
    if found:
        raise Problem('El catálogo %s no vale:\n  %s' % (path, '\n  '.join(found)))
    return catalog


def looks_of(catalog):
    return [(t['id'], mode) for t in catalog['themes'] for mode in MODES if mode in t.get('modes', MODES)]


def screens_of(catalog, platform):
    return [s for s in catalog['screens'] if platform in s.get('platforms', PLATFORMS)]


# ----------------------------------------------------------------------------------------------------------- git (§4)

def git(repo, *args, data=None, env=None, check=True):
    done = subprocess.run(['git', '-C', str(repo)] + list(args), input=data, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, env=env)
    if check and done.returncode:
        raise Problem('git %s: %s' % (args[0], done.stderr.decode('utf-8', 'replace').strip()))
    return done.stdout if done.returncode == 0 else None


def repo_of(path):
    folder = Path(path).resolve()
    top = git(folder if folder.is_dir() else folder.parent, 'rev-parse', '--show-toplevel', check=False)
    if top is None:
        raise Problem('%s no está en un repo de git.' % path)
    return Path(top.decode('utf-8').strip())


def head(repo):
    out = git(repo, 'rev-parse', '--verify', 'HEAD', check=False)
    return out.decode().strip() if out else ''


def screen_files(repo, screen, platform):
    """What draws a screen now, `{path: blob}`, and the globs that match nothing. The content comes from the working
    copy, so an uncommitted change counts, and a rebase that keeps the content does not."""
    files, dead = {}, []
    for glob in screen.get('files', {}).get(platform, []):
        out = git(repo, 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', ':(top,glob)' + glob)
        found = [p for p in out.decode('utf-8').split('\0') if p and (repo / p).is_file()]
        if not found:
            dead.append(glob)
        files.update(dict.fromkeys(found))
    if files:
        paths = sorted(files)
        blobs = git(repo, 'hash-object', '--stdin-paths', data=('\n'.join(paths) + '\n').encode('utf-8'))
        files = dict(zip(paths, blobs.decode().split()))
    return files, dead


def digest_of(files):
    if not files:
        return ''
    text = ''.join('%s %s\n' % (blob, path) for path, blob in sorted(files.items()))
    return hashlib.sha256(text.encode('utf-8')).hexdigest()[:16]


def pinned_core(repo):
    """The commit of nu9ve/core that the app pins, or '' (README, «Cómo lo usa una app»)."""
    try:
        source = (repo / 'vendor' / 'nu9ve-core' / 'SOURCE').read_text('utf-8')
    except OSError:
        return ''
    match = re.search(r'^commit=([0-9a-f]{40})$', source, re.M)
    return match.group(1) if match else ''


def build_of(app):
    """The content of the built app: its executable and the libraries next to it, where some builds leave the code."""
    digest = hashlib.sha256()
    for path in sorted(app.parent.iterdir()):
        if path == app or path.suffix.lower() in ('.dylib', '.dll') and path.is_file():
            digest.update(path.name.encode('utf-8') + b'\0' + hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()[:16]


def changed_since(repo, commit, files):
    """The files that differ from `commit`, to say why a screen changed. Empty when git no longer has the commit."""
    if not commit or not files:
        return []
    out = git(repo, 'ls-tree', '-r', '-z', '--full-tree', commit, check=False)
    if out is None:
        return []
    then = {}
    for line in out.decode('utf-8').split('\0'):
        if line:
            meta, path = line.split('\t', 1)
            then[path] = meta.split()[2]
    return [path for path, blob in sorted(files.items()) if then.get(path) != blob]


# --------------------------------------------------------------------------------------------------------- index (§4)

def read_index(folder, platform):
    try:
        index = json.loads((Path(folder) / platform / 'index.json').read_text('utf-8'))
    except FileNotFoundError:
        return None
    except ValueError as error:
        raise Problem('%s/%s/index.json no es JSON: %s' % (folder, platform, error))
    if index.get('contract') != INDEX:
        raise Problem('%s/%s/index.json no es %s.' % (folder, platform, INDEX))
    for shot in index['shots']:
        clip = shot.get('clip') or {}
        for file in (shot['file'], clip.get('mp4'), clip.get('gif')):
            # A branch comes from elsewhere: its index only names files of its own folder.
            if file and (file.startswith('/') or '..' in file.split('/') or '\\' in file or ':' in file):
                raise Problem('El índice nombra un archivo fuera de su carpeta: %s' % file)
    return index


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=str(path.parent))
    with os.fdopen(handle, 'w', encoding='utf-8', newline='\n') as file:
        json.dump(value, file, ensure_ascii=False, indent=1)
        file.write('\n')
    os.replace(temporary, str(path))


def report(catalog, repo, index, platform):
    """What changed since the last capture, per screen, and whether it is time to capture again."""
    states = []
    shots = {}
    for shot in (index or {}).get('shots', []):
        shots.setdefault(shot['screen'], {})[(shot['theme'], shot['mode'])] = shot
    looks = looks_of(catalog)
    for screen in screens_of(catalog, platform):
        files, dead = screen_files(repo, screen, platform)
        have = shots.get(screen['id'], {})
        state = {'screen': screen['id'], 'state': 'same', 'files': [], 'dead_globs': dead,
                 'missing_looks': ['%s-%s' % look for look in looks if look not in have]}
        old = [shot for look, shot in have.items() if look in looks and shot.get('sources') != digest_of(files)]
        if not have:
            state['state'] = 'new'
        elif not files:
            state['state'] = 'unknown'
        elif old:
            state['state'] = 'changed'
            state['files'] = changed_since(repo, old[0].get('commit'), files)
        elif state['missing_looks']:
            state['state'] = 'incomplete'
        states.append(state)
    ids = {s['id'] for s in screens_of(catalog, platform)}
    count = sum(s['state'] in ('new', 'changed', 'incomplete') for s in states)
    after = catalog.get('update_after', UPDATE_AFTER)
    # The shared pieces draw in every screen: said, and not counted, since most changes of the core do not show.
    was, now = (index or {}).get('core', ''), pinned_core(repo)
    core_changed = [was, now] if was and now and was != now else None
    return {'platform': platform, 'screens': states, 'core_changed': core_changed, 'gone': sorted(set(shots) - ids),
            'failed': (index or {}).get('failed', []), 'to_update': count, 'update_after': after,
            'update': index is None or count >= after}


# ------------------------------------------------------------------------------------------------------- capture (§3)

def png_size(path):
    with open(path, 'rb') as file:
        header = file.read(24)
    if header[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError('no es PNG')
    return struct.unpack('>II', header[16:24])


def convert_image(png, out, width, quality):
    w, h = png_size(png)
    command = ['cwebp', '-quiet', '-mt', '-m', '4', '-q', str(quality)]
    if w > width:
        command += ['-resize', str(width), '0']
        w, h = width, round(h * width / w)
    done = subprocess.run(command + [str(png), '-o', str(out)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if done.returncode:
        raise ValueError('cwebp: ' + done.stderr.decode('utf-8', 'replace').strip())
    return w, h


def convert_clip(raw, folder, stem):
    """`<stem>.mp4` and `<stem>.gif` under their limits: each try is smaller than the one before."""
    made = {}
    tries = {
        'mp4': (MP4_LIMIT, [['-vf', 'scale=min(%d\\,iw):-2' % w, '-c:v', 'libx264', '-crf', str(crf), '-preset', 'slow',
                             '-pix_fmt', 'yuv420p', '-movflags', '+faststart', '-an']
                            for w, crf in ((1280, 24), (1280, 30), (960, 32))]),
        'gif': (GIF_LIMIT, [['-filter_complex', '[0:v]fps=%d,scale=min(%d\\,iw):-2:flags=lanczos,split[a][b];'
                             '[a]palettegen=max_colors=%d:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:'
                             'bayer_scale=4:diff_mode=rectangle' % (fps, w, colors)]
                            for fps, w, colors in ((15, 800, 128), (12, 640, 96), (10, 480, 64))])}
    for kind, (limit, options) in tries.items():
        out = folder / ('%s.%s' % (stem, kind))
        for option in options:
            done = subprocess.run(['ffmpeg', '-v', 'error', '-nostdin', '-y', '-i', str(raw)] + option + [str(out)],
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if done.returncode:
                raise ValueError('ffmpeg: ' + done.stderr.decode('utf-8', 'replace').strip())
            if out.stat().st_size <= limit:
                break
        else:
            size = out.stat().st_size
            out.unlink()
            raise ValueError('el %s pesa %s aun con la calidad más baja (límite %s)' % (kind, human(size), human(limit)))
        made[kind] = out
    return made


def executable_of(app):
    path = Path(app).expanduser()
    if path.suffix == '.app' and path.is_dir():
        info = plistlib.loads((path / 'Contents' / 'Info.plist').read_bytes())
        path = path / 'Contents' / 'MacOS' / info['CFBundleExecutable']
    if not path.is_file():
        raise Problem('No existe la app: %s' % app)
    return path.resolve()


def run_app(app, catalog, plan, work, platform, timeout):
    """Opens the app in its QA mode with the plan and reads what it did. The app quits by itself; past `timeout` it is
    ended and what it had done counts."""
    qa_root = work / 'qa'
    qa_root.mkdir()
    write_json(work / 'plan.json', plan)
    qa = catalog.get('qa', {})
    env = {key: value.replace('{root}', str(qa_root)) for key, value in qa.get('env', {}).items()}
    arguments = [a.replace('{root}', str(qa_root)) for a in qa.get('args', [])]
    if platform == 'windows' and app.suffix.lower() == '.exe':
        script = Path(__file__).resolve().parent / 'windows' / 'qa-skins.ps1'
        command = ['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', str(script), '-Exe', str(app),
                   '-Run', str(work)]
        if arguments:
            write_json(work / 'arguments.json', arguments)
    else:
        command = [str(app)] + arguments + ['--qa-screens', str(work)]
    ended = ''
    with open(work / 'app.log', 'wb') as log:
        process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                                   env=dict({k: v for k, v in os.environ.items() if k.upper() in ENVIRONMENT}, **env))
        try:
            process.wait(timeout)
        except subprocess.TimeoutExpired:
            ended = 'la app no terminó en %d s' % timeout
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
    tail = '\n'.join((work / 'app.log').read_text('utf-8', 'replace').strip()[-1500:].splitlines()[-15:])
    try:
        result = json.loads((work / 'result.json').read_text('utf-8'))
        if result.get('contract') != RESULT:
            raise ValueError(result.get('contract'))
    except (OSError, ValueError):
        raise Problem('La app no dejó resultado (%s). ¿Atiende --qa-screens?\n%s'
                      % (ended or 'salida %s' % process.returncode, tail))
    if result.get('error'):
        raise Problem('La app no pudo empezar: %s' % result['error'])
    return result, ended or 'la app se cerró antes de llegar (salida %s)' % process.returncode, tail


def pick(asked, known, what):
    if not asked:
        return None
    names = [name for name in asked.split(',') if name]
    for name in names:
        if name not in known:
            raise Problem('No hay %s «%s» en el catálogo.' % (what, name))
    return set(names)


def human(size):
    return '%.1f MB' % (size / 1e6) if size >= 1e6 else '%d KB' % round(size / 1000)


def capture(args, catalog, repo, folder):
    platform = args.platform
    if not shutil.which('cwebp'):
        raise Problem('Falta cwebp, que convierte las capturas (macOS: brew install webp; Windows: winget install '
                      'Google.Libwebp). No se abrió la app.')
    app = executable_of(args.app)
    everything = screens_of(catalog, platform)
    ids = pick(args.screens, [s['id'] for s in everything], 'pantalla de %s' % platform)
    themes = pick(args.themes, [t['id'] for t in catalog['themes']], 'tema')
    modes = pick(args.modes, MODES, 'modo')
    screens = [s for s in everything if ids is None or s['id'] in ids]
    looks = [look for look in looks_of(catalog)
             if (themes is None or look[0] in themes) and (modes is None or look[1] in modes)]
    if not looks:
        raise Problem('Ningún tema del catálogo tiene ese modo.')
    # A clip per theme would weigh more than every image: only the look of the README and the product page.
    reference = catalog.get('reference')
    clip_look = (reference['theme'], reference['mode']) if reference else looks_of(catalog)[0]
    clips = args.clips and platform == 'macos'

    plan = {'contract': PLAN, 'shots': []}
    for theme, mode in looks:
        for screen in screens:
            shot = {'screen': screen['id'], 'theme': theme, 'mode': mode, 'real_window': screen.get('real_window', False)}
            if 'size' in screen:
                shot['width'], shot['height'] = screen['size']
            if clips and 'clip' in screen and (theme, mode) == clip_look:
                shot['clip'] = screen['clip']
            plan['shots'].append(shot)

    commit = head(repo)
    sources = {s['id']: screen_files(repo, s, platform) for s in screens}
    core = pinned_core(repo)
    build = build_of(app)
    now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    index = read_index(folder, platform) or {'shots': [], 'failed': []}
    # By content, not by date: a build or a formatter touches files without changing them.
    stale = sorted({s['screen'] for s in index['shots'] if s['screen'] in sources and s.get('build') == build
                    and s.get('sources') != digest_of(sources[s['screen']][0])})
    if stale:
        print('Ojo: cambiaron los archivos de %s, y la app es la misma de la captura anterior. ¿La compilaste?'
              % ', '.join(stale))
    # What the catalog no longer has goes away with its files, whatever this run captures.
    known = {(s['id'],) + look for s in everything for look in looks_of(catalog)}
    previous_core = index.get('core', '')
    kept = {(s['screen'], s['theme'], s['mode']): s for s in index['shots']}
    gone = sorted({key[0] for key in kept} - {s['id'] for s in everything})
    kept = {key: shot for key, shot in kept.items() if key in known}
    failed = {(f['screen'], f['theme'], f['mode']): f for f in index['failed']
              if (f['screen'], f['theme'], f['mode']) in known}

    timeout = args.timeout or 60 + sum(6 + 2 * shot.get('clip', 0) for shot in plan['shots'])
    base = folder / platform
    base.mkdir(parents=True, exist_ok=True)
    ignore = folder / '.gitignore'
    if not ignore.exists():
        ignore.write_text('*\n', 'utf-8')
    done, wrong = 0, []
    with tempfile.TemporaryDirectory(prefix='nu9ve-screens-') as temporary:
        work = Path(temporary)
        result, unreached, tail = run_app(app, catalog, plan, work, platform, timeout)
        got = {(s['screen'], s['theme'], s['mode']): s for s in result['shots']}
        version = args.version or result.get('version', '')
        if len(got) < len(plan['shots']):
            print('La app no terminó el plan: %s. Lo último que dijo:\n%s' % (unreached, tail or '(nada)'))
        for asked in plan['shots']:
            key = (asked['screen'], asked['theme'], asked['mode'])
            shot = got.get(key) or {'error': unreached}
            reason = shot.get('error')
            look = '%s-%s' % key[1:]
            if not reason:
                stage = ''
                try:
                    # Only a name: the app's result does not choose what is read.
                    png = work / Path(shot['file']).name
                    out = base / look / (key[0] + '.webp')
                    out.parent.mkdir(exist_ok=True)
                    fresh = work / 'out.webp'
                    width, height = convert_image(png, fresh, args.width, args.quality)
                    shutil.move(str(fresh), str(out))
                    entry = {'screen': key[0], 'theme': key[1], 'mode': key[2], 'file': '%s/%s.webp' % (look, key[0]),
                             'width': width, 'height': height, 'bytes': out.stat().st_size, 'method': shot.get('method'),
                             'version': version, 'commit': commit, 'captured_at': now, 'build': build,
                             'sources': digest_of(sources[key[0]][0])}
                    if shot.get('method_error'):
                        entry['method_error'] = str(shot['method_error'])
                    before = kept.get(key, {})
                    # A clip not recorded again stays only while it shows the same code, or when its new one fails.
                    if before.get('clip') and ('clip' in asked or before.get('sources') == entry['sources']):
                        entry['clip'] = before['clip']
                    kept[key] = entry
                    failed.pop(key, None)
                    done += 1
                    if 'clip' in asked:
                        stage = 'clip: '
                        if shot.get('clip_error'):
                            raise ValueError(shot['clip_error'])
                        if not shutil.which('ffmpeg'):
                            raise ValueError('falta ffmpeg (macOS: brew install ffmpeg)')
                        made = convert_clip(work / Path(shot['clip']).name, work, 'clip')
                        clip = {'seconds': asked['clip']}
                        for kind, path in made.items():
                            target = base / look / ('%s.%s' % (key[0], kind))
                            shutil.move(str(path), str(target))
                            clip[kind] = '%s/%s' % (look, target.name)
                            clip[kind + '_bytes'] = target.stat().st_size
                        entry['clip'] = clip
                except (OSError, ValueError, KeyError, TypeError) as error:
                    reason = '%s%s' % (stage, error)
            if reason:
                failed[key] = {'screen': key[0], 'theme': key[1], 'mode': key[2], 'reason': reason, 'at': now}
                wrong.append('%s en %s: %s' % (key[0], look, reason))
        extra = sorted(set(result.get('registered', [])) - {s['id'] for s in catalog['screens']})

    order = {(s['id'],) + look: (i, j) for i, s in enumerate(everything) for j, look in enumerate(looks_of(catalog))}
    shots = [kept[key] for key in sorted(kept, key=order.get)]
    index = {'contract': INDEX, 'app': catalog['app'], 'name': catalog.get('name', catalog['app']), 'platform': platform,
             'captured_at': now, 'themes': catalog['themes'], 'screens': everything, 'shots': shots,
             'failed': [failed[key] for key in sorted(failed, key=order.get)]}
    # Only a whole run renews it: in a partial one, other pictures still show the core of before.
    whole = {(s['screen'], s['theme'], s['mode']) for s in plan['shots']} == known
    before = core if whole else previous_core
    if before:
        index['core'] = before
    write_json(base / 'index.json', index)
    named = {base / 'index.json'}
    for shot in shots:
        named.update(base / f for f in [shot['file']] + [shot.get('clip', {}).get(k) for k in ('mp4', 'gif')] if f)
    for path in sorted(base.rglob('*'), reverse=True):
        # Only what this command writes, `<look>/<screen>.<kind>`: a file of someone else stays.
        if path.suffix in ('.webp', '.mp4', '.gif') and path.parent.parent == base and path not in named:
            path.unlink()
        elif path.is_dir() and not any(path.iterdir()):
            path.rmdir()

    weight = sum(p.stat().st_size for p in named)
    print('%d de %d capturas en %s (%s en total).' % (done, len(plan['shots']), base, human(weight)))
    for id_ in gone:
        print('Ya no está en el catálogo; se quitó: %s' % id_)
    for id_ in extra:
        print('La app la registra y el catálogo no la tiene: %s' % id_)
    for id_, (_, dead) in sources.items():
        for glob in dead:
            print('Ningún archivo coincide con el glob de %s: %s' % (id_, glob))
    views = sorted({s['screen'] for s in shots if s.get('method') == 'view' and s['captured_at'] == now})
    if views:
        print('Sin la ventana real, sólo con su jerarquía de vistas (el vidrio y Metal no salen): %s' % ', '.join(views))
        for why in sorted({s['method_error'] for s in shots if s.get('method_error') and s['captured_at'] == now}):
            print('  Motivo: ' + why)
    if wrong:
        print('Fallaron %d; si había una captura anterior, sigue ahí y el visor la marca:' % len(wrong))
        for line in wrong:
            print('  ' + line)
    return 1 if wrong else 0


# -------------------------------------------------------------------------------------------- reference and branch (§5)

def reference(args, catalog, repo, folder):
    """Copies the reference screens, in the reference look, to the folder the main branch keeps."""
    look = catalog.get('reference')
    if not look:
        raise Problem('El catálogo no dice «reference»: el tema y el modo de las capturas de referencia.')
    ids = {s['id'] for s in catalog['screens'] if 'reference' in s.get('use', [])}
    if not ids:
        raise Problem('Ninguna pantalla lleva «reference» en «use».')
    index = read_index(folder, args.platform)
    shots = [s for s in (index or {}).get('shots', [])
             if s['screen'] in ids and (s['theme'], s['mode']) == (look['theme'], look['mode'])]
    missing = ids & {s['id'] for s in screens_of(catalog, args.platform)} - {s['screen'] for s in shots}
    if missing:
        raise Problem('Falta capturar: %s' % ', '.join(sorted(missing)))
    target = repo / args.to / args.platform
    listing = target / 'reference.json'
    before = json.loads(listing.read_text('utf-8')) if listing.exists() else []
    target.mkdir(parents=True, exist_ok=True)
    now = []
    for shot in shots:
        for file in (shot['file'], shot.get('clip', {}).get('gif')):
            if file:
                shutil.copyfile(str(folder / args.platform / file), str(target / Path(file).name))
                now.append(Path(file).name)
    for name in set(before) - set(now):
        # Only names this command listed, never a path.
        if Path(name).name == name and (target / name).is_file():
            (target / name).unlink()
    write_json(listing, sorted(now))
    print('%d archivos de referencia en %s (%s).' % (len(now), target, human(sum((target / n).stat().st_size for n in now))))
    if not 6 <= len(ids) <= 10:
        print('Son %d pantallas de referencia; la regla es de 6 a 10.' % len(ids))
    return 0


def branch(args, catalog, repo, folder):
    """The local branch with one commit: this folder's platforms, and the others as the branch had them. It does not
    touch the working copy, the index nor the current branch."""
    mine = [p for p in PLATFORMS if (folder / p / 'index.json').exists()]
    if not mine:
        raise Problem('No hay capturas en %s.' % folder)
    for platform in mine:
        index = read_index(folder, platform)
        if index['failed']:
            raise Problem('Hay %d capturas fallidas de %s: arréglalas antes de preparar la rama.'
                          % (len(index['failed']), platform))
    remote = 'refs/remotes/%s/%s' % (args.remote, BRANCH)
    local = 'refs/heads/' + BRANCH
    current = git(repo, 'symbolic-ref', '-q', 'HEAD', check=False)
    if current and current.decode().strip() == local:
        raise Problem('Estás en la rama %s: cambia a otra para reemplazarla.' % BRANCH)
    known = git(repo, 'rev-parse', '-q', '--verify', remote, check=False)
    known = known.decode().strip() if known else ''
    old = git(repo, 'rev-parse', '-q', '--verify', local, check=False)
    old = old.decode().strip() if old else ''
    with tempfile.TemporaryDirectory(prefix='nu9ve-screens-') as temporary:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(temporary) / 'index'))
        for platform in PLATFORMS:
            if platform in mine:
                paths = sorted(p for p in (folder / platform).rglob('*') if p.is_file())
                lines = []
                for path in paths:
                    blob = git(repo, 'hash-object', '-w', '--no-filters', str(path)).decode().strip()
                    lines.append('100644 %s\t%s/%s' % (blob, platform, path.relative_to(folder / platform).as_posix()))
                git(repo, 'update-index', '--add', '--index-info', data=('\n'.join(lines) + '\n').encode('utf-8'), env=env)
            else:
                # What the remote has is newer than a local branch from another day.
                for ref in (known, old):
                    if ref and git(repo, 'rev-parse', '-q', '--verify', '%s:%s' % (ref, platform), check=False):
                        git(repo, 'read-tree', '--prefix=%s/' % platform, '%s:%s' % (ref, platform), env=env)
                        break
        tree = git(repo, 'write-tree', env=env).decode().strip()
    commit = git(repo, 'commit-tree', tree, '-m', 'Capturas de %s' % catalog.get('name', catalog['app'])).decode().strip()
    git(repo, 'update-ref', local, commit)
    size = sum(int(line.split()[3]) for line in git(repo, 'ls-tree', '-r', '-l', commit).decode('utf-8').splitlines())
    print('Rama local %s lista: un commit, %s (%s).' % (BRANCH, commit[:10], human(size)))
    print('No se subió nada. Para subirla, cuando la persona lo pida:')
    print('  git push --force-with-lease=%s:%s %s %s' % (BRANCH, known, args.remote, BRANCH))
    return 0


def bring(args, catalog, repo, folder):
    """Downloads the branch and leaves the other platform's captures next to the ones made here."""
    remote = 'refs/remotes/%s/%s' % (args.remote, BRANCH)
    git(repo, 'fetch', '--no-tags', '--depth=1', args.remote, '+refs/heads/%s:%s' % (BRANCH, remote))
    here = 'windows' if sys.platform == 'win32' else 'macos'
    brought = []
    for platform in PLATFORMS:
        if platform == here and (folder / here).exists():
            continue
        archive = git(repo, 'archive', '--format=tar', remote, platform, check=False)
        if archive is None:
            continue
        with tempfile.TemporaryDirectory(prefix='nu9ve-screens-') as temporary:
            with tempfile.TemporaryFile() as raw:
                raw.write(archive)
                raw.seek(0)
                with tarfile.open(fileobj=raw) as tar:
                    for member in tar:
                        name = member.name
                        if not member.isfile() or not name.startswith(platform + '/') or '..' in name.split('/') \
                                or '\\' in name or ':' in name:
                            continue
                        out = Path(temporary) / name
                        out.parent.mkdir(parents=True, exist_ok=True)
                        out.write_bytes(tar.extractfile(member).read())
            if read_index(temporary, platform) is None:
                continue
            folder.mkdir(parents=True, exist_ok=True)
            if not (folder / '.gitignore').exists():
                (folder / '.gitignore').write_text('*\n', 'utf-8')
            if (folder / platform).exists():
                shutil.rmtree(str(folder / platform))
            shutil.copytree(str(Path(temporary) / platform), str(folder / platform))
        brought.append(platform)
    if not brought:
        raise Problem('La rama %s no trae capturas de otra plataforma.' % BRANCH)
    print('Capturas de %s en %s.' % (' y '.join(brought), folder))
    return 0


# -------------------------------------------------------------------------------------------------------- viewer (§6)

def comment_problem(comment):
    """The first problem of a comment, or None."""
    if not isinstance(comment, dict) or not set(comment) <= {'id', 'app', 'platform', 'screen', 'theme', 'mode', 'text', 'at'}:
        return 'bad_comment'
    if not isinstance(comment.get('id'), str) or not re.fullmatch(r'[a-z0-9-]{1,64}', comment['id']):
        return 'bad_id'
    if not isinstance(comment.get('app'), str) or not APP.fullmatch(comment['app']):
        return 'bad_app'
    if comment.get('platform') not in PLATFORMS:
        return 'bad_platform'
    if not isinstance(comment.get('screen'), str) or not SCREEN.fullmatch(comment['screen']):
        return 'bad_screen'
    # Without a theme it is about the screen in all of them.
    theme, mode = comment.get('theme'), comment.get('mode')
    if (theme is None) != (mode is None):
        return 'bad_look'
    if theme is not None and (not isinstance(theme, str) or not THEME.fullmatch(theme) or mode not in MODES):
        return 'bad_look'
    if not _is_text(comment.get('text'), 4000):
        return 'bad_text'
    if not isinstance(comment.get('at'), str) or not re.fullmatch(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z', comment['at']):
        return 'bad_time'
    return None


def comments_problem(record):
    if not isinstance(record, dict) or record.get('contract') != COMMENTS or not isinstance(record.get('comments'), list):
        return 'bad_contract'
    for comment in record['comments']:
        problem = comment_problem(comment)
        if problem:
            return problem
    return None


def read_comments(path):
    try:
        record = json.loads(path.read_text('utf-8'))
    except FileNotFoundError:
        return {'contract': COMMENTS, 'comments': []}
    except ValueError as error:
        raise Problem('%s no es JSON: %s' % (path, error))
    if comments_problem(record):
        raise Problem('%s no vale: %s' % (path, comments_problem(record)))
    return record


def page(folders, comments, base_of, token=''):
    sets = []
    for number, folder in enumerate(folders):
        for platform in PLATFORMS:
            index = read_index(folder, platform)
            if index:
                sets.append(dict(index, base='%s/%s/' % (base_of(number, folder), platform)))
    if not sets:
        raise Problem('No hay capturas en: %s' % ', '.join(map(str, folders)))
    data = json.dumps({'sets': sets, 'comments': comments['comments'], 'token': token}, ensure_ascii=False)
    # Inside <script>, only `<` could end it.
    template = (Path(__file__).resolve().parent / 'nu9ve_screens_viewer.html').read_text('utf-8')
    return template.replace('/*DATA*/null', data.replace('<', '\\u003c'))


def server(folders, home, token):
    """A page on 127.0.0.1 that saves its comments to `home/comments.json`. It serves only what the indexes name."""
    comments_path = home / 'comments.json'

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def answer(self, status, kind='text/plain; charset=utf-8', body=b''):
            self.send_response(status)
            self.send_header('Content-Type', kind)
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            self.send_header('X-Content-Type-Options', 'nosniff')
            self.end_headers()
            self.wfile.write(body)

        def local(self):
            # Another site's page could reach this port through a name that resolves to 127.0.0.1.
            return self.headers.get('Host') == '127.0.0.1:%d' % self.server.server_address[1]

        def do_GET(self):
            if not self.local():
                return self.answer(403)
            path = unquote(urlsplit(self.path).path)
            if path == '/' + token:
                html = page(folders, read_comments(comments_path), lambda number, _: '/%s/%d' % (token, number), token)
                return self.answer(200, 'text/html; charset=utf-8', html.encode('utf-8'))
            match = re.fullmatch('/%s/([0-9]{1,3})/(macos|windows)/(.+)' % token, path)
            if match and int(match.group(1)) < len(folders):
                folder, platform, file = folders[int(match.group(1))], match.group(2), match.group(3)
                index = read_index(folder, platform) or {'shots': []}
                named = {f for s in index['shots'] for f in (s['file'], s.get('clip', {}).get('mp4'), s.get('clip', {}).get('gif'))}
                target = folder / platform / file
                if file in named and target.is_file():
                    kind = {'.webp': 'image/webp', '.mp4': 'video/mp4', '.gif': 'image/gif'}[target.suffix]
                    return self.answer(200, kind, target.read_bytes())
            return self.answer(404)

        def do_POST(self):
            size = self.headers.get('Content-Length', '')
            if not self.local() or not secrets.compare_digest(self.headers.get('X-Token') or '', token):
                return self.answer(403)
            if self.path != '/comments' or not size.isdigit() or int(size) > 4_000_000:
                return self.answer(400)
            try:
                record = json.loads(self.rfile.read(int(size)).decode('utf-8'))
            except ValueError:
                return self.answer(400)
            problem = comments_problem(record)
            if problem:
                return self.answer(400, body=problem.encode())
            write_json(comments_path, {'contract': COMMENTS, 'comments': record['comments']})
            return self.answer(204)

    return http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)


def view(args, folder):
    folders = [Path(f).expanduser().resolve() for f in args.captures] or [folder]
    home = folders[0]
    comments = read_comments(home / 'comments.json')
    out = home / 'index.html'
    html = page(folders, comments, lambda _, f: quote(Path(os.path.relpath(str(f), str(home))).as_posix()))
    out.write_text(html, 'utf-8')
    print('Página: %s' % out)
    if args.static:
        return 0
    token = secrets.token_urlsafe(18)
    with server(folders, home, token) as running:
        address = 'http://127.0.0.1:%d/%s' % (running.server_address[1], token)
        print('Visor: %s\nLos comentarios se guardan en %s. Ctrl-C para cerrarlo.' % (address, home / 'comments.json'))
        sys.stdout.flush()
        if args.open:
            webbrowser.open(address)
        try:
            running.serve_forever()
        except KeyboardInterrupt:
            print()
    return 0


# ------------------------------------------------------------------------------------------------------------- command

STATES = {'same': 'igual', 'new': 'sin captura', 'changed': 'cambió', 'incomplete': 'le faltan temas',
          'unknown': 'no se sabe: el catálogo no dice qué archivos la dibujan'}


def status(args, catalog, repo, folder):
    result = report(catalog, repo, read_index(folder, args.platform), args.platform)
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=1))
        return 0
    for state in result['screens']:
        if state['state'] == 'same' and not state['dead_globs']:
            continue
        print('%s: %s' % (state['screen'], STATES[state['state']]))
        for name in state['files']:
            print('    ' + name)
        for glob in state['dead_globs']:
            print('    ningún archivo coincide con %s' % glob)
    for id_ in result['gone']:
        print('%s: tiene captura y ya no está en el catálogo' % id_)
    for f in result['failed']:
        print('%s en %s-%s falló la última vez: %s' % (f['screen'], f['theme'], f['mode'], f['reason']))
    if result['core_changed']:
        print('El core fijado cambió desde la última captura (%s → %s). No cuenta como pantalla cambiada: míralo si '
              'tocó temas o controles.' % tuple(c[:10] for c in result['core_changed']))
    print('%d de %d pantallas por actualizar (umbral %d): %s' % (
        result['to_update'], len(result['screens']), result['update_after'],
        'toca actualizar.' if result['update'] else 'no hace falta.'))
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description='Catálogo, capturas y visor de las pantallas de una app.')
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument('--catalog', default='screens.json', help='el catálogo (por omisión, screens.json)')
    common.add_argument('--out', help='la carpeta de capturas (por omisión, .nu9ve-screens en la raíz del repo)')
    common.add_argument('--platform', choices=PLATFORMS, default='windows' if sys.platform == 'win32' else 'macos')
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('check', parents=[common], help='valida el catálogo')
    one = commands.add_parser('capture', parents=[common], help='captura y reemplaza')
    one.add_argument('--app', required=True, help='el ejecutable o el .app, compilado')
    one.add_argument('--screens', help='sólo estas pantallas, con comas')
    one.add_argument('--themes', help='sólo estos temas, con comas')
    one.add_argument('--modes', help='light, dark')
    one.add_argument('--no-clips', dest='clips', action='store_false', help='sin grabar los clips (sólo hay en la Mac)')
    one.add_argument('--version', help='la versión, si la app no la dice')
    one.add_argument('--width', type=int, default=WIDTH)
    one.add_argument('--quality', type=int, default=QUALITY)
    one.add_argument('--timeout', type=int, help='segundos para toda la corrida')
    one = commands.add_parser('status', parents=[common], help='qué cambió desde la última captura')
    one.add_argument('--json', action='store_true')
    one = commands.add_parser('view', parents=[common], help='el visor')
    one.add_argument('captures', nargs='*', help='carpetas de capturas de una o más apps')
    one.add_argument('--open', action='store_true', help='lo abre en el navegador')
    one.add_argument('--static', action='store_true', help='sólo escribe la página')
    one = commands.add_parser('reference', parents=[common], help='copia las de referencia a la rama principal')
    one.add_argument('--to', default='docs/screens')
    for name, text in (('branch', 'prepara en local la rama de capturas'), ('bring', 'baja las de la otra plataforma')):
        commands.add_parser(name, parents=[common], help=text).add_argument('--remote', default='origin')
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding='utf-8')
    try:
        if args.command == 'view' and args.captures:
            return view(args, None)
        repo = repo_of(Path.cwd() if not Path(args.catalog).exists() else args.catalog)
        folder = Path(args.out).expanduser().resolve() if args.out else repo / '.nu9ve-screens'
        if args.command == 'view':
            return view(args, folder)
        catalog = load_catalog(args.catalog)
        if args.command == 'check':
            print('Catálogo válido: %d pantallas, %d temas.' % (len(catalog['screens']), len(catalog['themes'])))
            return 0
        return {'capture': capture, 'status': status, 'reference': reference, 'branch': branch,
                'bring': bring}[args.command](args, catalog, repo, folder)
    except Problem as problem:
        print('nu9ve_screens: %s' % problem, file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
