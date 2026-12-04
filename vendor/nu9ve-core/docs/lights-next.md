# Luces en la suite: protocolos, dominio y agente

Estado: **propuesta con las decisiones del usuario** (2026-11-29, §2 y §8: el transporte es el motor `suite`); **L0a a L1 hechos en el core el mismo día** ([contrato](../contracts/nu9ve-lights-v1.md), agente 0.4.0, `Nu9veLights`). Faltan sus cierres a mano con los aparatos reales (L0b, L0c, L0d) y L1-Stalker. **El 2026-12-04**, tras la primera prueba con nüün en la M1 (§9), el agente 0.5.3 escribe los Kasa del protocolo antiguo (la parte Kasa de L2), busca en cada red de la máquina y deja de publicar como estado lo que el aparato no confirmó. La escribió una sesión de Stalker a pedido del usuario: controlar Philips Hue y TP-Link Kasa (y después DMX) desde las apps, con el Launchpad, las escenas de video, la señal de grabación y escenas automáticas como las de la app de Hue. El diseño completo, con el detalle de cada aparato, está en [Stalker: luces y aparatos de la casa](../../stalker/docs/2026-11-29-luces-e-iot.md); aquí va lo que le toca al core y en qué orden. Cada pieza entra en un cambio propio, con sus pruebas y su línea en el [CHANGELOG](../CHANGELOG.md).

