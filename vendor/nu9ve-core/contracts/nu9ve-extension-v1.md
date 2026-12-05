# Extensiones v1

Estado: **borrador** (2026-11-28), sin ejemplos ni código. Define lo que la persona, o su agente, agrega a una app **sin recompilarla**, en los niveles sin código de la [propuesta de extensiones](https://github.com/nu9ve/inner-core/blob/main/docs/suite-extensions-next.md#1-no-es-una-sola-cosa): plantilla o receta (nivel 1), flujo (2) y fuente de datos (3). Dice dónde viven, su manifiesto, sus estados, sus permisos y límites, y los **modos de autonomía** que deciden qué hace el agente sin preguntar. Con las decisiones del usuario del 2026-11-28 ([extensiones §8](https://github.com/nu9ve/inner-core/blob/main/docs/suite-extensions-next.md#8-decisiones-del-usuario-2026-11-28)): el agente hace solo lo reversible, con deshacer, y confirma lo irreversible; los modos son Preguntar, Auto y Acceso completo, con Auto por omisión; irreversible es lo que el deshacer no revierte ([comandos §3](nu9ve-commands-v1.md#3-reversible-e-irreversible)).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Extensión» es una carpeta con su `extension.json`; «host», la app que la carga; «persona», quien usa la app; «agente», un cliente MCP que actúa por ella.

## 0. Para qué y para qué no

- **Para** que una extensión sólo **agregue comandos** al catálogo de su app ([`nu9ve-commands-v1`](nu9ve-commands-v1.md)): desde ahí es menú, control del aparato, nodo de un flujo y herramienta MCP sin tocar nada más.
- **Para** que el agente itere solo (escribir, comprobar, ver, habilitar) y la persona pueda pedir «revierte el último cambio».
- **No** corre código de la persona en v1: los niveles 4 (efectos WGSL), 5 (herramientas como yt-dlp) y 6 (código, Python primero con `uv`) quedan para una versión menor, con el `runtime` ya reservado (§2). El lanzador de Python con `uv` y yt-dlp empieza **después de cerrar este borrador** (decisión del usuario, 2026-11-28).
- **No** es un catálogo para compartir: el catálogo público de extensiones abiertas y el marketplace con cuenta (en `inner-core`) llegan después ([§8, punto 4](https://github.com/nu9ve/inner-core/blob/main/docs/suite-extensions-next.md#8-decisiones-del-usuario-2026-11-28)).
- **Nada corre por aparecer en una carpeta**: sólo lo `enabled` (§3), con el hash que se comprobó. Así no se ejecuta «un comando leído de un archivo» (decisión del 2026-11-19).

## 1. Dónde: suite → app → perfil

| Capa | Carpeta (macOS) | Quién la ve |
| --- | --- | --- |
| Suite | `~/Library/Application Support/nu9ve/extensions/suite/<id>/` | Toda app que declara su `kind` |
| App | `…/nu9ve/extensions/<app>/<id>/` | Esa app, en todos sus perfiles |
| Perfil | `…/nu9ve/extensions/<app>/profiles/<profile_id>/<id>/` | Esa app, sólo con ese perfil ([`nu9ve-profile-v1`](nu9ve-profile-v1.md)) |

- En Windows, `%LOCALAPPDATA%\nu9ve\extensions\…`, sin virtualizar (sin probar).
- **Debe:** `NU9VE_EXTENSIONS_DIR` (ruta absoluta) reemplaza `…/nu9ve/extensions`; la QA la usa siempre y una ruta relativa apaga las extensiones.
- **Debe:** el mismo `id` en dos capas: gana la más cercana (perfil sobre app sobre suite), como en las capas de ajustes ([prácticas §4](../docs/practices.md#4-lo-compartido-y-su-copia)). La de abajo no se carga.
- **Debe:** las carpetas son `0700` y de la persona; un archivo que el grupo u otros pueden escribir, o un enlace que sale de la carpeta de la extensión, la deja `broken`.
- El estado (§3) y el modo (§5) viven en `…/nu9ve/extensions/<app>/state.json` y `…/profiles/<profile_id>/state.json`: lo que se habilita es de la capa de perfil.

## 2. Manifiesto

`extension.json`, UTF-8 sin BOM, hasta 64 KiB:

```json
{
  "contract": "nu9ve-extension/1",
  "id": "nasa-apod",
  "version": "1.0.0",
  "title": "Imagen astronómica del día (NASA)",
  "kind": "source",
  "app": "nove",
  "commands": [
    {"id": "source.nasa_apod.read", "title": "Leer la imagen del día", "group": "Fuentes", "kind": "trigger",
     "level": "act", "run": {"method": "source_read"}, "mcp": true}
  ],
  "files": {"source": "source.json"},
  "permissions": {"hosts": ["api.nasa.gov"], "read": ["inputs"], "write": ["own"], "tools": []},
  "limits": {"hosts": {"api.nasa.gov": {"requests": 30, "per_seconds": 3600, "min_interval_seconds": 60, "response_bytes": 2097152}}},
  "secret_refs": [{"name": "api_key", "keychain_service": "nu9ve.extension.nasa-apod"}],
  "origin": {"author": "Persona", "url": null},
  "license": "CC0-1.0",
  "tests": [{"name": "una lectura", "input": {}, "expect": {"type": "object"}}]
}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `contract` | Sí | `"nu9ve-extension/1"` |
| `id` | Sí | `^[a-z0-9][a-z0-9.-]{0,63}$`, el nombre de su carpeta. No cambia |
| `version` | Sí | La de la persona, 1 a 32 caracteres. Informativa: lo que manda es el hash (§3) |
| `title` | Sí | 1 a 120 caracteres |
| `kind` | Sí | `template`, `recipe`, `flow` o `source`. Reservados para una versión menor: `effect`, `tool`, `worker` |
| `app` | Sí | El nombre corto de la app ([registro §2](nu9ve-registry-v1.md#2-archivo)) o `suite` |
| `commands` | Sí | Los comandos que agrega, con la forma de [comandos §1](nu9ve-commands-v1.md#1-un-comando). El host les pone `origin: "extension:<id>"`. Un id que ya es de la app o de otra extensión la deja `broken` |
| `files` | Sí | Los archivos de la extensión por papel (`template`, `recipe`, `flow`, `source`), rutas relativas dentro de su carpeta |
| `permissions` | Sí | §6 |
| `limits` | Con `hosts` | §6 |
| `secret_refs` | No | Secretos por nombre, guardados en el llavero (`keychain_service`). **Nunca** un secreto en un archivo |
| `origin`, `license` | Sí | De dónde viene y su licencia SPDX. Sin origen claro no se habilita, como pide la [GPU](https://github.com/nu9ve/inner-core/blob/main/docs/platforms/gpu.md) |
| `tests` | No | Casos que corre `check` (§4) con datos de ejemplo: `{name, input, expect}`, con `expect` un JSON Schema |
| `runtime` | No | Reservado para el nivel 6 (`python`, después `node` o `bun`). En v1, una extensión con `runtime` queda `broken` |

- **Debe** al host: ignorar campos que no conoce.

## 3. Estados

| Estado | Qué es | Corre |
| --- | --- | --- |
| `draft` | Escrita o cambiada; nadie la comprobó con estos archivos | No |
| `checked` | `check` pasó (§4) y su hash quedó anotado | No |
| `enabled` | Habilitada para este perfil, con ese hash | Sí |
| `disabled` | La persona o el agente la apagó | No |
| `broken` | `check` falló, o sus archivos ya no dan el hash habilitado y la comprobación nueva falla | No |

- **Hash:** `sha256:` del manifiesto y de cada archivo de `files`, en orden de ruta, como `ruta\0largo\0bytes`. El host lo calcula; no va en el manifiesto.
- **Debe:** si los archivos de una `enabled` cambian, el host la vuelve a comprobar antes de usarla. Si pasa y **no pide permisos nuevos**, sigue `enabled` con el hash nuevo (es un cambio reversible, queda en el registro, §4). Si pide permisos nuevos, queda `checked` hasta que la persona los acepte en la app (§5). Si falla, `broken`, y el host sigue usando la versión anterior guardada.
- **Debe:** `state.json` guarda por extensión `state`, `hash`, los permisos aceptados, `changed_at` y quién (`person` o `agent:<clientInfo.name>`).

## 4. Cómo itera el agente

1. **Escribe** en la carpeta de la extensión, o con el comando `extension.draft` del host (nivel `edit`). Queda `draft`.
2. **Comprueba** con `extension.check` (`read`): valida el manifiesto, los comandos con [comandos §2](nu9ve-commands-v1.md#2-el-catálogo-y-el-motor), lintea según el `kind` y corre sus `tests`. Devuelve los errores con archivo, línea y columna. Sin efectos.
3. **Mira** con `extension.preview` (`show`): la plantilla aplicada a un cuadro, el plan del flujo, una corrida en seco de la fuente (una petición, dentro de sus límites).
4. **Habilita** con `extension.enable` (`edit`). Con permisos nuevos es irreversible: la app los muestra con el diff y los confirma la persona (§5).
5. **Deshace** con `agent_undo` («revierte el último cambio»): el host guarda la versión anterior de cada extensión que cambió (`…/<id>/.history/<hash>/`) y la vuelve a poner, con su estado. Deshacer nunca borra la historia.

- **Debe:** cada paso que cambia algo (escribir con `extension.draft`, habilitar, apagar, deshacer) queda en el registro de cambios del agente de la app ([MCP v1 §3](nu9ve-mcp-v1.md#3-permiso-por-sesión-y-registro-de-cambios)), con el hash antes y después.
- **Debe:** el host vigila las carpetas por eventos, no con un temporizador, y recarga en caliente lo que cambió; el catálogo cambia de `revision` ([comandos §2](nu9ve-commands-v1.md#2-el-catálogo-y-el-motor)).

## 5. Modos de autonomía

Cada app tiene un modo, que la persona elige en sus Ajustes (capa de perfil). **Por omisión, Auto.**

| Lo que pide el agente | Preguntar | Auto | Acceso completo |
| --- | --- | --- | --- |
| Leer y mostrar (`read`, `show`) | Solo | Solo | Solo |
| Cambiar lo propio, con deshacer (`edit`): borradores, habilitar sin permisos nuevos, apagar, deshacer | Confirma cada uno | Solo | Solo |
| Actuar hacia fuera (`act` reversible): leer una fuente, correr un flujo | Confirma cada uno | Confirma cada uno | Solo |
| **Irreversible** ([comandos §3](nu9ve-commands-v1.md#3-reversible-e-irreversible)), incluido dar un permiso nuevo a una extensión | Confirma en la app | Confirma en la app | Confirma en la app |

- **Debe:** «confirma» es un diálogo nativo de la app, con su nombre, el del cliente y qué pide; por omisión «No». El modelo nunca lo contesta ([MCP v1 §0](nu9ve-mcp-v1.md#0-principios)). En builds de depuración, `<APP>_QA_MCP_CONFIRM` lo contesta para las pruebas.
- **Debe:** lo irreversible se confirma **en cada vez**, en la app, en cualquier modo. No hay modo que lo salte.
- **Debe:** todo lo que el agente hace solo queda en el registro de cambios y se deshace pidiéndolo.
- **Debe:** subir de modo es decisión de la persona en la app, nunca un comando del agente. Bajar de modo lo puede pedir el agente.
- **Debe:** el modo se guarda como `agent_mode` (`ask`, `auto`, `full`) en la capa de perfil de los ajustes de la app.
- El cliente sigue necesitando `--allow-actions` para ver herramientas `edit` y `act` ([`nu9ve mcp` §5](../docs/suite-mcp.md#5-niveles-y-permiso-por-sesión)): el modo dice qué se confirma, no qué se publica.

## 6. Permisos y límites

| Permiso | Qué deja | En v1 |
| --- | --- | --- |
| `hosts` | Pedir por HTTPS a esos nombres exactos (sin comodines, sin IP, sin `localhost`) | Sólo `source` |
| `read` | `inputs` (lo que se le da al correr) y `own` (su carpeta) | Todos |
| `write` | `own` y, para `source`, el dataset que produce ([`nu9ve-data-v1`](nu9ve-data-v1.md)) | Todos |
| `tools` | Herramientas de la máquina (`tools.json`) | Vacío hasta el nivel 5 |

- **Debe:** el host hace cumplir los permisos; la extensión no tiene otro camino (en v1 no corre código propio).
- **Debe:** cada host de `hosts` lleva sus `limits`: `requests` por `per_seconds`, `min_interval_seconds` entre dos, y `response_bytes`. El host respeta `Retry-After` y suma jitter. Pasar un límite es un error de la corrida, no un reintento en bucle.
- **Debe:** un permiso que la persona no aceptó todavía no se usa. Aceptarlo es irreversible (§5): una vez que algo salió por la red, no vuelve.
- **Conviene:** `terms_url` en el `origin` de una fuente, para que la persona vea las condiciones del servicio antes de aceptar el host.

## 7. Cada nivel

| `kind` | Qué trae | `check` | Cómo corre |
| --- | --- | --- | --- |
| `template` | Una plantilla que el motor interpreta (overlays de Clipper, theme kits) | Su esquema y lint, una imagen de referencia | Lo pide un comando o la propia app |
| `recipe` | Una receta del motor (nüün, racks de SoundBender, presets de curado) | Su esquema; una corrida en seco | Un comando que la corre |
| `flow` | Un flujo de comandos existentes ([comandos §4](nu9ve-commands-v1.md#4-las-caras-de-un-comando), nodo `command`) | Ciclos, tipos y unidades por conexión (`workflow_validate` de nove) | Nace apagado; habilitarlo es `edit`, y cada comando que corre sigue el modo |
| `source` | Un conector declarativo (`http_json`; CKAN y ArcGIS REST después) a datos públicos | Una petición en seco dentro de sus límites, con procedencia | Un comando `act`; su salida es un dataset de `nu9ve-data-v1` |

## 8. Lo que falta para cerrar el borrador

1. **Ejemplos y referencia:** `data/extension-examples-v1.json` (manifiestos válidos e inválidos, capas, hash, estados y la tabla de modos) y su script, antes de la primera implementación.
2. **[MCP v1 §3](nu9ve-mcp-v1.md#3-permiso-por-sesión-y-registro-de-cambios)** (decidido por el usuario el 2026-11-28: se escribe al cerrar este borrador): hoy la primera edición de una sesión abre un diálogo y vale 60 minutos. Con los modos, Auto no pregunta lo reversible y Preguntar pregunta cada vez. Hace falta una versión menor de MCP v1 que diga que el diálogo sigue el modo de la app que lo adoptó.
3. **Windows:** las carpetas sin virtualizar y el llavero (Credential Manager).
4. **Primer usuario:** nove con NASA (fuente); el segundo, Clipper con sus plantillas ([orden](https://github.com/nu9ve/inner-core/blob/main/docs/suite-extensions-next.md#7-orden-propuesto)).
