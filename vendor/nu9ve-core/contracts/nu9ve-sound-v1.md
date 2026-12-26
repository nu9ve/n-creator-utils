# Sonido de tema de las apps de nu9ve v1

Estado: **vigente en el core** desde el 2026-12-08, versión **1.2** (2026-12-21: dónde viven los ajustes en el registro y cómo los une la app, §7 y §9). El motor, el reproductor, las señales, los ajustes y las reglas de silencio están en `Nu9veSound` (Swift, [README](../swift/README.md#nu9vesound-sonidos-de-interfaz)), con los ejemplos de [`sound-examples-v1.json`](../data/sound-examples-v1.json), y lo que une una app de Mac con ellos, en `Nu9veSoundUI`. Desarrolla el [§12 del tema visual](nu9ve-theme-v1.md#12-sonido-y-háptica-de-tema): cómo una app de la suite suena a su skin usando **una sola fuente de sonidos**, la de Fractos, en vez de que cada app invente la suya.

**Debe** es obligatorio salvo que la app documente por qué no aplica. **Conviene** es lo recomendado.

Escrito al principio (2026-11-10) leyendo `ios-fractos` (`main`, `f1a7bcb`), sin compilar ni escuchar nada: `docs/DESIGN_SYSTEM.md` (Sonido y Háptica), `docs/AUDIO_ENGINE.md`, `Packages/FractosKit/Sources/FractosSoundV2`, `Sources/FractosDesign/FractosCue.swift`, `Sources/NuMacShell/HapticPlayer.swift`, `Apps/macOS/FractosMac/SoundCues.swift`, `scripts/generate-sound-reference.ts` y `scripts/calibrate-sound-engine.sh`.

## 0. Principios

Se conservan los del tema §12; aquí sólo se resumen.

- **Nunca es la única señal.** Sobre el trabajo (grabación, reproducción, mezcla, video a pantalla completa) sigue sonando, y la persona puede callarlo ([§6](#6-cuándo-calla)); nunca sale por la salida de mezcla ni cae en lo que se graba como contenido.
- **El tema decide el material; el gesto decide la forma.** Una voz por tema, un gesto por acción.
- **Fractos es la fuente.** La receta canónica es la del motor v2 de la web; las demás apps consumen, no rediseñan.
- **Los componentes no conocen el audio.** Un control avisa qué pasó (una señal) y la app decide qué suena y qué se siente. Es el diseño de Fractos (`\.fractosCue` → `SoundCues`) y es lo que permite adoptar sonido sin tocar las vistas.
- **Local y breve.** Sin red, y sin audio abierto mientras nada suena.

## 1. La fuente: el motor v2

Fractos tiene dos motores. La suite usa el segundo.

| | v1 · Sound Lab | **v2 · la fuente de la suite** |
| --- | --- | --- |
| Receta en la web (`nu9ve.xyz`) | `apps/fractos/lib/services/soundLabAudio.ts` | `packages/lib/src/audio/engine` (`themes.ts`, `levels.ts`); eventos en `packages/lib/src/audio/index.ts` (`UI_SOUND_EVENTS`) |
| Puerto nativo | `FractosSound` (`ios-fractos`), usado por iOS | `Nu9veSound` en el core, copiado de `FractosSoundV2` (`ios-fractos` `b704bf9`) |
| Gestos | 11 | 26 (abajo) |
| Formato | Mono 44.1 kHz | Estéreo 48 kHz |
| Archivos de audio | 23 heredados en el bundle de iOS, sin licencia documentada | Ninguno: todo se sintetiza |
| Método de paridad | Manifiesto de 110 combinaciones | Referencia medida (`web-reference.json`), calibración y versión de receta |

Lo que el v2 ofrece:

| Hecho | Valor |
| --- | --- |
| Voces | 10: `light`, `dark`, `matrix`, `cyber`, `sangre`, `win99`, `pixel`, `bitcoin`, `y2k`, `nora94` |
| Gestos | `hover`, `focus`, `select`, `tab`, `nav`, `toggleOn`, `toggleOff`, `expand`, `collapse`, `popupOpen`, `popupClose`, `drop`, `send`, `open`, `close`, `enter`, `back`, `undo`, `warning`, `success`, `error`, `discovery`, `shift`, `portal`, `achievement`, `startup` |
| Niveles | Sonoridad y pico verdadero máximo por gesto (`FRACTOS_LEVEL_TARGETS`): de `hover` (−37, −20 dB) a `achievement` (−14, −3 dB). Lo frecuente es lo más bajo |
| Expresión | `direction` (una pestaña suena hacia donde va), lugar en la ventana (paneo), `durationMs` (un panel dura lo que su animación), intensidad por presión, variantes sin fin con semilla propia |
| Reproductor | Límite de redisparo por gesto (18–55 ms), máximo de voces por gesto, fatiga (una racha de repeticiones baja hasta 0.62), voz robada con desvanecido de 12 ms, limitador, y el motor duerme tras 20 s en silencio |
| Versión | `FRACTOS_SOUND_RECIPE_VERSION` (hoy 3). El gate de Fractos falla si el puerto y la web no coinciden |
| Referencia | 520 celdas (tema × gesto × 2 variantes) con sonoridad, pico verdadero, duración, centroide, correlación y energía por bandas, medidas del motor de la web |

- **Debe:** una app de la suite nombra la versión de receta que reproduce.
- El v1 queda para iOS hasta que migre. Ninguna app nueva lo adopta.

**Lo que esta página no pudo leer.** La receta canónica y más probada es la de la **web** (TypeScript), y ese repositorio no está en la máquina donde se escribió este contrato. Todo lo que aquí se dice del v2 sale del puerto de Swift y de los documentos de Fractos. Una sesión en la Mac, con `nu9ve.xyz` delante, debe confirmar la lista de gestos, los límites del reproductor y los niveles contra `packages/lib/src/audio/engine` antes de que este contrato deje de ser propuesta (brief S19 (documento retirado)).

**Niveles (2026-12-08): la tabla nativa es la de la suite.** La de la web se midió con un compresor que arranca hundido, así que en vivo sus gestos cortos suenan hasta 12 dB por encima de su objetivo; la nativa se calibró por el mismo método sin ese compresor (`NU9VE_SOUND_CALIBRATE` en las pruebas de `Nu9veSound`) y cae en los objetivos de cada gesto. **Debe:** la web lleva esa corrección a su tabla, para que «todos usan los mismos sonidos» sea literal; mientras no lo haga, la web suena más fuerte en los gestos cortos.

## 2. Señales y gestos

La tabla es la de Fractos ([origen](#9-implementación-compartida)); aquí se fija para toda la suite. La columna «señal» es lo que reporta un componente; la «gesto», lo que suena.

| Señal del componente | Dónde | Gesto |
| --- | --- | --- |
| `hover` | El puntero llega a un botón | `hover` |
| `press` | Un botón baja | `select` |
| `select` | Una opción entre varias: tile, filtro, fila | `select`, más leve |
| `step(direction)` | Flechas en una lista | `nav` |
| `tab(direction)` | Pestañas y cambio de vista, también por atajo | `tab` |
| `toggleOn`, `toggleOff` | Interruptor, casilla | `toggleOn`, `toggleOff` |
| `focus` | Un campo toma el foco por acción del usuario | `focus` |
| `expand`, `collapse` | Panel plegable, con la duración de su animación | `expand`, `collapse` |
| `popupOpen`, `popupClose` | Menús y popovers, salvo la barra de menús | `popupOpen`, `popupClose` |
| `link` | Un enlace que sale de la app | `enter` |
| `brand` | Interacción deliberada con la marca | `discovery` |
| `spaceEntered` | Otro material o skin | `shift` |
| `worldEntered` | Otro tema | `portal` |
| Ventana | Abrir una ventana propia (Acerca de, Ajustes), ampliar y restaurar, minimizar, cerrar, pantalla completa | `open`, `expand`/`collapse`, `collapse`, `close`, `enter`/`back` |
| Formulario | Enviar, entrar, fallo, no se puede enviar | `send`, `discovery`, `error`, `warning` |

Extensiones para apps de trabajo (nüün, nove, curado), **propuestas** y por confirmar con la fuente:

| Situación | Gesto | Nota |
| --- | --- | --- |
| Un trabajo largo termina bien | `success` | Sólo al terminar; nunca por archivo |
| Un trabajo largo falla | `error` | |
| Algo necesita atención sin ser un fallo | `warning` | Existe en el v2 |
| Llegó algo nuevo (tarjeta reconocida, aviso en el Buzón) | `discovery` | |
| Deshacer | `undo` | Incluido «Deshacer» de un cambio de agente |
| Soltar o asentar (arrastrar y soltar, segundo tope de Force Touch) | `drop` | |
| Un hito raro (cerrar un proyecto) | `achievement` | Raro por diseño |
| Arranque | `startup` | Sólo en el Setup con identidad o si el usuario lo pide |

- **Debe:** un gesto produce una sola señal. Un control que ya suena por su resultado no suena al pulsarse (la selección actual, las pestañas de navegación, los botones de ventana).
- **Debe:** una acción por atajo suena igual que por clic.
- **Debe:** las acciones largas ([interacción §7](nu9ve-interaction-v1.md#acciones-largas)) suenan al terminar, nunca durante el trabajo.

## 3. Skins y voces

Fractos ya empareja cada tema con un material (`ios-fractos`: `docs/DESIGN_SYSTEM.md`, «Materiales»). Esa tabla decide la voz de los skins que la suite comparte con Fractos.

| Skin de la suite | Material en Fractos | Tema y voz | Estado |
| --- | --- | --- | --- |
| Cristal (`glass`), claro / oscuro | `glass` | `light` / `dark` | Definido por Fractos |
| Macintosh (`classicMac`) | `classicMac` | `pixel` | Definido por Fractos |
| Windows 9x (`win9x`) | `win9x` | `win99` | Definido por Fractos |
| Terminal (`terminal`) | `terminal` | `matrix` | Definido por Fractos |
| Gótico (`gothic`) | `gothic` | `sangre` | Definido por Fractos |
| Cromo (`y2k`) | `chrome` | `y2k` | Definido; el material se llama distinto en cada lado |
| — | `neon`, `parchment`, `ledger` | `cyber`, `nora94`, `bitcoin` | Sólo en Fractos |
| Pixel (`pixel`), Grano (`dither`), Mínimo (`minimal`) | No existen | Por decidir | Propuesta: `pixel` para Pixel; `light`/`dark` más bajo para Mínimo; Grano por decidir escuchando |
| Originales por definir (nove «Puerto», kyu washi, neuf) | No existen | Por decidir o voz nueva | Una voz nueva se diseña en la web y entra a la receta |

- **Debe:** la voz la da el skin. No hay un selector de voz aparte.
- **Debe:** si el usuario cambia de skin, el cambio suena `shift` en la voz nueva.
- **Debe:** la voz es la del skin como se ve en ese momento: si la ventana pasa de clara a oscura con el sistema, el siguiente sonido ya es el oscuro. Un skin propio de una app dice qué voz toma; sin voz, la app calla con él y Ajustes lo dice.
- La diferencia de nombres (`y2k` ↔ `chrome`, y los tres skins de la suite que Fractos no tiene) debe resolverse en el [tema §5](nu9ve-theme-v1.md#5-catálogo-de-skins) (auditoría C8 (documento retirado)).

## 4. Cómo llegan los sonidos a cada app

| Camino | Qué es | A favor | En contra |
| --- | --- | --- | --- |
| **Motor Swift** | `Nu9veSound` y su reproductor, en el core | Ya existe y está calibrado; expresión completa | Sólo Apple |
| **A. Paquete de archivos** | El motor nativo exporta cada voz, gesto, variante y dirección a archivos; la app los reproduce | Sin DSP nuevo; cualquier lenguaje reproduce un archivo; se puede escuchar y auditar | Pierde lo que Fractos llama «lo que un archivo fijo no podría»: dirección continua, duración atada a la animación, fuerza por presión y variantes sin fin |
| **B. Puerto a Rust (`nu9ve-sound`)** | El motor en un crate para Windows, Linux y Tauri | Ya existe ([`nu9ve-sound`](../rust/nu9ve-sound/)): expresión completa en todo sistema; una implementación para todo lo que no es Apple | Tercera implementación de la receta (web, Swift, Rust). Falta un reproductor que lo use en vivo |
| C. Cada app porta lo suyo | — | — | Rechazado |

**Recomendación por plataforma:**

- **Mac (nüün, SoundShop, nove, neuf, kyu):** el motor Swift de `Nu9veSound`, en el core (2026-12-08). Sólo depende de Apple (`Accelerate`, `AVFoundation`, `Synchronization`, `os`).
- **Windows, primera adopción (nüün):** camino **A**. Sirve para resolver lo que no es DSP: señales en los controles, Ajustes, reglas de silencio, latencia y reproducción. Lo que el reproductor sí conserva con archivos: el lugar (paneo al reproducir), los límites de redisparo, el máximo de voces y la fatiga.
- **Después:** camino **B** en vivo, cuando la dirección y la duración importen. El motor ya está en Rust y pasa la referencia con las tolerancias del puerto de Swift; hoy lo usa el exportador del camino A.

Para el camino A:

- **Qué se exporta:** por voz y gesto, 3 variantes; para `tab` y `nav`, además las direcciones −1 y +1; para `expand` y `collapse`, la duración por defecto. Estéreo a 48 kHz.
- **Con qué:** `nu9ve-sound-export` ([guía](../rust/nu9ve-sound/README.md#exportador)), en Windows, macOS o Linux: `cargo run --release -p nu9ve-sound --bin nu9ve-sound-export -- <carpeta> --voices … --gestures … --commit <core>`. Los nombres son los que busca `SoundRecipe.PackPath`: `<voz>/<gesto>-<n>.wav`, con `n` desde 0, y `tab-1-<n>.wav` y `tab+1-<n>.wav` para las direcciones. Una app que busca `tab*.wav` mezclaría las direcciones: que arme el nombre entero.
- **De qué motor sale.** El usuario quiere que toda la suite use los mismos sonidos, y el motor real y más probado es el de la web. El exportador usa el puerto en Rust, que está dentro de las mismas tolerancias que el de Swift. Los otros dos orígenes posibles:
  - **La web** (canónico): `ios-fractos`: `scripts/generate-sound-reference.ts --wav` ya renderiza cada celda con el motor de la web en Chrome, pero **antes de normalizar** y con dos rarezas de Chrome que el puerto nativo evita. Para servir de paquete, cada archivo se lleva después a su objetivo de sonoridad (`FRACTOS_LEVEL_TARGETS`) midiéndolo, sin depender de ninguna de las dos tablas de niveles.
  - **El puerto de Swift:** `FractosSoundEngine.render` ya entrega el sonido calibrado y sin rarezas. Es el mismo sonido dentro de las tolerancias de sus pruebas, no bit a bit.
- **Manifiesto:** versión de receta, commit del motor de origen, y por archivo la sonoridad y el pico medidos más su hash.
- También lo usan las apps de Mac para los **avisos del sistema**: una notificación suena con la app cerrada y necesita un archivo ([avisos §7](nu9ve-notifications-v1.md#7-sonido)).
- **Tamaño:** una app incluye sólo las voces de sus skins y los gestos que usa. Si pesa, se comprime sin pérdida.
- **Dónde vive:** copia fijada en cada app, con su origen y sus hashes, como hace Fractos con `Contracts/`.

## 5. Reproducción por plataforma

| Plataforma | Cómo | Evitar |
| --- | --- | --- |
| macOS | `SoundPlayer` de `Nu9veSound`: mezclador propio de 24 voces sobre `AVAudioEngine`, con la siguiente toma de cada gesto ya renderizada | Crear un nodo por evento |
| Windows (WinUI) | API de baja latencia con búferes precargados (XAudio2 o un grafo de audio en mínima latencia) | `MediaPlayer` por evento: arranca tarde y se nota |
| Tauri (curado) | Desde el lado Rust, en un flujo aparte hacia la salida **predeterminada del sistema** | La salida de mezcla o de cue, y Web Audio como motor (invariante 3 de curado). Decidir con su mantenedor |
| Linux | PipeWire o libcanberra con rol de **evento** | Abrir el dispositivo ALSA directamente |

- **Debe:** lo que suena justo después de un clic ya está listo. Fractos precarga `hover`, `select`, `tab`, `nav`, `toggleOn`, `toggleOff`, `popupOpen` y `popupClose`.
- **Debe:** los límites del reproductor son los de la fuente (redisparo, voces por gesto, fatiga), no inventados por app.
- **Debe:** sin audio abierto en reposo. Si mantenerlo abierto es la única forma de cumplir la latencia, se mide y se anota.
- **Conviene:** latencia percibida menor a ~30 ms para `select` y `hover`. Si no se alcanza, es mejor no sonar.

## 6. Cuándo calla

- **Debe** callar con la app en segundo plano, salvo `success` o `error` de un trabajo largo que termina.
- **Al reproducir y al grabar sigue sonando, y callar lo decide la persona** (decisión del usuario, 2026-12-16). La interfaz, los resultados y la háptica suenan mientras la app reproduce o graba audio propio, o muestra video a pantalla completa, y mientras otra app graba. **Debe:** Ajustes ofrece callarlos, **apagado por omisión**: «Al reproducir o grabar» para lo propio y «Mientras se graba» para la señal de grabación (abajo). Una app no calla por su cuenta lo que la persona no eligió callar.
- **Debe** respetar al sistema: «Reproducir efectos de sonido de la interfaz» en macOS; el esquema de sonidos y el silencio del sistema en Windows; «No molestar» y modos de concentración. Si el sistema los tiene apagados, Ajustes lo explica.
- **Conviene** bajar o apagar `hover` con un lector de pantalla activo: VoiceOver y Narrador ya tienen sus sonidos.
- **Al reproducir o grabar, lo propio:** con la opción encendida callan la interfaz, los resultados y la háptica mientras la app reproduce o graba audio propio o muestra video a pantalla completa; el sonido de un aviso del sistema sigue. En Mac, la app lo sabe con `PlaybackRegistry` (`NuMacShell`).
- **Mientras se graba, lo decide la persona** (decisión del usuario, 2026-12-08): a veces quiere que se oiga lo que muestra, y a veces callar todo, avisos incluidos. **Debe:** Ajustes ofrece «Mientras se graba» con tres valores: **seguir sonando** (por omisión), **callar la interfaz** (siguen los resultados de un trabajo y los avisos) y **callar todo** (la interfaz, los resultados y el sonido de los avisos del sistema). Se lee de la [señal de grabación](nu9ve-recording-v1.md): **debe** tomar su `quiet`, que empieza ya en la cuenta atrás, y así vale para cualquier app de la suite que grabe, no sólo la propia.
- Esta sección es sobre los sonidos de **interfaz**. El sonido del programa (un sampler, los pads, la mezcla que va a una grabación o a una llamada, como el de Stalker) es contenido: no calla con estas reglas ni con la señal de grabación.
- El orden de las reglas, en `SoundDecision` y en `decide` de [`sound-examples.py`](../scripts/sound-examples.py): apagado; grabación según la política; y sólo para la interfaz y los resultados (el sonido de un aviso del sistema no los consulta), los efectos de interfaz del sistema apagados, la reproducción propia si la persona eligió callarla, el segundo plano (salvo `success` o `error` de un trabajo largo) y, con lector de pantalla, sin `hover`. Lo que pasa suena a `volumen × canal × nivel de la señal`; si da 0, calla.

## 7. Valor por defecto, ajustes y formato

**Decisión del usuario (2026-11-10): encendido por defecto, con una opción clara para silenciar.** Vale para toda la suite y reemplaza el «apagado por defecto» que tenía el tema §12. La app de Mac de Fractos ya se comporta así.

Encendido por defecto obliga a que silenciar sea inmediato y a que el sonido nunca estorbe:

- **Debe:** un control de **Silenciar** a un paso, sin entrar a Ajustes: en el menú de la app en Mac, en el menú de la barra o de la bandeja en Windows, y con un atajo del catálogo. Dice su estado («Sonidos: silenciados»).
- **Debe:** la primera vez que la app suena, una línea discreta y descartable: «Los sonidos de la interfaz están encendidos · Silenciar · Ajustes». Una sola vez por instalación. Su «Silenciar» apaga y nunca enciende, aunque la persona ya haya silenciado desde el menú.
- **Debe:** silenciar es durable, sobrevive a reinstalar y también calla el sonido de tema de los avisos del sistema ([avisos §7](nu9ve-notifications-v1.md#7-sonido)).
- **Debe:** las reglas de [§6](#6-cuándo-calla) pesan más que el valor por defecto: con el sistema en silencio, con sus efectos de sonido apagados, o al reproducir o grabar si la persona eligió callar, la app calla aunque esté «encendida».
- **Debe:** el volumen por defecto es moderado y lo frecuente es lo más bajo, como ya fija la receta (`hover` a −37 dB de sonoridad).
- El Setup con identidad sigue la misma regla: puede sonar desde que abre, moderado y con su botón de silencio siempre a la vista ([windows-app-v1 §9](windows-app-v1.md#instalador-con-identidad)).

Ajustes → Apariencia, después de Tipografía:

| Opción | Valores | Por defecto |
| --- | --- | --- |
| Sonidos de interfaz | Encendido / Silenciado | Encendido |
| Volumen general | 0–100 % | 60 % |
| Mezcla | Un volumen por canal bajo el general: Interfaz, Resultados (`alerts`), Avisos (`notifications`) y los que la app sume (por ejemplo Música) | 100 % cada uno |
| Al reproducir o grabar | Seguir sonando / Callar (la interfaz, los resultados y la háptica, mientras la app reproduce o graba) | Seguir sonando |
| Mientras se graba | Seguir sonando / Callar la interfaz / Callar todo (la señal de grabación, de cualquier app) | Seguir sonando |
| Háptica | Encendido / Apagado; sólo si el equipo la tiene | Encendido |

- **Mezcla** (decisión del usuario, 2026-12-08): hay sonidos de distinta clase, así que hay un volumen general y uno por canal. Cada señal del §2 tiene su canal (`interface` o `alerts`); el sonido de un aviso del sistema es `notifications`. Un canal propio de la app se nombra en minúsculas, cifras y `_`, hasta 32.

Se añade al formato del [tema §4](nu9ve-theme-v1.md#4-lo-que-el-usuario-configura), validado campo por campo:

```json
{
  "sound": {
    "enabled": true, "volume": 0.6, "haptics": true,
    "mix": { "interface": 1, "alerts": 1, "notifications": 1 },
    "while_recording": "keep_playing", "quiet_while_playing": false
  }
}
```

- **Debe:** `sound` es una clave del registro de Apariencia, y restablecer la apariencia no la toca: los sonidos son otra decisión. Al escribirlo se conservan los campos de `sound` que esta versión no conoce. Una app que todavía no guarda un registro de Apariencia puede guardar el mismo objeto solo, bajo una clave suya.
- Lo que falta o está mal toma su valor por defecto; los volúmenes se recortan a 0…1; una clave de `mix` que no es un nombre de canal se descarta; `while_recording` es `keep_playing`, `quiet_interface` o `quiet_all`; `quiet_while_playing` es un booleano. Un registro guardado antes de la versión 1.1 sin `while_recording` lee ahora `keep_playing`. Los casos, en [`sound-examples-v1.json`](../data/sound-examples-v1.json).

- **Claves que ya existen:** `Nu9ve.Core` (`ThemePreferences.cs`, nüün Windows) guarda `app.interfaceSounds` sin que nada suene; Fractos Mac guarda `fractos.sound.enabled.v1` y `fractos.haptics.enabled.v1` en `UserDefaults` y no tiene volumen. Al adoptar el contrato, cada app migra su clave leyéndola una vez.
- La preferencia sobrevive a reinstalar, como el resto del tema.

## 8. Háptica

Fractos responde con sonido y tacto a la vez, para que se lean como un solo evento físico (`HapticPlayer` y `PressureMonitor` en `NuMacShell`, que no depende de Fractos).

- **Debe:** lo frecuente es lo más leve. Un tick al pasar por un control o dar un paso; un notch al pulsar un botón; dos toques para interruptor y pestaña con dirección; un golpe sólo para resultados y llegadas; nada para el foco y para cerrar un menú.
- **Debe:** sólo donde el equipo la reproduce (trackpad Force Touch en Mac) y con su propio interruptor.
- **Debe:** calla cuando calla el sonido por [§6](#6-cuándo-calla): al reproducir o grabar, sólo si la persona eligió callar. `HapticPlayer()` pregunta en cada toque a `PlaybackRegistry.shared.keepsInterfaceQuiet`; la app pone en `PlaybackRegistry.shared.quietWhilePlaying` la opción de sus ajustes.
- En Windows y Linux no hay equivalente general; no se simula.

## 9. Implementación compartida

Los **datos** (receta, referencia, paquete) se comparten desde el primer día; lo que se replica es el reproductor de cada plataforma.

| Pieza | Dueño | Dónde |
| --- | --- | --- |
| Receta y eventos | Fractos, web | `nu9ve.xyz`: `packages/lib/src/audio/engine`, `packages/lib/src/audio/index.ts` |
| Motor y reproductor Swift | El core | `Nu9veSound` (`SoundEngine`, `SoundPlayer`), copiado de `FractosSoundV2` |
| Señales de componente, ajustes y reglas de silencio | El core | `Nu9veSound` (`SoundCue`, `SoundSettings`, `SoundDecision`, `InterfaceSounds`); la referencia es [`sound-examples.py`](../scripts/sound-examples.py) |
| Unión con la app de Mac: arranque, ajustes en el registro, momento, señal de grabación, reproducción propia, primer aviso y filas de Ajustes | El core | `Nu9veSoundUI` (`AppSounds`, `SoundSource`, `SoundNoticeLine`, `SoundSettingsRows`, `SoundRecordingPicker`) |
| Puente de los controles a `SoundCue` y al tacto | Cada app | Fractos: `FractosCue.swift` y `SoundCues.swift` |
| Háptica | Fractos | `NuMacShell` `HapticPlayer.swift` |
| Referencia medida y calibración | Fractos mide la web; el core la guarda y calibra | `ios-fractos` `scripts/generate-sound-reference.ts`; aquí [`sound/web-reference-v3.json`](../data/sound/web-reference-v3.json) y `SoundEngineTests` |
| Exportador del paquete | El core | `nu9ve-sound-export`, en [`rust/nu9ve-sound`](../rust/nu9ve-sound/) |
| Tablas de §2 y §3 | Este contrato | Aquí |
| Reproductor C# | Primera app de Windows que lo adopte | `Nu9ve.WinUI` |
| Motor en Rust | El core | [`nu9ve-sound`](../rust/nu9ve-sound/): puerto de `SoundEngine`, sin reproductor. Pasa las 520 celdas de la referencia; nadie lo ha escuchado todavía |

## 10. Validación

- **Debe**, automático:
  - la app declara su versión de receta, y un paquete nombra el commit y los hashes de donde salió;
  - cada archivo de un paquete cae en el objetivo de sonoridad y bajo el pico máximo de su gesto;
  - la tabla de §2 no deja una señal de la app sin decidir (o la marca «sin sonido» a propósito);
  - los límites del reproductor y las reglas de silencio de §6 tienen prueba: las señales, voces, ajustes y decisiones de [`sound-examples-v1.json`](../data/sound-examples-v1.json), sin abrir el audio.
- **Debe**, para un puerto del motor: las celdas de la referencia con sus tolerancias, como `SoundEngineTests`.
- **Debe**, manual y registrado como tal: escuchar cada skin con bocinas y con audífonos; latencia percibida; que siga sonando al reproducir y al grabar con la opción apagada y que calle con ella encendida; comportamiento con el sistema en silencio. Fractos lo dice así: las medidas cuidan la jerarquía; el carácter lo decide el oído.

## Cambios

Regla nueva o más estricta: añadirla aquí, actualizar la tabla y avisar en cada app afectada. Cambiar una voz de §3 la cambia en todas las apps que tienen ese skin. Un cambio de receta en la web sube `FRACTOS_SOUND_RECIPE_VERSION` y obliga a regenerar todo paquete.

- **2026-12-21, versión 1.2 (menor):** restablecer la apariencia no toca los sonidos y se conservan los campos de `sound` que no se conocen (§7); la voz sigue a la ventana en cada sonido (§3); el «Silenciar» del primer aviso sólo apaga (§7). En el core, `Nu9veSoundUI` (§9). El formato no cambia.
- **2026-12-16, versión 1.1 (menor, cambia el comportamiento por omisión):** la interfaz y la háptica suenan también al reproducir y al grabar (§0, §6 y §8). Callarlas es una opción de Ajustes, apagada por omisión: `quiet_while_playing` (nueva) y `while_recording`, que pasa a `keep_playing` por omisión (§7). Un registro que no traía `while_recording` cambia de comportamiento; uno que lo traía, no. En el core: `SoundSettings.quietWhilePlaying`, `PlaybackRegistry.quietWhilePlaying` y `keepsInterfaceQuiet`.
- **2026-12-15:** la señal `windowOpen` (§2): la app abre una ventana propia, como Acerca de o Ajustes, y suena `open`. Una ventana que se abre sola, sin un gesto de la persona, no suena.
