# Un controlador para toda la suite v1

Estado: **vigente** desde el 2026-12-04. Cambia sólo por versión. Transporte: un socket local con marcos (§2). Dice cómo un mismo controlador físico sirve a varias apps a la vez: el **agente `nu9ve`** ([`nu9ve-agent-v1`](nu9ve-agent-v1.md)) es el único que abre el aparato y pinta sus luces, y cada app le declara su catálogo, le avisa sus estados y recibe sus acciones. La pidió el usuario después de M0 de Stalker ([diseño §7](https://github.com/nu9ve/stalker/blob/main/docs/2026-11-27-diseno-m0-midi-y-e1-escena.md#7-dirección-un-controlador-para-toda-la-suite)). El perfil del aparato y el mapa de cada app son de [`nu9ve-controller-map-v1`](nu9ve-controller-map-v1.md).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Superficie» es el aparato visto por la suite: sus controles, sus luces y quién manda en cada uno. «Página» es la app que el aparato controla ahora. «Zona» son controles que pertenecen a una app aunque no tenga la página.

## 0. Lo que decidió el usuario (2026-11-27)

- Lo genérico va al core para que todas las apps lo reusen y lo mejoren: entrada y salida MIDI, perfiles, mapas, luces y sus animaciones, y el configurador. Lo que se acciona es de cada app.
- Un mismo aparato controla la app que está al frente y, a la vez, la que graba de fondo. Por ejemplo, Stalker graba mientras se usa SoundBender: se cambia de página desde el aparato y se controlan las dos.
- Hay modos y perfiles: según el perfil de la persona ([`nu9ve-profile-v1`](nu9ve-profile-v1.md)) y según si se está grabando ([`nu9ve-recording-v1`](nu9ve-recording-v1.md)).
- Sin un proceso por app: lo resuelve el agente para todas, lo más eficiente posible. Nada corre en reposo y todo va por eventos.
- Cada app configura a su manera, sobre piezas comunes. nüün ve los perfiles y mapas de todas.
- El primer controlador es el Launchpad Pro (el original, en modo programmer). El DDJ-SB va después.
- El transporte entre las apps y el agente es un socket local con marcos (§2).

## 1. Papeles

| Quién | Qué hace |
| --- | --- |
| Agente | Abre el aparato, manda su `init`, limpia las luces y las pinta. Lee los mapas de todas las apps (§6), decide de quién es cada control (§5) y le manda a esa app la acción. Sigue a la app que está al frente y la señal de grabación |
| App | Se conecta al agente, declara su catálogo y avisa cada cambio de estado (§4). Recibe acciones y las ejecuta como si vinieran de su menú. Escribe su propio mapa con su configurador |
| nüün | Lee todos los mapas y muestra aparatos, apps, perfiles y conflictos. No edita los de otras apps |

- **Debe:** las luces de un aparato tienen **un solo dueño**. CoreMIDI deja que varias apps lean el mismo aparato, pero si dos pintan, se pisan. WinMM suele dar cada puerto a un solo programa: ver §2.1.
- **Debe — modo directo:** sin agente, o con un agente sin `surface_v1`, cada app abre el aparato sola, como Stalker en M0. Es la regla del agente: no hace falta para que una app funcione ([agente §0](nu9ve-agent-v1.md#0-para-qué-y-para-qué-no)).
- **Debe:** una app en modo directo que encuentra un agente con `surface_v1` **suelta** el aparato antes de conectarse: apaga lo que encendió y cierra su puerto. Después el agente lo abre y lo limpia entero.
- **Debe:** una conexión por app. Un `hello` con el nombre de una app ya conectada reemplaza la conexión anterior, que el agente cierra.

## 2. Transporte

**Decidido por el usuario (2026-11-27): socket local con marcos.** Las tres opciones que se compararon:

| | XPC | Socket local con marcos | Notificación más archivo |
| --- | --- | --- | --- |
| Latencia de una acción continua | Submilisegundo | Submilisegundo | Decenas de ms; además, el agente tiene que leer un archivo |
| Ida y vuelta (estados → agente, acciones → app) | Sí | Sí | No: el agente no tiene cómo mandar una acción a una sola app |
| Desde Rust (el agente) | Difícil: Mach services y bindings sin mantener | `std::os::unix::net`, lo que el agente ya usa | Fácil |
| Desde Swift | Nativo | `Network` o `FileHandle`, como `Nu9veEngine` | Fácil |
| Windows | No existe | Named pipe, igual que nove | Sí |
| Ya en la suite | No | Los marcos de [motor §1](nu9ve-engine-v1.md) y la seguridad de [motor §9](nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario) | La [señal de grabación](nu9ve-recording-v1.md) |

**Cómo va el socket:**
- Una conexión persistente por app, con mensajes en los dos sentidos.
- Marcos de 4 bytes de largo más JSON UTF-8, de [motor §1](nu9ve-engine-v1.md), como mucho 64 KiB.
- En macOS, el socket va en `<carpeta del agente>/runtime/surface`: carpeta `0700`, socket `0600`. **Debe:** el socket aparece ya privado (el agente lo crea con otro nombre en la misma carpeta, lo pasa a `0600` y lo renombra), porque una app en modo directo lo descubre por el evento de la carpeta y rechaza uno que otros alcanzan. El agente comprueba el uid del par en cada conexión, y la app comprueba el socket con `lstat` antes de conectar ([motor §9](nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario)).
- En Windows es un named pipe, y `runtime\surface` es el archivo que dice cuál (§2.1).
- El agente lo anuncia con la capacidad `surface_v1` en el `engine_info` de su motor `suite` y en su registro, sólo mientras sirve el socket. La ruta (en Windows, el nombre del pipe) va en el mismo `engine_info`, como `surface.socket`; el registro no cambia de forma. Sin agente, o si no responde, la app la deduce de la carpeta del agente ([agente §1](nu9ve-agent-v1.md#1-dónde)).
- No es una petición y su respuesta: es un canal de eventos aparte del motor `suite`, que sigue con una petición por conexión.

### 2.1 En Windows

Versión menor del 2026-12-24 (agente 0.19.0). Los mensajes, los marcos y todo lo demás de este contrato son iguales; cambia cómo se encuentran la app y el agente.

- El agente sirve un named pipe `\\.\pipe\nu9ve-surface-<32 hex>`, con un nombre nuevo en cada arranque y las reglas de [motor §9](nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario): sólo el usuario, sólo local, y el primero con ese nombre. La carpeta del agente es `%LOCALAPPDATA%\nu9ve\agent`.
- `<carpeta del agente>\runtime\surface` es un archivo regular de hasta 4 KiB que dice cuál es:

```json
{"contract":"nu9ve-surface/1","pipe":"\\\\.\\pipe\\nu9ve-surface-0123456789abcdef0123456789abcdef","pid":5120,"process_start_us":1795600000123456}
```

- **Debe:** el agente lo escribe de una vez (temporal y rename) cuando el pipe ya contesta, y lo borra al dejar de servir. Así aparece por el mismo evento de carpeta que el socket de la Mac.
- **Debe:** la app no conecta si el contrato o la forma del nombre no son ésos, o si `pid` no es un proceso vivo de este usuario con esa hora de inicio ([registro §4](nu9ve-registry-v1.md#4-vida-pid-con-hora-de-inicio)). Al conectar comprueba que el pipe es de ese `pid`. El archivo de un agente que se cayó no vale, y la app sigue en modo directo.
- **Debe — un puerto ocupado:** WinMM suele dar cada puerto a un solo programa. Uno que no abre, porque otro programa lo tiene, no aparece en `devices` y no se le pinta nada. El agente lo intenta otra vez, nunca por tiempo, cuando una app hace `hello` o se va, o cuando cambia un mapa. Por eso en Windows soltar el aparato **antes** de conectar (§1) no es sólo para no pintar encima: sin eso, el agente no lo abre.

## 3. Estados y luces

Cada acción del catálogo de una app tiene un estado, y la app avisa cuando cambia:

| Estado | Qué quiere decir | Luz por omisión |
| --- | --- | --- |
| `off` | No se puede usar ahora | Apagada |
| `available` | Se puede usar | Su color, tenue |
| `active` | Está puesta (grabando, el preset elegido) | Su color, brillante |
| `warning` | Pide atención o confirmación | Naranja parpadeando |

- La app puede pedir otra luz para un estado (color, tenue, movimiento, [mapa §2](nu9ve-controller-map-v1.md#2-luces-que-pide-una-app)). Un mapeo puede cambiar el color.
- **Debe — confirmar en el aparato:** una acción que llega de un controlador **no** abre un diálogo modal, porque la app suele estar al fondo y el diálogo queda escondido. Si la acción necesita confirmación, la app pone esa acción en `warning` y espera una segunda pulsación del mismo control antes de un plazo corto (Stalker: 4 s). Si no llega, la acción vuelve a su estado. El aviso va también a un lugar que no interrumpa (el menú, la barra). Lo mismo dice [interacción §1](nu9ve-interaction-v1.md#1-un-solo-catálogo).
- **Debe:** el agente pinta con el perfil ([mapa §1](nu9ve-controller-map-v1.md#1-perfil-físico-v2)): al conectar, `init` y todo apagado; luego, sólo lo que cambia.

## 4. Mensajes

App → agente:

```json
{"type":"hello","contract":"nu9ve-surface/1","app":"stalker","pid":5120,"process_start_us":1795600000123456,
 "profile_id":"e64",
 "catalog":[
   {"id":"recording.toggle","title":"Grabar o detener","group":"Grabación","kind":"trigger"},
   {"id":"preset.select","title":"Elegir preset","group":"Presets","kind":"trigger",
    "arguments":[{"value":"6f1c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f","title":"Clean"}]},
   {"id":"scene.crossfade","title":"Mezcla A/B","group":"Escena","kind":"continuous"}],
 "states":[{"action":"recording.toggle","state":"available"},
           {"action":"preset.select","argument":"6f1c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f","state":"active"}]}
{"type":"states","states":[{"action":"recording.toggle","state":"active","light":{"color":"red","motion":"pulse"}}]}
{"type":"catalog","catalog":[…]}
{"type":"focus","active":true}
{"type":"hidden","hidden":true}
{"type":"bye"}
```

Agente → app:

```json
{"type":"welcome","contract":"nu9ve-surface/1","agent":"0.3.0","devices":[{"device":"novation-launchpad-pro-1","profile":"novation-launchpad-pro","port":"Launchpad Pro Standalone Port"}]}
{"type":"action","action":"preset.select","argument":"6f1c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f","device":"novation-launchpad-pro-1","control":"right-1","via":"page","host_ns":123469289000000}
{"type":"action","action":"scene.crossfade","value":0.42,"device":"novation-launchpad-pro-1","control":"fader-1","via":"page","host_ns":123469301000000}
{"type":"page","page":true,"device":"novation-launchpad-pro-1"}
{"type":"devices","devices":[]}
{"type":"released"}
```

- **Debe:** `hello` es el primer mensaje, y el agente contesta `welcome` o cierra. `app` es el nombre del [registro §2](nu9ve-registry-v1.md#2-archivo); `pid` y `process_start_us`, la vida del [registro §4](nu9ve-registry-v1.md#4-vida-pid-con-hora-de-inicio). `profile_id` es el perfil de la persona con el que corre la app, o `null`.
- **Debe:** `states` lleva sólo lo que cambió. El estado de una acción con argumento va por argumento. `catalog` reemplaza el catálogo entero, por ejemplo cuando cambian los presets. Una acción del catálogo sin estado avisado se pinta como `available`; una que no está en el catálogo queda apagada y no se manda.
- La `light` de un estado puede traer `rgb` (`"#rrggbb"`), el color exacto de [mapa §2](nu9ve-controller-map-v1.md#2-luces-que-pide-una-app), junto a `color`, que sigue siendo el más cercano de los nueve: `{"color":"blue","rgb":"#2040ff"}`. Un agente que no lo conoce lo ignora y dibuja `color`, así que la app no pregunta la versión. Un `rgb` que no es `#rrggbb` se ignora, no la luz. Versión menor del 2026-11-29 (agente 0.4.1).
- Cada acción del catálogo puede traer `color`, el de su luz. La luz de un control sale, en este orden, del `color` del mapeo, de la `light` que la app pidió para ese estado (color, tenue y movimiento), del `color` del catálogo y, si no hay ninguno, de `white` ([mapa §2](nu9ve-controller-map-v1.md#2-luces-que-pide-una-app)).
- Una acción `trigger` con `"momentary":true` envía `value:1` al pulsar y `value:0` al soltar, mientras la app conserve el control. En agentes anteriores cae en una pulsación sin valor. La app termina un gesto al perder la página o el aparato y al cerrar la conexión. Disponible en el agente 0.5.2.
- **Debe:** `focus` con `"active": true` cuando la app pasa al frente (§5). `"active": false` puede mandarse y no quita la página.
- `hidden` dice si la app tiene una ventana abierta (§7.1): `true` al cerrar la última, `false` al abrir una. `focus` con `"active": true` también lo termina. Un `hello` puede traer `"hidden": true` (una app que arranca oculta, §12.3). Un agente que lo entiende pone `hidden` en las `features` de su `welcome`; uno anterior lo ignora y la página queda como antes. Versión menor del 2026-12-14 (agente 0.9.0).
- `welcome` y `devices` traen los aparatos abiertos: `device` (id del agente, estable mientras corre), `profile` (o `null`) y `port`. `page` dice de qué aparato es y, con `pinned`, si la página está fijada con el control de página: entonces `focus` no la mueve y el configurador puede decir «Página fijada en esta app» (pedido de Stalker, 2026-11-28).
- **Debe:** `action` trae la acción del catálogo, su `argument` (texto; un objeto sólo con `object_arguments`, abajo; sin él, un mapeo con un objeto de argumento, [mapa §3](nu9ve-controller-map-v1.md#3-mapa), no se enruta por la página), y `value` (0 a 1, ya normalizado y filtrado) si es continua o `delta` si es relativa ([mapa §4](nu9ve-controller-map-v1.md#4-lectura-en-vivo)). Un botón en una acción continua manda `value` 1 y 0, alternando. `control` es el id del control en el perfil o, para una dirección cruda, su etiqueta (`CH 1 · NOTE 0x30`). `via` es `page` o `zone` (§5). `host_ns` es el reloj de host del mensaje MIDI, el mismo de la [señal de grabación §5](nu9ve-recording-v1.md#5-reloj-alinear-otra-línea-de-tiempo), para que una acción caiga en el instante exacto de la sesión.
- **Debe:** una acción de disparo nunca se pierde ni se junta con otra. De una continua, si la app va atrasada, el agente manda sólo el último valor de cada control.
- **Debe:** `released` dice que el agente soltó el aparato (va a actualizarse o a salir). La app no abre el aparato por su cuenta mientras la conexión siga viva.
- **Debe al lector:** ignorar campos y tipos que no conoce.
- **Argumentos objeto** (versión menor del 2026-12-08, agente 0.6.1). Una app que los entiende pone `"features":["object_arguments"]` en su `hello`, y un agente que los enruta pone lo mismo en su `welcome`. Entre los dos, un mapeo con un objeto de argumento (`{"deck":"a","slot":1}`) se enruta como uno de texto: `action` trae el objeto en `argument`, y un estado de `states` puede traer el objeto como su `argument`. **Debe:** el agente compara objetos por su JSON canónico ([`nu9ve-json-v1`](nu9ve-json-v1.md)): el orden de las claves no cuenta, y un texto nunca es igual a un objeto. **Debe:** una app no manda un estado con objeto a un agente que no nombró `object_arguments` (lo leería como el estado sin argumento), y un agente ignora el estado con objeto de una app que no lo nombró. Sin `features` todo sigue como antes. `features` es una lista de cadenas: el lector ignora las que no conoce.
- Cada aparato de `welcome` y `devices` puede traer `mode_ok`: `false` mientras el agente sabe que el aparato salió del modo que su perfil supone (el Launchpad fuera de Programmer, §4.2), y `true` en otro caso. El configurador lo dice («El Launchpad no está en modo Programmer»). Un agente sin §4.2 no lo manda. Versión menor del 2026-11-29 (agente 0.5.0).

### 4.1 Efectos

Versión menor del 2026-11-29 (agente 0.5.0), de la propuesta de efectos (documento retirado). Una app declara un efecto **una vez** y el agente dibuja los cuadros: una app al fondo se frena, y el agente es el único dueño del aparato y de su reloj. La app cambia el efecto cuando cambia su sentido (más energía, otra fase), nunca a cada cuadro.

App → agente:

```json
{"type":"effect","id":"catchup","kind":"particles","anchor":"pad-1-8","region":"quadrant","color":"cyan","rgb":"#3fa9f5","energy":0.7}
{"type":"effect","id":"glow","kind":"glow","region":"all","color":"cyan","rgb":"#3fa9f5","level":0.35}
{"type":"effect","id":"done","kind":"finish","anchor":"pad-1-8","region":"all","color":"cyan","once":true}
{"type":"effect_stop","id":"glow"}
```

Agente → app:

```json
{"type":"welcome","contract":"nu9ve-surface/1","agent":"0.5.1","devices":[…],
 "effects":["breathe","particles","converge","glow","burst","finish","sweep"],"fps":30}
{"type":"effect_done","id":"done"}
{"type":"effect_unknown","id":"beat"}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `id` | Sí | De la app: 1 a 64 de `A–Z a–z 0–9 . _ -`. Un `effect` con un `id` vivo lo **reemplaza** |
| `kind` | Sí | Uno de `effects` del `welcome` (tabla de abajo) |
| `region` | No | `quadrant`, `ring`, `all` (por omisión) o una lista de 1 a 128 ids de control |
| `anchor` | Con `quadrant` y `ring` | Un control del perfil, a menudo el de una acción de la app |
| `color` | No | Uno de los nueve de [mapa §2](nu9ve-controller-map-v1.md#2-luces-que-pide-una-app); por omisión `white` |
| `rgb` | No | `#rrggbb`, el color exacto, como en una luz (§4). Uno que no es `#rrggbb` se ignora, no el efecto |
| `energy` | No | 0–1, cuánta vida tiene (`particles`, `converge`); por omisión 0,5. Se recorta a 0–1 |
| `level` | No | 0–1, cuánto brilla; por omisión 0,6 en `breathe`, 0,35 en `glow` y 1 en los demás |
| `once` | No | `true`: se dibuja un ciclo y se quita solo, y el agente avisa `effect_done` |

- **Debe:** un `effect` con un `kind` que el agente no conoce se ignora y el agente contesta `effect_unknown` con su `id`. Uno con otro campo inválido (sin `id`, una región que no existe, `quadrant` o `ring` sin `anchor`, un color que no es de los nueve) se ignora sin respuesta. Los casos están en [`effect-vectors-v1.json`](../data/midi/effect-vectors-v1.json) (`reads`).
- **Debe:** el reemplazo no corta: el agente funde el efecto viejo con el nuevo en 300 ms y **conserva su reloj**, así que las partículas siguen en su fase. El efecto conserva su lugar en el orden. `effect_stop` lo quita en el acto; uno que no está vivo no hace nada.
- **Debe:** al irse la app (`bye` o cierre del socket), sus efectos se quitan. El agente no los guarda: tras reconectar (el agente se reinició, §7), la app los vuelve a mandar, y su reloj empieza de nuevo.
- **Debe — una app sin `effects` en el `welcome`** (agente anterior a 0.5.0) no manda efectos y se queda con sus luces de acción.
- **Regiones**, sobre los controles con luz y con `grid` del perfil (un control sin `grid` no lo dibuja un efecto): `quadrant` es la mitad por columnas y la mitad por filas de la rejilla de `anchor` (los controles de su mismo `kind` y canal: en el Launchpad, los 8×8 pads), la que contiene a `anchor`; `ring`, los controles a una o dos casillas de `anchor` (sin él); `all`, todos. Un `anchor` que el perfil de un aparato no tiene: el efecto no se dibuja en ese aparato.
- **El efecto es puro:** una función del tiempo desde que se pidió, la semilla (FNV-1a de 32 bits del `id`), los parámetros y la cara del aparato. No hay otro azar. La referencia es [`scripts/effect-vectors.py`](../scripts/effect-vectors.py), con sus casos en `data/midi/effect-vectors-v1.json`; `nu9ve-midi` pasa los mismos.

| `kind` | Qué se ve | Un ciclo |
| --- | --- | --- |
| `breathe` | La región sube y baja despacio entre una décima de `level` y `level` | 4 s |
| `particles` | Chispas que salen de `anchor` hacia los controles de la región y se apagan con estela. Su número (hasta 8) y su velocidad crecen con `energy`; con `energy` 0 no hay ninguna | 1,8 − `energy` s |
| `converge` | Al menos cuatro partículas que vuelven hacia `anchor`, más lentas y ordenadas | 2,4 s |
| `glow` | Toda la región a `level`, con una onda lenta que sale de `anchor` (o del centro) | 3 s |
| `burst` | Un anillo que sale de `anchor` | 0,7 s |
| `finish` | Un barrido de la región que termina en `anchor`, que se apaga | 1,4 s |
| `sweep` | Barras a lo ancho de las filas de la región que avanzan, fila por fila, desde la de `anchor` (o desde la primera) hacia afuera: una cada cuatro filas, con una fila a medio brillo detrás. Para «copiando» sin saber cuánto falta. Versión menor del 2026-11-30 (agente 0.5.1) | 2 s |

**Capas**, de abajo hacia arriba, en cada control:

1. **Efectos** de la app que tiene la página, en el orden en que los pidió. Dos efectos en un control se juntan tomando el canal más brillante.
2. **Luces de acción** de esa app (§3).
3. **Zonas** de otras apps (§5): la grabación de Stalker, siempre arriba.
4. **El control de página** (blanco, §5).

- **Debe:** un efecto nunca pinta un control que una capa de arriba ocupa con una luz encendida, ni uno de una zona activa de otra app, aunque su luz esté apagada, ni el control de página.
- **Debe:** un efecto se ve sólo en los aparatos donde su app tiene la página. Si la app la recupera, el efecto vuelve en la fase en que va.
- **Debe:** mientras la señal de grabación dice `capturing` ([grabación §4](nu9ve-recording-v1.md#4-cómo-lee-un-consumidor)), los efectos bajan a la mitad de brillo y `energy` a un cuarto. La zona de la app que graba no cambia.
- **Cómo se dibuja un punto:** el color sale de `rgb` o, sin él, del color con nombre como exacto (`cyan` es `#00ffff`). Con un perfil con `feedback.rgb` ([mapa §1](nu9ve-controller-map-v1.md#1-perfil-físico-v2)) se dibuja exacto; con uno de paleta, desde la mitad de brillo es el color y desde 0,15 su `.dim`; en uno `onOff`, desde la mitad es encendido, y `particles`, `converge` y `glow` se reducen a `breathe` y `burst` a `finish`.
- **Debe — cuadros:** 30 por segundo como máximo (`fps`). Por cuadro se manda sólo lo que cambió, con los mensajes juntos del perfil si los tiene (`feedback.rgbBatch` y `feedback.paletteBatch`, mapa §1). El reloj corre **sólo** mientras haya un efecto visible; si no, se apaga. Si la salida se atrasa, el agente salta cuadros, nunca los encola.
- **Debe:** una luz de acción que cambia se manda en el acto, sin esperar el cuadro siguiente. Una acción del aparato nunca espera a que se dibuje un cuadro.

### 4.2 El aparato que se va, vuelve o cambia de modo

Versión menor del 2026-11-29 (agente 0.5.0).

- **Debe:** sin aparato, los efectos siguen vivos con su reloj y no se dibuja nada. Cuando el puerto aparece o vuelve, el agente manda `init`, todo apagado y el cuadro de ese momento (mapa §1).
- **Debe — salir del modo:** con un perfil que declara `feedback.mode` (mapa §1), el agente da por perdido el modo cuando (1) llega una nota o un CC que no es de ningún control del perfil, o (2) el aparato dice por SysEx que está en otro modo. Entonces pone `mode_ok: false`, no manda acciones y vuelve a mandar `init`, la consulta de modo si el perfil la tiene y todo el cuadro: como mucho **una vez cada 2 s**, para no pelear con la persona. Si el aparato contesta el modo esperado, `mode_ok` vuelve a `true` y se redibuja. Si el perfil no tiene respuesta de modo, el redibujo da el modo por recuperado.
- **Debe:** nada de esto sondea el aparato más de una vez cada 2 s, y sólo con un aparato abierto (es decir, con una app que tiene mapa para él, §8).

## 5. Páginas, zonas y modos

- **Página:** por omisión es la **app que está al frente**, si tiene mapa para ese aparato. **Decidido por el usuario (2026-11-27):** cada app le avisa al agente con `focus` (§4) cuando pasa al frente; el agente no usa `NSWorkspace`. La página es de la última app con mapa que avisó `focus`; si ninguna avisó, de la primera que se conectó. Una app escondida (§7.1) no cuenta. Pasar al frente una app que no es de la suite no mueve la página. Avisa con `page` a la app que gana o pierde la página.
- **Cambiar de página a mano:** un control reservado por aparato recorre las apps conectadas que tienen mapa. Cada pulsación fija la siguiente; después de la última, la página vuelve a seguir al frente. La página fijada gana a la del frente. El control se pinta blanco: tenue mientras la página sigue al frente, brillante mientras está fijada. Por omisión es el `pageControl` del perfil ([mapa §1](nu9ve-controller-map-v1.md#1-perfil-físico-v2)): en el Launchpad Pro, «Session» (`top-5`). La persona lo cambia, o lo quita con `"pageControl": null`, en `suite.json` (§6). Es reservado: si un mapa le da una acción, el agente la ignora y el conflicto se muestra (§5). Con la página de la suite encendida (§12), es la última parada del recorrido: apps conectadas, página de la suite y, otra vez, la del frente.
- **Zona:** un mapa puede marcar controles como zona de su app, con una condición: `always` o `recording` (mientras esa app graba). En su zona, la app recibe las acciones aunque no tenga la página. Así «Record» y «Click» del Launchpad siguen siendo de Stalker mientras graba con SoundBender al frente.
- **Debe:** si dos zonas activas quieren el mismo control, gana la de la app que graba; si ninguna graba, la que se conectó primero. El conflicto se muestra en el configurador de las dos apps y en nüün.
- **Conflictos que se muestran** (`SurfaceMaps` de `Nu9veSurface`), por perfil de la persona: dos apps con el mismo control en sus zonas para el mismo aparato (`zone`); un mapeo en el control de página, que el agente ignora (`reserved`); un control o una dirección repetidos en un mapa (`repeated`); y un mapa que no se lee (`unreadable`). Dos apps con el mismo control fuera de zonas no chocan: decide la página.
- **Modos:** `normal` y `recording`. El agente pasa a `recording` cuando la señal de grabación dice `capturing` ([grabación §4](nu9ve-recording-v1.md#4-cómo-lee-un-consumidor)), sin sondear: vigila la carpeta. En `recording` se usa la sección `modes.recording` del mapa, si la hay. Sirve para quitar las acciones que no deben dispararse sin querer mientras se graba.

## 6. Mapas por aparato, app, modo y perfil

- **Dónde:** `~/Library/Application Support/nu9ve/controllers/<perfil>/<app>.json`, con `<perfil>` el `profile_id` de [`nu9ve-profile-v1`](nu9ve-profile-v1.md), o `_` sin perfil. `NU9VE_CONTROLLERS_DIR` la reemplaza; en QA, cuelga de la raíz de QA, como la [señal de grabación §1](nu9ve-recording-v1.md#1-dónde). El agente usa las carpetas hermanas de la suya (`…/nu9ve/controllers` y `…/nu9ve/recording`), así que un agente con `NU9VE_AGENT_DIR` de QA lee las de su raíz de QA.
- **Qué:** un [mapa v1](nu9ve-controller-map-v1.md#3-mapa) (por aparato, con `devices[].match`) con dos campos opcionales por aparato:
  - `zones`: `[{"when":"recording","controls":["left-8","left-2"]}]`;
  - `modes`: `{"recording":{"mappings":[…]}}`, que reemplaza los mapeos de esos controles en ese modo.
- **Un mapa con `classes`** ([mapa §7](nu9ve-controller-map-v1.md#7-clases-papeles-y-mapeo-por-omisión)): el agente resuelve sus capas por cada puerto presente y mapea también los aparatos que reconoce por los `ports` de sus perfiles, sin entrada en `devices[]` (agente 0.7.0); con `generic`, también un aparato que ningún perfil nombra, que aprende a medida que se toca (agente 0.7.1). Un mapa sin `classes` sigue igual.
- **Un mapa sin `zones`** (de antes de las zonas, o de una app que no las usa): sus controles son de la app sólo cuando tiene la página. El agente no adivina zonas. Si la app quiere las suyas de fábrica, las escribe en su mapa al migrarlo, como hace Stalker.
- **Debe:** cada app escribe **sólo** su archivo, con su configurador. El agente los lee y los vuelve a leer cuando cambian (eventos del sistema de archivos, no sondeo). nüün los lee todos.
- **`suite.json`** en la raíz de `controllers/`: lo que no es de ninguna app. El control de cambiar de página por aparato: `{"schemaVersion":1,"devices":[{"match":"Launchpad Pro","pageControl":"bottom-8"}]}`, o `null` para ninguno (sin él, vale el del perfil), y la página de la suite, `suitePage` (§12). Ninguna app lo escribe salvo la que la persona usa como su editor; las demás lo leen.
- Con agente, el archivo propio de una app (Stalker: `controllers.json`) pasa a esta carpeta. Sin agente, la app sigue leyendo el mismo archivo en modo directo, así que no hay dos verdades.

## 7. Si el agente se cae o se actualiza

- **Al salir en orden o antes de actualizarse** ([agente §4](nu9ve-agent-v1.md#4-instalar-actualizar-quitar)): el agente apaga todas las luces, manda `released` a cada app y cierra el aparato y las conexiones.
- **Si se cae:** las conexiones se cierran solas. La app espera **2 s** a que vuelva (una actualización lo arranca de nuevo), reintentando la conexión. Si no vuelve, pasa a **modo directo**: abre el aparato y lo limpia entero, porque las luces del agente quedaron pintadas.
- **Si el agente vuelve** con la app en modo directo, la app suelta el aparato como en la §1.
- **Debe:** la app nunca queda sin poder accionarse por un agente caído. Lo peor es un hueco de 2 s.

### 7.1 La vida del aparato

Versión menor del 2026-12-08. Vale para toda app con controlador: la que lo abre sola (modo directo, §1) y la que pasa por el agente. Lo pidió el usuario cuando una app y el agente pintaban a la vez el mismo Launchpad: la app lo abría sola mientras el agente servía `surface_v1` para otra, y sus botones parecían muertos. «Dueño» es quien pinta el aparato ahora: la app en modo directo o el agente.

| Momento | Con el agente | En modo directo |
| --- | --- | --- |
| **Abrir** | La app no abre el aparato: `hello`. El agente lo abre si hace falta (§8) y manda `init`, todo apagado y el cuadro (§3) | `init` del perfil (el Launchpad pasa a Programmer) y todo apagado antes de la primera luz: `LightBoard::forget`, que hace las dos cosas. Luego las consultas de modo, si el perfil las tiene (§4.2) |
| **Mientras corre** | `focus` al pasar al frente; el agente redibuja la página (§5) | Al volver al frente y al volver el puerto, el cuadro entero otra vez (`forget`), porque otro pudo pintar mientras tanto. Si el aparato sale de su modo, lo de §4.2, como mucho una vez cada 2 s |
| **Tomar el aparato** (el agente aparece) | — | **Debe:** antes de conectar, la app apaga todo (`LightBoard::blackout`) y cierra su puerto (§1). Luego `hello` |
| **Devolverlo** (`released` o el socket se cierra) | La app espera 2 s sin abrir el aparato (§7) | Pasados los 2 s, lo abre como en «Abrir»: `forget` limpia lo que el agente dejó pintado |
| **Salir en orden** | `leave`: cada acción a `off`, los efectos fuera, unos 350 ms y `bye` ([prácticas §7](../docs/practices.md#7-apps-con-controlador)). El agente apaga lo que era de la app y, si no queda otra app con mapa para ese aparato, manda un cuadro entero apagado y lo cierra | **Debe:** `LightBoard::blackout` es el último mensaje, y después se cierran los puertos |
| **Caerse** (un fallo, `SIGKILL`) | El socket se cierra solo; el agente hace lo mismo que con `bye` | No se puede mandar nada. **Debe:** el próximo dueño redibuja entero: la app al volver a abrir, con `forget`; el agente al abrir, con `init` y todo apagado |

- **Debe — salir en orden** es salir del menú, salir desde el icono de la barra de menús o de la bandeja, el cierre del sistema y las señales `SIGTERM` y `SIGINT`. La señal sólo marca una bandera (o la recibe una cola de eventos, como `EVFILT_SIGNAL`); el camino normal de salida hace el trabajo. Nada de MIDI, candados ni memoria nueva en el manejador. Así lo hace el agente (`nu9ve agent serve`).
- **Debe — esconder no es salir.** Cerrar la ventana y seguir en la barra de menús o en la bandeja no suelta el aparato: la conexión (o el puerto, en modo directo) sigue abierta.
- **Debe — esconder suelta la página** (decisión del usuario, 2026-12-14). Con el agente, una app que cierra su última ventana y sigue en la barra de menús o en la bandeja manda `{"type":"hidden","hidden":true}` (§4). El agente le quita la página y se la da a la siguiente app con mapa que no esté escondida o, si no queda ninguna, a la página de la suite (§12). La app sigue conectada: conserva sus zonas (§5), recibe las acciones de la página de la suite (§12.3) y recupera la página con `focus` al volver al frente. El control de página no la recorre mientras está escondida. La excepción es una app cuyas acciones siguen sirviendo sin ventana (un reproductor que sigue sonando): ésa no manda `hidden` y se queda la página. En modo directo, una app que se esconde apaga sus luces (`off` y efectos fuera) y las vuelve a poner al volver, salvo la misma excepción ([prácticas §7](../docs/practices.md#7-apps-con-controlador)).
- **Debe:** el agente, al cerrarse la conexión de una app por cualquier motivo, olvida sus estados, sus efectos, su página y su fijación, y vuelve a calcular el aparato: la página pasa a otra app con mapa o, si no queda ninguna, el aparato recibe un cuadro entero apagado y se cierra (§8). Lo que la app había encendido se apaga porque el agente sabe qué pintó.
- Una app no sabe si fue la última: por eso apaga lo suyo antes de `bye` y no deja ese trabajo al agente.

## 8. Reposo y eficiencia

- **Debe:** el agente abre el sistema MIDI **sólo** si hay al menos una app conectada con un mapa encendido, o si la página de la suite está encendida (§12). Sin aparato, sólo espera las notificaciones del sistema. Con la página de la suite abre sólo los puertos que su `match` nombra.
- **Debe:** nada corre por tiempo, salvo el parpadeo por software de un perfil `onOff` mientras algo parpadea, los cuadros mientras haya un efecto visible (§4.1) y el fin de un efecto `once` o de un redibujo de modo pendiente (§4.2).
- **Debe:** una app sin mapa para ningún aparato no se conecta, **salvo** que la página de la suite le mande acciones (§12.3: un `suite.app.action` con su nombre en `suitePage` de `suite.json`, encendida). Ésa se conecta aunque su mapa esté apagado o no exista, para recibirlas: el agente no le da página ni abre el aparato por ella, así que no pinta nada. La app vuelve a leer `suite.json` cuando cambia `controllers/`, por eventos (§6). `SuitePageLink` de `Nu9veSurface` y `nu9ve_surface::suite_link` dicen si es el caso.
- **Conviene:** el agente traduce cada mensaje MIDI a una acción sin reservar memoria nueva: la tabla control → (app, acción) se arma al cambiar un mapa, una página o un modo, no con cada mensaje.

## 9. Cómo llegan las apps

| Parte | Qué | Dónde |
| --- | --- | --- |
| C0 | `Nu9veMIDI` en `swift/` | core, **hecho el 2026-11-27** |
| C1 | Perfil v2 y [`nu9ve-controller-map-v1`](nu9ve-controller-map-v1.md) | core, **hecho el 2026-11-27** |
| C2 | Este contrato | core: propuesta, con el transporte decidido |
| C3 | El agente como dueño del aparato (`surface_v1`, MIDI en Rust con el perfil v2), con Stalker como primer cliente y su modo directo | core: **C3a, C3b y C3c hechos el 2026-11-27** (`nu9ve-midi` con luces y CoreMIDI; el agente 0.3.0 con el socket). Falta C3d, Stalker |
| C5 | El cliente en Rust, [`nu9ve-surface`](../rust/nu9ve-surface/README.md): socket, `hello`, estados, efectos, acciones, la espera de 2 s y el modo directo, los argumentos objeto y las páginas dentro de una app resueltas por la app (§11) | core, **hecho el 2026-12-08**; primera app, curado |
| C4 | Una segunda app (SoundBender o curado), las piezas comunes del configurador en `swift/` (la cara del aparato, la fila con «Aprender», la insignia de estado; el borrador es la página «Controles» de Stalker) y la vista de conjunto en nüün | core y cada app |

## 10. Decisiones abiertas

1. ~~**Transporte (§2).**~~ Decidido el 2026-11-27: socket local con marcos.
2. ~~**El MIDI del agente.**~~ Decidido por el usuario el 2026-11-27: el agente hace el MIDI en Rust, dentro de `nu9ve-midi`, sin un ayudante en Swift (que sería un proceso más). El crate gana el perfil v2 y las luces (C3a) y el puerto con CoreMIDI por FFI directo, sin crates (C3b, [README](../rust/nu9ve-midi/README.md#abrir-el-aparato)).
3. ~~**El control de cambiar de página** en el Launchpad Pro.~~ Decidido el 2026-11-27, con el pedido del usuario de tener uno por omisión: «Session» (`top-5`), como `pageControl` del perfil.
4. ~~**Windows.**~~ Hecho el 2026-12-24: named pipe y WinMM (§2.1), y la página de la suite con apps MSIX (§12.2). Falta probarlo con un aparato real.
5. **Páginas dentro de una app en el agente** (§11): si el agente lleva `pages` y `subpage`, o si la app las sigue resolviendo y reescribe su mapa.
6. **De dónde salen las capacidades** de `when` y `unless` (§11): de cada app, como hoy, o un campo `provides` en el perfil v2 ([mapa §1](nu9ve-controller-map-v1.md#1-perfil-físico-v2)) que el agente lea de los aparatos conectados.
7. ~~**Esconderse en la barra de menús** (§7.1).~~ Decidido por el usuario el 2026-12-14: cerrar la última ventana suelta la página (`hidden`), salvo una app cuyas acciones sirven sin ventana. ~~Grabar con la app cerrada~~: decidido el 2026-12-13, el agente la abre oculta y le entrega la acción al conectarse (§12.3).
8. ~~**Aparatos sin perfil.**~~ Decidido por el usuario el 2026-12-11: el agente abre cualquier aparato para una app con `generic` mientras esté conectada y aprende sus controles; nunca el IAC ni los puertos virtuales de otras apps ([mapa §7.5](nu9ve-controller-map-v1.md#75-aprender-y-adaptar), agente 0.7.1).

## 11. Propuesta: páginas dentro de una app

Estado: **propuesta**, no vigente. El cliente en Rust ya la cumple del lado de la app.

Una app con varias tareas para el mismo aparato (un DJ: decks, mixer, FX, sampler) no tiene dónde ponerlas: un mapa da una sola acción por control. El control de página de §5 cambia de **app**; esto cambia de página **dentro** de la app.

- **Cambiar de página es una acción del catálogo** de la app: `surface.page.next`, `surface.page.previous` y `surface.page.<id>`, que la persona mapea como cualquier otra. No hay un segundo control reservado ni pulsación larga. `next` y `previous` dan la vuelta por las páginas que se muestran.
- **Mapa** (versión menor de §6 y de [mapa §3](nu9ve-controller-map-v1.md#3-mapa)): por aparato, `pages: [{"id":"mixer","title":"Mixer","when":"mixer","mappings":[…]}]`. Los `mappings` de arriba son de todas las páginas; los de una página reemplazan los de esos controles mientras se muestra. Orden: modo (`recording`) → página → mapeos comunes.
- **Condiciones por capacidad:** una página o un mapeo puede llevar `when` (se muestra sólo si está conectado algo que da esa capacidad) y `unless` (sólo si no). Cada una es un nombre o una lista: en `when` hacen falta todas; en `unless`, una basta para esconder. Una capacidad es un nombre de lo que trae un aparato (`mixer`: un controlador de DJ con mixer propio), no el nombre del aparato. **Debe:** si la página que se muestra deja de cumplir su condición, se pasa a la primera que se muestra.
- **Mientras el agente no la lleve:** la app resuelve la página y escribe en su archivo de §6 el mapa plano de la página que se muestra; el agente lo vuelve a leer por eventos. Las acciones `surface.page.*` le llegan a la app como cualquier otra. Es lo que hacen `Pages` y `PagedDeviceMap::device_map` de `nu9ve-surface`.
- **Con el agente** (falta decidirlo, §10): el agente lleva la página de cada app por aparato, resuelve `surface.page.*` sin mandarlos y avisa con `{"type":"subpage","device":…,"page":"mixer"}`. La app la muestra y puede pedirla con `subpage` desde su interfaz. Al volver a la app, sigue en su última página. Las capacidades vienen de §10.6.

## 12. Página de la suite

Versión menor del 2026-12-13 (agente 0.8.0), pedida por el usuario: con todas las apps cerradas el aparato no queda muerto, sino que muestra una vista general con funciones rápidas: abrir las apps, grabar, una nota de voz y las escenas de luces. Las acciones de esta página las ejecuta el **agente**, no una app.

### 12.1 Cuándo se ve

- **Debe:** el agente la muestra en un aparato cuando está encendida, el aparato coincide con uno de sus `devices` y **ninguna app conectada y no escondida tiene mapa para él** (una escondida, §7.1, no cuenta). Para eso abre el MIDI aunque no haya apps (§8).
- **Debe:** en cuanto se conecta una app con mapa para ese aparato, la página pasa a esa app (§5), salvo que la persona haya fijado la de la suite con el control de página. Al irse la última, vuelve la de la suite, con el cuadro entero (§7.1).
- Con apps conectadas, el control de página la incluye como **última parada** del recorrido (§5). Fijada así, `focus` no la mueve, como a la de una app.
- La página de la suite no es una app: no tiene conexión, no recibe `page` y no entra en los conflictos de zonas. Las zonas de las apps conectadas siguen ganándole a sus controles, como a cualquier página.

### 12.2 Dónde y cómo se configura

En `controllers/suite.json` (§6), bajo `suitePage`. Tiene la forma de un [mapa v1](nu9ve-controller-map-v1.md#3-mapa) (`enabled`, `devices[].match`, `profile`, `mappings`, sin `zones` ni `modes`), así que el editor de mapas sirve para ella, con `fill` por aparato. `schemaVersion` sigue en 1: un agente anterior ignora `suitePage`.

```json
{"schemaVersion": 1,
 "devices": [{"match": "Launchpad Pro", "pageControl": "top-5"}],
 "suitePage": {"enabled": true,
  "devices": [{"match": "Launchpad Pro", "profile": "novation-launchpad-pro",
   "mappings": [
     {"control": "left-1", "action": "suite.app.open", "argument": {"app": "demo"}},
     {"control": "left-2", "action": "suite.app.open", "argument": {"app": "recorder", "url": "recorder://controls"}},
     {"control": "left-3", "action": "suite.app.open", "argument": {"app": "studio", "keys": "cmd+shift+k"}},
     {"control": "pad-8-8", "action": "suite.app.action", "argument": {"app": "recorder", "action": "recording.toggle"}, "color": "red"},
     {"control": "pad-8-7", "action": "suite.app.action", "argument": {"app": "recorder", "action": "notes.capture", "argument": "toggle"}, "color": "orange"},
     {"control": "pad-1-1", "action": "suite.lights.look", "argument": {"app": "demo", "look": "relax"}}],
   "fill": [
     {"with": "apps", "controls": ["left-4", "left-5", "left-6", "left-7", "left-8"]},
     {"with": "looks", "from": ["demo", "recorder"], "controls": ["pad-1-2", "pad-2-1", "pad-2-2"]}]}]}}
```

| Acción | `argument` | Qué hace el agente |
| --- | --- | --- |
| `suite.app.open` | `app`; `url` y `keys` opcionales | Abre la app instalada y la pasa al frente. Sin `url`, en su Inicio (como al abrirla desde el Dock; una app de barra de menús, como dice [macOS §8](macos-app-v1.md#8-sistema)); con `url`, la abre con esa URL, que la lleva a una vista. Con `keys`, manda ese atajo de teclado cuando la app ya está al frente |
| `suite.app.action` | `app`, `action`; `argument` opcional | Manda la acción del catálogo de esa app, como si viniera de su página (§12.3) |
| `suite.lights.look` | `app`, `look`; `transition` opcional | Pone el *look* como lo ve esa app, con `lights_look_set` ([luces §8](nu9ve-lights-v1.md#8-métodos-del-motor-suite)) |

- `app` es el nombre del [registro §2](nu9ve-registry-v1.md#2-archivo). El bundle sale de `installed/<app>.json` ([registro §10](nu9ve-registry-v1.md#10-apps-instaladas-versión-menor-del-2026-11-28)); **debe** existir. Una app sin registro válido o sin bundle no se abre, y su control queda apagado. En Windows, `bundle` **debe** ser la carpeta de un paquete MSIX, con su `AppxManifest.xml`, o de una app sin empaquetar. En un paquete, el agente activa la primera aplicación del manifiesto. Una app sin empaquetar dice en su registro el ejecutable que la abre (`open`), que el agente comprueba como un motor ([registro §10.4](nu9ve-registry-v1.md#104-comprobaciones-antes-de-lanzar)) cada vez; sin él, queda apagada.
- `url` es una URL absoluta de un esquema propio (no `file`, `http` ni `https`), de 1 a 2048 caracteres. **Debe:** el agente la abre **con esa app** (en macOS, `open -a <bundle> <url>`; en Windows, `ActivateForProtocol` sobre esa aplicación, o como único argumento del ejecutable de `open`), nunca con la que el sistema elija.
- **Debe:** tras abrirla con `suite.app.open`, el agente comprueba que la app quedó al frente (en macOS, con `lsappinfo front`; en Windows, el programa de la ventana del frente está en `bundle`). Si no lo está en 1,5 s (6 s si no corría), la abre una vez más, sin la `url`, que ya se entregó: el sistema puede negarle el foco a un proceso en segundo plano la primera vez. En Windows, una app que ya tiene ventana no se abre de nuevo: se restaura y se pasa al frente, salvo que haya `url`. Cada pulsación de la página de la suite y lo que dio cada apertura (al frente, a la segunda, no al frente y cuál lo estaba, o el error) quedan en su registro. Desde el agente 0.12.1.
- `keys`: modificadores y una tecla, separados por `+` o escritos con sus signos: `cmd+shift+9`, `⌘⇧9`. Modificadores: `cmd`, `shift`, `alt` (u `opt`), `ctrl`. Teclas: letras, cifras, `f1`–`f20`, `space`, `return`, `tab`, `escape`, `delete`, flechas (`left`, `right`, `up`, `down`) y los signos de un teclado US. Uno que no se lee deja el control apagado. **Debe:** mandar teclas pide el permiso de Accesibilidad para el agente. Sin él, el agente abre la app igual, lo dice en su registro y lo pide al sistema una vez por proceso. En Windows no hay permiso que pedir, y el atajo se traduce como en [Windows §4](windows-app-v1.md): ⌘ y ⌃ son Ctrl, ⌥ es Alt, `ctrl+cmd+f` es F11 y `cmd+shift+z` es Ctrl+Y; uno sin teclas allí (`cmd+q`, o `ctrl` y `cmd` juntos) deja el control apagado. El agente sólo manda las teclas si la app sigue al frente.
- Un mapeo con otra acción, o con un argumento que no es de su tabla, se ignora y el control queda apagado.
- **`fill`**, en orden, llena los `controls` de la lista que ningún mapeo usa:
  - `"with": "apps"`: un `suite.app.open` por cada app instalada que ningún mapeo abre: primero las de `order`, si lo trae (una lista de nombres del registro), en ese orden, y después las demás en orden alfabético. Un nombre de `order` que no está instalado, que un mapeo ya abre o que se repite se salta; un `order` que no es una lista de nombres deja sin leer ese `fill`. Así la persona reordena la página sin poner cada app a mano, y una app recién instalada entra sola al final. `order`, desde el agente 0.10.1.
  - `"with": "looks"`: los favoritos de cada app de `from`, en ese orden ([luces §5](nu9ve-lights-v1.md#5-biblioteca-por-capas)), sin repetir un *look* ya puesto. Un *look* puesto a mano en `mappings` cuenta como puesto.
  - Lo que sobra queda sin poner; los controles que sobran quedan apagados.
- **Debe:** el agente vuelve a leer `suite.json`, `installed/` y la biblioteca de luces cuando cambian, por eventos, como los mapas (§6).

### 12.3 Acciones de una app desde la página de la suite

- **Debe:** si la app está conectada, el agente le manda la acción en el acto con `"via":"suite"`: `{"type":"action","action":"recording.toggle","via":"suite","device":…,"control":"pad-8-8","host_ns":…}`. Es un disparo sin `value`, también para una acción `momentary` (§4). Un argumento objeto llega sólo a una app que nombró `object_arguments`.
- **Debe — con la app cerrada:** el agente la abre **oculta y sin pasarla al frente** (en macOS, `open -g -j -a <bundle>`; en Windows, la activa con el argumento `--background`), guarda la acción y se la manda cuando la app hace `hello`, si su catálogo la tiene, después del `welcome`. Espera como mucho **20 s**. Si no llega antes, la acción se pierde y el agente lo dice en su registro. Mientras espera, el control parpadea con su color. Una segunda pulsación del mismo control mientras espera no hace nada, para no encender y apagar.
- **Debe a la app:** una acción con `via: "suite"` se ejecuta como si viniera de su menú, sin diálogo (§3). En Windows, **debe** entender `--background`: arrancar sólo con su icono en la bandeja. Una app que arranca oculta para recibirla **no** abre su ventana: sigue en su barra de menús y dice `"hidden": true` en su `hello` (§7.1), así que no toma la página. Si la acción pide confirmación en el aparato (§3), la app la avisa por `states` como siempre.
- Al conectarse sin esconderse y con mapa, la app gana la página (§12.1): lo que sigue lo pinta ella.

### 12.4 Luces

- `suite.app.open`: `active` si la app está conectada al agente; `available` si no; apagado si no está instalada. Al pulsarlo parpadea **3 s** o hasta que la app se conecte, lo que pase antes: una app sin mapa nunca se conecta (§8).
- `suite.app.action`: el estado que la app conectada avisa para esa acción y ese argumento (§3); `available` si la app no está conectada; parpadea mientras espera (§12.3).
- `suite.lights.look`: `available`, con el `color` del *look* si lo trae; apagado si la app no lo ve.
- El color sale, como en §4, del `color` del mapeo; en `suite.app.open`, si no lo trae (también uno que pone `fill`), del `color` propio de la app en `installed/<app>.json` ([registro §10.1](nu9ve-registry-v1.md#101-dónde-y-qué)), para que cada app se distinga; si no hay ninguno, de `white` (en un *look*, de su `color`). La página de la suite no pide efectos. El color propio, desde el agente 0.9.0.

## Cambios

- **2026-12-24, `nu9ve agent` 0.19.0:** la superficie en Windows: el named pipe, el archivo que lo nombra y los puertos ocupados (§2.1), y abrir apps MSIX desde la página de la suite, con `--background` para abrirlas ocultas (§12.2, §12.3). Versión menor: en macOS no cambia nada.
- **2026-12-24, `nu9ve agent` 0.20.0:** en Windows, la página de la suite también abre una app sin empaquetar, con el ejecutable que su registro dice en `open` (§12.2). Versión menor: en macOS no cambia nada.
- **2026-12-17, `nu9ve agent` 0.12.1:** `suite.app.open` comprueba que la app quedó al frente y, si no, la abre una vez más (§12.2); cada pulsación de la página de la suite queda en el registro. Versión de parche: no cambia nada de lo que ven las apps.
- **2026-12-14, `nu9ve agent` 0.10.1:** `order` en el `fill` de apps (§12.2): las apps que nombra van primero, en ese orden, y las demás después, en orden alfabético. Versión menor: un agente anterior lo ignora y las pone todas en orden alfabético.
- **2026-12-14, `nu9ve agent` 0.9.0:** `hidden` (§4, §7.1): una app sin ventana suelta la página, que pasa a otra app o a la de la suite, y conserva sus zonas y las acciones de la suite; `hidden` en `hello` y en las `features` de `welcome`. Una app a la que la página de la suite manda acciones se conecta sin mapa (§8). El color propio de cada app en `suite.app.open` (§12.4, [registro §10.1](nu9ve-registry-v1.md#101-dónde-y-qué)). Versión menor: un agente anterior ignora `hidden` y `color`.
- **2026-12-13, `nu9ve agent` 0.8.0:** la página de la suite (§12): `suitePage` en `suite.json`, las acciones `suite.app.open`, `suite.app.action` y `suite.lights.look`, `via: "suite"`, el MIDI abierto también por ella (§8) y su lugar en el recorrido del control de página (§5). Versión menor: sin `suitePage`, nada cambia, y un agente anterior lo ignora.
- **2026-12-11, `nu9ve agent` 0.7.1:** con `generic`, el agente abre un aparato sin perfil y aprende sus controles; nunca un puerto de software. Versión menor.
- **2026-12-11, `nu9ve agent` 0.7.0:** los mapas con `classes` ([mapa §7](nu9ve-controller-map-v1.md#7-clases-papeles-y-mapeo-por-omisión)): el agente mapea un aparato conocido sin entrada, por su clase y la lógica por omisión. Versión menor: un mapa sin `classes` sigue igual.
- **2026-12-08, `nu9ve agent` 0.6.1:** argumentos objeto con `features: ["object_arguments"]` en `hello` y `welcome` (§4); la vida del aparato, con y sin agente (§7.1); la propuesta de páginas dentro de una app con condiciones por capacidad (§11); el cliente en Rust (C5). Versión menor: sin `features`, nada cambia.
- **2026-11-30, `nu9ve agent` 0.5.1:** el efecto `sweep` (§4.1), pedido por el usuario para «Transferir» en la compacta de nüün. Versión menor: un agente que no lo conoce contesta `effect_unknown`, y una app lo manda sólo si está en `effects` del `welcome`.
- **2026-11-29, `nu9ve agent` 0.5.0:** efectos (§4.1: `effect`, `effect_stop`, `effect_done`, `effect_unknown`, y `effects` y `fps` en `welcome`), sus capas, y el aparato que se va o sale de su modo (§4.2, `mode_ok` en `devices`). Versión menor: una app vieja no los ve, y una nueva sin `effects` en el `welcome` no los manda.
- **2026-11-28, `nu9ve agent` 0.3.1:** `pinned` en `page`; el socket aparece ya privado; regla de los mapas sin `zones`. Lo encontró Stalker en su QA de C3d.
- **2026-11-27, con C3c:** `focus` en lugar de `NSWorkspace` (decisión del usuario); `device` en `page`; `port` en `devices`; `color` en el catálogo y el orden de las luces; la ruta del socket en `engine_info`; `suite.json` en la raíz; una conexión por app. Sigue siendo `nu9ve-surface/1`: nadie la usaba.

Un tipo de mensaje o un campo opcional nuevo es una versión menor, con el estado al día en su commit. Cambiar el significado de un mensaje o las reglas de dueño de la §1 es `nu9ve-surface/2`.
