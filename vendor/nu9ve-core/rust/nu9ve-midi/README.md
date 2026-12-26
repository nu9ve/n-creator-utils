# nu9ve-midi

Lee mensajes de un controlador, detecta gestos y reproduce capturas de forma
determinista. El adaptador de cada app abre los puertos y decide qué hacer
con el valor de cada control.

## API

- `Message::parse(&[u8])` lee un mensaje de canal completo de tres bytes.
  Normaliza las dos formas de soltar una nota a velocidad cero. Las claves
  `Key` en memoria usan canales 0–15. El adaptador entrega cada mensaje por
  separado.
- `Explorer::new(quiet_ms)`, `start_baseline(now_ms, length_ms)`, `feed` y
  `poll` permiten aprender en vivo. `classify` trabaja sobre un gesto ya
  delimitado. `Detected` devuelve la clave, el modo, el LSB, la resolución,
  el rango observado y las CC que repiten la señal.
- `Encoding::delta` devuelve pasos con signo. `combine_cc14` une MSB y LSB.
  El adaptador conserva el último MSB por control y decide cómo tratar un
  LSB que llega primero. `normalize` da 0–1 con el detente exactamente en
  0,5 para 7 y 14 bits. `Gate::pass` usa milisegundos y una banda muerta
  como fracción de ese recorrido. Los mensajes a 40 ms o menos del anterior
  pasan durante un movimiento.
- `parse_log` lee líneas de milisegundos desde la conexión, tabulador y
  bytes en hex. `replay(&events, baseline_ms, quiet_ms)` usa un reloj
  simulado que empieza en cero. La marca de un gesto es la de la consulta
  que lo cerró, o la del último evento si se cierra al agotar la captura.
- `Profile::from_json(profile::PIONEER_DDJ_SB_V1)` carga y valida el perfil
  incluido. `matches` compara alias de puerto sin distinguir mayúsculas.
  `control` busca por ID estable; `control_by_key` lo hace por dirección
  principal. `Control::key` convierte el canal del perfil a 0–15.
- `Pickup` (recogida, *soft takeover*): un control absoluto cuya posición
  no coincide con el valor que mueve no hace nada hasta alcanzarlo, para que
  el valor no salte. `apply(posición, objetivo, tolerancia)`, todo de 0 a 1
  (la app lleva su valor a ese tramo, su `range`): antes de recoger da
  `None`; recoge al cruzar el objetivo entre dos posiciones o al quedar a
  `tolerancia` o menos, y entonces da `Some(objetivo)`, que no mueve el
  valor; recogido, da `Some(posición)` siempre, sin mirar el objetivo. Un
  objetivo fuera de 0–1 no se alcanza nunca (a 1e-6 o menos de una punta,
  por redondeo de `f32`, cuenta como la punta); una posición no finita se
  ignora. `captured()` dice si ya mueve el valor (para mostrar que espera),
  `reset()` lo olvida. `default_tolerance(bits)`: 0,008 en 7 bits, 0,004
  en 14.
- `Pickups<K, C>` guarda un `Pickup` por control con su contexto (qué valor,
  qué tramo, la revisión del valor): `apply(control, contexto, …)` empieza
  de nuevo si el contexto cambió. `release`, `release_where` y `clear`
  olvidan controles. La app decide cuándo cambia el contexto: otro valor,
  otro tramo o el valor movido por otra cosa que no es este control.

## Perfil físico v1

[`pioneer-ddj-sb-v1.json`](../../data/midi/pioneer-ddj-sb-v1.json) declara
`schemaVersion: 1`, el ID del modelo, el fabricante, alias de puerto,
procedencia y controles. Cada control tiene un ID estable y una etiqueta
legible. Los canales del JSON empiezan en 1 y `number` y `lsb` admiten
enteros decimales o cadenas hexadecimales. En el caso de CC de 14 bits,
`number` es la dirección principal y `lsb` la baja. Las copias de los
niveles FX conservan sus direcciones y apuntan al ID principal con
`mirrorOf`. Los modos y codificaciones mantienen la forma de serialización
del lector original.

