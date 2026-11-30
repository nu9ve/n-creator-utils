# Efectos en el controlador: animaciones que dibuja el agente

Propuesta del 2026-11-29, desde una idea del usuario para nüün. Pide una versión menor de [`nu9ve-surface-v1`](../contracts/nu9ve-surface-v1.md) y de [`nu9ve-controller-map-v1`](../contracts/nu9ve-controller-map-v1.md). El orden y los encargos están en la §7.

## 1. Qué se quiere

nüün al frente, en el inicio: en la esquina de arriba a la derecha del Launchpad se enciende un botón del color del tema, «Poner al día». A su alrededor, en ese cuadrante, hay partículas: más vivas cuanto más haya por poner al día. Sin nada pendiente, el botón queda tenue y sin partículas.

- Al pulsarlo, pide confirmación y las partículas se juntan, más controladas.
- Mientras corre, todo el Launchpad tiene un brillo suave que sigue el avance.
- Al terminar hay una animación de cierre, y el botón vuelve a esperar.

Todo esto convive con Stalker: si graba, su zona (Record, Click) sigue siendo suya y nada la tapa.

Tiene que aguantar lo que pasa en la vida real:

- el aparato apagado o desconectado, que después se conecta;
- el agente que se reinicia;
- una app que se cae;
- el Launchpad en otro modo (Live, Note), que después vuelve a Programmer.

En cualquiera de esos casos, cuando todo vuelve a estar bien, el aparato muestra lo correcto sin que nadie haga nada.

## 2. Qué hay hoy

