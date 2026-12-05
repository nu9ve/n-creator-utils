# Catálogo de comandos v1

Estado: **vigente** desde el 2026-12-04; la usan Stalker y Kyū ([adopción](https://github.com/nu9ve/inner-core/blob/main/docs/adoption.md)). Cambia sólo por versión. Define el **catálogo de comandos de una app como datos**: cada cosa que la app sabe hacer se declara una vez, con un id estable, y de esa entrada salen el menú, la paleta, el panel de atajos, el control del aparato ([surface](nu9ve-surface-v1.md)), el nodo de un flujo y la herramienta MCP ([`mcp_tools_v1`](../docs/suite-mcp.md#4-herramientas-de-cada-app)). Es la base de las [extensiones](https://github.com/nu9ve/inner-core/blob/main/docs/suite-extensions-next.md#2-la-idea-que-los-une-todo-es-una-acción-del-catálogo): una extensión sólo agrega comandos. Parte del catálogo con ids de SoundBender (`ShortcutCatalog`, `682396b`), del de surface y de las acciones tipadas de nove (`port-v1`: `next_steps.action`, el nodo `recipe.run`). Ejemplos: [`data/commands-examples-v1.json`](../data/commands-examples-v1.json), escritos por la referencia [`scripts/commands-examples.py`](../scripts/commands-examples.py). Decisión del usuario del 2026-11-28: contrato propio.

**Debe** es obligatorio. **Conviene** es lo recomendado. «Comando» es una entrada del catálogo. Se llama así, y no «acción», para no confundirlo con [`nu9ve-action-v1`](nu9ve-action-v1.md), que es el progreso de una acción larga. [Interacción §1](nu9ve-interaction-v1.md#1-un-solo-catálogo) sigue diciendo qué debe tener el catálogo en la interfaz; este contrato dice su forma como datos y cómo sale del motor.

## 0. Para qué y para qué no

- **Para** que una sola entrada sirva en todas las caras, sin recompilar las demás: lo que la app agrega (un preset, una extensión) aparece en el menú, en el aparato, en los flujos y por MCP a la vez.
- **No** cambia cómo corre un comando: lo corre el método del motor que nombra (`run`), con sus reglas y validaciones. El catálogo no es otro canal.
- **No** decide permisos por su cuenta: el nivel (§1) y el [modo de autonomía](nu9ve-extension-v1.md#5-modos-de-autonomía) de la app dicen qué se confirma.

## 1. Un comando

```json
{
  "id": "track.separate_stems",
  "title": "Separar en stems",
  "group": "Pistas",
  "kind": "trigger",
  "short": "Stems",
  "keys": "⌥⌘S",
  "level": "act",
  "long": true,
  "input_schema": {"type": "object", "properties": {"track": {"type": "string"}}, "required": ["track"], "additionalProperties": false},
  "output_schema": {"type": "object", "properties": {"stems": {"type": "array"}}},
  "run": {"method": "track_separate_stems"},
  "mcp": true
}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `id` | Sí | Estable: nunca cambia ni se reutiliza para otro comando. Dos o más partes separadas por `.`, cada una `[a-z][a-z0-9_]*`, hasta 64 caracteres (`transport.play_pause`, `edit.copy_region`). Lo que nombran un mapa del controlador, un evento de la sesión, un flujo o una automatización. Nunca las teclas |
| `title` | Sí | Lo que lee la persona, en el idioma de la app: 1 a 120 caracteres, sin caracteres de control |
| `group` | Sí | El grupo del menú y del panel (`Pistas`), 1 a 64 caracteres |
| `kind` | Sí | `trigger` (se dispara una vez), `continuous` (toma un valor de 0 a 1 o un delta, [surface §4](nu9ve-surface-v1.md#4-mensajes)) o `gesture` (se documenta, pero ninguna otra entrada lo invoca: arrastrar, pellizcar) |
| `level` | Sí | El de [MCP v1 §2](nu9ve-mcp-v1.md#2-cuatro-niveles-de-herramientas): `read`, `show`, `edit` (cambia lo propio de la app y se deshace) o `act` (trabajo hacia fuera, o lo irreversible) |
| `irreversible` | No | `true` si el deshacer de la app no lo revierte (§3). Falta = `false`. Exige `level: act` |
| `short` | No | Lo que cabe en un keycap o en el aparato, hasta 24 caracteres |
| `keys` | No | Las teclas por omisión, como las escribe la app (`⌥⌘S`). Sólo interfaz: la persona las cambia y nadie más las usa |
| `input_schema` | No | JSON Schema de los argumentos, un objeto con `"type": "object"`. Falta = sin argumentos (`{}`) |
| `output_schema` | No | JSON Schema de `data` de la respuesta. Falta = no se promete forma |
| `arguments` | No | Los valores con nombre de un comando con un argumento elegible (presets), como en [surface §4](nu9ve-surface-v1.md#4-mensajes): `[{value, title}]`, hasta 128 |
| `long` | No | `true` si corre como acción larga: quien lo lanza da un `progress_id` y lee [`action_progress`](nu9ve-action-v1.md). Falta = `false` |
| `run` | No | `{"method": "<método del motor>"}`: el método que lo corre, con los argumentos como `params`. Falta = un comando sólo de interfaz (pantalla completa, cambiar de herramienta) que el motor no corre |
| `mcp` | No | `true` si se ofrece como herramienta MCP (§4). Falta = `false`. Exige `run` |
| `origin` | No | `app` (falta = `app`) o `extension:<id>` cuando lo agregó una [extensión](nu9ve-extension-v1.md) |

- **Debe** al lector: ignorar campos que no conoce, en el catálogo y en cada comando.
- **Debe:** un `gesture` no lleva `run` ni `mcp`.
- **Debe:** `level: edit` sólo para lo que la app deshace (lo guarda en su registro de cambios, [MCP v1 §3](nu9ve-mcp-v1.md#3-permiso-por-sesión-y-registro-de-cambios)).
- **Debe:** `run.method` cumple `^[a-z][a-z0-9_]{0,63}$` y es un método que el motor lista en `engine_info` (`ported` o `native`).

## 2. El catálogo y el motor

Un motor que lo sirve lista `commands_v1` en `capabilities` de su `engine_info` y en su [registro](nu9ve-registry-v1.md#2-archivo). Un método de lectura:

```json
{"id":3,"method":"commands","params":{}}
→ {"id":3,"ok":true,"data":{"contract":"nu9ve-commands/1","revision":"7","commands":[…]}}
```

- **Debe:** `revision` es una cadena de 1 a 64 caracteres que cambia cada vez que cambia el catálogo (un preset nuevo, una extensión habilitada). Un cliente que guarda el catálogo lo vuelve a pedir cuando cambia (§4: `nu9ve mcp` lo compara cuando lista herramientas).
- **Debe:** hasta 1000 comandos, sin ids repetidos, y el catálogo entero hasta 512 KiB.
- **Debe:** el catálogo depende sólo de la app, el perfil y lo habilitado, no de quién pregunta. Lo que un comando no puede hacer **ahora** (no hay pista activa) lo dice su estado en surface o el error del método, no su ausencia.
- Lo que se declara sólo en la interfaz y el motor no conoce (`keys`, comandos sin `run`) también puede ir: así el agente sabe qué existe, aunque no lo pueda correr.

El primer problema, en este orden, da su código: `not_object`, `missing_field`, `wrong_type`, `unknown_contract`, `bad_revision`, `too_many`; por cada comando en orden: `wrong_type`/`missing_field`, `bad_id`, `duplicate_id`, `bad_title`, `bad_group`, `bad_kind`, `bad_level`, `bad_short`, `bad_schema`, `bad_arguments`, `bad_run`, `bad_origin`, `gesture_runs`, `mcp_without_run`, `irreversible_not_act`; y después `name_collision` (§4).

## 3. Reversible e irreversible

Decisión del usuario del 2026-11-28 ([extensiones §8](https://github.com/nu9ve/inner-core/blob/main/docs/suite-extensions-next.md#8-decisiones-del-usuario-2026-11-28)): **es irreversible lo que el deshacer de la app no revierte**:

- borrar datos de la persona sin papelera (media, una tarjeta, un proyecto, liberar espacio);
- enviar o publicar fuera de la máquina (un mensaje, subir, publicar en un catálogo);
- gastar dinero o cuota de pago;
- tocar credenciales, secretos o permisos;
- dar a una extensión un permiso nuevo (un host, una carpeta, una herramienta, [extensión §6](nu9ve-extension-v1.md#6-permisos-y-límites)).

Lo demás, con deshacer, es reversible. Un comando irreversible lleva `irreversible: true` y `level: act`, y **siempre** se confirma en la app, en cualquier modo. Lo que [MCP v1 §2](nu9ve-mcp-v1.md#2-cuatro-niveles-de-herramientas) prohíbe como herramienta (borrar media, operar en un broker, enviar mensajes, tocar credenciales) sigue con `mcp` falso.

## 4. Las caras de un comando

| Cara | Qué comandos | Cómo |
| --- | --- | --- |
| Menú, paleta, panel de atajos | Todos | `title`, `group`, `keys`, `short`; interacción §1 |
| Control del aparato | `trigger` y `continuous` | El mensaje `catalog` de [surface §4](nu9ve-surface-v1.md#4-mensajes) es la proyección `{id, title, group, kind, arguments}` |
| Nodo de un flujo | Con `run`, no `gesture` | `{"op": "command", "params": {"command": "<id>", "arguments": {…}}}`. El flujo valida los argumentos con `input_schema` y conecta la salida con `output_schema`. Un `long` corre con su `progress_id` |
| Herramienta MCP | Con `mcp: true` | Abajo |

**MCP.** Un motor con `commands_v1` y `mcp_tools_v1` publica en `mcp_tools` cada comando con `mcp: true`, así:

- `name`: el `id` con `.` cambiado por `_` (`track.separate_stems` → `track_separate_stems`); `nu9ve mcp` le suma el prefijo de la app. Dos comandos con el mismo nombre así hacen inválido el catálogo (`name_collision`).
- `title`, `level` e `input_schema` (o `{"type":"object","properties":{},"additionalProperties":false}` si falta) son los del comando. `description` la pone la app.
- Un `mcp_call` de ese nombre corre `run.method` con `arguments` como `params`, más `agent` y `grant`, con las reglas de [MCP v1](nu9ve-mcp-v1.md). Uno `irreversible` lo confirma la app en su ventana antes de correr, aunque llegue con `grant: "act"`.
- Un motor puede tener herramientas que no son comandos (`<app>_status`). Lo que sí es comando no se declara dos veces.

## 5. Ejemplos

[`data/commands-examples-v1.json`](../data/commands-examples-v1.json): catálogos válidos e inválidos con su código, y por cada válido sus caras: las herramientas MCP que salen, el `catalog` de surface y qué comandos pueden ser nodo de un flujo. `python3 -I scripts/commands-examples.py --check` los comprueba contra la referencia.

## 6. Adopción

| App | Qué tiene | Qué falta |
| --- | --- | --- |
| SoundBender | `ShortcutCatalog` con 66 ids estables, título, grupo, teclas y `kind` (`682396b`), y el `catalog` de surface | `level`, `run` y `mcp` por comando; servirlo con `commands` cuando tenga motor registrado |
| nove | Acciones tipadas (`next_steps.action`, `recipe.run`) y flujos (`port-v1`), `mcp_tools_v1` a mano | Un catálogo con ids para sus métodos; el nodo `command` en sus flujos; derivar `mcp_tools` del catálogo |
| Stalker | `StalkerAction` con `kind` y `color` para surface | Ids, `level` y `title` en el mismo catálogo |
| nüün, Clipper, Kyū, curado | Catálogos de atajos de interacción §1 a medias | Empezar por los ids |

Encargos: [cada app](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md#el-catálogo-de-comandos).

## 7. Decisiones abiertas

1. **Descripciones para el agente.** `description` de cada herramienta la pone la app; podría ir en el comando (`agent_hint`) para no repetirla. **Decidido por el usuario (2026-11-28): se espera** a la primera app que derive sus herramientas del catálogo.
2. **Comandos por perfil.** El catálogo ya depende del perfil (lo habilitado); si un perfil oculta comandos de la app, falta decir cómo se dice.