`verified` indica que se observó la dirección en hardware. `identified:
false` indica que sigue pendiente identificar el gesto físico. Browse
pulsado es la nota 0x41 del canal 7, observada con CoreMIDI. La nota 0x65
del mismo canal conserva la observación de WinMM con gesto sin identificar.

El único ajuste de calibración inicial es `deadband: 0.008` para ambos
faders de tempo, 0,8 % de recorrido normalizado. Para preservar la
precedencia al migrar, el ajuste explícito de la app o del usuario gana,
seguido del perfil y luego del valor por omisión de la app. En el lector
original ese último valor es 0,002 para 14 bits y 0 para 7 bits. La escala
del jog en segundos por paso, la dirección aplicada al valor, el rango de
tempo, los slots, las acciones y la inicialización del mixer siguen en
la app.

## Perfil físico v2 y luces

Desde el 2026-11-27 el crate lee también el **perfil v2** de [`nu9ve-controller-map-v1` §1](../../contracts/nu9ve-controller-map-v1.md#1-perfil-físico-v2): `feedback`, `grid`, `layout` y `lit`. Un perfil v1 que trae `feedback` es inválido.

- `Profile::is_lit` dice si un control tiene luz (las copias `mirrorOf` nunca); `Profile::primary` da el principal de una copia. `profile::NOVATION_LAUNCHPAD_PRO_V2` es el Launchpad Pro original en modo programmer.
- `Light` es la luz que pide una app: `Color` (los nueve del contrato), tenue y `Motion` (`Solid`, `Flash`, `Pulse`). `Light::for_state` da la luz por omisión de cada `ActionState` ([`nu9ve-surface-v1` §3](../../contracts/nu9ve-surface-v1.md#3-estados-y-luces)).
- `Feedback::messages` da los bytes de una luz en un control; `blinks_in_software`, si hay que parpadear con un temporizador.
- `LightBoard` es lo que el aparato muestra: `update` manda sólo lo que cambió, `forget` manda `init`, todo apagado y lo que se quiere (al conectar), `blink` es un paso del parpadeo por software, `needs_blink` dice si hace falta el temporizador `darken` apaga lo que sabe encendido y `blackout` (desde 0.2.1) manda un cuadro entero apagado, sepa o no qué estaba encendido, en un solo mensaje si junta: el último antes de cerrar un puerto.
- `Reader` es la lectura en vivo (§4 del contrato): disparo al bajar y una vez, 14 bits con el último MSB por control (un LSB sin MSB se ignora), banda muerta con la precedencia de abajo, relativos en pasos y copias leídas como su principal.

- `LightBoard::with_batches(true)` junta las luces quietas que cambian a la vez con `feedback.rgbBatch` y `feedback.paletteBatch` (mapa §1, desde 0.2.0): un cuadro, o todo apagado al conectar, en uno o dos mensajes. Una sola luz va con su mensaje de siempre, y las que se mueven nunca se juntan. Sin `with_batches`, nada cambia. `Feedback::mode_status` lee lo que el aparato dice de su modo (`Some(true)` si es el esperado) y `mode_queries` da cómo preguntarlo ([surface §4.2](../../contracts/nu9ve-surface-v1.md#42-el-aparato-que-se-va-vuelve-o-cambia-de-modo)).

## Clases y mapeo por omisión

[Mapa §7](../../contracts/nu9ve-controller-map-v1.md#7-clases-papeles-y-mapeo-por-omisión), desde 0.3.0: cualquier aparato sirve en cualquier app sin un mapa a mano.

- `Profile::class` y `Control::role` (opcionales, v1 y v2); `Profile::device_class` da la clase del perfil o la deducida (`class::detect`), y `control_by_role` el control de un papel.
- `Discovery` arma un perfil (`DISCOVERED`) con lo que manda un aparato sin perfil, en el orden en que se tocan sus controles: `feed` dice si cambió.
- `MapFile::classes` (`ClassEntry`, `ClassMapping`) y `resolve(&file, port, &profiles, discovered, &catalog)`: cada control con su acción y su capa (`Layer::Device`, `Class`, `Auto`), o `None` si la app no mapea ese puerto. `Resolution::device_map(port)` es el mapa plano de surface §6, sin `NONE` (`surface.none`) y por dirección para un aparato descubierto. Sin `classes`, da la entrada del aparato tal cual.
- `MidiSystem::is_device` (0.3.1, por omisión `true`): si una fuente es un aparato y no un puerto virtual de otra app ni un bus del IAC Driver. `CoreMidi` lo lee de la entidad y del dueño del driver. El agente sólo abre por `generic` lo que es un aparato (§7.5).
- `bundled_profiles` trae también el nanoKONTROL2, el APC mini y el MPK mini mk3 (del manual, sin ver).
- [`data/midi/class-vectors-v1.json`](../../data/midi/class-vectors-v1.json): el crate es la referencia (`NU9VE_WRITE_CLASS_VECTORS=1 cargo test -p nu9ve-midi --test class_vectors`) y `Nu9veMIDI` pasa los mismos casos.

## Efectos

`effect` es lo que el agente dibuja ([surface §4.1](../../contracts/nu9ve-surface-v1.md#41-efectos)): funciones puras, sin estado ni reloj propio.

- `Effect::read` lee un mensaje `effect`: `Read::Effect` con los valores por omisión puestos, `Read::Unknown(id)` (un `kind` que no conoce: se contesta `effect_unknown`) o `Read::Invalid`. `period` es un ciclo; `seed`, FNV-1a de 32 bits del `id`.
- `Face::new(&profile)` son los controles con luz y `grid`; `region_ids` dice dónde dibuja un efecto.
- `intensities` y `pixels` dan cada control a `t` segundos del inicio, con la atenuación mientras se graba y la reducción de un perfil `onOff`; `blend` junta dos efectos (el canal más brillante) y `fade`, un reemplazo. `quantize` vuelve un punto una `Light` del perfil, de modo que dos cuadros que el aparato muestra igual comparan iguales.

[`data/midi/effect-vectors-v1.json`](../../data/midi/effect-vectors-v1.json) lo escribe la referencia, [`scripts/effect-vectors.py`](../../scripts/effect-vectors.py), y lo pasa `tests/effect_vectors.rs`, con ±1 por canal.

[`data/midi/controller-vectors-v1.json`](../../data/midi/controller-vectors-v1.json) son los casos comunes con `Nu9veMIDI`: se escriben con Swift como referencia (`NU9VE_WRITE_MIDI_VECTORS=1 swift test --filter ControllerVectors`) y los pasan los dos (`tests/controller_vectors.rs`).

## Abrir el aparato

- `MidiSystem` es el trait con que el dueño de un aparato lo abre, por nombre de puerto: `sources`, `open`, `close` y `send` (mensajes cortos y SysEx, en orden, al destino del mismo nombre). Las pruebas del dueño usan uno falso; `NoMidi` sirve donde no hay MIDI.
- Todo llega por eventos a un `Sink` (`PortEvent::Connected`, `Disconnected`, `Message` y `SysEx`, los dos con `host_ns`, el reloj de host en nanosegundos), nunca por sondeo. `SysEx` trae el mensaje entero, de `F0` a `F7`, aunque llegue en varios paquetes, hasta 4 KiB (`MAX_SYSEX`): la respuesta del aparato a una consulta de modo (mapa §1 `feedback.mode`).
- `Splitter` separa los bytes de cada fuente en mensajes de canal y SysEx enteros (`Piece`): expande el running status, guarda un SysEx a medias entre paquetes y descarta tiempo real y lo de dos bytes. `split_channel_messages` sigue para quien sólo quiere los de canal.
- `coremidi::CoreMidi` (sólo macOS) es el adaptador, por **FFI directo** a CoreMIDI y CoreFoundation, sin crates: no suma dependencias ni licencias (`cargo deny` sigue igual). Desde 0.2.1 hay **un solo cliente por proceso**, creado la primera vez y nunca desechado (un proceso que desechaba su cliente y creaba otro recibía -2 para siempre); cada `CoreMidi` tiene su puerto de entrada en él, y soltarlo sólo desecha ese puerto. Un hilo propio crea el cliente y corre un `CFRunLoop`, donde CoreMIDI deja sus avisos; duerme en el kernel hasta que llega uno. Reintenta durante unos 3 s si el servidor MIDI está arrancando (`SERVER_STARTING`: -10839 y -304); otro fallo es un `ClientError` (`client_status` lo lee de un `io::Error`). `open` y `close` nunca llaman a `MIDIPortConnectSource` ni a `MIDIPortDisconnectSource` con el candado de los puertos abiertos tomado: esas llamadas esperan al hilo de entrada, que espera ese candado (el bloqueo mutuo del agente 0.5.0). `coremidi::VirtualPort` es un aparato virtual (fuente y destino con el mismo nombre) para las pruebas.
- `winmm::WinMidi` (sólo Windows, desde el 2026-12-20) es el adaptador de WinMM (`midiIn*` y `midiOut*`) por `windows-sys`, ya fijado por otros crates: no suma licencias. El callback de WinMM no puede llamar a WinMM, así que sólo estampa la hora (`QueryPerformanceCounter`, `winmm::now_ns`) y pasa el mensaje por un canal. Un hilo propio, el despachador, es dueño de todos los puertos: separa los bytes con `Splitter`, devuelve los búferes de SysEx (4 de 1 KiB por fuente; uno más largo llega en varios y `Splitter` lo junta), abre, cierra y manda. `open`, `close` y `send` le piden el trabajo y esperan la respuesta; otro hilo llama al `Sink`, así que un `Sink` que manda luces no se traba. Los puertos que llegan y se van se ven por `CM_Register_Notification` (cualquier interfaz de dispositivo), con una relectura a los 250 ms y a 1,5 s porque WinMM tarda en ver uno nuevo, y una cada 2 s por si el aviso no llega. Nombres: el `szPname` de WinMM (31 caracteres como mucho); el segundo aparato con el mismo nombre es `"<nombre> #2"`. El destino es la salida del mismo nombre, o `MIDIOUT…` para `MIDIIN…`. `is_device` pregunta al driver la interfaz del puerto (`DRV_QUERYDEVICEINTERFACE`): una bajo `ROOT` es sólo un driver, como un cable virtual (loopMIDI), y no cuenta; si el driver no contesta, cuenta como aparato. WinMM suele dar cada puerto a un solo programa: `open` falla si otro lo tiene, y el dueño decide cuándo intentarlo otra vez.
- Prueba de punta a punta: `tests/coremidi.rs`, con un aparato virtual que aparece, toca dos notas en un paquete, recibe luces con un SysEx y se desconecta; un aparato que manda presión sin parar mientras otro puerto se abre y se cierra 300 veces (con el código de 0.2.0 se traba a la primera); y tres sistemas seguidos en el mismo proceso.
- En Windows, las pruebas de `winmm` (en el módulo) cubren nombres repetidos, el destino de cada fuente, los mensajes cortos sin bytes de más, qué interfaz es de un aparato, el reloj, y abrir y cerrar cada fuente que haya (pasa sin ningún aparato). **Sin probar todavía:** un aparato real, recibir un SysEx largo, luces por `midiOutLongMsg` y conectar y desconectar en caliente; un aparato virtual como `VirtualPort` no existe en WinMM sin un driver (loopMIDI), así que no hay prueba de punta a punta.

## La vida de un aparato que abre la app

Lo que manda una app que abre el aparato sola (modo directo de [surface §1](../../contracts/nu9ve-surface-v1.md#1-papeles)); la tabla entera, con el agente, está en [surface §7.1](../../contracts/nu9ve-surface-v1.md#71-la-vida-del-aparato). Con el agente sirviendo `surface_v1`, la app no abre el aparato: usa [`nu9ve-surface`](../nu9ve-surface/README.md).

| Momento | Qué manda | Con qué |
| --- | --- | --- |
| Abrir, volver el puerto, volver al frente | `init` del perfil (Programmer en el Launchpad), todo apagado y lo que se quiere | `LightBoard::forget`; luego `Feedback::mode_queries` si el perfil las tiene |
| Mientras corre | Sólo lo que cambió | `LightBoard::update`, y `blink` mientras `needs_blink` |
| Aparece el agente, salir en orden (menú, barra, `SIGTERM`, `SIGINT`) | Un cuadro entero apagado, el último mensaje; después se cierra el puerto | `LightBoard::blackout` |
| Caerse o `SIGKILL` | Nada | El próximo dueño abre con `forget` |

- `blackout` y no `darken`: `darken` apaga lo que la app sabe encendido, y otro pudo pintar más. `blackout` manda el cuadro entero, en un mensaje si el perfil junta.
- Una señal sólo marca una bandera (un `AtomicBool`, o `EVFILT_SIGNAL` en una cola de kqueue); el bucle de la app la ve y sale por el mismo camino que el menú, que hace el `blackout`. Mandar MIDI desde el manejador no es seguro: CoreMIDI toma candados y reserva memoria. Así lo hace `nu9ve agent serve`.
- Esconder la ventana en la bandeja no es salir: el puerto sigue abierto.

## Fijar y verificar

En `vendor/nu9ve-core.paths`, incluir estas rutas:

```text
rust/nu9ve-midi
data/midi/pioneer-ddj-sb-v1.json
data/midi/novation-launchpad-pro-v2.json
data/midi/korg-nanokontrol2-v1.json
data/midi/akai-apc-mini-v1.json
data/midi/akai-mpk-mini-mk3-v1.json
```

El crate **lee esos archivos al compilar** (`include_str!` en `profile.rs`): sin ellos no compila, aunque la app no use ningún perfil. Lo mismo vale para quien compila algo que depende de él, como el agente (`nu9ve-mcp`). Desde el perfil v2 embebe también el Launchpad Pro, y desde 0.3.0 los tres perfiles de §7.6: una app que vuelve a fijar suma esas rutas. Un perfil nuevo en `profile.rs` es una ruta más aquí y en cada app que fija el crate.

Referenciar `nu9ve-midi` por ruta desde el manifiesto consumidor. El crate
incluye sus pruebas, la captura original y la salida esperada del replay.
La [correspondencia de los 125 controles](ddj-sb-control-ids.md) permite
migrar las 95 asignaciones del preset de curado en su propio cambio.

Desde `rust/`, ejecutar `cargo test --locked -p nu9ve-midi` y
`cargo clippy --locked -p nu9ve-midi --all-targets -- -D warnings`.

La [captura CoreMIDI](tests/fixtures/ddj-sb-2026-11-22.txt) procede del
árbol local de curado sobre `bb6f780`, con 1165 mensajes de la sesión del
2026-11-22. Su SHA-256 es
`d13ed8b92ab7ec56f68fa5fa99e3f370951e6b616dade2508ce296d41f627651`.
El primer mensaje llegó a los 21 356 ms. La
[salida esperada](tests/fixtures/ddj-sb-2026-11-22-replay.json) se generó con
el lector de ese árbol, con 10 000 ms de línea base desde la conexión y
400 ms de silencio entre gestos. El replay conserva los 18 gestos.
La prueba del fader de tempo derecho conserva 206 de sus 208 valores.
Quedan pendientes la identificación física de las direcciones marcadas y
las comprobaciones de escucha y reconexión en la app.
