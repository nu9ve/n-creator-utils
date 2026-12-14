# Elementos v1

Estado: **propuesta** (2026-12-13). Define un solo formato para lo pequeño que una persona captura o guarda: una nota, un enlace, un sonido o una idea. Cada app escribe sólo su carpeta y quien lee junta las de todas. Para decir algo de un elemento ajeno (etiquetas, «hecho», a qué proyecto va), una app escribe una **anotación** suya; nunca edita lo de otra. La referencia es [`scripts/items-examples.py`](../scripts/items-examples.py); en Rust, [`nu9ve-items`](../rust/nu9ve-items/); en Swift, `Nu9veItems`. Ejemplos y vectores: [`data/items-examples-v1.json`](../data/items-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Escritor» es la app dueña de una carpeta; «lector», cualquier app que la lee. «Versión» es una línea del registro: un elemento tiene una o más.

## 0. Para qué y para qué no

- **Para** que lo que captura una app (una nota de voz, un enlace) lo vean, organicen y analicen las demás sin una copia por app ni un formato por tipo.
- **Para** relacionar en vez de copiar: un enlace guardado desde una nota apunta a la nota; una nota tomada grabando apunta a la sesión y a su instante.
- **No** es una base de datos con varios escritores. Nadie escribe en la carpeta de otra app (§3).
- **No** lleva bytes grandes: los archivos (audio, sonidos) viven donde los guarda su app, y el elemento los nombra con su ruta y su `sha256` (§2.3).
- **No** reemplaza sesiones, proyectos ni la media de una biblioteca: un elemento puede apuntarles, nada más.
- **Local.** La carpeta no sale de la máquina salvo por la [carpeta de intercambio](nu9ve-exchange-v1.md), con las reglas de privacidad de §6.

## 1. Dónde

| Sistema | Carpeta raíz |
| --- | --- |
| macOS | `~/Library/Application Support/nu9ve/items/` |
| Windows | `%LOCALAPPDATA%\nu9ve\items\` |

```text
items/<app>/
├─ log/<AAAA-MM>.ndjson   las versiones, una por línea; sólo se agrega (salvo la purga de §3.1)
├─ index.json             la última versión de cada elemento, hasta un `seq` (§4)
└─ writer.lock            el candado del escritor
```

- **Debe:** `<app>` cumple `^[a-z][a-z0-9-]{0,31}$`; los meses, `^\d{4}-(0[1-9]|1[0-2])\.ndjson$`. Lo demás se ignora.
- **Debe:** `NU9VE_ITEMS_DIR` (ruta absoluta) reemplaza la raíz, para escritor y lector. Si no es absoluta, no se escribe ni se lee nada.
- **Debe:** una app en su modo QA no toca la carpeta de la persona. Sin `NU9VE_ITEMS_DIR`, la raíz cuelga de su raíz de QA en la misma ruta relativa, como la [señal de grabación §1](nu9ve-recording-v1.md#1-dónde).
- **Debe:** carpetas `0700` y archivos `0600` en macOS, sin seguir enlaces; en Windows, la DACL del perfil. Como el [registro §5](nu9ve-registry-v1.md#5-escribir-reemplazar-borrar).

## 2. Una versión

Un objeto JSON en una sola línea, UTF-8 sin BOM, de **hasta 128 KiB** sin el salto de línea.

```json
{"contract":"nu9ve-items/1","id":"3f1c9a2e-7b4d-4e8f-9a1b-2c3d4e5f6a7b","app":"example-app","kind":"note",
 "rev":2,"seq":41,"created_at":"2026-12-13T18:02:11.204Z","updated_at":"2026-12-13T18:02:40.880Z",
 "device_id":"6f0c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f","profile_id":"e64","deleted":false,"privacy":"personal",
 "title":null,"text":"Claude, en el grabador revisa por qué la escena tarda en abrir","language":"es",
 "tags":[],"links":[],
 "files":[{"role":"audio","path":"/Users/ana/Movies/Example/Notes/3f1c9a2e/audio.m4a","sha256":"9b2c…","bytes":48213}],
 "refs":[{"rel":"during","target":{"app":"example-app","kind":"session","id":"ded6fcd1-7019-42e1-835e-c25896147a7f"},"t_us":812400000}],
 "source":{"trigger":"midi","command":"notes.capture"},
 "body":{"input":"voice","duration_s":6.4,"transcript":{"model":"apple-speech","revision":null,"final":true}}}
```

(En el archivo va en una sola línea; aquí se parte para leerla.)

| Campo | Debe | Qué es |
| --- | --- | --- |
| `contract` | Sí | `"nu9ve-items/1"` |
| `id` | Sí | UUID 4 en minúsculas con guiones ([JSON §7](nu9ve-json-v1.md#7-ids)). Lo crea el escritor y nunca cambia ni se reutiliza |
| `app` | Sí | La app dueña; igual al nombre de su carpeta |
| `kind` | Sí | `note`, `link`, `sound`, `idea`, `annotation`, o el de una app: `x-<app>.<nombre>` (`^x-[a-z][a-z0-9-]{0,31}\.[a-z][a-z0-9_]{0,31}$`). Nunca cambia entre versiones |
| `rev` | Sí | Entero ≥ 1: la versión de **este** elemento. La primera es 1 y cada una sube en 1 |
| `seq` | Sí | Entero ≥ 1 que sube en 1 en cada línea de **la carpeta**. Ordena sin relojes |
| `created_at`, `updated_at` | Sí | RFC 3339 en UTC con `Z` y de 0 a 9 decimales. `created_at` no cambia entre versiones; `updated_at` ≥ `created_at` |
| `device_id` | No | El de [dispositivo](nu9ve-device-v1.md) de la máquina que lo escribió, o `null` si no lo hay |
| `profile_id` | No | El [perfil](nu9ve-profile-v1.md) (`^[a-z0-9][a-z0-9-]{0,31}$`), o `null` |
| `deleted` | Sí | `true` en la versión que lo borra (§3.1) |
| `privacy` | Sí | `public`, `restricted` o `personal`, como [datos §6](nu9ve-data-v1.md#6-privacidad). Ante la duda, `personal` |
| `title` | No | Hasta 512 caracteres, sin caracteres de control, o `null` |
| `text` | No | Hasta 64 KiB en UTF-8, o `null`. Admite saltos de línea y tabuladores; ningún otro carácter de control |
| `language` | No | Etiqueta BCP 47 (`es`, `en`, `pt-BR`: `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`), o `null` |
| `tags` | No | Hasta 64, sin repetir, cada una de 1 a 64 caracteres sin caracteres de control |
| `links` | No | Hasta 64 URL `http` o `https` que aparecen en el elemento, de hasta 8192 bytes y sin espacios |
| `files` | No | Hasta 32 archivos (§2.3) |
| `refs` | No | Hasta 64 relaciones (§2.4) |
| `source` | No | Cómo nació: `{"trigger", "command"?}` con `trigger` en `ui`, `hotkey`, `midi`, `menu`, `mcp`, `voice`, `automation` o `import`, y `command` el id de [comando](nu9ve-commands-v1.md#1-un-comando) que lo creó |
| `body` | Sí | Un objeto, según `kind` (§2.2) |

- Un campo opcional ausente es lo mismo que `null`, o que `[]` en las listas.
- **Debe** al lector: ignorar campos que no conoce, arriba y en `body`.
- **Debe:** un `contract` con otro mayor (`nu9ve-items/2`) es inválido para un lector v1.
- **Debe:** todos los enteros caben en 2^53 − 1. «Caracteres» son puntos de código de Unicode.

### 2.1 Una versión borrada

Con `deleted: true`, la versión **debe** llevar `title: null`, `text: null` y `tags`, `links`, `files` y `refs` vacíos, y `body: {}`: lo borrado no deja contenido. `body` no se valida contra su `kind`.

### 2.2 `body` por tipo

| `kind` | `body` | Reglas |
| --- | --- | --- |
| `note` | `input` (`voice` o `typed`, obligatorio), `duration_s` (número ≥ 0), `transcript` (`{model, revision?, final}`: `model` de 1 a 128 caracteres, `revision` texto o `null`, `final` booleano) | `input: voice` es una nota dicha al micrófono de la persona. El audio del sistema o de otra app nunca es `voice` |
| `link` | `url` (obligatorio, como en `links`), `favorite` (booleano) | — |
| `sound` | `duration_s` (> 0), `channels` (1 a 32), `sample_rate` (> 0), todos obligatorios; `gain` (número), `mode` (`once`, `loop` o `hold`) | Debe llevar en `files` uno con `role: "audio"` y su `sha256` |
| `idea` | `{}` | — |
| `annotation` | `set`: un objeto con al menos uno de `title` (texto o `null`), `done` (booleano), `pinned` (booleano), `project` (de 1 a 128 caracteres, o `null`), `tags_add` y `tags_remove` (listas como `tags`) | Debe llevar en `refs` **exactamente un** `annotates` (§5) |
| `x-<app>.<nombre>` | Lo que defina esa app | — |

### 2.3 `files`

`{"role", "path", "sha256", "bytes"}`:

- `role`: `^[a-z][a-z0-9_]{0,31}$` (`audio`, `transcript`, `image`).
- `path`: ruta **absoluta** de hasta 4096 bytes (`/…` en macOS, `X:\…` en Windows), sin segmentos `.` ni `..`. El archivo vive donde lo guarda su app; si lo mueve, escribe otra versión.
- `sha256`: 64 caracteres hexadecimales en minúsculas, o `null` mientras no se calcula.
- `bytes`: entero ≥ 0, o `null`.

### 2.4 `refs`

`{"rel", "target": {"app", "kind", "id"}, "t_us"?}`:

| `rel` | Quiere decir |
| --- | --- |
| `derived_from` | Este elemento salió de aquél (un enlace guardado de una nota; la respuesta de un modelo a una nota) |
| `during` | Se capturó mientras pasaba aquello (una nota tomada grabando); `t_us` es su instante, en µs del reloj de la sesión ([grabación §5](nu9ve-recording-v1.md#5-reloj-alinear-otra-línea-de-tiempo)) |
| `about` | Habla de aquello |
| `same_as` | Es lo mismo que aquello en otra app |
| `annotates` | Sólo en `annotation`: el elemento que anota (§5) |

- `target.app` cumple el nombre de app (§1); `target.kind` es un `kind` de §2 o cualquier `^[a-z][a-z0-9_-]{0,31}$` de algo que no es un elemento (`session`, `project`); `target.id`, de 1 a 128 caracteres de `[A-Za-z0-9._:-]`.
- `t_us`: entero ≥ 0, sólo con `during`.

### 2.5 Códigos

El primer problema, en este orden, da su código: `too_large`, `bom`, `not_json`, `not_object`, `missing_<campo>` (en el orden de `contract`, `id`, `app`, `kind`, `rev`, `seq`, `created_at`, `updated_at`, `deleted`, `privacy`, `body`), `unknown_contract`, `bad_id`, `bad_app`, `bad_kind`, `bad_rev`, `bad_seq`, `bad_time`, `bad_time_order`, `bad_device_id`, `bad_profile_id`, `bad_deleted`, `bad_privacy`, `bad_title`, `bad_text`, `bad_language`, `bad_tags`, `bad_links`, `bad_files`, `bad_refs`, `bad_source`, `bad_body`, `deleted_with_content`.

## 3. Escribir

El escritor es **la app dueña**, y escribe sólo `items/<su app>/`.

- **Debe:** tomar `writer.lock` en exclusiva ([`nu9ve-fs`](nu9ve-fs-v1.md), con plazo) antes de escribir, y releer el estado (§4) con el candado tomado: otro proceso de la misma app pudo escribir.
- **Debe:** cada versión nueva cumple, contra la última conocida del mismo `id`: `rev` = la anterior + 1 (o 1 si no hay), y los mismos `app`, `kind` y `created_at`. Su `seq` es el último de la carpeta + 1. Si no, no escribe nada y da `bad_rev`, `kind_changed`, `created_at_changed` o `bad_seq`, en ese orden.
- **Debe:** una versión después de un borrado da `deleted_item`: un id borrado no revive.
- **Debe:** agregar la línea con su salto al final del mes de la escritura, `log/<AAAA-MM>.ndjson` en UTC. Si el reloj retrocede, sigue en el último mes escrito: los meses nunca van hacia atrás.
- **Debe:** después, reescribir `index.json` (§4.1) con temporal hermano y rename (`nu9ve-fs`, `Plain`). Si eso falla, la línea ya cuenta: el índice es una caché.
- **Conviene:** un elemento cambia poco: un dictado se escribe al terminar, y su transcript final como otra versión.

### 3.1 Borrar

Borrar es una versión con `deleted: true` (§2.1). Además, **debe** purgar: reescribir cada mes que tenga versiones anteriores de ese `id`, sin ellas, con temporal y rename. Así el texto de una nota borrada no queda en el registro. Los `seq` de las demás líneas no cambian.

## 4. Leer una carpeta

- **Debe:** leer `index.json` (hasta 64 MiB) y después, en orden de mes, las líneas de `log/` con `seq` mayor que el del índice, desde su `log_month`. Sin índice, o con uno inválido, lee todos los meses.
- **Debe:** cada línea con tope de 128 KiB antes de interpretarla. Una línea inválida (§2.5), o de otra `app`, se salta y se cuenta; nunca detiene la lectura.
- **Debe:** juntar por `id`, quedándose con la versión de mayor `rev`; con el mismo `rev`, la de mayor `seq`, y eso se cuenta como conflicto. Un elemento borrado queda como borrado y no se muestra.

### 4.1 `index.json`

```json
{"contract":"nu9ve-items/1","app":"example-app","seq":41,"log_month":"2026-12","items":[…]}
```

- `seq`: el de la última línea que incluye; `log_month`: el mes de esa línea (`AAAA-MM`). Con `seq: 0`, `log_month` es `null` e `items` está vacío.
- `items`: la última versión de cada elemento, borrados incluidos, ordenada por `id`. Cada una es válida por sí sola (§2).
- Un índice al que le falta algo, de otra `app` o con una versión inválida se descarta entero: el registro manda.

## 5. Juntar carpetas y anotaciones

- **Debe:** la clave de un elemento es `(app, id)`. Un lector junta las carpetas de todas las apps y nunca mezcla dos elementos de apps distintas aunque compartan `id`.
- **Debe:** una anotación vigente (no borrada) se aplica a su `annotates` si existe, no está borrado y no es otra anotación. Las anotaciones de un mismo elemento se aplican en orden de `updated_at` (como instante, no como texto), luego `app`, luego `id`:
  - `title`, `done`, `pinned` y `project`: gana la última que lo trae.
  - `tags`: se parte de las del elemento; cada anotación quita `tags_remove` y luego suma `tags_add` (sin repetir, al final).
- **Debe:** lo que resulta es la **vista**: `title`, `tags`, `done` (falta = `false`), `pinned` (falta = `false`), `project` (falta = `null`) y `annotated_by` (los `(app, id)` aplicados, en orden). El elemento original no cambia.
- Una anotación a algo que todavía no se ve (otra máquina, una app sin abrir) se guarda y se aplica cuando aparece.

## 6. Privacidad

- Es [datos §6](nu9ve-data-v1.md#6-privacidad): un elemento `personal` no sale del equipo salvo por decisión de la persona. Publicarlo en la carpeta de intercambio para **sus** otras máquinas sigue esa regla.
- **Debe:** por MCP, de un elemento `personal` se entrega sólo `app`, `id`, `kind`, `privacy`, `created_at`, `updated_at` y `deleted`; nunca su texto, título, etiquetas, enlaces, rutas ni `body`, salvo una herramienta que la persona habilitó para eso.
- **Debe:** las rutas de `files` no salen del equipo: en la carpeta de intercambio viajan el `sha256` y los `bytes`, sin `path`.

## 7. Ejemplos

[`data/items-examples-v1.json`](../data/items-examples-v1.json): la raíz por sistema y en QA, qué carpetas y meses se listan, versiones válidas e inválidas con su código (§2), qué versión siguiente acepta un escritor (§3), cómo se junta una carpeta con su índice y su registro (§4) y la vista de varias carpetas con anotaciones (§5). `python3 -I scripts/items-examples.py --check` comprueba el archivo contra la referencia del script.

## 8. Adopción

La primera app que escribe es la que captura notas; la que más lee es la que organiza (una bandeja con notas, enlaces e ideas). Un formato propio que ya exista (enlaces guardados, el índice de samples de una app) se migra una vez a elementos: cada entrada vieja es la `rev` 1 de un elemento, con su id viejo en `body.legacy_id` si hace falta encontrarla.

## 9. Decisiones abiertas

1. **Rotar y compactar el registro.** Hoy sólo crece (salvo la purga). Cuándo se compacta un mes viejo a sus últimas versiones se decide cuando una carpeta pase de 10 000 líneas.
2. **Windows.** El candado y los permisos siguen `nu9ve-fs`; falta probarlo allá.
3. **Intercambio.** Cómo viaja exactamente el registro en `apps/<app>/` de la [carpeta de intercambio](nu9ve-exchange-v1.md) (firma por línea, sin `path`) se escribe con F1.

## Cambios

Un tipo nuevo, un campo opcional nuevo o un `rel` nuevo es una versión menor, con los ejemplos al día en su commit. Cambiar el significado de un campo, de §4 o de §5 es `nu9ve-items/2`.