Leído en: este repo en `039a299` (surface, controller-map, commands, agent, extension, recording, [perfiles y páginas](profiles-pages-actions-next.md), [tareas programadas](projects-pages-flows-next.md#33-tareas-programadas-de-la-suite), [prácticas §4](practices.md#4-lo-compartido-y-su-copia)); Stalker en `e2a6b67`. Antes de empezar, la sesión del core **debe** releerlos (`git log`) por si cambiaron. Hoy el core no tiene nada de luces (buscado `hue`, `kasa`, `tapo`, `matter`, `dmx`, `iot`).

## 1. Por qué en el core y en el agente

- **Es el caso del Launchpad, con salidas.** Un recurso físico compartido tiene un solo dueño por máquina, el agente ([surface §1](../contracts/nu9ve-surface-v1.md#1-papeles)). El puente Hue limita los comandos (≈10/s a luces, ≈1/s a grupos) y su modo Entertainment es exclusivo: dos apps a la vez se pisan.
- **Rust:** es sólo red local (HTTPS, SSE, UDP, TCP), sin API del sistema; sirve igual en Windows ([prácticas §4](practices.md#4-lo-compartido-y-su-copia)).
- **Lo que se acciona es de cada app** (acciones `lights.*` en su [catálogo](../contracts/nu9ve-commands-v1.md)); lo genérico es del core.

## 2. Decisiones del usuario (2026-11-29)

1. **En el core desde el principio**, no un prototipo provisional en Stalker.
2. **Nombres que escalen, en tres capas** (§3): ni un solo `lights` para todo ni `iot`.
3. **Aparatos:** puente Hue y TP-Link **Kasa**; los modelos y el firmware los dirá el descubrimiento (L0). Después, un módulo DMX que el usuario tiene en Python (a ubicar: no está en `~/code`).
4. **Los *looks* son de la suite**, con catálogo por app, favoritos y acceso a los globales que una app aún no eligió (§5).
5. **Restaurar** el estado anterior al soltar un disparador temporal (dejar de grabar), con transición larga.
6. **Editan los *looks* globales Stalker y nüün** (junto a su vista de controladores), siempre a través del agente.

## 3. Nombres: protocolo, dominio y dueño

Como el MIDI, que ya está partido así (`nu9ve-midi` / `nu9ve-controller-map-v1` / `nu9ve-surface-v1`):

| Capa | Pregunta | Piezas |
| --- | --- | --- |
| Protocolo | ¿Cómo se le habla al aparato? | Un crate por protocolo: `rust/nu9ve-hue` (CLIP v2, eventos SSE, emparejado con el botón, Entertainment por DTLS), `rust/nu9ve-kasa` (TCP 9999 XOR y KLAP), después `rust/nu9ve-dmx` (Art-Net, sACN, interfaz USB) y otros (WLED…). Cada uno con sus dependencias aisladas (DTLS sólo en Hue) |
| Dominio | ¿Qué significa? | `rust/nu9ve-lights`: *fixture* con capacidades (`on`, `brightness`, `color`, `temperature`, `gradient`, `switch`), grupos que mezclan marcas, *looks*, transiciones, efectos como datos y la reconciliación de estado deseado. Un `trait` que cada protocolo implementa; no conoce ninguno |
| Dueño | ¿Quién lo abre y a quién se lo da? | Contrato `nu9ve-lights-v1`, capacidad `lights_v1` del agente; cliente `Nu9veLights` en `swift/` (como `SurfaceClient`) |

- **Entradas y salidas, separadas.** Un interruptor o sensor Hue, o el botón de un Kasa, es un *control*: entra por la superficie y dispara acciones del catálogo, como un pad. La luz y el enchufe salen por `lights`. El mismo crate de protocolo sirve a las dos.
- **Un enchufe** es un *fixture* `switch` (prende un letrero o una lámpara). Si llegan aparatos que no son luz (persianas, clima), son otro dominio (`nu9ve-home`, por ejemplo) sobre los mismos protocolos.
- **DMX** es un protocolo más del mismo dominio: un *fixture* DMX es una luz con un perfil de canales, como el perfil físico de un controlador. El módulo de Python se lee como referencia y se porta, como `nu9ve-midi`.

## 4. Lo que define `nu9ve-lights-v1`

- **Inventario:** aparatos con id estable de la suite (`hue:<id>`, `kasa:<id del aparato>`, nunca la IP), marca, modelo, nombre, capacidades, habitación; puentes y su estado (`paired`, `needs_pairing`, `unreachable`).
- **Estado deseado, no comandos sueltos:** la app pide un *look* (con transición); el agente compara con el estado leído y manda la diferencia, con cola por puente, límite de tasa y agrupación (gana el último valor en lo continuo). Una luz que vuelve se pone al día.
- **Disparadores temporales con restaurar:** el agente guarda el estado previo y lo devuelve al soltar, con la transición del disparador (por omisión, «Lenta»). Si la persona cambia una luz a mano mientras tanto, gana la persona.
- **Métodos y eventos** por el socket del agente (marcos de surface o el motor `suite`, a decidir, §8): `lights` (inventario y estado), `look_set`, `look_release`, `effect_start`, `effect_stop`, `pair` (emparejar un puente) y eventos `state` y `bridge`.
- **Secretos en el Llavero,** con el agente como único lector: la clave de app de Hue, la de Entertainment y, si hiciera falta, la cuenta TP-Link (§7). Ningún archivo ni registro los guarda.
- **QA:** `NU9VE_AGENT_DIR` y un protocolo falso con latencia y fallos; vectores en `data/lights/` (estado deseado → comandos esperados, límites, restaurar, capas de *looks*).

## 5. *Looks* por capas

La forma de `controllers/`, con escritor único (el agente) y capas suite → app → perfil:

| Archivo (bajo `nu9ve/lights/`) | Qué guarda |
| --- | --- |
| `suite.json` | *Looks*, efectos y transiciones de todos («Grabación», «Relax», «Vela»; «Corte», «Rápida» ≈300 ms, «Lenta» ≈3 s) |
| `<app>.json` | Los propios de la app y su selección de los globales: cuáles muestra, en qué orden y cuáles son favoritos |
| `<perfil>/<app>.json` | Lo mismo, sobrescrito para un perfil |

- La app guarda **referencias por id**; cambiar un global cambia en todas. Para una versión propia, se duplica con `origin`.
- Una app muestra: favoritos, los suyos y «todos los de la suite».
- **Extensiones:** un *look* es el argumento de `lights.look.select`, no un comando, así que la biblioteca no es una extensión. Un paquete de *looks* o efectos para instalar sí cabe como extensión de nivel 1 ([extensiones §0](../contracts/nu9ve-extension-v1.md#0-para-qué-y-para-qué-no)). Un protocolo nuevo es código: crate del core.

## 6. Orden y encargos

| Paso | Qué | Dónde | Cierre |
| --- | --- | --- | --- |
| L0a | Borrador de `nu9ve-lights-v1` y el `trait` de `nu9ve-lights`, con el protocolo falso y los primeros vectores | Core | Ejemplos y referencia (`scripts/lights-examples.py --check`), como los demás contratos |
| L0b | `nu9ve-hue`: descubrimiento mDNS (`_hue._tcp`), emparejado con el botón, lectura y eventos SSE. Certificado del puente fijado al emparejar, sin apagar la verificación | Core | Contra el puente real del usuario, a mano. **2026-12-04:** el puente «Hue Bridge - 609DE0» está en la red de 192.168.68.x y el agente 0.5.2 no lo veía (mDNS sólo por la interfaz por omisión); 0.5.3 pregunta desde cada interfaz. Falta: verlo `needs_pairing`, emparejar con el botón y leerlo (§9) |
| L0c | `nu9ve-kasa`: descubrimiento y lectura; informa modelo, firmware y si el aparato pide KLAP | Core | Lista real de los Kasa del usuario. **2026-12-04:** una regleta KP303 en 192.168.1.x y tres focos KL125(US) (cafe, escaleras, audio) en 192.168.68.x, todos con el protocolo antiguo: **no hace falta KLAP** para ellos. Falta: que el agente 0.5.3 los liste juntos (§9) |
| L0d | El agente sirve `lights_v1` en sólo lectura; **permiso de red local** de macOS 15 resuelto para el LaunchAgent (a quién se le atribuye, `NSLocalNetworkUsageDescription`, `NSBonjourServices`) | Core (agente 0.4) | Una app ve las luces y su cambio al tocarlas en la app de Hue |
| L1 | Escribir estado, *looks* estáticos, escenas de Hue por id, capas de §5; `Nu9veLights` en `swift/` | Core | Pruebas con el agente falso, como `Nu9veSurfaceTests` |
| L1-Stalker | `lights.look.select` (*look* y transición), `lights.toggle`, `lights.brightness`, `lights.effect.toggle`; LEDs del Launchpad con el color real; Configuración → Luces; `lights` en `scenes.json` y en `scene.ndjson` | Stalker | Un pad cambia el cuarto en < 200 ms y su LED lo muestra |
| L2 | Kasa con escritura, grupos mixtos, disparador de grabación (`nu9ve-recording-v1`) con restaurar | Core + Stalker | Grabar enciende «EN EL AIRE» y al detener todo vuelve, con fundido. **Escritura de Kasa hecha el 2026-12-04** (agente 0.5.3, protocolo antiguo; KLAP sigue en `skipped`); falta probarla a mano (§9) |
| L2-nüün | Editar los *looks* globales junto a la vista «Controladores» | nüün | — |
| L3 | Efectos con tiempo; primera acción continua (estrena `range` y `curve` de [controller-map](../contracts/nu9ve-controller-map-v1.md)); Entertainment de Hue (DTLS-PSK: dependencia nueva para `deny.toml`) | Core | Un fader mueve el brillo sin saltos; un efecto al ritmo a 25 cuadros/s |
| L3-curado | Segundo cliente: luces desde una sesión de DJ, al BPM de `nu9ve-music` | curado | Con eso, «dos apps que lo usan igual» |
| L4 | Horarios, amanecer y flujos, con `schedule_upcoming` y el despertar del agente ([tareas programadas](projects-pages-flows-next.md#33-tareas-programadas-de-la-suite)) | Core | — |
| L5 | `nu9ve-dmx` desde el módulo de Python del usuario | Core | Un *fixture* DMX con su perfil de canales responde a un *look* |

Cada sesión deja su informe y su fila en [adopción](adoption.md).

## 7. Kasa y la cuenta TP-Link

Los Kasa con firmware reciente usan KLAP, que deriva su clave de la cuenta TP-Link (correo y contraseña); el control sigue siendo local. Orden de intentos, sin pedir nada antes:

1. el protocolo antiguo (TCP 9999), sin credenciales;
2. KLAP con las credenciales de fábrica de un aparato nunca ligado a la nube (las que usa `python-kasa`; **a confirmar**);
3. sólo si fallan, la cuenta, que la persona escribe en la app (Configuración → Luces de Stalker) y el agente guarda en el Llavero.

Revisar también si la app Kasa ofrece control local o de terceros para esos modelos. Matter queda fuera: macOS no da un controlador Matter a una app fuera de HomeKit.

## 8. Preguntas abiertas

1. ~~**Transporte de `lights_v1`.**~~ **Decidido por el usuario el 2026-11-29: métodos del motor `suite`** del agente (`lights_*`, como `devices` o `where`), con su MCP como `suite_lights_*`: `nu9ve mcp` puede poner un *look* con nivel `act`. Una app sin controlador también ve las luces; el socket de surface sólo lleva lo que ya lleva (las acciones de un pad que llaman `lights.*` de la app).
2. **¿Una dependencia de DTLS** en el core (L3), o Entertainment se deja para después de las demás fases? No frena L0 a L2.
3. **Dónde está el módulo de DMX en Python:** el usuario lo dirá después (2026-11-29). Sólo hace falta para L5.

## 9. Primera prueba con aparatos reales (M1, 2026-12-04)

nüün, con su sección «Luces» de Inicio y el agente 0.5.2 instalado, encontró tres problemas. El agente 0.5.3 los arregla; las pruebas automáticas usan el protocolo falso y dobles UDP/TCP en `127.0.0.1`, nunca los aparatos.

1. **Escribir un Kasa.** `lights_set` respondía `queued` y el agente publicaba `on: false`, pero `KasaDevices::apply` era `unsupported` y la regleta seguía encendida. Ahora:
   - `nu9ve-kasa` escribe con el protocolo antiguo: `set_relay_state` en enchufes y, en las salidas de la KP303, con `context.child_ids` (el id completo de la salida, probado a mano por el usuario: `err_code` 0 y apagó «izq»); `transition_light_state` en los focos (KL125), con temperatura en kelvin desde mirek y color en tono y saturación desde xy ([contrato §10](../contracts/nu9ve-lights-v1.md#10-kasa)).
   - Lo que no se puede escribir (KLAP, o un `unsupported` del protocolo) vuelve en `skipped` con `reason`, `code` y `message`, y el agente no toca su estado. Un aparato es `writable: false` con su `read_only` ([§2](../contracts/nu9ve-lights-v1.md#2-inventario)).
   - `state` es sólo lo que el aparato dijo: lo enviado va en `expected` hasta que el agente vuelve a leer el aparato ([§8](../contracts/nu9ve-lights-v1.md#8-métodos-del-motor-suite)). El trait `Protocol` gana `confirm`, que Kasa y el protocolo falso implementan; Hue confirma con su flujo de eventos.
2. **Dos redes.** La M1 está en 192.168.68.0/24 (Deco) y 192.168.1.0/24. Un *broadcast* a `255.255.255.255` sólo veía la KP303. El agente pregunta desde cada interfaz IPv4 activa a su *broadcast* y al limitado, en 9999 y 20002 (`if-addrs` para listarlas). Los nodos del Deco (`HOMEWIFISYSTEM`, M4R) contestan en 20002 y no son aparatos: se filtran por tipo (`IOT.*`, `SMART.*`).
3. **Hue.** El mDNS salía sólo por la interfaz por omisión; el puente está en la de 192.168.68.x. Ahora la pregunta sale por cada interfaz (`socket2`, `IP_MULTICAST_IF`), el puente queda en `bridges` como `needs_pairing` y `protocols` lista `hue`. `lights_pair` no cambió: falta probarlo con el botón.

**Agentes de más.** En la M1 corrían, además del instalado, seis `nu9ve agent serve` de depuración (uno de `core/rust/target/debug` del 22 nov y cinco de `n-creator-utils/target/debug` del 1 dic). Todos son de QA (`NU9VE_AGENT_DIR` en una carpeta temporal), con su propio `serve.lock`, socket, registro y biblioteca en esa carpeta: no pueden pisar `suite.json`, `suite.sock` ni el registro del instalado, y en QA las luces no tocan la red. Quedaron huérfanos (padre `launchd`) porque su prueba terminó sin pararlos y su carpeta ya no existe. Desde 0.5.3, un agente de QA se detiene solo cuando su carpeta desaparece (se mira cada 2 s). Ya había un solo agente por carpeta (`serve.lock`): un segundo agente sobre la misma carpeta se niega a arrancar.

**Pendiente a mano (el usuario):** instalar 0.5.3, ver en `lights` la KP303 y los tres KL125 juntos, apagar y prender una salida y un foco desde nüün, ver el puente como `needs_pairing` y emparejarlo con el botón. `cargo run -p nu9ve-kasa --example probe <ip>/<broadcast> …` sólo lee.
