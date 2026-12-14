# nu9ve-mcp

El binario `nu9ve` de la suite, con dos órdenes:

- **`nu9ve mcp [--allow-actions]`:** el servidor MCP de la suite ([diseño](../../docs/suite-mcp.md)). Los niveles con sus anotaciones, las versiones, el resultado con su tope de 200 KiB y la limpieza de `_untrusted` son los de [`nu9ve-mcp-server`](../nu9ve-mcp-server/); el bucle es propio, porque avisa `tools/list_changed` desde otro hilo y contesta cada mensaje de un lote en su línea.
- **`nu9ve agent <orden>`:** el agente de la suite ([`nu9ve-agent-v1`](../../contracts/nu9ve-agent-v1.md)). Guarda la identidad del dispositivo y su clave, y escribe y lee la [carpeta de intercambio](../../contracts/nu9ve-exchange-v1.md).

## `nu9ve agent`

Primer corte (2026-11-22). Cada orden imprime su resultado en JSON.

| Orden | Qué hace |
| --- | --- |
| `init` | Crea `device.json` si no está ([`nu9ve-device`](../nu9ve-device/)) y la clave Ed25519 del dispositivo si no la hay. En macOS, la guarda en el llavero (servicio `xyz.nu9ve.agent`, cuenta `device_id`). Muestra la huella para emparejar |
| `name <NOMBRE>` | Cambia el nombre del dispositivo |
| `exchange <CARPETA>` | Elige la raíz de la carpeta de intercambio. Rechaza iCloud Drive, Dropbox, Google Drive, OneDrive y `~/Library/CloudStorage`, porque v1 no cifra |
| `publish` | Escribe la carpeta de esta máquina: `device.json`, `volumes.json` (los discos con marcador montados en `/Volumes`, con su serial de `diskutil`) y `catalog/<app>.json` de cada motor vivo con `data_catalog_v1`. Lo personal va sólo con su forma, salvo lo compartido. Sólo reescribe lo que cambió, y la «última vez» de un disco cuenta como cambio una vez por hora |
| `read` | Lee las carpetas de las otras máquinas y da a cada archivo su estado (`ok`, `stale`, `untrusted`, `invalid`), con el nombre de cada máquina, sus discos y cuántos datasets tiene cada app |
| `pair <DEVICE_ID> <HUELLA>` | Empareja otra máquina si su `device.json` está firmado por la clave que publica y su huella empieza por lo que la persona leyó en la otra pantalla (al menos 32 caracteres, con o sin espacios) |
| `unpair <DEVICE_ID>` | La deja de leer, y olvida los pedidos pendientes con ella, sus respuestas y lo recibido de ella |
| `share <OWNER:ID>`, `unshare <OWNER:ID>` | «Disponible en todas mis máquinas»: lleva un dataset personal entero a las demás, y su app puede ofrecerlo sola. `unshare` lo deja otra vez sólo con su forma y deja de ofrecer sus archivos |
| `status` | El dispositivo, la huella, la carpeta, los emparejados, el último `seq` y el pid del servicio, si corre |
| `sync` | Publica, lee y hace la pasada de pedidos y dueñas, como el servicio cada pocos minutos |
| `offer <ARCHIVO> [--dataset <OWNER:ID>]` | Ofrece un archivo para cuando otra máquina lo pida. Queda donde está. Sólo uno de hasta 64 MiB se puede enviar; uno más grande se ofrece por su dataset y se responde con su disco |
| `unoffer <ARCHIVO>` | Deja de ofrecerlo |
| `call <MÉTODO> [JSON]` | Corre un método del motor `suite` sin el servicio |
| `install [--by <APP>]` | Instala o actualiza el agente desde este binario, si la tabla de §3 lo dice (nunca baja de versión; un `public` no reemplaza un `cloud`). Un instalador a la vez: toma `install.lock` en la carpeta del agente (espera hasta 60 s) y vuelve a leer lo instalado con el candado tomado, así que dos apps con `--auto` en el mismo segundo no dejan la más vieja. Para el que corre, publica con rename, escribe `agent.json` y, fuera de QA, el LaunchAgent `xyz.nu9ve.agent` (o la tarea «nu9ve agent» en Windows) |
| `install --by <APP> --auto` | [§3.1](../../contracts/nu9ve-agent-v1.md#31-actualizar-solo-versión-menor-del-2026-11-29): lo corre una app al arrancar, sin preguntar. Actualiza sólo si hay un agente instalado más viejo, el binario va dentro de una app en `/Applications` o `~/Applications`, y la app y el agente están firmados por el mismo Team ID de la suite (`SUITE_TEAMS`). Si no, responde `action: keep` con el motivo en `auto` (`qa`, `ask_install`, `keep`, `not_in_app`, `app_elsewhere`, `unsigned`, `team_not_suite`, `team_mismatch`, `unsupported`), sin error. En Rust, `nu9ve_mcp::agent::install::install_auto` |
| `start` | «Arrancar» de §5: arranca el agente instalado que no corre, con el arranque del sistema (lo vuelve a escribir si falta), nunca una copia de la app. Responde `started` o el motivo (`absent`, `running`, `qa`) |
| `uninstall` | Quita el arranque, el binario y `agent.json`. Nunca `device.json`, la clave, la carpeta de intercambio ni el estado del agente |
| `state` | Lo que ve una app (§5): `absent`, `installed`, `running` u `outdated`, con la acción de §3 si la app trae este binario. En Rust, `nu9ve_mcp::agent::install::state_of` |
| `serve` | El servicio de fondo (§4 y §5 del contrato). Publica cuando cambia el registro de motores o un disco se monta, y lee las emparejadas cada 3 minutos. Un solo `serve` por carpeta del agente (candado `serve.lock`). Para con `SIGTERM` o `SIGINT`. En macOS espera en kqueue y no gasta en reposo |

### Llevar el agente en una app

Una app que trae `nu9ve` en su bundle (para instalarlo y ponerlo al día, §3.1) compila este crate desde su copia del core. En `vendor/nu9ve-core.paths` fija `rust/nu9ve-mcp` y los crates del core de los que depende: `nu9ve-device`, `nu9ve-engine`, `nu9ve-exchange`, `nu9ve-fs`, `nu9ve-hue`, `nu9ve-ipc`, `nu9ve-json`, `nu9ve-kasa`, `nu9ve-lights`, `nu9ve-mcp-server`, `nu9ve-midi`, `nu9ve-models`, `nu9ve-recording` y `nu9ve-volumes` (`cargo tree -p nu9ve-mcp -e normal` da la lista al día); los perfiles de `data/midi/` que `nu9ve-midi` lee **al compilar** ([su README](../nu9ve-midi/README.md#fijar-y-verificar)); `rust/Cargo.lock` y `rust/rust-toolchain.toml`, para compilar con `--offline --locked` lo mismo que el core. Firma el binario con el mismo Team ID que la app (§3.1, condición 7).

Los archivos del agente (`config.json`, `state.json` con el último `seq` y lo aceptado de cada archivo, `seen/` con la última copia aceptada de cada máquina, `paired.json` y `shared.json`) están en su carpeta, `~/Library/Application Support/nu9ve/agent/`.

### El motor `suite`

`serve` sirve `suite.sock` en la carpeta del agente y se registra como el motor `suite` (protocolo `nu9ve-suite/1`, capacidades `devices_v1`, `exchange_v1`, `mcp_tools_v1` y, desde 0.6.0, `models_v1`). En `nu9ve mcp` aparecen:

| Herramienta | Nivel | Qué da |
| --- | --- | --- |
| `suite_devices` | Leer | Esta máquina (nombre, huella, apps vivas) y las demás de la carpeta: emparejada o no, nombre, última escritura, estado de cada archivo, catálogos y discos |
| `suite_volumes` | Leer | Cada disco con marcador: si está montado aquí y en qué máquina se vio, cuándo |
| `suite_where` | Leer | Dónde está un proyecto (`project_key`, con subproyectos), un dataset (`owner:id`) o un objeto (`sha256`) |
| `suite_leases` | Leer | Qué máquina es dueña de cada proyecto, y si hay conflicto |
| `suite_lease_take` | Editar | Pasa a esta máquina la dueña de `(app, project_key)` |
| `suite_lease_release` | Editar | Esta máquina deja de ser dueña de un proyecto, sin pasárselo a otra |
| `suite_pull` | Editar | Pide a una máquina emparejada un objeto o un dataset. Con `drop: true` quita el pedido, la respuesta y la copia recibida |

Una app llama los mismos métodos por su nombre (`devices`, `where`…), sin `grant`, y además `offer` y `unoffer`, `shared`, `share` y `unshare` ([exportar §5](../../contracts/nu9ve-export-v1.md#5-ofrecer-sola-lo-compartido)), y `app_publish`, `app_append` y `app_read` para su carpeta `apps/<app>/` en las otras máquinas.

**Pedidos y dueñas** ([intercambio §7 y §7.1](../../contracts/nu9ve-exchange-v1.md#7-pedidos)): tras cada lectura, el agente responde lo que le piden (copia lo ofrecido de hasta 64 MiB a `objects/sha256/`, o lo que exporta el motor dueño con `data_export` si su registro dice `data_export_v1` ([exportar un dataset](../../contracts/nu9ve-export-v1.md)), o anota `too_large` con el disco, `not_shared` para lo personal que la persona no compartió, o `not_found`), recibe lo que pidió en `received/<hex>` si el hash coincide, y suelta la dueña de un proyecto que otra máquina le tomó. Lo que viene de otra máquina sale en campos `_untrusted`; de lo personal, sólo su forma. Cada edición queda en `changes.ndjson`. `engine_shutdown` para el agente en orden.

### Modelos (`models_v1`)

Desde 0.6.0 ([agente §5.1](../../contracts/nu9ve-agent-v1.md#51-modelos-models_v1)): `model_call`, `model_call_status`, `model_usage`, `model_catalog`, `model_key_set` y `model_key_state`, sólo para apps (sin herramientas MCP), con [`nu9ve-models`](../nu9ve-models/). La clave de OpenRouter va al llavero (`xyz.nu9ve.models.openrouter`, cuenta `api_key`); en QA, a `models-secrets.json` (`0600`) de la carpeta del agente. Cada llamada que sale deja su asiento en `usage/<device_id>/<AAAA-MM>.jsonl`, junto a la carpeta del agente (`NU9VE_USAGE_DIR` la cambia; en QA, sin ella, `<agente>/usage`). Las llamadas se atienden sin el candado del agente. En QA, `NU9VE_MODELS_OPENROUTER_URL` manda las llamadas a un proveedor falso; fuera de QA se ignora. `tests/models.rs` llama por el motor con un OpenRouter falso en 127.0.0.1: la clave, lo que se niega antes de llamar, la llamada con su costo, `call_id_used`, un 402, `model_call_status`, `model_usage` y el archivo `0600` sin contenido.

### La cuenta (`cloud_v1`)

Desde 0.10.0 ([agente §5.2](../../contracts/nu9ve-agent-v1.md#52-la-cuenta-cloud_v1)): `cloud_state`, `cloud_login`, `cloud_login_cancel`, `cloud_logout`, `cloud_devices`, `cloud_device_rename` y `cloud_device_revoke`, sólo para apps (sin herramientas MCP) y sin el candado del agente. El agente los anuncia sólo si junto a su binario hay un módulo `nu9ve-cloud` de confianza (`src/agent/cloud.rs`), y lo corre una vez por petición con `--json`. El login corre en segundo plano: `cloud_login` responde con la URL en cuanto el módulo la da, y `cloud_state` dice cuándo terminó. En QA, `NU9VE_CLOUD_BIN` da el módulo y sus secretos van a `<agente>/cloud`. `tests/cloud.rs` lo prueba con un módulo falso: entrar, esperar al navegador, dispositivos, un login negado, uno cancelado, salir, y un módulo que otros pueden cambiar, que no se usa. El cliente de Swift es [`Nu9veAccount`](../../swift/README.md).

### El controlador de la suite (`surface_v1`)

Desde 0.3.0, en macOS, `serve` también es el único dueño del controlador ([`nu9ve-surface-v1`](../../contracts/nu9ve-surface-v1.md)), con `nu9ve-midi` para el perfil, las luces y CoreMIDI:

- Sirve `runtime/surface` en la carpeta del agente (carpeta `0700`, socket `0600`, sólo el mismo usuario por `getpeereid`), marcos de 4 bytes más JSON de hasta 64 KiB. Mientras lo sirve, el motor `suite` dice `surface_v1` y la ruta en `engine_info.surface.socket`.
- Lee los mapas de `controllers/<perfil>/<app>.json` y `controllers/suite.json`, y la señal de grabación de `recording/`, carpetas hermanas de la del agente (`NU9VE_CONTROLLERS_DIR` y `NU9VE_RECORDING_DIR` las cambian). Las vigila con kqueue.
- Abre CoreMIDI sólo mientras hay una app conectada con un mapa encendido o la página de la suite está encendida; el hilo de CoreMIDI duerme hasta un aviso. El parpadeo por software corre sólo mientras algo parpadea.
- Cada app tiene su escritor: un valor continuo que todavía no salió se reemplaza por el último del mismo control; un disparo nunca se pierde.
- Al parar (señal, `engine_shutdown` o una actualización) apaga las luces y manda `released` a cada app. Desde 0.5.1, al irse la última app con mapa de un aparato, y al parar, manda un cuadro entero apagado (`LightBoard::blackout`, efectos incluidos) antes de cerrar el puerto.
- **Efectos, desde 0.5.0** ([surface §4.1](../../contracts/nu9ve-surface-v1.md#41-efectos)): `effect` y `effect_stop`, con los de `nu9ve_midi::effect` (seis; `sweep` desde 0.5.1), dibujados bajo las luces de acción, las zonas de otras apps y el control de página. Un solo reloj monótono: el hilo central espera con `recv_timeout` hasta el próximo cuadro (30 por segundo como máximo) sólo mientras haya un efecto visible, el fin de un `once` o un redibujo pendiente; si no, espera sin plazo. El cuadro siguiente cuenta desde que el anterior salió, así que una salida lenta salta cuadros y deja pasar los demás eventos. Una luz de acción sale con su evento, sin esperar un cuadro. Las luces que cambian a la vez van juntas (`LightBoard::with_batches`).
- **El aparato que sale de su modo, desde 0.5.0** ([surface §4.2](../../contracts/nu9ve-surface-v1.md#42-el-aparato-que-se-va-vuelve-o-cambia-de-modo)): con `feedback.mode`, una nota o un CC de ningún control, o un SysEx de estado distinto del esperado, pone `mode_ok: false` en `devices`, frena las acciones y redibuja (`init`, consultas de modo y el cuadro) como mucho una vez cada 2 s.
- **Argumentos objeto, desde 0.6.1** ([surface §4](../../contracts/nu9ve-surface-v1.md#4-mensajes)): el `welcome` dice `features: ["object_arguments"]`. A una app que lo dijo en su `hello`, un mapeo con un objeto de argumento le manda el objeto en `action`, y sus estados con objeto se comparan por JSON canónico (`nu9ve_json::canonical`). A las demás, como antes: el mapeo queda apagado y no se enruta, y un estado con objeto se ignora. La vida del aparato que cumple el agente (cerrar una conexión, salir por señal) está en [surface §7.1](../../contracts/nu9ve-surface-v1.md#71-la-vida-del-aparato).
- **La página de la suite, desde 0.8.0** ([surface §12](../../contracts/nu9ve-surface-v1.md#12-página-de-la-suite)): con `suitePage` en `controllers/suite.json`, el agente abre el MIDI sin apps y pinta en el aparato una página propia, una «app» interna con la conexión 0 (`surface::SUITE`), última en el recorrido del control de página. Sus acciones las hace el agente, en un hilo aparte: `suite.app.open` abre una app de `installed/` con `open -a` (con `url`, sólo por esa app; con `keys`, el atajo por Quartz a ese proceso, con el permiso de Accesibilidad, que pide una vez); `suite.app.action` manda la acción a la app conectada con `via: "suite"` o, cerrada, la abre con `open -g -j` y se la da al llegar su `hello` (como mucho 20 s, mientras el pad parpadea); `suite.lights.look` pone un *look* por el servicio de luces. `fill` llena con las apps instaladas y los favoritos de las apps que diga. Vigila `installed/` y la biblioteca de luces con kqueue, como los mapas.
- **Apps escondidas y color propio, desde 0.9.0** (surface §7.1 y §12.4): `hidden` (en `hello` o como mensaje) saca a la app de la página y del recorrido del control de página, sin cerrar su conexión ni sus zonas; `focus` lo termina. `welcome` lo anuncia en `features`. Un `suite.app.open` sin `color` toma el de `installed/<app>.json`.
- **Se arranca de nuevo solo, desde 0.5.1:** un vigilante duerme mientras el hilo central espera eventos y, si uno tarda más de 20 s (una llamada a CoreMIDI que no vuelve), el agente vuelve a arrancar; lo mismo tras tres clientes de CoreMIDI rechazados en el proceso con un estado que no es `SERVER_STARTING`. Bajo launchd (`XPC_SERVICE_NAME` es `xyz.nu9ve.agent`) sale con 75 y launchd lo arranca (`KeepAlive` sin `SuccessfulExit`); arrancado a mano o en QA se vuelve a ejecutar con los mismos argumentos y entorno. El registro dice cómo arrancó (`started by launchd` o `by hand`) y por qué vuelve a arrancar (`starting again: …`).
- **`install` y launchd, desde 0.5.1:** tras `bootout` espera a que launchd suelte el servicio; `bootstrap` en `gui/<uid>` se reintenta unos segundos, luego `kickstart -k` si sigue cargado, y si nada funciona es un error (antes quedaba un agente instalado y parado sin aviso). El agente corre con el entorno de launchd, no con el de la app que corrió `install --auto`.
- `surface::Server` y `surface::Surface` son públicos para las pruebas: `tests/surface.rs` conecta apps falsas al socket real con un MIDI falso (acciones, luces, mapa que cambia en disco, página por foco, zona mientras se graba, control de página, `released`, `hello` inválido y, desde 0.5.0, efectos que corren, se reemplazan y se paran, capas contra una zona de grabación, el aparato que se va y vuelve, el agente que se reinicia, la salida de Programmer, el reloj que se apaga y una salida lenta; desde 0.5.1, el vigilante con una apertura que no vuelve; desde 0.6.1, los argumentos objeto y el cliente en Rust de `nu9ve-surface` contra el agente real, de `hello` a `leave` con todos los pads apagados; desde 0.8.0, la página de la suite sin apps, sus acciones, la acción guardada hasta el `hello`, su plazo de 20 s y el recorrido con Session; desde 0.9.0, la app que se esconde y devuelve la página de la suite, la que arranca escondida y el color propio de `installed/`).

**QA:** `NU9VE_AGENT_DIR` cambia la carpeta del agente y obliga a dar también `NU9VE_DEVICE_FILE`. Con eso, la clave va en un archivo de la carpeta y no en el llavero. `NU9VE_ENGINES_DIR` y `NU9VE_VOLUMES_DIR` cambian el registro y la carpeta de montajes. `tests/agent.rs` corre dos máquinas así, con una carpeta compartida.

**Falta** para cerrar F1:
- la clave en Windows;
- el canal propio entre agentes.