| Hay | Falta |
| --- | --- |
| Una luz por acción del mapa, por estado (`off`, `available`, `active`, `warning`), con color exacto desde el 2026-11-29 (`rgb`, [mapa §2](../contracts/nu9ve-controller-map-v1.md#2-luces-que-pide-una-app)) | **Luces decorativas:** una app sólo enciende los controles que su mapa asigna a una acción |
| Parpadeo y pulso que el aparato anima solo (Launchpad, SysEx `23` y `28`), y parpadeo por software sólo cuando hace falta | **Tiempo:** cuadros, partículas, transiciones, animaciones de una vez |
| `LightBoard` manda sólo lo que cambió; `forget` vuelve a mandar `init` y todo al reconectar | **Modo:** el agente no se entera si el Launchpad sale de Programmer a mano; sólo recibe mensajes de canal, no SysEx |
| Página de la app al frente, zonas que siguen a la grabación de Stalker ([surface §5](../contracts/nu9ve-surface-v1.md#5-páginas-zonas-y-modos)) | **nüün como cliente:** hoy sólo lee los mapas para su vista «Controladores»; no tiene catálogo ni luces |

## 3. La idea: el efecto es un dato y lo dibuja el agente

Una app al fondo se frena: macOS la duerme, y sus mensajes llegarían a saltos. El agente es el único dueño del aparato, tiene un solo reloj y ya decide qué se ve. Por eso **la app declara un efecto una vez y el agente dibuja los cuadros.** La app cambia el efecto sólo cuando cambia su sentido (más energía, otra fase), no a cada cuadro.

### 3.1 Capas

De abajo hacia arriba, en cada control:

1. **Efectos** de la app que tiene la página, en el orden en que los pidió.
2. **Luces de acción** de esa app (§3 de surface).
3. **Zonas** de otras apps (surface §5): la grabación de Stalker, siempre arriba.
4. **El control de página** (blanco, surface §5).

**Debe:** un efecto nunca pinta un control que una capa de arriba ocupa con una luz encendida. Tampoco pinta los de una zona de otra app, aunque su luz esté apagada. Un efecto de una app sin la página no se ve. Si la app recupera la página, el efecto vuelve en la fase en que va, sin empezar de cero.

### 3.2 Mensaje nuevo

App → agente, versión menor de surface §4:

```json
{"type":"effect","id":"catchup","kind":"particles","anchor":"pad-1-8","region":"quadrant",
 "color":"cyan","rgb":"#3fa9f5","energy":0.7}
{"type":"effect","id":"catchup","kind":"converge","anchor":"pad-1-8","region":"quadrant","color":"cyan","rgb":"#3fa9f5"}
{"type":"effect","id":"glow","kind":"glow","region":"all","color":"cyan","rgb":"#3fa9f5","level":0.35}
{"type":"effect","id":"done","kind":"finish","anchor":"pad-1-8","region":"all","color":"cyan","once":true}
{"type":"effect_stop","id":"glow"}
```

- `id`: de la app. Un `effect` con un `id` vivo lo **reemplaza** sin cortar. El agente funde el cambio en 300 ms y conserva la fase de las partículas.
- `kind`: uno de los efectos de fábrica (§3.3). Un `kind` que el agente no conoce se ignora, y el agente contesta `effect_unknown` con el `id`.
- `region`: `quadrant` (el cuadrante de la rejilla que contiene a `anchor`), `ring` (los vecinos de `anchor` a una o dos casillas), `all` (toda la rejilla y los botones con luz) o una lista de controles.
- `anchor`: un control del perfil. Puede ser también el de una acción de la app.
- `color` y `rgb`: como en una luz (mapa §2). `energy` (0–1) dice cuánta vida tiene el efecto, y `level` (0–1) cuánto brilla. `once: true` dice que se dibuja una vez y se quita solo, y entonces el agente avisa `effect_done`.
- **Debe:** al irse la app (`bye`, cierre del socket o latido perdido), sus efectos se quitan.

Agente → app: `{"type":"effect_done","id":"done"}` y `{"type":"effect_unknown","id":"…"}`. El `welcome` gana `effects: ["breathe","particles","converge","glow","burst","finish"]` y `fps`, para que la app sepa qué puede pedir. Sin ese campo (agente viejo), la app no manda efectos y se queda con sus luces de acción.

### 3.3 Efectos de fábrica

Funciones puras de `(tiempo, semilla, parámetros, cara del aparato)` a una luz por control. No hay azar fuera de la semilla, que sale del `id`. Así se prueban con vectores, como los de `controller-vectors-v1.json`.

| `kind` | Qué se ve | Para |
| --- | --- | --- |
| `breathe` | La región sube y baja despacio entre tenue y `level` | Reposo |
| `particles` | Chispas que nacen cerca de `anchor` y se alejan por la región, se apagan con estela. Su número y velocidad crecen con `energy`; con `energy` 0 no hay ninguna | «Hay algo por hacer» |
| `converge` | Las partículas vuelven hacia `anchor`, más lentas y ordenadas | Esperando confirmación |
| `glow` | Toda la región a `level`, con una onda lenta | Mientras corre |
| `burst` | Un anillo que sale de `anchor` una vez | Confirmado |
| `finish` | Un barrido de la región que termina en `anchor` y se apaga | Terminó |

Los colores salen de `rgb` si el perfil lo dibuja ([mapa §1](../contracts/nu9ve-controller-map-v1.md#1-perfil-físico-v2), `feedback.rgb`) y, si no, de la paleta, con `.dim` para lo tenue. Un aparato `onOff` sólo ve encendido o apagado, y los efectos se reducen a `breathe` y `finish`.

### 3.4 Eficiencia

- **Cuadros:** 30 por segundo como máximo (`fps` en `welcome`). Por cuadro se manda sólo lo que cambió (la misma diferencia de `LightBoard`). El temporizador corre sólo mientras haya un efecto visible; si no, se apaga, como hoy el parpadeo.
- **Mensajes juntos:** si el perfil sabe encender varios LEDs en un mensaje, un cuadro es uno solo. Se declara con `feedback.rgbBatch` o `feedback.paletteBatch`, versión menor de mapa §1. El Launchpad Pro parece aceptar varios LEDs por SysEx; **a confirmar** con su manual de programación y en el aparato. Sin eso, un mensaje por LED. Con 20 pads cambiando, son unos 240 bytes por cuadro: nada para MIDI por USB.
- **Debe:** una luz de acción que cambia se manda en el siguiente cuadro, como mucho 33 ms después, nunca detrás de una cola de efectos. Una acción del aparato nunca espera a que se dibuje un cuadro.
- **Debe:** si la salida al aparato se atrasa (el envío tarda más que un cuadro), el agente salta cuadros, no los encola.

## 4. Robustez

| Pasa | Qué hace el agente |
| --- | --- |
| El aparato no está al arrancar | Nada que dibujar. Los efectos siguen vivos en el modelo con su reloj; al aparecer el puerto, `init`, todo apagado y el cuadro de ese momento |
| Se desconecta o se apaga | Deja de mandar; el estado y los efectos siguen. Al volver, como arriba |
| El agente se reinicia | Las apps reconectan (surface §7) y vuelven a mandar `hello`, estados y efectos. La app guarda qué efectos tiene puestos para mandarlos otra vez |
| Una app se cae | Sus luces y efectos se van con su conexión; la página pasa a otra |
| **El Launchpad sale de Programmer** (a mano, desde Setup) | Lo detecta de dos maneras: (1) llega una nota o un CC que no es de ningún control del perfil y que no es de los dos o tres que el modo Live también manda igual; (2) si el aparato lo dice por SysEx, la respuesta a una consulta de modo. Con cualquiera, vuelve a mandar `init` y redibuja todo, como mucho una vez cada 2 s para no pelear con la persona. Mientras el aparato siga fuera de Programmer, las luces no se ven bien y las acciones no llegan: el configurador lo dice («El Launchpad no está en modo Programmer») |
| Vuelve a Programmer | La primera nota de Programmer que llega dispara el mismo redibujo, y el aparato queda al día |

- **Para la sesión que lo implemente:** comprobar en el manual de programación del Launchpad Pro y en el aparato:
  - si hay consulta de modo por SysEx y qué responde;
  - qué manda al cambiar de modo;
  - si al volver a Programmer conserva las luces.

  Para leer SysEx, `nu9ve-midi` necesita entregar esos mensajes de entrada (hoy `PortEvent::Message` es sólo de canal): es un cambio propio del crate, con su prueba.
- **Debe:** nada de esto sondea el aparato más de una vez cada 2 s, y sólo mientras alguna app tenga mapa para él.

## 5. Reglas para nüün y Stalker

- **nüün** se hace cliente de surface (`SurfaceClient`):
  - catálogo `catchup.start` («Poner al día») con su color del tema en `rgb` y el más cercano en `color`;
  - mapa de fábrica en `pad-1-8` (arriba a la derecha de la rejilla) y efectos sobre el cuadrante de arriba a la derecha (4×4);
  - `focus` al pasar al frente, como pide surface §5.
- **El ciclo**, con las luces de acción y los efectos que manda nüün:

  | Estado de nüün | Acción `catchup.start` | Efectos |
  | --- | --- | --- |
  | En el inicio, nada pendiente | `available` (tenue) | `breathe` muy bajo sobre `ring`, o nada |
  | En el inicio, algo pendiente | `available` con `motion: pulse` | `particles` en `quadrant`, `energy` según lo pendiente |
  | Primera pulsación | `warning` (surface §3: espera la segunda, 4 s) | `converge` |
  | Confirmado y corriendo | `active` | `burst` una vez, después `glow` sobre `all` con `level` que sigue `action_progress` ([`nu9ve-action-v1`](../contracts/nu9ve-action-v1.md)) |
  | Terminó | vuelve a `available` | `finish` una vez y vuelta al inicio, con la energía recalculada |
  | Falló | `warning` breve, después `available` | `effect_stop` de todo; nada de festejo |
  | Fuera del inicio | `off` | `effect_stop` de todo |

- **Energía (por omisión):** `min(1, pendientes / 200)`, con «pendientes» los archivos de las tarjetas conectadas que «Poner al día» copiaría. Con 0, sin partículas. nüün ya lo sabe al mostrar el inicio.
- **Stalker grabando:** su zona gana siempre (§3.1). **Por omisión**, mientras la señal de grabación dice `capturing`, los efectos de las demás apps bajan a la mitad de brillo y `particles` a un cuarto de su energía. Así el cuarto no destella en la toma, y el botón de nüün sigue claro.
- **Sin agente (modo directo):** no hay efectos; nüün muestra sólo su luz de acción. Los efectos son del agente.

## 6. Decisiones por omisión

El usuario pidió empezar (2026-11-29). Estas son las que usa la implementación mientras no diga otra cosa; cada una se cambia en un lugar:

1. El botón es `pad-1-8` y el cuadrante es el 4×4 de arriba a la derecha.
2. Con Stalker grabando, los efectos se atenúan (§5), no se apagan.
3. Efectos sólo con el agente.
4. La energía cuenta archivos pendientes (§5).
5. 30 cuadros por segundo como máximo; el cambio de un efecto se funde en 300 ms.

## 7. Orden y encargos

| Paso | Qué | Dónde | Cierre |
| --- | --- | --- | --- |
| E0 | **Hecho el 2026-11-29.** Esta propuesta; la versión menor de surface §4 (`effect`, `effect_stop`, `effect_done`, `effect_unknown`, `effects` y `fps` en `welcome`) y de mapa §1 (`rgbBatch`, `paletteBatch`, y cómo se reconoce el modo, por perfil) | Core | Contratos con sus ejemplos |
| E1 | **Hecho el 2026-11-29** (agente 0.5.0, `nu9ve-midi` 0.2.0; falta la prueba a mano de la §9). El agente: capa de efectos con sus reglas (§3.1), los seis efectos (§3.3) como funciones puras con vectores, el temporizador sólo con efectos visibles, la diferencia por cuadro, mensajes juntos si el perfil los tiene, y la robustez de la §4 (reconexión, reinicio y modo). `SurfaceClient` en Swift: `effect`, `stopEffect`, `effects` y `fps` del `welcome`, y volver a mandar los efectos al reconectar. Agente 0.5.0 | Core | Pruebas con el MIDI falso de `tests/surface.rs`: un efecto que corre y se detiene, capas contra una zona de grabación, aparato que se va y vuelve, salida de Programmer simulada. A mano con el Launchpad: se ve, no se traba y vuelve tras desconectarlo y cambiar de modo |
| E2 | nüün: cliente de surface con `catchup.start`, su mapa de fábrica, `focus` y el ciclo de la §5 | nüün | Con el Launchpad: el ciclo completo, con Stalker grabando a la vez |
| E3 | Que otra app use un efecto (Stalker al empezar a grabar: `burst` sobre Record), para que la pieza tenga dos usuarios | Stalker | — |

Cada sesión deja su informe y su fila en [adopción](adoption.md#nu9ve-surface-v1).

## 8. Lo que quedó de E0 y E1 (2026-11-29)

- **Del manual** (*Programmer's Reference Guide* 1.01): `0Ah` y `0Bh` aceptan hasta 97 y 78 LEDs por mensaje, con el número de Programmer en cualquier modo; el aparato devuelve `2Dh <modo>` (01h Standalone) y `2Fh <modo de la rejilla>` (03h Programmer). **El manual no dice cómo se piden**: el perfil manda `2Dh` y `2Fh` sin datos, como otros Launchpad. Si el aparato no contesta, nada se rompe: el agente da el modo por recuperado tras su redibujo y sigue mirando las notas que no son de ningún control.
- **Decisiones de la implementación:** `quadrant` sale de la rejilla del ancla (sus controles del mismo `kind` y canal), sin campo nuevo en el perfil. Las partículas vuelan hacia controles de la región, para que se vean aunque el ancla esté en una esquina. `effect_stop` corta en el acto (sólo el reemplazo se funde). Un `once` que reemplaza a otro empieza su ciclo de nuevo; los demás conservan el reloj. El agente no guarda efectos: tras un reinicio, la app los vuelve a mandar (`SurfaceClient` lo hace solo, salvo los `once`). Mientras el aparato está fuera de su modo, el agente no manda acciones.
- **Si `0Ah` u `0Bh` no funcionan en el aparato:** se quitan `paletteBatch` o `rgbBatch` del perfil y el agente vuelve a un mensaje por luz, sin otro cambio.

**2026-11-30, `sweep`:** el efecto de líneas que pidió el usuario para «Transferir» en la compacta de nüün (antes `converge` y `glow`). Decisión del usuario el mismo día: se llama `sweep` y corre en ciclo (2 s), con `level` como brillo y sin avance 0–1. Va en el agente 0.5.1, con su referencia en `scripts/effect-vectors.py` y sus cuadros en los vectores; `SurfaceClient.Effect.Kind.sweep` en Swift.

## 9. Lo que falta ver a mano con el Launchpad Pro

Con un agente de QA (`NU9VE_AGENT_DIR` y `NU9VE_DEVICE_FILE` en una carpeta propia, sin tocar el instalado) y una app con mapa para el Launchpad:

1. Al conectar, todo apagado de un mensaje (`0Ah`) y las luces de acción; un efecto `particles` en el cuadrante de arriba a la derecha se ve fluido y no tapa `pad-1-8`.
2. `glow` en `all` con color exacto (`0Bh`): el color es el pedido y no parpadea.
3. Desenchufar y volver a enchufar con un efecto vivo: vuelve solo, en su fase.
4. Cambiar a Note desde Setup y tocar pads: el agente lo devuelve a Programmer como mucho cada 2 s, y `devices` dice `mode_ok`. Anotar si el aparato contesta `2Dh`/`2Fh`, si manda algo solo al cambiar de modo y si conserva las luces al volver.
5. Con Stalker grabando: su zona queda suya y los efectos bajan a la mitad.

## 10. Preguntas abiertas

1. Si un efecto debería poder seguir el ritmo (BPM de `nu9ve-music`, para curado y SoundBender). No frena E1: `kind` queda abierto.
2. Si las luces de la sala ([luces](lights-next.md)) siguen al controlador en el ciclo de nüün (un destello al terminar). Sería un *look* de la capa de nüün, no parte de este efecto.
