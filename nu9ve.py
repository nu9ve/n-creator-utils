"""CLI entry point; optional modules are loaded only by their command."""

import argparse
import json
import logging
import shutil
import subprocess
import sys


COMMANDS = {'save', 'inspect', 'download', 'split', 'doctor', 'control', 'media', 'legacy-save'}


# F5 (g), 2026-11-29: `media/` is gone. `media …` and `save …` are the Rust engine's (`nuun-engine media <order>`,
# `nuun-engine save`), with no Python behind them. `NUUN_ENGINE` names the engine, as for Stalker.
# bitácora apps/nuun/history/media-cli-callers.md says who calls them.
ENGINE_ORDERS = {'rpc', 'rpc-serve', 'serve'}


def rust_engines():
    """Candidate engines: only `NUUN_ENGINE` when it is set; otherwise this checkout's builds, newest first, then the
    installed app."""
    import os
    from pathlib import Path

    here = Path(__file__).resolve().parent
    named = os.environ.get('NUUN_ENGINE')
    if named:  # the one named, and only it
        candidates = [Path(named)]
    else:
        # The checkout's newest build first: a stale `release` must not hide a fresh `debug`.
        built = [here / 'engine' / 'target' / kind / 'nuun-engine' for kind in ('release', 'debug')]
        candidates = sorted((p for p in built if p.is_file()), key=lambda p: p.stat().st_mtime, reverse=True)
        candidates += [Path(root).expanduser() / 'nuun.app' / 'Contents' / 'Resources' / 'backend' / 'nuun-engine'
                       for root in ('~/Applications', '/Applications')]
    return [path for path in candidates if path.is_file() and os.access(path, os.X_OK)]


def engine_arguments(command, args):
    """The engine's command line for `nu9ve <command> …`. `media rpc | rpc-serve | serve` are the engine's own
    orders (after any `--state-dir`); every other `media` order is its `media` CLI."""
    if command == 'save':
        return ['save', *args]
    rest, state = list(args), []
    while rest[:1] == ['--state-dir'] and len(rest) >= 2:
        state, rest = state + rest[:2], rest[2:]
    if rest[:1] and rest[0] in ENGINE_ORDERS:
        return [*state, *rest]
    return ['media', *args]


def run_engine(command, args):
    """Hand this process to the engine (`exec`): its output, its exit code. 1 when there is none."""
    import os

    engines = rust_engines()
    if not engines:
        print(f'nu9ve {command} necesita el motor de nüün (nuun-engine): instala nüün o compílalo con '
              '`cargo build -p nuun-engine` en engine/, o fija NUUN_ENGINE.', file=sys.stderr)
        return 1
    engine = str(engines[0])
    sys.stdout.flush()
    os.execv(engine, [engine, *engine_arguments(command, args)])


def doctor():
    """Print machine-readable local diagnostics without touching media."""
    from constants import SETTINGS
    from pathlib import Path

    report = {
        'settings': SETTINGS,
        'executables': {name: shutil.which(name) for name in (
            'ffmpeg', 'ffprobe', 'SetFile', 'yt-dlp', 'scdl', 'demucs')},
        'directories': {key: Path(SETTINGS[key]).is_dir() for key in (
            'root_dir', 'sd_root_dir', 'root_recordings_dir')},
    }
    print(json.dumps(report, indent=2, ensure_ascii=False))


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    parser = argparse.ArgumentParser(description='Inspeccionar, importar y organizar media creativa.')
    parser.add_argument('command', choices=sorted(COMMANDS), nargs='?',
                        help='inspect / save / media (motor de Rust) / download / split / doctor; control es un prototipo sin conectar')
    # Keep each command's --help with its own parser.
    if not args or args[0] in {'-h', '--help'}:
        parser.print_help()
        return 0
    if args[0] == 'clip':
        print('nu9ve clip fue retirado. Usa el editor independiente: '
              'https://github.com/nu9ve/clipper', file=sys.stderr)
        return 2
    command = parser.parse_args(args[:1]).command
    logging.basicConfig(level=logging.INFO, format='%(asctime)s - %(levelname)s - %(message)s')
    try:
        if command in {'media', 'save'}:
            return run_engine(command, args[1:])
        elif command == 'control':
            parser.error('control no está conectado al CLI; consulta docs/modules.md')
        elif command == 'doctor':
            parser.parse_args(args)  # reject unused flags
            doctor()
        elif command == 'inspect':
            from manager.inventory import inspect_command
            inspect_command(args[1:])
        else:
            from manager.file import save_files, downloader, splitter
            {'legacy-save': save_files, 'download': downloader, 'split': splitter}[command](args[1:])
    except KeyboardInterrupt:
        print('Cancelado; revisa el job para reanudar.', file=sys.stderr)
        return 130
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError, ImportError) as error:
        logging.getLogger('nu9ve').error('%s', error)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
