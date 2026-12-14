# Controladores: perfil físico v2 y mapa v1

Estado: **vigente** desde el 2026-12-04, con versiones menores del 2026-12-07 (`range`, y `argument` como texto u objeto) y del 2026-12-11 (clases, papeles y mapeo por omisión, §7). Cambia sólo por versión. Dice cómo se describe un controlador físico (qué manda cada control y cómo se encienden sus luces) y cómo una app guarda qué hace cada control. Nace de M0 de Stalker: el Launchpad Pro con sus LEDs, probado en el aparato ([diseño](https://github.com/nu9ve/stalker/blob/main/docs/2026-11-27-diseno-m0-midi-y-e1-escena.md#2-m0-midi)). La forma del mapa es la del preset de curado, con la acción como id de catálogo. Lo implementan [`Nu9veMIDI`](../swift/README.md#nu9vemidi) en Swift y, desde el 2026-11-27, [`nu9ve-midi`](../rust/nu9ve-midi/README.md#perfil-físico-v2-y-luces) en Rust, con los mismos casos ([`data/midi/controller-vectors-v1.json`](../data/midi/controller-vectors-v1.json)).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Perfil» es el archivo de un modelo de aparato en [`data/midi/`](../data/midi/). «Mapa» es lo que guarda una app: control → acción. «Catálogo» es el de [interacción §1](nu9ve-interaction-v1.md#1-un-solo-catálogo).

## 0. Para qué y para qué no

- **Para** que un aparato se describa una vez y lo use cualquier app: direcciones, modos, luces y la cara del aparato para dibujarlo.
- **Para** que el mapa de una app tenga la misma forma en todas, y el configurador común (C4) y la vista de conjunto de nüün lo lean sin saber de qué app es.
- **No** dice qué hace una acción: eso es de cada app y su catálogo.
- **No** dice cómo se reparte un aparato entre varias apps, ni quién lo abre. Eso es [`nu9ve-surface-v1`](nu9ve-surface-v1.md). Este contrato es lo que se guarda y lo que se pinta.

## 1. Perfil físico v2

El v2 es el [v1 del crate](../rust/nu9ve-midi/README.md#perfil-físico-v1) con tres cosas más. Todo lo del v1 sigue igual: `id`, `name`, `vendor`, `ports` (alias del puerto), `evidence`, `notes` y los controles con `id`, `label`, `kind` (`note`, `cc`, `pitchBend`), `channel` desde 1, `number` y `lsb` en decimal o hex, `mode`, `deadband`, `verified`, `identified` y `mirrorOf`.

| Campo | Dónde | Qué es |
| --- | --- | --- |
| `schemaVersion` | Perfil | `2`. Un perfil v1 **no debe** traer `feedback` |
| `layout` | Perfil | `[columnas, filas]` de la cara del aparato, para dibujarlo |
| `grid` | Control | `[columna, fila]` desde arriba a la izquierda (la fila 0 es la de arriba). Sin `grid`, el control no se dibuja en la cara |
| `lit` | Control | `false`: no tiene luz; `true`: sí. Sin él, manda `feedback.allControls` |
| `feedback` | Perfil | Cómo se encienden las luces (abajo). Sin él, el aparato no tiene salida |
| `pageControl` | Perfil | Id del control principal que la suite reserva para cambiar de página en este modelo ([`nu9ve-surface-v1` §5](nu9ve-surface-v1.md#5-páginas-zonas-y-modos)); `suite.json` lo reemplaza o lo quita. Versión menor del 2026-11-27 |
| `class` | Perfil, v1 y v2 | La clase del aparato (§7.1): `grid`, `dj`, `keys`, `mixer` o `generic`. Sin ella, se deduce. Versión menor del 2026-12-11 |
| `role` | Control, v1 y v2 | Para qué es el control, con las palabras de su clase (§7.2): `pad-1-1`, `deck-1-volume`, `fader-3`. Único en el perfil; nunca en una copia. Versión menor del 2026-12-11 |

`feedback`:

| Campo | Debe | Qué es |
| --- | --- | --- |
| `kind` | Sí | `palette`: el valor del mensaje es un color de la paleta (Launchpad, APC). `onOff`: un solo color, encendido o apagado (controladores de DJ) |
| `allControls` | Sí | Todos los controles tienen luz salvo los `"lit": false`; si es `false`, sólo los `"lit": true` |
| `init` | No | Mensajes en hex que se mandan al conectar, por ejemplo el modo que las direcciones suponen (el modo programmer del Launchpad, `F0 00 20 29 02 10 2C 03 F7`) |
| `palette` | Con `palette` | Color → valor (0–0x7F). Los nombres son `red`, `orange`, `yellow`, `green`, `cyan`, `blue`, `purple`, `pink` y `white`, cada uno con su `<color>.dim` opcional |
| `on` | No | El valor encendido de un `onOff`; por omisión 0x7F |
| `flash`, `pulse` | No | Plantillas en hex con `{number}` y `{value}` que el aparato anima solo (Launchpad: SysEx `23` y `28`) |
| `rgb` | No | Cómo toma una luz quieta un color exacto: `message`, plantilla en hex con `{number}`, `{r}`, `{g}` y `{b}`, y `max`, el valor más alto de cada canal (1–0x7F). Launchpad Pro: `F0 00 20 29 02 10 0B {number} {r} {g} {b} F7` con `max` 63. Versión menor del 2026-11-29 |
| `rgbBatch`, `paletteBatch` | No | Varias luces quietas en un solo mensaje: `prefix` y `suffix` en hex, `item` (una plantilla por luz: `{number} {r} {g} {b}` con los canales de `rgb`, o `{number} {value}`) y `max`, cuántas caben en uno. Launchpad Pro: `F0 00 20 29 02 10 0B` … `F7` con 78 y `F0 00 20 29 02 10 0A` … `F7` con 97 (manual). Versión menor del 2026-11-29 |
| `mode` | No | Cómo se sabe que el aparato sigue en el modo que las direcciones suponen ([surface §4.2](nu9ve-surface-v1.md#42-el-aparato-que-se-va-vuelve-o-cambia-de-modo)): `status`, una lista de `{message, expect}` con lo que el aparato dice de su modo (plantilla en hex con `{value}`) y el valor esperado; y `query`, mensajes en hex que lo preguntan. Con `mode`, una nota o un CC que no es de ningún control dice que el aparato salió del modo. Versión menor del 2026-11-29 |
| `evidence` | No | Qué se vio en el aparato y qué viene del manual |

- **Debe:** una luz quieta es el mismo mensaje que el control manda, con el valor del color: Note On (`0x90 | canal`) o CC (`0xB0 | canal`) en su dirección.
- **Debe:** un color sin su `.dim` usa el brillante; uno que falta en la paleta usa `white`, y si tampoco está, 0x7F.
- **Debe:** una luz quieta con un color exacto (§2) y un perfil con `rgb` se dibuja **sólo** con ese mensaje: cada canal pasa de 0–255 a 0–`max` redondeando hacia arriba, y a una cuarta parte si es tenue, sin que un canal encendido llegue a 0. Sin `rgb` en el perfil, o con movimiento, se dibuja el color de la paleta, como siempre.
- **Conviene:** un dueño que manda muchas luces a la vez (un cuadro de un efecto, todo apagado al conectar) junta las quietas con `rgbBatch` (las de color exacto) y `paletteBatch` (las de paleta y las apagadas), de a `max` por mensaje. Una sola luz va con su mensaje de siempre. Las que se mueven, nunca juntas. El agente lo hace desde 0.5.0; `Nu9veMIDI` no junta.
- **Debe:** con `flash` o `pulse`, se manda la luz quieta y después la plantilla. Sin plantilla, la app parpadea por software, **sólo** mientras algo parpadea.
- **Debe al conectar:** `init`, después **todas** las luces apagadas (el aparato puede mostrar restos de otra app) y luego el estado. Desde ahí, sólo lo que cambia. Al soltar el aparato, se apaga lo que se encendió.
- **Debe:** los controles que son copia (`mirrorOf`) no tienen luz propia.
- **Conviene:** `grid` dentro de `layout`, y `evidence` que diga qué se comprobó en el aparato y qué viene del manual.

Primer perfil v2: [`novation-launchpad-pro-v2.json`](../data/midi/novation-launchpad-pro-v2.json), el Launchpad Pro original en modo programmer: 96 controles, colores, parpadeo y pulso vistos en el aparato el 2026-11-27. Su `pageControl` es «Session» (`top-5`).

**Launchpad Pro y su manual** (*Programmer's Reference Guide* 1.01 de Novation, leído el 2026-11-29):
- **Del manual:** `0Ah` (LED y color de paleta, hasta 97 por mensaje) y `0Bh` (LED y RGB de 0 a 3Fh, hasta 78) usan el número de Programmer para cada LED, en cualquier modo; también hay `0Ch` (columna), `0Dh` (fila), `0Eh` (todo) y `0Fh` (rejilla RGB). `2Ch` elige el modo de la rejilla (03h es Programmer) y `21h` elige Ableton (00h) o Standalone (01h). El aparato **devuelve** `2Dh <modo>` y `2Fh <modo de la rejilla>`.
- **Lo que el manual no dice y falta ver en el aparato:** cómo se piden `2Dh` y `2Fh` (el perfil manda `F0 00 20 29 02 10 2D F7` y `… 2F F7`, como otros Launchpad), si el aparato los manda solo al cambiar de modo desde Setup, y si conserva las luces al volver a Programmer (el agente redibuja igual). Tampoco se vieron todavía `0Ah` ni `0Bh` en el aparato. El DDJ-SB sigue en v1, sin luces, hasta comprobar su salida; cuando entre, será `onOff`.

## 2. Luces que pide una app

Una app no escribe bytes: pide una luz por su sentido y el perfil la dibuja.

| Parte | Valores |
| --- | --- |
| Color | Uno de los nueve de la §1, o ninguno (apagada) |
| Color exacto | Opcional: `#rrggbb`, sólo con un color. Lo dibuja el perfil que tiene `rgb` (§1); los demás dibujan el color, que la app elige como el más cercano de los nueve. Versión menor del 2026-11-29, pedida por Stalker para el color de un *look* |
| Tenue | Sí o no |
| Movimiento | `solid`, `flash` o `pulse` |

Las luces siguen el estado de cada acción (`off`, `available`, `active`, `warning`, [`nu9ve-surface-v1` §3](nu9ve-surface-v1.md#3-estados-y-luces)). Por convención: `off` apagada, `available` tenue, `active` brillante y `warning` naranja parpadeando. Una app puede elegir otro color por acción, y un mapeo puede cambiarlo (`color`, §3). El `color` de un mapeo reemplaza también el color exacto.

## 3. Mapa

```json
{
  "schemaVersion": 1,
  "enabled": true,
  "devices": [
    {
      "match": "Launchpad Pro",
      "profile": "novation-launchpad-pro",
      "mappings": [
        {"control": "left-8", "action": "recording.toggle"},
        {"control": "right-1", "action": "preset.select", "argument": "6f1c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f"},
        {"key": {"kind": "note", "channel": 1, "number": "0x30"}, "action": "preset.next", "color": "cyan"}
      ]
    }
  ]
}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `schemaVersion` | Sí | `1`. Otro valor no se lee |
| `enabled` | Sí | Interruptor general. Apagado, la app no abre el sistema MIDI |
| `devices[].match` | Sí | Subcadena del nombre del puerto, sin distinguir mayúsculas, como los alias del perfil. Con un `profile` conocido, el puerto también tiene que ser uno de los `ports` del perfil: `Launchpad Pro` está en «Launchpad Pro Live Port», que el perfil no lista |
| `devices[].profile` | Sí | Id del perfil, o `null` para un aparato sin perfil |
| `mappings[].control` | Uno de los dos | Id del control en el perfil. De una copia (`mirrorOf`) se guarda el principal |
| `mappings[].key` | Uno de los dos | Dirección cruda: `kind`, `channel` desde 1 y `number` en decimal o hex. Para un aparato sin perfil, o un control que el perfil no tiene |
| `mappings[].action` | Sí | Id del catálogo de la app |
| `mappings[].argument` | No | La entrada de la acción: un texto (el UUID de un preset, el id de una escena) o un objeto con la entrada del comando tal como la describe su `input_schema` ([comandos §1](nu9ve-commands-v1.md)), por ejemplo `{"deck": "a"}`. Una acción continua deja fuera su valor: lo pone el control (§4). La página de surface enruta los de texto, y los objetos sólo a una app que dijo `object_arguments` ([surface §4](nu9ve-surface-v1.md#4-mensajes), agente 0.6.1); para las demás, un mapeo con objeto es para el lector de la app, y la página lo conserva sin enrutarlo |
| `mappings[].color` | No | Color de su luz, en lugar del de la acción |
| `mappings[].range` | No | Sólo acciones continuas: `[mín, máx]`, dos números con `mín` < `máx`. El valor de 0 a 1 de la §4 se lleva a ese tramo antes de mandarlo (un fader de tempo de ±10 % es `[0.9, 1.1]`). Sin `range`, la acción recibe de 0 a 1 |
| `classes` | No | Mapas por clase de aparato, debajo de `devices` (§7.3). Versión menor del 2026-12-11 |
| `mappings[].curve` | No | Sólo acciones continuas: `linear` o `log`. Reservado; todavía nadie lo escribe |

- **Debe:** la acción `surface.none` deja el control sin nada y tapa lo que le darían las capas de §7.3. No se manda ni se pinta.
- **Debe:** un control (o una dirección) tiene **una sola** acción. Asignarle otra quita la anterior y la app dice cuál quitó. Una acción puede tener varios controles.
- **Debe:** un mapeo con una acción o un control que no se conocen **se conserva** y se muestra «no disponible» ([controles §9](nu9ve-controls-v1.md#9-estados)). Nunca se borra solo.
- **Debe:** si un archivo editado a mano repite un control, gana el primero y la app lo dice.
- **Debe:** se escribe con las reglas de [`nu9ve-fs-v1`](nu9ve-fs-v1.md) (temporal hermano y rename) en modo `Plain`, sin vaciar la caché del disco, dentro de la carpeta de la app (en QA, la de su raíz de QA).
- **Conviene:** «volver a fábrica», con el mapa de fábrica de la app.
- Hoy cada app guarda un mapa (Stalker: `~/Library/Application Support/Stalker/controllers.json`). Guardarlo por aparato, app, modo y perfil de la persona es [`nu9ve-surface-v1` §6](nu9ve-surface-v1.md#6-mapas-por-aparato-app-modo-y-perfil).

## 4. Lectura en vivo

- **Debe:** una acción de disparo ocurre al **bajar** el control (Note On con velocidad > 0, o CC > 0). Soltarlo no hace nada. Cualquier velocidad cuenta: un pad del Launchpad tocado suave manda 1.
- **Debe:** una acción continua recibe un valor de 0 a 1 ya normalizado y filtrado por la banda muerta. La banda muerta del mapeo gana a la del perfil, y la del perfil al valor por omisión (0,002 en 14 bits, 0 en 7).
- **Debe:** un control relativo (jog, browse) suma `delta × paso`. Un botón asignado a una acción continua la alterna entre 0 y 1.
- **Debe:** en un CC de 14 bits se guarda el último MSB por control y se combina al llegar el LSB. Un LSB sin MSB se ignora.
- **Debe:** se ignoran la presión de canal, el reloj y lo que no es voz de canal.
- **Debe:** nada corre en reposo. Sin mapa encendido, no se abre el sistema MIDI. Sin aparato, sólo se esperan las notificaciones del sistema. Los temporizadores existen sólo mientras se aprende o algo parpadea por software.

## 5. Ejemplos

- [`data/midi/novation-launchpad-pro-v2.json`](../data/midi/novation-launchpad-pro-v2.json): perfil v2.
- [`data/midi/pioneer-ddj-sb-v1.json`](../data/midi/pioneer-ddj-sb-v1.json): perfil v1.
- [`korg-nanokontrol2-v1.json`](../data/midi/korg-nanokontrol2-v1.json), [`akai-apc-mini-v1.json`](../data/midi/akai-apc-mini-v1.json) y [`akai-mpk-mini-mk3-v1.json`](../data/midi/akai-mpk-mini-mk3-v1.json): uno por clase (§7.6), del manual.
- [`data/midi/controller-map-example-v1.json`](../data/midi/controller-map-example-v1.json): un mapa con un aparato con perfil v2, otro con v1 y una dirección cruda, y uno sin perfil.

- [`data/midi/controller-vectors-v1.json`](../data/midi/controller-vectors-v1.json): luces pedidas, el tablero de luces y la lectura en vivo, con los bytes y los gestos esperados.
- [`data/midi/class-vectors-v1.json`](../data/midi/class-vectors-v1.json): clases, descubrimiento y las capas de §7 resueltas. Los escribe `nu9ve-midi` (`NU9VE_WRITE_CLASS_VECTORS=1 cargo test -p nu9ve-midi --test class_vectors`) y los pasa `Nu9veMIDI`.
- [`data/midi/effect-vectors-v1.json`](../data/midi/effect-vectors-v1.json): los efectos de [surface §4.1](nu9ve-surface-v1.md#41-efectos) y cómo un punto se vuelve una luz de este perfil. Los escribe [`scripts/effect-vectors.py`](../scripts/effect-vectors.py); `cargo test -p nu9ve-midi` los pasa.

`swift test --filter Nu9veMIDITests` valida los perfiles, comprueba que los embebidos son los mismos bytes que `data/midi/`, lee el mapa de ejemplo contra los perfiles y pasa los casos comunes; `cargo test -p nu9ve-midi` pasa los mismos casos.

## 6. Decisiones abiertas

1. ~~**El perfil v2 en Rust.**~~ Hecho el 2026-11-27 (C3a): `nu9ve-midi` lee el v2 y pinta con `LightBoard`, con los mismos casos que `Nu9veMIDI`.
2. **El DDJ-SB con luces.** Mixxx lo pinta con Note On `0x7F`/`0x00` en la misma dirección. Entra como `onOff` cuando se vea en el aparato.
3. ~~**`range`**~~ fijado en la versión menor del 2026-12-07, con su primer uso (el tempo de un controlador de DJ). **`curve`** se fija cuando alguien la necesite. Ni `nu9ve-midi` ni `Nu9veMIDI` leen todavía `range`: lo aplica la app.
4. ~~**Un aparato sin perfil en el agente.**~~ Decidido por el usuario el 2026-12-11: sí, con `generic` y nunca un puerto de software (§7.5).
5. **Teclas como notas** (§7.4): cuando una app toque notas, una clase de acción «nota» en el catálogo, que recibe la tecla y la fuerza, y adonde van las teclas por omisión. Decidido por el usuario el 2026-12-11; falta la primera app.

## 7. Clases, papeles y mapeo por omisión

Versión menor del 2026-12-11. Para que cualquier aparato sirva en cualquier app sin un mapa a mano: la app mapea por clase de aparato y el resto lo llena una lógica común; la persona adapta o aprende encima. Lo implementan `nu9ve-midi` (`resolve`, `Discovery`) y `Nu9veMIDI` (`MIDIResolution`, `MIDIDiscovery`), con los mismos casos.

### 7.1 Clases y cómo se sabe

| Clase | Qué es | Ejemplos |
| --- | --- | --- |
| `grid` | Rejilla de pads con botones alrededor | Launchpad, APC mini |
| `dj` | Controlador de DJ con mixer propio: decks, faders de canal, crossfader, jogs | DDJ-SB |
| `keys` | Teclado: notas y, a menudo, pitch bend, rueda, perillas y pads | MPK mini |
| `mixer` | Banco de faders, perillas y botones | nanoKONTROL2 |
| `generic` | Lo demás. En un mapa, además, «cualquier aparato» | — |

- **Debe:** la clase es la del perfil (`class`). Sin ella se deduce de sus controles principales e identificados, en este orden: un papel `deck-…` o `crossfader` es `dj`; 16 botones con `grid` son `grid`; pitch bend, o notas que cubren dos octavas en un canal, son `keys`; ocho continuos, o cuatro y no menos que botones, son `mixer`; si no, `generic`. Los perfiles del core dicen su clase y la deducción da la misma.
- **Un aparato sin perfil:** se arma uno con lo que manda (`Discovery`), en el orden en que se tocan sus controles: `note-<canal>-<número>`, `cc-<canal>-<número>` y `pitch-bend-<canal>`, en decimal y con el canal desde 1. Una nota es botón. Un CC es botón mientras sólo manda 0 y 127; relativo cuando repite un valor seguido cerca de 0 y 127 (complemento a dos) o cerca de 64 (`offset64`), y absoluto en otro caso. Su clase se deduce como arriba. No junta los CC de 14 bits.

### 7.2 Papeles

El papel dice para qué es un control con palabras que no dependen del modelo. Los números empiezan en 1; las filas, arriba.

| Clase | Papeles |
| --- | --- |
| `grid` | `pad-<fila>-<columna>`, `top-<n>`, `bottom-<n>`, `left-<n>`, `right-<n>`, `shift` |
| `dj` | `deck-<d>-play`, `-cue`, `-sync`, `-shift`, `-load`, `-headphone-cue`, `-vinyl`, `-key-lock`, `-volume`, `-tempo`, `-eq-high`, `-eq-mid`, `-eq-low`, `-filter`, `-jog`, `-jog-side`, `-jog-touch`, `-pad-<n>`, `-pad-mode-<modo>`; `crossfader`, `headphones-mix`, `browse`, `browse-press`, `fx-<u>-level`, `fx-<u>-button-<n>` |
| `keys` | `key-<nota>`, `pad-<n>`, `knob-<n>`, `pitch-bend`, `mod-wheel`, `sustain` |
| `mixer` | `fader-<n>`, `knob-<n>`, `solo-<n>`, `mute-<n>`, `arm-<n>`, `play`, `stop`, `record`, `rewind`, `forward`, `loop`, `previous`, `next`, `marker-set`, `marker-previous`, `marker-next` |

- **Debe:** un papel es un id válido (minúsculas, cifras y guiones), único en el perfil y nunca en una copia. Un lector acepta papeles que no están en la tabla.
- **Conviene:** un perfil nuevo usa los papeles de su clase, y los de otra clase cuando el aparato tiene esa sección (un teclado con faders usa `fader-<n>`).
- `shift` y los que terminan en `-shift` son modificadores: la lógica por omisión no les da acción.

### 7.3 Capas

Una app mapea en tres capas. Para cada control gana la primera que lo mapea:

1. **El aparato** (`devices[]`, §3): el mapa de fábrica de la app y lo que la persona edita o aprende.
2. **La clase** (`classes[]`): por papel, para cualquier aparato de esa clase. Si la app no tiene entrada para la clase del aparato, vale la de `generic`.
3. **Por omisión** (§7.4), si la entrada de la clase no dice `"auto": false`.

```json
{"schemaVersion": 1, "enabled": true,
 "devices": [{"match": "DDJ-SB", "profile": "pioneer-ddj-sb",
              "mappings": [{"control": "deck-1-cue", "action": "surface.none"}]}],
 "classes": [
   {"class": "dj", "mappings": [{"role": "deck-1-volume", "action": "track.fader"},
                                {"role": "crossfader", "action": "mix.crossfade"}]},
   {"class": "grid", "mappings": [{"role": "pad-8-1", "action": "rack.pad", "argument": "1"}], "auto": false},
   {"class": "generic"}]}
```

| Campo de `classes[]` | Debe | Qué es |
| --- | --- | --- |
| `class` | Sí | Una de §7.1 |
| `mappings[].role` | Sí | Un papel (§7.2). Un aparato sin ese papel no lo usa |
| `mappings[].action`, `argument`, `color` | Como en §3 | |
| `auto` | No | `false` apaga la lógica por omisión para esa clase. Por omisión, encendida |

- **Debe:** un mapa **sin** `classes` se lee como antes: sólo lo mapean sus `devices[]`.
- **Debe:** el perfil de un puerto es el de su entrada en `devices[]`; sin entrada, el primero conocido cuyos `ports` lo nombran; sin ninguno, el de `Discovery`. Un aparato descubierto se mapea por dirección (`key`), porque ningún lector conoce sus ids.
- **Debe:** una acción que una capa de arriba ya usa (con el mismo argumento) no la vuelve a dar la lógica por omisión. Las demás capas sí pueden repetirla: una acción puede tener varios controles.
- **Debe:** las zonas y los modos (surface §6) son de la entrada del aparato y se conservan.

### 7.4 La lógica por omisión

Recorre los controles del perfil que quedan libres, en su orden, y en `grid` los papeles `pad-…` primero. Se salta las copias, lo no identificado, los modificadores y el `pageControl`. Del catálogo de la app ([surface §4](nu9ve-surface-v1.md#4-mensajes)), en su orden, toma sólo lo que no empieza por `surface.`:

- **Absolutos** (faders, perillas, pitch bend) → las acciones `continuous`, una cada uno.
- **Relativos** (jogs, encoders) → las mismas acciones `continuous`, desde la primera, con su propia cuenta.
- **Botones, pads y teclas** → las acciones `trigger`; una acción con `arguments` da una por argumento, en orden (los pads de un rack, los presets). Las teclas de un teclado van como los pads, de la más baja hacia arriba, hasta que exista una clase de acción «nota» (§6, decisión 5).

Lo que se acaba se queda sin acción. La configuración lo muestra «libre».

### 7.5 Aprender y adaptar

- **Debe:** lo que la persona aprende o cambia va a la entrada del aparato (`devices[]`), que gana a la clase y a la lógica por omisión. Si no hay entrada, la app la crea con el `match` del puerto y el `profile` del perfil conocido, o `null` (y `key`) para uno descubierto.
- **Debe:** quitar una acción que viene de una capa de abajo es mapear el control a `surface.none`. «Volver a fábrica» borra lo de la persona y vuelve a dejar ver las capas.
- **Conviene:** el configurador dice de qué capa viene cada control: «aprendido», «de la clase» o «por omisión» (`Layer`).
- **En el agente** (0.7.0): un mapa con `classes` mapea también los aparatos que reconoce por los `ports` de sus perfiles, aunque no tengan entrada. En modo directo, la app lo resuelve con la misma pieza.
- **Un aparato que ningún perfil nombra** (agente 0.7.1, decidido por el usuario el 2026-12-11): el agente lo abre si una app conectada tiene `generic` en su mapa, y aprende sus controles a medida que se tocan (§7.1): un control nuevo, o uno que cambia de modo, se vuelve a mapear antes de leer ese mensaje. Lo aprendido se olvida cuando ninguna app lo mapea o el aparato se va. En la `action`, `control` es el id descubierto (`cc-1-7`).
- **Debe:** sin una entrada en `devices[]` que lo nombre, nunca se abre un puerto que no es un aparato: un puerto virtual de otra app (un DAW, otra app de la suite) ni un bus del IAC Driver (`MidiSystem::is_device`; en macOS, una fuente sin entidad o de un aparato del IAC Driver).

### 7.6 Perfiles por clase

| Perfil | Clase | De dónde |
| --- | --- | --- |
| `novation-launchpad-pro` (v2) | `grid` | Visto en el aparato y del manual |
| `pioneer-ddj-sb` (v1) | `dj` | Capturas del aparato |
| `akai-apc-mini` (v2, sin luces) | `grid` | Del manual; falta verlo |
| `korg-nanokontrol2` (v1) | `mixer` | Del manual, modo CC de fábrica; falta verlo |
| `akai-mpk-mini-mk3` (v1) | `keys` | Del manual, programa de fábrica; falta verlo |

Un perfil del manual lleva `verified: false` en cada control hasta que se vea en el aparato.

## Cambios

Un campo opcional nuevo en el perfil o en el mapa es una versión menor, con el estado al día en su commit. Un perfil que cambia de forma sube su `schemaVersion`; un mapa que cambia de significado es `nu9ve-controller-map-v2`.
