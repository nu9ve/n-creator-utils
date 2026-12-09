# Luces de la suite v1

Estado: **borrador** (2026-11-29), implementado en el core en L0 y L1: agente `nu9ve` 0.4.0 y cliente `Nu9veLights`. Desde el agente 0.5.3 (2026-12-04), tras la primera prueba con aparatos reales en la M1: escritura de Kasa con el protocolo antiguo, búsqueda en cada interfaz, `skipped` con su motivo y un estado que sólo dice lo que el aparato confirmó (§2, §8, §10). Dice cómo las apps de la suite controlan luces (Philips Hue y TP-Link Kasa primero; DMX después) a través del **agente `nu9ve`**, el único dueño de los puentes y aparatos de la máquina, como lo es del controlador MIDI ([`nu9ve-surface-v1`](nu9ve-surface-v1.md)). El plan, las fases y las decisiones del usuario están en luces en la suite; el diseño desde Stalker, en [luces y aparatos de la casa](https://github.com/nu9ve/stalker/blob/main/docs/2026-11-29-luces-e-iot.md). Ejemplos: [`data/lights-examples-v1.json`](../data/lights-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Agente» es el binario `nu9ve` como servicio ([`nu9ve-agent-v1`](nu9ve-agent-v1.md)). «Aparato» (*fixture*) es una luz o un enchufe. «Puente» es lo que habla por varios aparatos (el puente Hue); un aparato que se habla directo (un Kasa) no tiene puente. «*Look*» es un estado deseado con nombre. «Retención» (*hold*) es un *look* temporal que devuelve lo que había al soltarse.

## 0. Para qué y para qué no

- **Para** que varias apps usen las mismas luces sin pisarse: un solo dueño por máquina, que respeta los límites de cada puente, sabe qué muestra cada luz y manda sólo la diferencia.
- **No** es lo que se acciona: `lights.look.select` y las demás acciones son del catálogo de cada app ([`nu9ve-commands-v1`](nu9ve-commands-v1.md)); la app llama al agente cuando su acción corre.
- **No** son entradas: un interruptor Hue o el botón de un Kasa son controles, como un pad, y van por la superficie cuando la superficie los tenga. Aquí sólo sale luz.
- **No** pasa por la nube. Todo es red local. Sin red, sin puente o sin agente, la app funciona completa y no muestra Luces.

| Capa | Pieza |
| --- | --- |
| Protocolo | Un crate por protocolo: `rust/nu9ve-hue` (CLIP v2 y SSE), `rust/nu9ve-kasa` (TCP 9999 y, en lectura, el anuncio de KLAP); después `nu9ve-dmx` |
| Dominio | `rust/nu9ve-lights`: ids, estados y diferencia, biblioteca y capas, retenciones, cola, el `trait Protocol` y un protocolo falso. No conoce ningún protocolo |
| Dueño | El agente: capacidad `lights_v1` y métodos `lights_*` del motor `suite` (§8). En Swift, `Nu9veLights` |

## 1. Ids

| Qué | Forma | Ejemplo |
| --- | --- | --- |
| Aparato | `<protocolo>:<nativo>` | `hue:3f1c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f`, `kasa:8006A1B2…` |
| Habitación o zona del protocolo | `<protocolo>:room:<nativo>`, `<protocolo>:zone:<nativo>` | `hue:room:5c6d7e8f-…` |
| Grupo de la suite (mezcla marcas) | `suite:group:<nativo>` | `suite:group:desk` |
| Escena del puente | `<protocolo>:scene:<nativo>` | `hue:scene:9e8d7c6b-…` |
| Puente | `<protocolo>:bridge:<nativo>` | `hue:bridge:001788fffe123456` |

- `<protocolo>`: `^[a-z][a-z0-9]{1,15}$`. `<nativo>`: `^[A-Za-z0-9._-]{1,64}$`, el id que el aparato da de sí mismo (en Hue, el id del recurso CLIP v2; en Kasa, su `deviceId`).
- **Debe:** un id es estable. **Nunca** es una IP ni un nombre de red: una IP con forma `a.b.c.d` no es un id. Una IP que cambia (DHCP) se vuelve a descubrir; el id no cambia.
- **Debe:** `group` sólo con `suite`, y `suite` sólo con `group`.
- *Looks* y transiciones: `^[a-z0-9][a-z0-9-]{0,47}$`.

## 2. Inventario

Lo que el agente sabe, en la respuesta de `lights` (§8):

```json
{"contract": "nu9ve-lights/1", "revision": 42,
 "bridges": [{"id": "hue:bridge:001788fffe123456", "brand": "hue", "model": "BSB002", "name": "Puente", "firmware": "1.66.1966060010", "state": "paired"}],
 "fixtures": [{"id": "hue:3f1c…", "brand": "hue", "model": "LCA001", "firmware": "1.104.2", "name": "Techo",
               "capabilities": ["on", "brightness", "color", "temperature"], "room": "hue:room:5c6d…",
               "bridge": "hue:bridge:001788fffe123456", "reachable": true,
               "state": {"on": true, "brightness": 80, "mirek": 366}, "preview": "#ffc58f"}],
 "groups": [{"id": "hue:room:5c6d…", "name": "Sala", "members": ["hue:3f1c…"]}],
 "scenes": [{"id": "hue:scene:9e8d…", "name": "Leer", "group": "hue:room:5c6d…", "active": false}],
 "holds": {"recording": ["hue:3f1c…"]},
 "protocols": [{"name": "hue", "state": "ok"}]}
```

- **Capacidades:** `on`, `brightness`, `color` (xy), `temperature` (mirek), `gradient` (varias zonas; sólo se informa en v1) y `switch` (un enchufe: sólo prende y apaga).
- **Estado del puente:** `paired` (el agente le habla), `needs_pairing` (lo encontró, falta pulsar su botón, §9) o `unreachable` (emparejado, pero no contesta).
- `preview` es el color aproximado (`#rrggbb`) de lo que muestra, para el LED de un pad o una vista previa; `null` si está apagada.
- Los grupos son los del protocolo (habitaciones y zonas de Hue) más los de la suite (§5).
- `revision` sube con cada cambio de cualquier cosa de esta respuesta. Datos de un aparato que no sean de la suite van como campos propios (`needs_klap` en Kasa, §10).
- **Debe:** `state` es lo que el aparato **dijo** que muestra, nunca sólo lo que se le mandó. Lo que va en camino está aparte, en `expected` (sólo los campos pedidos), hasta que una lectura lo confirma (§8).
- `writable` dice si el agente puede escribir el aparato ahora. Si es `false`, `read_only` dice por qué (`{"code", "message"}`; `code` es `needs_klap` o `unsupported`), y todo pedido para él vuelve en `skipped` (§8).
- **Debe:** sin IPs, sin claves, sin la cuenta de nadie. Un cliente ignora campos que no conoce.

## 3. Estados y lo que se manda

Un estado es `{"on": bool, "brightness": 0–100, "xy": [x, y], "mirek": 153–500}`, todos opcionales pero no vacío.

- **Debe:** color (`xy`) y temperatura (`mirek`) son un solo modo: un estado deseado no lleva los dos (`color_and_temperature`). Errores de forma: `empty_state`, `unknown_field`, `bad_on`, `bad_brightness`, `bad_xy`, `bad_mirek`.
- **Estado deseado, no comandos.** La app pide un estado; el agente lo compara con el leído y manda la **diferencia**:
  - sólo lo que el aparato puede (`switch` sólo `on`; una luz blanca no recibe color);
  - **apagar es sólo apagar** (`{"on": false}`), y nada si ya está apagada;
  - el brillo igual a ±0,5 y cada coordenada xy a ±0,001 cuentan como iguales;
  - pedir color a una luz en temperatura (o al revés) siempre se manda;
  - el brillo solo no prende una luz apagada: un *look* que quiere prenderla lo dice con `"on": true`;
  - al encender un foco regulable con color o temperatura se envía el brillo incluso si coincide con la lectura. Gana el nivel explícito. Si falta, se usa el nivel leído entre 2 y 100 %, o 50 % si falta o el puente sólo indica su mínimo de reposo. Para encender un grupo así, se calcula por foco.
- **Debe:** si un aparato no está al alcance, lo deseado se queda y se manda cuando vuelve (§7).

## 4. *Looks* y transiciones

```json
{"id": "recording", "title": "Grabación", "color": "#ff2020", "transition": "fast",
 "states": [{"target": "hue:room:5c6d…", "state": {"on": true, "brightness": 100, "mirek": 233}},
            {"target": "kasa:8006A1B2…", "state": {"on": true}}]}
```

- Un *look* lleva **`states`** (lista de 1 a 64, en orden: uno posterior gana sobre uno anterior para el mismo aparato) **o** **`scene`** (una escena del puente, que se recuerda por id), nunca los dos (`scene_or_states`).
- `target` es un aparato, una habitación, una zona o un grupo de la suite; nunca una escena ni un puente (`bad_target`).
- `color` (opcional) es el color del pad que lo elige; si falta, la app usa el `preview` de lo que pide. `transition` (opcional) es la de por omisión del *look*; si falta, `fast`. `origin` (opcional), `suite:<id>` o `<app>:<id>`, dice de qué *look* es copia.
- **Transiciones:** siempre están `cut` («Corte», 0 ms), `fast` («Rápida», 300 ms) y `slow` («Lenta», 3000 ms); ningún archivo las redefine (`builtin_transition`). Las demás van en los archivos (§5), de 0 a 600 000 ms. Quien pone un *look* elige la transición: un mismo *look* va lento en un pad y rápido en otro.
- Efectos con tiempo (respirar, vela, ciclo de paleta) son datos de una versión menor posterior (L3): `effect_start` y `effect_stop` quedan reservados.

## 5. Biblioteca por capas

En `~/Library/Application Support/nu9ve/lights/` (en Windows, `%LOCALAPPDATA%\nu9ve\lights\`), hermana de `controllers/` y `agent/`. `NU9VE_LIGHTS_DIR` (absoluta) la reemplaza; en QA (con `NU9VE_AGENT_DIR`) es `<carpeta del agente>/../lights` si no se da.

| Archivo | `layer` | Qué guarda |
| --- | --- | --- |
| `suite.json` | `suite` | *Looks*, transiciones, **grupos de la suite** (`groups`: `id`, `title`, `members` de 1 a 128 aparatos de cualquier marca) y el disparador de grabación (`recording`, §5.1) de todas las apps |
| `<app>.json` | `app` | Los *looks* y transiciones propios de la app y su `selection`: `show` (los globales que muestra, en orden) y `favorites` (los que van primero, en el Launchpad y el menú) |
| `<perfil>/<app>.json` | `profile` | Lo mismo para un perfil ([`nu9ve-profile-v1`](nu9ve-profile-v1.md)) |

```json
{"contract": "nu9ve-lights/1", "layer": "app", "app": "demo",
 "looks": [{"id": "interview", "title": "Entrevista", "states": [{"target": "hue:3f1c…", "state": {"on": true, "brightness": 80}}]}],
 "selection": {"show": ["relax", "off"], "favorites": ["recording", "interview"]}}
```

- **Debe:** UTF-8 sin BOM, un objeto, como mucho 256 KiB; `contract` `nu9ve-lights/1`; `layer` el de la tabla; en `app` y `profile`, `app` igual al nombre del archivo. Sin campos de primer nivel que no sean los de la tabla. Un archivo inválido se trata como ausente, y el agente lo dice en `lights_library` con su problema.
- **Debe — escritor único:** sólo el agente escribe estos archivos, con escritura atómica ([`nu9ve-fs`](nu9ve-fs-v1.md)). Las apps (Stalker y nüün editan la capa suite) mandan el documento entero con `lights_library_write` (§8).
- **Cómo se resuelve** lo que una app ve en un perfil:
  1. Los propios son los de `<app>.json`; los de `<perfil>/<app>.json` reemplazan por id y suman los suyos al final.
  2. La `selection` del perfil, si tiene, reemplaza **entera** a la de la app.
  3. Un id propio que coincide con uno de la suite lo tapa en esa app.
  4. La vista: `favorites` (en su orden), `own` (los propios que no son favoritos), `chosen` (los de la suite en `show` que no son favoritos) y `suite` («Todos los de la suite»: los demás, en el orden del archivo). Los ids de la selección que no existen se omiten y se listan en `missing`.
  5. Transiciones: las tres fijas, las de la suite y las propias (un id propio reemplaza al de la suite).
- La app guarda **referencias por id**: cambiar «Relax» en la suite lo cambia en todas. Para una versión propia, se copia a la capa de la app con otro id y `origin`.
### 5.1 Grupos de la suite y disparador de grabación en `suite.json`

- **Grupos mixtos.** Un grupo de la suite junta aparatos de cualquier marca (`hue:…`, `kasa:…`, después `dmx:…`). Al pedirle un estado, el agente lo reparte por aparato a la cola de su protocolo (§7): un pedido, varios puentes. Sus ids no se repiten (`duplicate_group`).
- **Debe — editarlos por el agente, uno a la vez** (desde el agente 0.6.6), para que una app no tenga que reescribir el archivo entero: `lights_group_set` crea un grupo o reemplaza el del mismo id **en su lugar**; `lights_group_delete` lo borra, y responde `in_use` con los *looks* de cualquier capa que lo nombran (`<archivo>:<look>`), porque un *look* con un destino que ya no existe quedaría en `skipped` sin que nadie lo vea; `lights_groups_order` los pone en el orden dado, cada uno una vez. Los tres conservan el resto del archivo, nunca sobrescriben un `suite.json` inválido y avisan con un evento `library` y uno `inventory` (el inventario lista los grupos de la suite en el orden del archivo).
- **`recording`** (opcional, sólo en `suite.json`): `{"look": "<id>", "transition": <id o ms>, "release": <id o ms>}`, el disparador de grabación de §6.1. `look` es un *look* del mismo archivo (`unknown_recording_look`); `transition` (por omisión, la del *look* o `fast`) y `release` (por omisión `slow`) son ids de transición o milisegundos de 0 a 600 000 (`bad_recording`).

- Un paquete de *looks* para instalar cabe como extensión de nivel 1 ([extensiones §0](nu9ve-extension-v1.md#0-para-qué-y-para-qué-no)), que el agente suma a la capa que diga; la biblioteca del día a día no es una extensión.

## 6. Retenciones: restaurar al soltar

Un disparador temporal (grabar, un destello) pone un *look* con `hold` (un nombre, como un *look*) y lo suelta con `lights_look_release`.

- **Debe:** al tomar un aparato, el agente guarda lo que mostraba (`previous`) y lo que la retención pidió (`applied`, sólo lo que el aparato puede). Si la misma retención lo vuelve a tomar, conserva el primer `previous` y suma lo pedido.
- **Debe:** al soltar, cada aparato vuelve a su `previous` con la transición del pedido (por omisión `slow`), **salvo que la persona lo haya cambiado**: si lo leído ya no muestra `applied`, gana la persona y el aparato se queda como está. Un `look_set` de otra app sobre un aparato retenido cuenta como cambio.
- **Debe:** las retenciones se apilan por aparato. Soltar una que tiene otra encima no cambia nada ahora: la de encima hereda su `previous` y lo devuelve al soltarse.
- Volver a apagado sólo apaga (§3): el brillo y el color que tenía apagada no se tocan.
- Con una escena del puente no se sabe de antemano qué pide: su `applied` es desconocido y al soltar siempre restaura.
- Las retenciones viven en la memoria del agente: si el agente se reinicia, se pierden y nada se restaura.

### 6.1 Disparador de grabación

Al grabar se enciende un *look* («EN EL AIRE») y al detener todo vuelve, con fundido. Lo hace el **agente**, no la app que graba, para que valga con cualquier productor de [`nu9ve-recording-v1`](nu9ve-recording-v1.md) y aunque la app que configuró las luces esté cerrada.

- **Debe:** el agente sigue la señal de grabación (su carpeta, como la superficie: `NU9VE_RECORDING_DIR` o `recording/` junto a la del agente). Cuando `capturing` pasa a verdadero (algún archivo vivo en `recording`; `preparing` todavía no), pone el `look` de `recording` (§5.1) con su `transition` bajo la retención **`suite:recording`**; cuando pasa a falso (`finalizing`, `idle` o un productor que ya no vive), la suelta con `release`. Restaurar sigue la §6: lo que la persona cambió a mano mientras tanto se queda como lo dejó.
- `suite:recording` lleva `:`, que no cabe en la retención de una app: ninguna puede tomarla ni soltarla por error (`lights_look_release` la rechaza con `invalid_params`). Sale en `holds` del inventario y en los eventos `look` y `released`, con `app: null`.
- Sin `recording` en `suite.json`, grabar no cambia ninguna luz; si se quita mientras se graba, al detener igual se devuelve lo que se tomó.
- En macOS el agente vigila la carpeta por kqueue: nada sondea mientras nadie graba. Mientras se graba la relee cada 5 s, porque un productor que muere deja su archivo en `recording` sin escribir nada más. Donde no hay kqueue, la relee cada 2 s.
- La app que configura la grabación (Stalker) escribe `recording` en la capa suite con `lights_library_write`, y deja de poner y soltar el *look* por su cuenta.

## 7. Cola por puente

- **Debe:** una cola por puente (o por aparato sin puente) y por clase de destino: aparatos como mucho **10 por segundo** (100 ms entre comandos) y grupos del puente **1 por segundo** (los límites de Hue; un protocolo puede dar otros).
- **Debe:** el último valor de un destino gana: un cambio a un destino que ya espera se mezcla con el pendiente (campos nuevos encima, transición nueva), y los destinos salen en el orden en que llegaron. Lo continuo (un fader, L3) nunca pasa el límite: sólo sale lo último.
- **Conviene:** un *look* que pide lo mismo a toda una habitación del puente lo manda al grupo (un comando) y no aparato por aparato.
- **Debe:** un comando que falla por red se reintenta con espera creciente (0,5 s, 1 s, 2 s… hasta 30 s) mientras siga siendo lo deseado; un aparato que vuelve se pone al día. Nada de esto toca la grabación ni la escena de video: corre en los hilos del agente.

## 8. Métodos del motor `suite`

Decisión del usuario (2026-11-29): las luces van por el **motor `suite`** del agente ([agente §5](nu9ve-agent-v1.md#5-cómo-lo-ve-una-app)), un marco por conexión como cualquier motor registrado, y no por el socket de la superficie. El agente anuncia **`lights_v1`** en `engine_info` y en su registro cuando sirve luces.

| Método | Nivel MCP | Parámetros | Respuesta |
| --- | --- | --- | --- |
| `lights` | read | — | §2 |
| `lights_events` | — | `after` (revisión), `wait_ms` (0–20 000) | `{"revision", "reset", "events"}` |
| `lights_looks` | read | `app`, `profile_id` opcional | La vista de §5: `favorites`, `own`, `chosen`, `suite`, `missing`, `looks` (cada uno con su `layer`) y `transitions` |
| `lights_library` | read | `layer`, `app` y `profile_id` según la capa | `{"document", "problem"}`: el archivo tal cual, o `null` y por qué no vale |
| `lights_look_set` | act | `app`, `profile_id` opcional, `look` **o** `scene` (con `scene`, `app` es opcional), `transition` opcional, `hold` opcional | `{"look", "scene", "transition_ms", "queued", "unreachable", "skipped"}` |
| `lights_look_release` | act | `hold`, `transition` opcional | `{"hold", "transition_ms", "restored", "kept", "queued"}`; `not_found` si esa retención no está activa |
| `lights_set` | act | `target`, `state`, `transition` opcional, `hold` opcional | Como `lights_look_set` |
| `lights_pair` | act | `bridge` | `{"bridge", "state": "paired"}` |
| `lights_library_write` | edit | `layer`, `app`/`profile_id` según la capa, `document` | `{"written": true, "revision"}` |
| `lights_group_set` | edit | `group` (`{"id", "title", "members"}`) | `{"group", "created", "revision"}` |
| `lights_group_delete` | edit | `group` (id) | `{"group", "deleted": true, "revision"}`; `in_use` si un *look* lo nombra, `not_found` si no existe |
| `lights_groups_order` | edit | `order` (todos los ids, cada uno una vez) | `{"order", "revision"}` |

- `transition` es el id de una transición que la app ve (§5) o un entero de milisegundos (0–600 000). Sin ella: la del *look*, o `fast`; al soltar, `slow`.
- `queued` son los aparatos, grupos o escenas a los que se mandó o se mandará algo; `unreachable`, los de `queued` que ahora no están al alcance (se les manda al volver, §7); `skipped`, los que no se pudo, cada uno `{"target", "reason"}` con su motivo (`not_found`; `unsupported`: no pueden nada de lo pedido, o el agente no puede escribirlos ahora). Para un aparato con `writable: false`, el elemento lleva además `code` y `message`, los de su `read_only` (§2). Ya estar como se pide no es `skipped`: simplemente no se manda nada. Un destino que no existe en absoluto es `not_found`.
- **Debe:** lo que va en `skipped` no se manda, no se retiene y no cambia nada de lo que el agente publica de él. La app lo muestra como está, nunca como cambiado.
- **Debe:** al encolar, el agente guarda lo que espera que muestre cada luz en `expected` (§2) y lo avisa con un evento `state` con `expected: true`: un pad pinta su LED sin esperar al aparato, y el *look* siguiente se compara con lo leído más lo que va en camino. `state` no cambia hasta que el aparato lo confirma: tras escribir, el agente lo vuelve a leer (Kasa) o espera su evento (Hue). La lectura gana: si el aparato no cambió, `state` lo dice y `expected` se borra. Un comando que no se pudo mandar después de sus reintentos borra su `expected` y da `failed`; lo esperado que nadie confirma en 15 s se olvida.
- **Eventos.** El motor `suite` responde una vez por conexión, así que los eventos se piden: `lights_events` espera hasta `wait_ms` a que la revisión pase de `after` y devuelve los eventos desde ahí. Tipos: `state` (`fixture`, `state` con lo que cambió, `reachable`; `expected: true` cuando es lo que el agente espera tras mandar, antes de que el puente lo confirme; desde el agente 0.6.4, `preview`: el color de §2 de **toda** la luz tras el evento, con lo que sigue en camino, o `null` si queda apagada, para pintar un LED sin volver a leer `lights`), `bridge` (`bridge`, `bridge_state` y, si falla, `error` con su código), `inventory` (se agregó, quitó o renombró algo: leer `lights` de nuevo), `library` (`layer`, `app`, `profile_id`), `look` (`look`, `scene` o `target`, `app`, `hold`, `transition_ms`), `released` (`hold`) y `failed` (`target`, `code`: un comando que no se pudo mandar después de sus reintentos). El agente guarda los últimos 256; si `after` es más viejo, responde `reset: true` y el cliente vuelve a leer `lights`.
- **Por MCP,** `nu9ve mcp` los muestra como `suite_lights`, `suite_lights_looks`, `suite_lights_library`, `suite_lights_look_set`… con su nivel: leer, actuar (una confirmación cada vez, `grant: "act"`) y editar (`grant: "edit"`, y queda en `changes.ndjson`). `lights_events` no es una herramienta.
- **Errores** (código del sobre de [motor §5](nu9ve-engine-v1.md)): `invalid_params` (con el problema de §3 a §5 en el mensaje), `not_found` (*look*, escena, destino o puente que no existe), `unreachable` (el puente no contesta), `needs_pairing`, `link_button` (al emparejar: falta pulsar el botón del puente; se reintenta), `pin_mismatch` (el puente presentó otro certificado, §9), `unsupported` (el protocolo no puede: escribir un Kasa con KLAP en v1), `rejected` (sólo en `failed`: el aparato contestó que no, como el `err_code` de un Kasa), `in_use` (borrar un grupo que un *look* nombra, §5.1) y `permission_denied` (por MCP sin el permiso del nivel).
- **Debe:** una app sin `lights_v1` en el registro del agente no muestra Luces; nunca le habla a un puente por su cuenta: dos dueños de un puente es justo lo que se evita.

## 9. Emparejado, certificado y secretos

- **Hue.** El agente descubre los puentes por mDNS (`_hue._tcp.local`, con `bridgeid` y `modelid` en el TXT), preguntando desde **cada interfaz IPv4 activa** (la pregunta sale por esa interfaz, `IP_MULTICAST_IF`): una máquina en dos redes encuentra el puente de cualquiera. Mientras no haya un puente emparejado, `protocols` lista `{"name": "hue", "state": "ok"}` si la búsqueda pudo usar la red. Un puente nuevo queda `needs_pairing`. `lights_pair` hace `POST /api` con `{"devicetype": "nu9ve#agent", "generateclientkey": true}`: si la persona no pulsó el botón, `link_button`; si lo pulsó, el puente da la clave de app (`hue-application-key`) y la de Entertainment (para L3).
- **Debe — certificado:** el puente usa un certificado propio, no de una CA pública. Al emparejar, el agente **fija** la huella SHA-256 del certificado que presentó (y la guarda con el puente); de ahí en adelante sólo acepta ese certificado, y la firma del apretón TLS se verifica siempre. **Nunca** se desactiva la verificación. Un certificado distinto es `pin_mismatch`: el puente queda `unreachable` hasta emparejar de nuevo (pulsar el botón otra vez). El emparejado confía en el primer certificado: la prueba de que es el puente de la persona es el botón físico.
- **Debe — secretos:** las claves de Hue (y, si un día hace falta, la cuenta TP-Link para KLAP, §10) van al **Llavero** con el agente como único lector (servicio `xyz.nu9ve.agent.lights`, cuenta = id del puente). Ningún archivo de la suite, registro, respuesta ni evento las lleva. En QA (`NU9VE_AGENT_DIR`) van a `lights-secrets.json` (`0600`) en la carpeta del agente.
- Lo no secreto de cada puente (id, última dirección vista, huella del certificado) va en `lights-bridges.json` en la carpeta del agente.

## 10. Kasa

- **Descubrimiento:** `get_sysinfo` cifrado (XOR, clave inicial 171) por UDP al puerto 9999, y el protocolo nuevo (TDP) al 20002 y al 20004 con dos preguntas: la cabecera fija de 16 bytes y, desde el agente 0.6.5, la sonda de versión 2 que lleva una llave RSA pública (`{"params": {"rsa_key": …}}`, con su largo y el CRC-32 en la cabecera). El firmware nuevo sólo contesta la sonda con llave. El primer puerto contesta en los aparatos con el protocolo antiguo; el nuevo dice `device_model` y `encrypt_type`. Vectores: [`data/lights/kasa-discovery-v1.json`](../data/lights/kasa-discovery-v1.json).
- **Debe:** se pregunta desde **cada interfaz IPv4 activa** (no la de bucle, ni enlace local, ni un punto a punto como una VPN), con un socket ligado a su dirección, a su propio *broadcast* y a `255.255.255.255`. Una sola pregunta a `255.255.255.255` sale por una interfaz y no ve los aparatos de la otra red. Una interfaz que no puede mandar no esconde a las demás.
- **Debe:** sólo son aparatos las luces y los enchufes, por su tipo (`device_type` en 20002 y 20004, `mic_type` o `type` en 9999): `IOT.SMARTBULB`, `IOT.SMARTPLUGSWITCH`, `IOT.SMARTPLUG`, `IOT.SMARTSTRIP`, y `SMART.KASA…` o `SMART.TAPO…` terminados en `BULB`, `PLUG`, `SWITCH` o `STRIP`. Lo demás que contesta (una cámara C200, `SMART.IPCAMERA`, que contesta la sonda desde el agente 0.6.5; un hub, un timbre, los nodos de un Deco, `HOMEWIFISYSTEM`) no sale en `lights`. Un aparato del protocolo antiguo sin tipo cuenta. La lista, en `kinds` de los vectores (agente 0.6.7). Una búsqueda de Kasa escucha 5 s y repite las preguntas a los 1,5 s: los KL125 en Wi-Fi contestan en 280–400 ms y a veces no a la primera.
- **Lectura:** TCP 9999 con largo de 4 bytes y el mismo XOR. Da modelo (`model`), firmware (`sw_ver`), nombre (`alias`), si es luz o enchufe, y su estado.
- **Escritura** (protocolo antiguo): un enchufe, `{"system": {"set_relay_state": {"state": 0|1}}}`; una salida de una regleta, lo mismo con `"context": {"child_ids": ["<id del aparato><id de la salida>"]}` (el id completo, que es el nativo de la salida); un foco, `{"smartlife.iot.smartbulb.lightingservice": {"transition_light_state": {…}}}` con `on_off`, `brightness` (1–100), `transition_period` (ms), `ignore_default` y, en color, `hue` y `saturation` (desde xy, por los primarios de sRGB) con `color_temp: 0`, o en temperatura `color_temp` en kelvin (1 000 000 / mirek, dentro de lo que muestra el modelo: el KL125, de 2500 a 6500). Sin `on`, `on_off` queda como estaba. Un `err_code` distinto de 0 es `rejected`. Después de cada escritura, el agente vuelve a leer el aparato (§8).
- **Debe:** cada aparato informa `model`, `firmware` y `needs_klap`. Uno con `needs_klap: true` aparece en el inventario sin estado (`reachable: false`), con `writable: false` y `read_only.code` `needs_klap`, y sus pedidos vuelven en `skipped` en v1.
- **KLAP (después):** orden de intentos de luces §7: protocolo antiguo, KLAP con las credenciales de fábrica, y sólo si fallan la cuenta que la persona escribe en la app, al Llavero.
- Sin eventos: el agente lee los Kasa cada 30 s y después de mandarles algo.

Al cambiar el color o la temperatura de un foco regulable Kasa, el adaptador incluye el brillo explícito o el nivel del aparato. Al encenderlo usa el nivel guardado. Si el foco no proporciona un nivel válido, usa el 50 %. Encender sin otros cambios sigue usando el estado predeterminado del foco.

## 10.1 Red local en macOS 15

macOS 15 pide el permiso «Red local» la primera vez que un proceso habla con otro aparato de la red (mDNS, el *broadcast* de Kasa, la conexión al puente). El agente es un LaunchAgent, no una app, así que:

- **A quién se atribuye.** El permiso es del proceso responsable. Para un LaunchAgent, el propio binario `nu9ve` de `~/Library/Application Support/nu9ve/agent/`, no la app que lo instaló. Corrido a mano desde una terminal (`nu9ve agent serve`, el ejemplo `probe`), se atribuye a la terminal. Los demonios de `launchd` como root no lo piden; el agente no es uno.
- **`Info.plist` en el binario.** Desde el agente 0.4.0, `nu9ve` lleva en su sección `__TEXT,__info_plist` (`build.rs` de `nu9ve-mcp`) `CFBundleIdentifier` `xyz.nu9ve.agent`, `NSLocalNetworkUsageDescription` (lo que la persona lee en el diálogo) y `NSBonjourServices` con `_hue._tcp`. Se comprueba con `otool -s __TEXT __info_plist <binario>`.
- **La decisión se guarda por firma.** macOS recuerda el permiso por la identidad de código: un binario ad hoc (como el de `cargo build`) puede volver a preguntar en cada compilación, o no preguntar y fallar. Un agente firmado por el Team ID de la suite ([agente §3.1](nu9ve-agent-v1.md#31-actualizar-solo-versión-menor-del-2026-11-29)) lo pide una vez.
- **Debe:** sin permiso, los envíos fallan (`EHOSTUNREACH`, `ENETUNREACH` o `EPERM`): el agente no se cae ni reintenta en bucle: busca otra vez a los 30 s y, mientras siga negada, a los 60 s, 2 min… hasta su cada 15 min (agente 0.6.9). Pasa también en la primera búsqueda tras cambiar el binario, con el permiso aún marcado, y la siguiente ya ve la red. `lights` lo dice en `protocols` con `{"name": "discovery", "state": "error", "error": {"code": "local_network", …}}`. La app lo muestra en Configuración → Luces con el camino: Ajustes del Sistema → Privacidad y seguridad → Red local → nu9ve.
- **Debe:** lo ya conocido no desaparece. Los Kasa que el agente encontró alguna vez se guardan en `lights-kasa.json` de su carpeta (lo que dijo cada uno y cuándo se vio por última vez; nada secreto), se listan al arrancar y siguen en `lights` con `reachable: false` mientras no contestan, sea porque están apagados o porque el sistema niega la red local. Una búsqueda suma o mueve aparatos, nunca quita; uno que no se ve en 30 días se olvida (agente 0.6.8). Los puentes Hue ya se guardaban (§9).
- **Debe**, la app: con `discovery` en error `local_network` no basta con que `lights` responda: lo dice como un aviso en Configuración → Luces (y, si hay aparatos, que no se pueden manejar por eso), no sólo como aparatos sin conexión.
- **Al actualizar el agente:** macOS liga el permiso de Red local al binario; tras instalar otro binario del agente (otra versión o, sin firma de equipo, otra compilación) puede volver a pedirlo o quedar negado sin diálogo. Hasta que se acepte, `lights` da `local_network` y los aparatos conocidos salen sin conexión. Si no aparece el diálogo: Ajustes del Sistema → Privacidad y seguridad → Red local, quitar y volver a marcar «nu9ve».
- **Paso a mano (pendiente):** instalar un agente 0.4.0 **firmado** como LaunchAgent, abrir la sesión gráfica y comprobar que aparece el diálogo con el texto del `Info.plist`, que la casilla «nu9ve» queda en Red local y que, aceptado, `lights` ve el puente. Con un binario sin firma de equipo no se puede cerrar.

## 11. QA

- **Debe:** en QA (`NU9VE_AGENT_DIR`) el agente **no** toca la red: sólo sirve luces si `NU9VE_QA_LIGHTS` nombra un archivo del protocolo falso de `nu9ve-lights` (aparatos, grupos, escenas, latencia), o varios separados como en `PATH`, uno por marca, para una casa con grupos mixtos. Cada comando que recibe va a `<archivo>.sent.ndjson`; una línea agregada a `<archivo>.hand.ndjson` (`{"fixture", "state"}`) es un cambio a mano.
- Los crates de protocolo se prueban con un puente y un aparato falsos en `127.0.0.1`. El puente y los Kasa reales, a mano (los README de `nu9ve-hue` y `nu9ve-kasa`).

## 12. Ejemplos

[`data/lights-examples-v1.json`](../data/lights-examples-v1.json): ids (§1), estados y lo que se manda (§3), archivos válidos e inválidos (§5), la vista de una app en un perfil (§5), retenciones paso a paso (§6) y colas (§7). `python3 -I scripts/lights-examples.py --check` los comprueba contra la referencia; las pruebas de `nu9ve-lights` leen el mismo archivo.

## 13. Adopción

## 14. Decisiones

1. **Decidido (el usuario, 2026-11-29):** en el core desde el principio; tres capas de nombres; *looks* de la suite con capas, favoritos y acceso a los globales; restaurar al soltar con transición larga; Stalker y nüün editan la capa suite a través del agente; el transporte es el motor `suite`.
2. **Abierta:** fijar la CA de Signify además de la huella del puente, para que un cambio de certificado del puente (una actualización) no pida emparejar de nuevo.
3. **Abierta:** Entertainment de Hue (DTLS-PSK) entra en L3 con su dependencia; fuera de v1.
4. **Abierta:** si las retenciones deben sobrevivir a un reinicio del agente.
