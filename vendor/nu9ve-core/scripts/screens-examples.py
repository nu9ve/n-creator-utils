#!/usr/bin/env python3
"""Writes data/screens-examples-v1.json, the examples of contracts/nu9ve-screens-v1.md: catalogs with their problems
(§1) and comments with theirs (§6). The rules are those of scripts/nu9ve_screens.py, and each example says here what it
should give, so a rule that changes by accident is not written.

    python3 -I scripts/screens-examples.py          rewrite the file
    python3 -I scripts/screens-examples.py --check  fail if the file is not what this script writes
"""

import copy
import json
import sys
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'scripts'))
import nu9ve_screens as screens  # noqa: E402

OUT = ROOT / 'data' / 'screens-examples-v1.json'

SMALLEST = {'contract': screens.CATALOG, 'app': 'muestra', 'themes': [{'id': 'glass'}],
            'screens': [{'id': 'library', 'name': 'Biblioteca'}]}
FULL = json.loads((ROOT / 'data' / 'screens-fixture-v1' / 'screens.json').read_text('utf-8'))


def catalog(**changes):
    value = copy.deepcopy(SMALLEST)
    value.update(changes)
    return {key: v for key, v in value.items() if v is not None}


def screen(**changes):
    return catalog(screens=[dict({'id': 'library', 'name': 'Biblioteca'}, **changes)])


def ids(*pairs):
    return catalog(screens=[dict({'id': i, 'name': 'x'}, **({'parent': p} if p else {})) for i, p in pairs])


CATALOGS = [
    ('lo indispensable', SMALLEST, []),
    ('completo', FULL, []),
    ('no es un objeto', [], ['catalog: not_an_object']),
    ('otro contrato', catalog(contract='nu9ve-screens/2'), ['contract: bad_contract']),
    ('app con mayúsculas', catalog(app='Muestra'), ['app: bad_id']),
    ('sin temas', catalog(themes=None), ['themes: missing']),
    ('sin pantallas', catalog(screens=[]), ['screens: missing']),
    ('una clave mal escrita no se ignora', screen(parnet='x'), ['screens[0].parnet: unknown_key']),
    ('dos temas que en disco son el mismo', catalog(themes=[{'id': 'glass'}, {'id': 'Glass'}]), ['themes[1].id: repeated']),
    ('modo que no existe', catalog(themes=[{'id': 'glass', 'modes': ['sepia']}]), ['themes[0].modes: bad_choice']),
    ('referencia en un modo que el tema no tiene',
     catalog(themes=[{'id': 'terminal', 'modes': ['dark']}], reference={'theme': 'terminal', 'mode': 'light'}),
     ['reference: unknown_look']),
    ('umbral cero', catalog(update_after=0), ['update_after: bad_number']),
    ('variable de QA que no es texto', catalog(qa={'env': {'APP_QA_ROOT': 1}}), ['qa.env: bad_env']),
    ('id con espacios', screen(id='mi pantalla'), ['screens[0].id: bad_id']),
    ('id que saldría de la carpeta', screen(id='../library'), ['screens[0].id: bad_id']),
    ('id repetido', ids(('library', None), ('library', None)), ['screens[1].id: repeated']),
    ('padre que no existe', ids(('detail', 'library')), ['screens[0].parent: unknown_screen']),
    ('padres en círculo', ids(('a', 'b'), ('b', 'a')), ['a: parent_cycle', 'b: parent_cycle']),
    ('sin nombre', screen(name=' '), ['screens[0].name: bad_text']),
    ('importancia desconocida', screen(importance='alta'), ['screens[0].importance: bad_choice']),
    ('plataforma desconocida', screen(platforms=['linux']), ['screens[0].platforms: bad_choice']),
    ('ruta absoluta', screen(files={'macos': ['/Users/demo/App.swift']}), ['screens[0].files.macos: bad_glob']),
    ('ruta que sale del repo', screen(files={'windows': ['src/../../x']}), ['screens[0].files.windows: bad_glob']),
    ('tamaño de una sola medida', screen(size=[900]), ['screens[0].size: bad_size']),
    ('clip demasiado largo', screen(clip=20), ['screens[0].clip: bad_seconds']),
    ('uso desconocido', screen(use=['readme']), ['screens[0].use: bad_choice']),
]

COMMENT = {'id': '6c868be2f1d01d38', 'app': 'muestra', 'platform': 'macos', 'screen': 'library', 'theme': 'glass',
           'mode': 'dark', 'text': 'El margen se ve corto.', 'at': '2026-12-21T18:00:00Z'}


def comment(**changes):
    return {key: v for key, v in dict(COMMENT, **changes).items() if v is not None}


COMMENTS = [
    ('de un tema', comment(), None),
    ('de todos los temas', comment(theme=None, mode=None), None),
    ('tema sin modo', comment(mode=None), 'bad_look'),
    ('sin texto', comment(text='  '), 'bad_text'),
    ('plataforma desconocida', comment(platform='ios'), 'bad_platform'),
    ('hora local', comment(at='2026-12-21 18:00'), 'bad_time'),
    ('clave desconocida', comment(author='x'), 'bad_comment'),
]


def build():
    record = {'contract': 'contracts/nu9ve-screens-v1.md', 'regenerate': 'python3 -I scripts/screens-examples.py',
              'note': 'catalogs: every problem, in order (§1); comments: the first problem or null (§6)',
              'catalogs': [], 'comments': []}
    for name, value, want in CATALOGS:
        got = screens.problems(value)
        assert got == want, (name, got, want)
        record['catalogs'].append({'name': name, 'catalog': value, 'problems': got})
    for name, value, want in COMMENTS:
        got = screens.comment_problem(value)
        assert got == want, (name, got, want)
        record['comments'].append({'name': name, 'comment': value, 'problem': got})
    return json.dumps(record, ensure_ascii=False, indent=2) + '\n'


text = build()
if '--check' in sys.argv[1:]:
    if not OUT.exists() or OUT.read_text('utf-8') != text:
        sys.exit('data/screens-examples-v1.json is not what this script writes')
    print('screens examples: ok')
else:
    OUT.write_bytes(text.encode('utf-8'))
    print('wrote', OUT)
