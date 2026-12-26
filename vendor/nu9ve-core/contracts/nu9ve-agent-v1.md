# Agente de la suite v1

Estado: **vigente** desde el 2026-12-04. Cambia sólo por versión. Con la versión menor de la [§3.1](#31-actualizar-solo-versión-menor-del-2026-11-29) (actualizar solo). Es la primera pieza de F1 en varias máquinas, discos y nube, con la decisión del usuario del mismo día (pregunta 9). Define cómo se instala, se actualiza y se encuentra el agente `nu9ve`: un proceso por usuario y máquina que guarda la identidad del dispositivo y su clave, escribe y lee la [carpeta de intercambio](nu9ve-exchange-v1.md) y, desde F2, la sesión de la cuenta. Ejemplos: [`data/agent-examples-v1.json`](../data/agent-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Agente» es el binario `nu9ve` corriendo como servicio de inicio de sesión. «Instalador» es quien lo pone en la máquina: su propio instalador o una app que lo trae dentro.

## 0. Para qué y para qué no

- **Para** que haya **un solo** agente por máquina, sea quien sea el que lo instaló, y que las apps sepan si está, qué versión es y qué puede hacer.
- **No** es el motor de una app: no guarda datos de ninguna. Les pide su catálogo por su transporte, como `nu9ve mcp`.
- **No** hace falta para que una app funcione. Sin agente, una app hace todo lo suyo y no muestra lo de dispositivos ni nube.

## 1. Dónde

| Sistema | Carpeta del agente | Arranque |
| --- | --- | --- |
| macOS | `~/Library/Application Support/nu9ve/agent/` | LaunchAgent `~/Library/LaunchAgents/xyz.nu9ve.agent.plist`, etiqueta `xyz.nu9ve.agent` |
| Windows | `%LOCALAPPDATA%\nu9ve\agent\` | Tarea programada «nu9ve agent» al iniciar sesión, sólo para ese usuario |

En la carpeta: el binario (`nu9ve` o `nu9ve.exe`) y `agent.json` (§2). Es hermana de `engines/` ([registro §1](nu9ve-registry-v1.md#1-dónde)) y de `device.json` ([dispositivo §1](nu9ve-device-v1.md#1-dónde)).

- **Debe:** en macOS, el LaunchAgent declara `ProcessType` `Interactive`: el agente atiende entrada en vivo (pads MIDI) y abre apps al frente, y la política de fondo de `Background` lo frena. El plist se vuelve a escribir y cargar en cada instalación o actualización (§3, §4) y en «Arrancar» (§5); uno viejo se corrige al actualizar el agente.
- **Debe:** en Windows, la tarea corre sin administrador, sin ventana, también con batería y sin límite de tiempo (el que pone Windows por omisión la para a las 72 horas). Se vuelve a escribir en los mismos casos que el plist.
- **Debe:** `NU9VE_AGENT_DIR` (ruta absoluta) reemplaza la carpeta. En QA se usa **siempre**, y un instalador en QA **no** registra el arranque en el sistema: sólo copia y escribe `agent.json`. Si la variable no es absoluta, no hay agente.
- **Debe:** un instalador con sandbox o en un paquete MSIX escribe la carpeta real, sin virtualizar. Si no puede, no instala: un agente en el contenedor de una app sería otro agente.

## 2. `agent.json`

```json
{"contract":"nu9ve-agent/1","version":"0.3.0","build":"public","installed_at":"2026-11-22T22:00:00Z","installed_by":"nuun","binary":"nu9ve"}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `contract` | Sí | `"nu9ve-agent/1"` |
| `version` | Sí | `MAYOR.MENOR.PARCHE`, enteros sin ceros a la izquierda |
| `build` | Sí | `public` (sin nube) o `cloud` (con el módulo privado `nu9ve-cloud`, un proceso aparte y firmado que el agente lanza) |
| `installed_at` | Sí | RFC 3339 en UTC con `Z` |
| `installed_by` | Sí | `installer`, o el nombre de la app que lo instaló (como en el [registro](nu9ve-registry-v1.md#2-archivo)) |
| `binary` | Sí | El nombre del ejecutable dentro de la carpeta: `nu9ve` o `nu9ve.exe` |

- **Debe:** UTF-8 sin BOM, un objeto JSON, como mucho 4 KiB. El lector ignora campos que no conoce y trata como ausente un archivo inválido.

## 3. Versión: gana la más nueva

Un instalador trae una versión `(v, build)` y encuentra la instalada `(i, build_i)`, o ninguna. Lo que hace:

| Caso | Acción |
| --- | --- |
| No hay agente, o `agent.json` es inválido | `install` |
| `v` mayor que `i`, y no baja de `cloud` a `public` | `offer_update`: una app lo ofrece en Ajustes («Actualizar»); el instalador propio, a quien lo corrió |
| `v` igual que `i`, y `build` es `cloud` sobre `public` | `offer_update` |
| `v` igual, mismo `build` | `keep` |
| `v` menor que `i` | `keep`: **nunca** se baja de versión |
| `build` `public` sobre un `cloud` instalado, de cualquier versión | `keep`: la nube se actualiza con su propio instalador |

- **Debe:** las versiones se comparan por sus tres números, en ese orden.
- **Debe:** una app **nunca** instala en silencio un agente que no está: lo ofrece al primer uso con la hoja de §3.2 (un clic, «Activar» por omisión) y en Ajustes («Instalar el agente»), y sólo instala si la persona acepta. **Actualiza** sin preguntar sólo como dice §3.1; fuera de eso, ofrece «Actualizar» en Ajustes.

### 3.1 Actualizar solo (versión menor del 2026-11-29)

Decisión del usuario del 2026-11-29: el agente se pone al día solo cuando una app oficial de la suite trae uno más nuevo. No hay red ni servidor de versiones: el agente nuevo llega con la build de una app, y la primera que se abra lo instala.

Una app corre, al arrancar y sin preguntar, `nu9ve agent install --by <app> --auto` con el binario que trae. Es ese binario el que decide, con todas estas condiciones, en este orden (sin agente instalado, las 4 a 7 van antes de la 2, [§3.2](#32-ofrecerlo-al-primer-uso-versión-menor-del-2026-12-14)). La primera que falla da el motivo y deja el agente como estaba:

| # | Condición | Si no, `auto` |
| --- | --- | --- |
| 1 | No es QA: `NU9VE_AGENT_DIR` no está puesta | `qa` |
| 2 | Hay un agente instalado (`agent.json` válido). Si no, se ofrece «Instalar el agente», como siempre | `ask_install` |
| 3 | §3 resuelve `offer_update` (más nueva, y nunca `public` sobre `cloud`) | `keep` |
| 4 | El binario está dentro del paquete de una app (`<Nombre>.app`, el de más afuera) | `not_in_app` |
| 5 | Ese paquete está en `/Applications` o en `~/Applications`: no vale una build de desarrollo, ni una carpeta de QA, ni un DMG montado | `app_elsewhere` |
| 6 | El paquete está firmado, válido (estricto y con sus recursos), por un **Team ID de la suite** | `unsigned` si no tiene firma de equipo (ad hoc) o es inválida; `team_not_suite` si es de otro equipo |
| 7 | El binario del agente está firmado por **el mismo** Team ID que la app que lo trae | `team_mismatch` |

Si pasan las siete, `auto` es `update` y se instala exactamente como en §4: copia, `nu9ve --version`, parar el agente, rename y arrancarlo de nuevo; si algo falla, queda el anterior y el resultado lo dice. `agent.json` guarda `installed_by` con el nombre de la app.

- **Team IDs de la suite:** `CL6T53DD56`. Uno nuevo entra sólo por una versión menor de este contrato.
- **Debe:** la firma se lee del sistema, como en el [registro §10.4](nu9ve-registry-v1.md#104-comprobaciones-antes-de-lanzar), con el requisito `anchor apple generic and certificate leaf[subject.OU] = "<Team ID>"`. Cuenta la firma de desarrollo (Apple Development) y la de distribución (Developer ID).
- **Debe:** un agente ad hoc instalado se reemplaza por uno firmado: la confianza sube. Lo contrario no pasa nunca, porque el que llega siempre está firmado por la suite.
- **Debe:** la app no repite estas reglas: llama al binario que trae y lee su respuesta (§5). La respuesta es un objeto con `auto` y, si se actualizó, lo mismo que `install`. Un motivo distinto de `update` **no** es un error: la app sigue con lo de §5 («Actualizar» en Ajustes si el estado es `outdated`).
- **Debe:** después de `update`, Ajustes lo dice una vez y sin interrumpir: «Se actualizó el agente a 0.3.2».
- **En Windows**, `auto` es `unsupported` hasta que la suite tenga certificado de firma: sigue «Actualizar» en Ajustes.
- **El instalador propio** (§8, punto 2) no usa `--auto`: lo corre la persona, que ya eligió.

### 3.2 Ofrecerlo al primer uso (versión menor del 2026-12-14)

Decisión del usuario del 2026-12-14 (§8, punto 5): da igual qué app de la suite se instale primero, o si es la única; con ella la persona debe poder tener las funciones del agente (la cuenta, sus otras máquinas, el MCP, el controlador y las luces) sin saber que existe otra app que lo instala. Antes, sólo lo instalaba desde Ajustes la app que lo traía, y una máquina con otras apps de la suite quedaba sin agente sin que nadie lo dijera.

- **Debe:** toda app de la suite firmada con un Team ID de la suite trae el binario `nu9ve` en su paquete y corre `--auto` al arrancar (§3.1). No hace falta que la app use hoy el agente: lo trae para que la máquina lo tenga.
- **Debe:** cuando `--auto` responde `ask_install`, la app muestra **una vez**, en su primer arranque desde Aplicaciones o en el siguiente en que no haya agente, una hoja **«Funciones de la suite»**:
  - **Qué habilita, en palabras de la persona:** la lista común (entrar con tu cuenta y ver tus máquinas; que tus otras Macs sepan qué tiene ésta; que Claude u otro asistente use tus apps por MCP; el controlador y las luces) más, primero, lo que habilita en **esta** app (por ejemplo, «Ajustes › Cuenta y Otras máquinas»).
  - **Qué instala y qué no:** un servicio pequeño que corre al iniciar sesión, uno por máquina y compartido por todas las apps de la suite; no sube nada a ningún lado sin que entres con tu cuenta; se puede apagar en Ajustes del Sistema, con los elementos de inicio. La hoja no promete quitarlo desde la app: no todas lo ofrecen.
  - **Por qué pide permisos, si los pide después:** el sistema puede avisar «Se agregó un elemento de inicio de sesión» (macOS) o pedir Accesibilidad para los atajos de la página de la suite; la hoja lo dice antes, para que no sorprenda.
  - **Botones:** **«Activar»**, el principal y el que responde a Return, y «Ahora no». Nada se instala si se cierra la hoja sin elegir; sin respuesta, se vuelve a mostrar en el siguiente arranque. Una app puede retrasarla (al grabar, sin ventana): esconderla no cuenta como respuesta.
- **Debe:** «Activar» corre `nu9ve agent install --by <app>` con el binario que trae y, al terminar, dice «Listo: las funciones de la suite están activas en esta Mac» o el motivo si falló, sin otra hoja. Después se comporta como `running` (§5).
- **Debe:** «Ahora no» se recuerda **por app y por máquina** (en las preferencias de la app): esa app no vuelve a mostrar la hoja al arrancar. Sigue «Instalar el agente» en Ajustes, sin aviso que interrumpa.
- **Debe:** si la persona pide algo que necesita el agente (Ajustes › Cuenta, Otras máquinas, una acción del controlador), la app ofrece instalarlo **ahí**, con la misma explicación corta y el mismo «Activar», aunque antes haya dicho «Ahora no». Nunca un error seco ni un botón que no hace nada: si esta copia de la app no puede instalarlo (condiciones 4 a 7 de §3.1), dice por qué y qué hacer, sin «Activar».
- **Debe:** la hoja no aparece al arrancar en QA (`NU9VE_AGENT_DIR`), en una build de desarrollo fuera de Aplicaciones, en un DMG montado ni sin la firma de la suite: las mismas condiciones 4 a 7 de §3.1. Desde el agente 0.15.0, `--auto` las comprueba **antes** de la 2 cuando no hay agente, así que `ask_install` sólo llega a una app oficial e instalada; con un agente anterior, la app lo comprueba ella misma antes de mostrar la hoja.
- **Debe:** si otra app ya lo instaló, no hay hoja: `--auto` da `keep` o `update`. Pudo instalarlo después de esa respuesta, así que la app pregunta `nu9ve agent state` justo antes de mostrarla. Una vista que ofrece el agente en contexto también sólo mira: aparecer no lo instala ni lo actualiza.
- **La cuenta:** el agente que traen las apps es `public` y no lleva el módulo `nu9ve-cloud` (§5.2). Mientras no haya una compilación `cloud` que se distribuya, la sección Cuenta dice que falta y cómo tenerla; cuando la haya, la hoja la instala con el agente.
- **Conviene:** la pieza común, `Nu9veAgentOffer` en [Swift](../swift/README.md#nu9veagentoffer-ofrecer-el-agente) (en Windows, `AgentOffer` y sus vistas, en [`windows/`](../windows/README.md#el-agente-y-la-cuenta)), con la hoja, el texto común en español e inglés, el recuerdo de «Ahora no» y la oferta en contexto. Cada app sólo pasa su nombre y su línea de «qué habilita aquí». Con un agente `public`, la línea de la cuenta dice que su módulo se instala aparte. Así todas se ven y se comportan igual.
- **En Windows,** lo mismo, con la tarea programada en lugar del LaunchAgent y estas diferencias, mientras `--auto` responda `unsupported` por falta de certificado de firma (§3.1):
  - La hoja **no se abre sola** al arrancar: nada prueba que esta copia de la app sea la oficial. La app ofrece «Activar» en Ajustes y en contexto, y ahí la hoja sí se abre cuando la persona pide algo que necesita el agente.
  - Como el agente no se actualiza solo, la oferta en contexto lleva también «Actualizar» (`outdated`) y «Arrancar» (`installed`), según `nu9ve agent state` (§5).

## 4. Instalar, actualizar, quitar

- **Debe:** copiar el binario a un temporal dentro de la carpeta, comprobar que `nu9ve --version` da la versión que se espera, y publicarlo con rename ([`nu9ve-fs`](nu9ve-fs-v1.md)). Después se escribe `agent.json`. Si algo falla, queda el agente anterior.
- **Debe — un instalador a la vez:** instalar, actualizar y arrancar toman un candado exclusivo en `<carpeta del agente>/install.lock` (`0600`) y **vuelven a leer `agent.json` y a resolver §3 con el candado tomado**. Dos apps que corren `--auto` en el mismo segundo con versiones distintas pasarían §3 las dos y el último rename ganaría, quizá el más viejo. Quien espera más de 60 s se rinde sin cambiar nada. No es el candado con el que el agente sirve (`serve.lock`): ése lo tiene el agente que se reemplaza. Versión menor del 2026-12-14 (agente 0.9.0).
- **Debe:** al actualizar, pedir al agente que pare (cooperativo, como [motor §8](nu9ve-engine-v1.md)) antes del rename, y arrancarlo de nuevo con el arranque del sistema (`launchctl kickstart` o la tarea). No hay dos agentes a la vez.
- **Debe:** quitar el agente borra el arranque, el binario y `agent.json`. **Nunca** borra `device.json`, la clave del dispositivo ni la carpeta de intercambio: son de la persona, y otro agente que se instale después los usa.
- **Debe** en macOS: carpeta `0700`, `agent.json` `0600`, binario `0700`.

## 5. Cómo lo ve una app

Al arrancar, y cada vez que abre Ajustes, una app calcula uno de estos estados:

| Estado | Cuándo | Qué muestra |
| --- | --- | --- |
| `absent` | No hay `agent.json` válido | La hoja «Funciones de la suite» una vez por app (§3.2); después, y siempre, Ajustes ofrece «Instalar el agente», sin aviso que interrumpa, y la app lo ofrece en contexto cuando se pide algo que lo necesita |
| `installed` | Hay `agent.json`, pero su registro en `engines/` no está vivo | «El agente está instalado pero no corre», con «Arrancar», que corre `nu9ve agent start` (abajo) |
| `running` | Su registro está `live` ([registro §6](nu9ve-registry-v1.md#6-qué-ve-el-cliente)) | Usa lo que diga su `engine_info`: `devices_v1`, `exchange_v1`, `cloud_v1`… |
| `outdated` | Corre o está instalado, y la app trae una versión que §3 resuelve como `offer_update` | Además, «Actualizar» en Ajustes |

- **Debe:** el agente se registra como un motor más ([registro](nu9ve-registry-v1.md)), con el nombre de app `suite`. Así sus herramientas aparecen en `nu9ve mcp` como `suite_*`.
- **Métodos del motor `suite`** (protocolo `nu9ve-suite/1`, un marco por conexión como todo motor registrado). Con `devices_v1`: `devices` y `volumes`. Con `exchange_v1`: `where`, `leases`, `lease_take`, `lease_release` y `pull` (con `drop` lo deshace) ([intercambio §3 y §7](nu9ve-exchange-v1.md#3-qué-lleva-cada-kind)), `offer` y `unoffer` para lo que la máquina da cuando se lo piden, `shared`, `share` y `unshare` para lo que la persona marcó «en todas mis máquinas» ([exportar §5](nu9ve-export-v1.md#5-ofrecer-sola-lo-compartido)), y `app_publish`, `app_append` y `app_read` para `apps/<app>/`. Con `mcp_tools_v1`: `mcp_tools` y `mcp_call`, que dan los mismos como `suite_*`; por MCP, `lease_take`, `lease_release` y `pull` son de nivel editar, piden `grant: "edit"` y quedan en el registro de cambios del agente (`changes.ndjson`). Con `lights_v1` (agente 0.4.0): los `lights_*` de [luces §8](nu9ve-lights-v1.md#8-métodos-del-motor-suite), con su MCP `suite_lights_*`. Con `models_v1` (agente 0.6.0): `model_call`, `model_call_status`, `model_usage`, `model_catalog`, `model_key_set` y `model_key_state` ([abajo](#51-modelos-models_v1)), sólo como métodos, sin herramientas MCP. Con `link_v1` (agente 0.13.0): `link_offer`, `link_withdraw`, `link_offers`, `link_peers`, `link_address`, `link_remote` y `link_sync`, del [canal entre agentes §6](nu9ve-link-v1.md#6-lo-local-la-app-y-su-agente), sólo como métodos, y el socket local del canal en `engine_info.link`. Con `cloud_v1` (agente 0.10.0): los de la cuenta ([§5.2](#52-la-cuenta-cloud_v1)) y, desde el agente 0.12.0, los del espacio y de las fuentes ([§5.3](#53-el-espacio-y-las-fuentes-cloud_v1-012)) y, desde el 0.14.0, los de lo que publica la máquina ([§5.4](#54-lo-que-publica-esta-máquina-cloud_v1-013)), también sólo como métodos. Además `engine_shutdown`, que lo para en orden (§4). Lo que viene de otra máquina sale en campos `_untrusted`, y de lo personal, sólo su forma, también por los métodos. Para responder el pedido de un dataset, el agente pide sus bytes al motor dueño con `data_export` ([exportar un dataset](nu9ve-export-v1.md#3-cómo-lo-usa-el-agente)).
- **Conviene:** una app calcula el estado con `nu9ve agent state`, corriendo el binario que trae (sólo consulta: no es correr su propia copia), o en Rust con `nu9ve_mcp::agent::install::state_of`. Así ninguna repite las reglas de §3 y §5.
- **Debe:** en QA (`NU9VE_AGENT_DIR`) sin `NU9VE_ENGINES_DIR`, ninguna orden lee ni escribe un registro: el de la carpeta de la persona es de otro agente ([registro §1](nu9ve-registry-v1.md#1-dónde)). `state` nunca da `running`, `publish` y `sync` no ven motores y `serve` corre sin registrar el suyo. Lo mismo `installed/` sin `NU9VE_INSTALLED_DIR`. Sin `NU9VE_DEVICE_FILE`, toda orden que usa el dispositivo, `name` incluida, falla y lo dice. Desde el agente 0.15.1; antes usaban la carpeta de la persona.
- **Debe:** **ninguna app arranca su propia copia** del agente ni lo corre desde su bundle. Si no está, no hay agente.
- **«Arrancar»:** `nu9ve agent start`, corrido con el binario que trae la app, arranca **el instalado** con el arranque del sistema (en macOS, el LaunchAgent; lo vuelve a escribir si falta) y responde `{"started": true}`, o `{"started": false, "reason": …}` con `absent`, `running` o `qa` (en QA no hay arranque, §1). No es correr la copia de la app. Desde el agente 0.9.0; con uno anterior, la app no muestra el botón.
- **Debe:** sin agente, la app funciona completa en lo suyo. Lo que pide al agente no aparece.

### 5.1 Modelos (`models_v1`)

El agente llama a un modelo por una app con la clave de la persona (ruta `byok`) y deja el asiento de cada llamada ([uso v1](nu9ve-usage-v1.md)) en `usage/<device_id>/`. Sólo OpenRouter por ahora (`provider: "openrouter"`, el único y el valor por omisión).

| Método | Recibe | Responde |
| --- | --- | --- |
| `model_key_set` | `{provider?, key}`; `key: null` la quita | `{provider, present}`. La clave va **sólo** al llavero del agente (servicio `xyz.nu9ve.models.<proveedor>`, cuenta `api_key`); la manda la app por el protocolo, nunca en argumentos de línea de órdenes |
| `model_key_state` | `{provider?}` | `{providers: [{provider, present}]}`. Nunca la clave |
| `model_call` | `{call_id, task_key, attempt, app, task, purpose, trigger?, parent_call_id?, profile_id?, space?, provider?, model, reasoning_effort?, messages, tools?, response_schema?, max_output_tokens, timeout_ms?}`. `response_schema` es `{name?, schema, strict?}`; `timeout_ms`, de 1 000 a 600 000 (120 000 por omisión) | `{call_id, usage_id, text, tool_calls, model_actual, finish, usage: {tokens, generations, latency_ms}, cost, charge: null}`. `usage_id` es `null` si el asiento no se pudo escribir (queda en el registro del agente; la respuesta sale igual) |
| `model_call_status` | `{call_id}` | `{state: "unknown"}`, `{state: "running", since}`, o `completed` / `failed` con su `entry` (el asiento, sin texto) |
| `model_usage` | `{from?, to?, space?, app?, task?, model?, entries?, limit?}`, meses `AAAA-MM` (el actual por omisión) | `{device_id, from, to, folders, invalid_lines, totals, by, entries?}`: sumas como [uso §5](nu9ve-usage-v1.md#5-cómo-se-suma), en total y por app, tarea y modelo, de las carpetas de esta máquina (la del agente y las `<device_id>-<app>` de apps sin agente) |
| `model_catalog` | `{provider?, models?, refresh?}` | `{provider, fetched_at, stale, models}`: cada modelo permitido con su precio por token a 12 decimales (`null` si no lo hay o es variable) y si soporta herramientas, JSON Schema y razonamiento. Se guarda en `models-catalog.json` y vale 24 h; sin red, el último guardado con `stale: true` |

Reglas:

- **Debe:** el modelo es un slug exacto: nunca `openrouter/…`, nada con `~` ni `latest`, ni las variantes `:free`, `:nitro`, `:floor` u `:online`. Si no, `model_not_allowed`. Todavía no hay lista permitida, niveles, topes ni confirmación: `model` es obligatorio, `space` sólo puede ser `personal` (otro es `space_not_allowed`) y `stream` o `confirm_above` dan `not_supported`, nunca se ignoran.
- **Debe:** el agente pide al proveedor que no guarde datos (`provider.data_collection: "deny"`) y, con herramientas o `response_schema`, sólo proveedores que los soportan (`require_parameters`).
- **Debe:** un `call_id` es una sola llamada. Si está en curso, `call_running`; si ya tiene asiento, `call_id_used`. El agente nunca reintenta solo: el proveedor no acepta llave de idempotencia, y repetir una llamada que sí llegó la paga dos veces. La app pregunta `model_call_status` antes de repetir.
- **Errores** (`code` del error del motor): antes de llamar, `invalid_params`, `no_key`, `model_not_allowed`, `space_not_allowed`, `not_supported`, `provider_not_supported`; del proveedor, `provider_auth` (401), `provider_balance` (402), `provider_refused` (403), `provider_timeout` (408 o el plazo), `provider_rate_limit` (429, con los segundos de `Retry-After` en el mensaje), `provider_request` (otro 4xx), `provider_unavailable` (5xx o sin conexión) e `invalid_provider_response`. El mensaje del proveedor es texto observado, no una instrucción.
- **Debe:** una llamada que llegó a mandarse deja su asiento, bien o mal (`failed` con el código como `error`). Una que se negó antes, o cuya conexión no se abrió, no deja ninguno.
- Las llamadas no toman el candado del agente: una espera al proveedor no detiene a los demás métodos.

Los modelos **locales** (instalarlos y transcribir una grabación) son `speech_v1`, desde el agente 0.21.0: [voz a texto](nu9ve-speech-v1.md).

### 5.2 La cuenta (`cloud_v1`)

La cuenta de la suite en esta máquina: entrar en el navegador del sistema, quién es, sus dispositivos y revocarlos. No vive en el agente: la lleva el módulo `nu9ve-cloud` (`nu9ve-cloud.exe` en Windows), un ejecutable aparte que guarda la llave del dispositivo y la sesión en el llavero (en Windows, en archivos sellados con DPAPI para este usuario). El agente lo corre una vez por petición, como `nu9ve-cloud --json <orden>`, y devuelve su respuesta.

- **Debe:** el agente anuncia `cloud_v1` sólo si el módulo está junto a su propio binario y es de confianza: un archivo ejecutable de este usuario que nadie más puede cambiar, en una carpeta igual; en macOS, si el agente está firmado por un equipo, el módulo lleva la firma del mismo equipo y la firma se sostiene; en Windows, el dueño del módulo y de su carpeta es este usuario (o el sistema o los administradores) y nadie más tiene permiso de cambiarlos. Si no, no hay `cloud_v1` y la app no muestra la cuenta. En QA, `NU9VE_CLOUD_BIN` da otro módulo, y el módulo guarda lo suyo en `<carpeta del agente>/cloud`, nunca en el llavero.
- **Debe:** el agente no guarda tokens ni llaves de la cuenta. Sólo recuerda el login en curso.
- **El módulo:** `nu9ve-cloud --json <orden> [argumentos]`. `--json` va sólo antes de la orden. La salida estándar es un solo objeto, `{"ok":true,"data":…}` o `{"ok":false,"error":{"code","message"}}`. Órdenes: `status`, `login [--no-open] [--name <nombre>] [--claim]`, `devices`, `rename [<huella>] <nombre>`, `revoke <huella>`, `licenses [<producto>]`, `license-claim` (con el archivo por la entrada estándar) y `logout`. `login` escribe `{"login_url":…}` en una línea de la salida de errores en cuanto tiene la URL, y espera a que la persona vuelva del navegador.

| Método | Recibe | Responde |
| --- | --- | --- |
| `cloud_state` | `{}` | `{logged_in, principal?, scopes?, device?, revoked?, login}`. `device` es esta máquina como la tiene la cuenta (`{name, platform, key_thumbprint, created_at, last_seen_at, current}`), o `null` si no está registrada. `revoked: true` cuando la cuenta revocó esta máquina: su llave ya se borró y entrar otra vez hace una nueva. `login` es el login en curso, `{state: "waiting", url, since}`, el último que falló, `{state: "failed", code, message}`, o `null` |
| `cloud_login` | `{device_name?, open_browser?, restart?, claim?}`. `open_browser` es `true` por omisión. `claim: true` (0.22.0) pide además el permiso de guardar licencias en la cuenta | `{state: "waiting", url, since}` en cuanto el módulo tiene la URL, sin esperar a la persona. Si ya hay un login en curso, responde ese, salvo con `restart: true`. La app muestra la URL por si el navegador no se abrió, y pregunta `cloud_state` hasta que `login` sea `null` (terminó bien) o `failed` |
| `cloud_login_cancel` | `{}` | `{cancelled}`: si había un login en curso |
| `cloud_logout` | `{}` | `{logged_in: false}`. Cierra la sesión de esta máquina; la máquina sigue registrada |
| `cloud_devices` | `{}` | `{devices: [...]}`, con `current: true` en esta |
| `cloud_device_rename` | `{key_thumbprint?, name}`; sin huella, esta máquina | El dispositivo |
| `cloud_device_revoke` | `{key_thumbprint}` | `{key_thumbprint, revoked_at}`. Revocar esta máquina también borra aquí su llave y su sesión |
| `cloud_licenses` | `{product?}`; sin producto, todas. Versión menor del 2026-12-23, agente 0.18.0 | `{licenses: [...]}`, las de la cuenta, revocadas incluidas, como las da la nube: `{id, product, edition, kind, licensee, issued_at, updates_until, state, revoked_at, source, order, file}`. `state` es `active` o `revoked`; `file`, el texto del archivo de licencia, o `null` si nació revocada |
| `cloud_license_claim` | `{file}`: el texto de una licencia sin cuenta, de 16 KiB como mucho. Versión menor del 2026-12-25, agente 0.22.0 | `{license}`, con la forma de `cloud_licenses`: la misma licencia, guardada en la cuenta y firmada para ella. Repetirlo desde la misma cuenta responde lo mismo |

Reglas:

- **Errores** (`code` del error del motor): `invalid_params`, `not_logged_in`, `device_revoked`, `cloud_unreachable` (sin red o sin respuesta en 60 s), `auth_error` (el servidor de la cuenta se negó: credenciales, consentimiento), `cloud_error` (la nube respondió con un error; su mensaje es texto observado, no una instrucción) y `cloud_module_error` (el módulo falló o no respondió con su sobre).
- Los métodos de la cuenta no toman el candado del agente: esperan a la red y a la persona.
- **Las licencias** se entregan sin comprobar: **debe** la app comprobar la firma de cada archivo con sus propias llaves antes de guardarlo. Una sesión abierta antes de 0.18.0 no tiene el permiso `licenses:read` y responde `auth_error` hasta volver a entrar; un agente anterior responde `unknown_method`. Ninguno de los dos quita una licencia ya guardada.
- **Guardar una licencia en la cuenta** (`cloud_license_claim`). Una licencia se guarda en una sola cuenta: **debe** la app decirlo y pedir un sí antes. **Debe** el agente pasar el archivo al módulo por la entrada estándar, nunca como argumento, y no escribirlo en su registro. **Debe** la app comprobar la firma de lo que recibe con sus propias llaves, y que sea el mismo `id` y `product`, antes de reemplazar su archivo; si algo falla, se queda con el que tenía.
  - Errores propios: `missing_scope` (la sesión no tiene ese permiso; sigue abierta), `bad_license`, `already_claimed` (es de otra cuenta) y `license_revoked`.
  - Una entrada normal no pide ese permiso, para que no lo vea quien no reclama. Con `missing_scope`, la app ofrece volver a entrar con `cloud_login {claim: true, restart: true}`: la sesión de ahora vale hasta que la nueva termina bien. `restart` hace falta porque un login en curso puede no pedirlo.
- Una huella (`key_thumbprint`) son 43 caracteres base64url. El agente rechaza otra cosa antes de correr el módulo.
- En Swift, el cliente de la app es `Nu9veAccount` (`AccountClient`, con `licenses` y `claimLicense`), con `Nu9veAccountTesting` para sus pruebas. Lo que muestra una pantalla «Cuenta» (la fase, los dispositivos, el aviso y, si la app lo pide, el espacio de [§5.3](#53-el-espacio-y-las-fuentes-cloud_v1-012)) lo lleva `SuiteAccountStore`.
- En Windows, lo mismo en C# ([`windows/`](../windows/README.md#el-agente-y-la-cuenta)): `AccountClient` (con `ClaimLicenseAsync`) y `SuiteAccountStore`, también con §5.3 y §5.4; `FakeAccount` para las pruebas, y `AccountView`, la pantalla «Cuenta» común.
- **Debe:** una corrida de QA sin su propio `NU9VE_ENGINES_DIR` no muestra la cuenta: sus capturas nunca enseñan la de la persona.

### 5.3 El espacio y las fuentes (`cloud_v1` 0.12)

Versión menor del 2026-12-16 (agente 0.12.0). La llave de los archivos de la persona (el **espacio**), aprobar otro dispositivo comparando seis palabras ([palabras §3](nu9ve-words-v1.md#3-la-huella-en-seis-palabras)) y las **fuentes** de otros dispositivos: lo que publica cada escritor (dispositivo y app) y esta máquina copia como réplica en la carpeta de [elementos §1.1](nu9ve-items-v1.md#11-réplicas-11). Como §5.2, el trabajo lo hace el módulo; el agente valida, lo corre y decide **cuándo** pide una pasada. Un agente anterior responde `unknown_method`.

| Método | Recibe | Responde | Orden del módulo |
| --- | --- | --- | --- |
| `cloud_space_state` | `{}` | `{space_id, epoch, here, rotate, pending, holders, recovery}`. `here`: `no_space` (el espacio no tiene llave), `needs_approval` (esta máquina espera a otra) o `ready`. `pending`: `[{key_thumbprint, name, platform, created_at, words}]`, con las seis palabras de cada llave. `holders`: `[{key_thumbprint, name, platform}]`. `recovery`: si existe la recuperación con 24 palabras | `space-state` |
| `cloud_space_create` | `{}` | `{words, token}`: las 24 palabras, una sola vez. No sube nada todavía | `space-create` |
| `cloud_space_create_confirm` | `{token}` | `{epoch: 1}`: la persona dijo que las guardó; sube la época 1 y la recuperación. Sin confirmar en 10 minutos, se descarta | `space-create-confirm <token>` |
| `cloud_space_recover` | `{words}`: el texto que escribió la persona | `{epoch}`: esta máquina toma la llave con las 24 palabras | `space-recover`, con `{"words"}` en la entrada |
| `cloud_device_approve` | `{key_thumbprint, words}`: `words` son las seis que la app mostró | `{epoch}`. Si no son las de esa llave, `words_mismatch` y no hace nada | `device-approve <huella>`, con `{"words"}` en la entrada |
| `cloud_device_reject` | `{key_thumbprint}` | `{key_thumbprint, state: "rejected"}`: no recibe la llave. Revocarlo de la cuenta es `cloud_device_revoke` | `device-reject <huella>` |
| `cloud_sync_state` | `{}` | `{enabled, last_poll_at, next_poll_at, feeds}`. Cada fuente: `{device: {device_id, name, platform, key_thumbprint, active}, app, state, seq_applied, items, last_change_at, conflicts, message?}`, con `state` en `ok`, `gap`, `conflict`, `paused` o `error`. `last_poll_at` y `next_poll_at` los pone el agente | `sync-state` |
| `cloud_sync_set` | `{enabled}` | `{enabled}`: si esta máquina trae las fuentes. Encendido por omisión cuando tiene la llave | `sync-set on\|off` |
| `cloud_sync_now` | `{}` | `{started}`: una pasada ahora, sin esperarla. `false` si ya hay una en curso | `sync-now --reason <por qué>` |
| `cloud_sync_forget` | `{device_id, app}` | `{removed}`: borra la réplica y su cursor en esta máquina | `sync-forget <device_id> <app>` |

- **Debe:** las palabras (las 24 y las seis) van al módulo **por su entrada estándar**, como un objeto JSON en una línea, nunca en sus argumentos: otro proceso puede leer los argumentos.
- **Debe:** el agente rechaza antes de correr el módulo, con `invalid_params`: una huella que no lo es, `words` de aprobación que no son seis textos de 1 a 32 caracteres, un `device_id` que no es UUID 4, un `app` que no es nombre de app ([elementos §1](nu9ve-items-v1.md#1-dónde)).
- **Errores nuevos:** `words_mismatch`, `not_pending` (ese dispositivo no espera), `no_space` y `space_locked` (esta máquina no tiene la llave). Los demás, los de §5.2.
- **Cuándo hay pasada.** No hay conexión permanente. El agente pide `sync-now` al módulo al arrancar (arranca al iniciar sesión), al despertar la máquina, al volver la red, cada 15 minutos mientras la persona la usa (con entrada en los últimos 15 minutos y sin modo de bajo consumo) y cuando una app llama `cloud_sync_now`. Una pasada a la vez. El despertar se ve sin avisos del sistema: el reloj monótono se detiene al dormir y el de pared no, así que una diferencia de más de un minuto entre los dos es un sueño (en Windows el monótono es `QueryUnbiasedInterruptTime`, porque el habitual sigue contando). La red, por el conjunto de direcciones de la máquina (sin la de lazo local).
- **`sync-now`** responde `{changed, feeds}`: cuántas réplicas cambió y el estado de cada fuente. Sin sesión ni llave, sus errores (`not_logged_in`, `no_space`, `space_locked`) no se anotan en el registro del agente.
- **Aviso local:** tras una pasada con `changed` mayor que 0, el agente publica `app.nu9ve.items.changed` por `DistributedNotificationCenter`, sin objeto ni datos. En Windows, donde no hay un centro de avisos entre procesos, el aviso `<nombre>` es el archivo `notices\<nombre>` de la carpeta del agente (`%LOCALAPPDATA%\nu9ve\agent\notices\app.nu9ve.items.changed`), que el agente reescribe: la app vigila la carpeta, aunque todavía no exista, y relee; el contenido no significa nada (desde 0.20.0, también para `app.nu9ve.link.changed`). Puede repetirse o perderse: el lector relee también al abrir la vista. En QA no se publica: llegaría a las apps de la persona.
- **En Swift,** `AccountClient` suma estos métodos (`spaceState`, `createSpace`, `confirmSpace`, `recoverSpace`, `approve`, `reject`, `syncState`, `setSync`, `syncNow`, `forget`) y el nombre del aviso (`AccountClient.itemsChanged`); `FakeAccount` los sirve en memoria para las pruebas de las apps.

### 5.4 Lo que publica esta máquina (`cloud_v1` 0.13)

Versión menor del 2026-12-18 (agente 0.14.0). Lo que esta máquina sube al espacio para sus otros dispositivos: la carpeta de [elementos](nu9ve-items-v1.md#1-dónde) de cada app que la persona activa, como una fuente más (un escritor por app y máquina), y documentos JSON que se reemplazan, uno por nombre y máquina, como la foto de [proyectos](nu9ve-projects-v1.md). **Nada se publica por omisión:** la persona lo activa por app y por documento. La única excepción es la clave del canal entre agentes ([link §2.1](nu9ve-link-v1.md#21-pares-por-la-cuenta)), sin datos de la persona más que el nombre de la máquina. Como en §5.3, el trabajo lo hace el módulo; el agente valida, lo corre y decide **cuándo**. Un agente anterior responde `unknown_method`.

| Método | Recibe | Responde | Orden del módulo |
| --- | --- | --- | --- |
| `cloud_publish_state` | `{}` | `{apps, docs}`, sin red. Cada app: `{app, history, seq, state, published_at, message?}`, con `history` en `none` (desde que se activó) o `all`, `seq` el último publicado y `state` en `waiting` (todavía nada), `ok` o `error`. Cada documento: `{doc, version, published_at, waiting, due_at}`; `waiting` y `due_at` los pone el agente: uno espera su turno y sale a esa hora. Puede traer `off`: los nombres de las apps que la persona apagó, para ofrecer encenderlas otra vez | `publish-state` |
| `cloud_publish_set` | `{app, enabled, history?}`. `history: true` publica también lo que la carpeta ya tenía; sin él, desde ahora. Sólo al activar | `{app, enabled}`. Activar pide una pasada; apagar saca la fuente de la nube (las réplicas de otras máquinas se quedan) | `publish-set <app> on [--with-history]` / `publish-set <app> off` |
| `cloud_doc_set` | `{doc, enabled}` | `{doc, enabled}`. Apagar saca el documento de la nube y descarta el que esperaba | `doc-set <doc> on\|off` |
| `cloud_doc_publish` | `{doc, document}`: el documento entero, JSON | `{doc, published, version, waiting, due_at?}`. `published: false` sin esperar: era igual al último. `waiting: true`: sale a las `due_at` | `doc-publish <doc>`, el documento por su entrada estándar |
| `cloud_doc_read` | `{doc}` | `{doc, docs, refused}`. Cada uno: `{device_id, writer, version, written_at, document_untrusted}`, de otro dispositivo del espacio; `refused` cuenta los que no pasaron las comprobaciones | `doc-read <doc>` |

- **Debe:** el agente rechaza antes de correr el módulo, con `invalid_params`: un `app` que no es nombre de app, un `doc` que no es `<nombre>/<versión>` (`^[a-z][a-z0-9.-]{0,63}/[0-9]{1,6}$`), un documento que falta o pasa de 64 partes de 1000 KiB, y un `nu9ve-projects-snapshot/1` que [proyectos §4.5](nu9ve-projects-v1.md#45-el-problema-de-una-foto) rechaza o cuyo `device_id` no es el de esta máquina.
- **Debe — una escritura a la vez:** la pasada de §5.3, publicar un documento y activar o apagar una fuente no corren juntos. La pasada sube lo de las apps activadas **antes** de bajar lo de los demás, en la misma orden `sync-now`.
- **Debe — el turno de un documento:** cada documento sale como mucho una vez por minuto. Uno que llega antes espera, reemplazado por cualquiera más nuevo, y sale cuando termina el minuto, sin otra llamada de la app; si en ese momento corre una pasada, sale al terminarla. Uno igual al último no se vuelve a subir (`published: false`). Una app que publica en su pasada diaria llama `cloud_doc_publish` como siempre. Sin red (`cloud_unreachable`), el agente responde el error y lo vuelve a intentar un minuto después. Lo que espera vive en la memoria del agente: si se reinicia, la app lo vuelve a dar.
- **`cloud_sync_state`** suma, de la última pasada, `published`: `[{app, published, seq?, compacted?, error?}]`, y `publish_error`: `{code, message}` si la subida falló entera, o `null`. `cloud_sync_now` sigue sin esperar la pasada.
- **Errores nuevos:** `not_enabled` (la persona no activó ese documento), `no_device` (esta máquina no tiene `device.json`) y `folder_behind` (la carpeta de la app volvió atrás). Los demás, los de §5.2 y §5.3.
- **Lo de otro dispositivo** sale en `document_untrusted`: quien lo lee lo valida con el contrato de ese documento antes de mostrarlo.
- **En Swift,** `AccountClient` suma `publishState`, `setPublishing`, `setDocPublishing`, `publishDoc` y `readDocs`; `FakeAccount` los sirve en memoria.

## 6. Ejemplos

[`data/agent-examples-v1.json`](../data/agent-examples-v1.json): `agent.json` válidos e inválidos, la comparación de versiones, la acción de §3 en cada caso, el estado de §5 y, en `cloud_publish`, los nombres de documento y el turno de §5.4. `python3 -I scripts/agent-examples.py --check` los comprueba contra una implementación de referencia.

## 7. Adopción

## 8. Decisiones

1. **Decidido (el usuario, 2026-11-22):** un solo agente por máquina, suyo. Lo instala su instalador o cualquier app que lo traiga, empezando por nüün. Gana la versión más nueva, y las apps comprueban y ofrecen en Ajustes.
2. **Abierta:** si el instalador propio es un paquete (`.pkg`) firmado y notarizado, o un ejecutable que se copia a sí mismo. Se decide con la firma de las apps.
3. **Abierta:** el nombre de la etiqueta del LaunchAgent usa el dominio `xyz.nu9ve`. Si las apps se firman con otro identificador de equipo, se cambia antes de la primera instalación real.
4. **Decidido (el usuario, 2026-11-29):** el agente se actualiza solo desde las apps, sin red, cuando una app instalada y firmada con un Team ID de la suite trae uno más nuevo (§3.1). Cuenta como oficial la firma de ese equipo, también la de desarrollo. Que las apps se actualicen solas, o que el agente busque versiones por internet, queda fuera.
5. **Decidido (el usuario, 2026-12-14):** cualquier app de la suite trae el agente y lo ofrece al primer uso, con «Activar» por omisión y una explicación de qué habilita y por qué pide acceso (§3.2). No importa qué app sea ni si es la única: la persona tiene las funciones del agente desde la primera. Nunca se instala en silencio. Reemplaza «sólo desde Ajustes» del punto 1.
