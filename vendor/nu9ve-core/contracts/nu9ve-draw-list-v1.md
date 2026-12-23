# Lista de dibujo v1

Estado: **propuesta** (2026-12-22). Un dibujo en 2D como una lista de números: quien lo calcula escribe la lista una vez y cada plataforma la pinta con su propia API gráfica. El dibujo se decide en un solo lugar, y lo que se escribe por plataforma es un reproductor chico.

**Debe** es obligatorio. **Conviene** es lo recomendado. «Escritor» es el código que produce la lista; «reproductor», el que la pinta.

## 0. Para qué y para qué no

- **Para** dibujos de vectores que cambian en cada cuadro (caminos, degradados, recortes, trazos) y que deben verse igual en todas partes.
- **Para** pasar un cuadro entre dos lenguajes sin crear objetos: es un solo bloque de memoria.
- **No** es un formato de imagen para intercambiar con otros programas ni para guardar por años: escritor y reproductor se fijan juntos.
- **No** tiene texto, imágenes, sombras difuminadas ni modos de mezcla. El escritor los resuelve antes con caminos y degradados, o falla.

## 1. La forma

Una lista es una secuencia de números de punto flotante de 32 bits (IEEE 754), uno tras otro. Cada orden es un código seguido de sus argumentos. En un archivo van en little-endian, sin encabezado.

- **Debe** terminar en la orden `0`, y nada va después.
- **Deben** ser finitos todos los números. Los códigos, índices, cuentas y colores son enteros.
- El origen está arriba a la izquierda, `x` crece a la derecha y `y` hacia abajo, en **píxeles de salida**. El tamaño del lienzo no va en la lista: se acuerda aparte.
- El lienzo empieza transparente.

## 2. Las órdenes

| Código | Orden | Argumentos |
| --- | --- | --- |
| 0 | Fin | — |
| 1 | Guardar | — |
| 2 | Restaurar | — |
| 3 | Recortar | camino, regla |
| 4 | Transformación | `a b c d e f` |
| 5 | Camino | largo, y ese número de valores (§3) |
| 6 | Degradado lineal | `x0 y0 x1 y1`, cuántas paradas, y las paradas (§4) |
| 7 | Degradado radial | `x0 y0 r0 x1 y1 r1`, cuántas paradas, y las paradas (§4) |
| 8 | Rellenar con color | camino, color, alfa, regla |
| 9 | Rellenar con degradado | camino, degradado, regla |
| 10 | Trazar con color | camino, color, alfa |
| 11 | Trazar con degradado | camino, degradado |
| 12 | Línea | grosor, remate, unión, inglete |
| 13 | Guiones | fase, cuántos largos, y los largos |
| 14 | Alfa | valor |

**Un código que el reproductor no conoce es un error.** No se salta: sin conocerlo no se sabe cuánto mide, y el dibujo saldría distinto sin que nadie lo note. Agregar una orden es una versión nueva.

### Estado

El estado es la transformación, el recorte, la línea, los guiones y el alfa. Al empezar: identidad, sin recorte, grosor 1, remate recto, unión en inglete con límite 10, sin guiones y alfa 1.

- **Guardar** apila el estado completo y **restaurar** lo recupera. Al terminar, la pila **debe** estar vacía. Los caminos y degradados no son parte del estado: siguen valiendo.
- **Recortar** cruza el recorte actual con el interior del camino. Sólo se deshace al restaurar. Un camino vacío recorta todo.
- **Debe** haber como mucho **siete** recortes a la vez, contando los de todos los estados guardados. Así un reproductor los lleva en tres bits de plantilla.
- **La transformación es completa,** no relativa a la anterior: lleva un punto `(x, y)` a `(a·x + c·y + e, b·x + d·y + f)`. **Debe** poder invertirse (`a·d − b·c` distinto de cero).
- **El alfa,** de 0 a 1, multiplica el de lo que se pinta.

### Valores

| Argumento | Valores |
| --- | --- |
| Color | Rojo × 65536 + verde × 256 + azul, cada uno de 0 a 255, en sRGB y sin premultiplicar |
| Alfa | De 0 a 1 |
| Regla | `0` devanado distinto de cero · `1` par-impar |
| Remate | `0` recto · `1` redondo · `2` cuadrado |
| Unión | `0` inglete · `1` redonda · `2` bisel |
| Grosor e inglete | Mayores que cero |
| Camino, degradado | Su número: el orden en que apareció en la lista, desde cero, cada uno en su cuenta. **Debe** haber aparecido antes de usarse |

## 3. Caminos

| Tramo | Código | Valores |
| --- | --- | --- |
| Mover | 0 | `x y` |
| Línea | 1 | `x y` |
| Cuadrática | 2 | `cx cy x y` |
| Cúbica | 3 | `c1x c1y c2x c2y x y` |
| Cerrar | 4 | — |

- El largo de la orden 5 cuenta códigos y valores. Puede ser cero.
- **Debe** empezar por «mover». Después de cerrar, el punto actual es el inicio de ese subcamino, y un tramo que siga empieza otro desde ahí.
- Los puntos están en el espacio de la transformación vigente **cuando el camino se usa**, no cuando aparece. Un mismo camino se puede usar con varias.
- Al rellenar o recortar, un subcamino abierto se cierra con una recta.
- **No debe** haber tramos de largo cero (todos sus puntos iguales al actual) ni cerrar un subcamino sin tramos: cada API los remata distinto.
- No hay arcos: el escritor los convierte en cúbicas, una por cada cuarto de vuelta o menos.

## 4. Degradados

Cada parada son tres valores: posición de 0 a 1, color y alfa. **Debe** haber al menos una, en orden de posición. Dos paradas en la misma posición son un corte.

- **Los puntos** están en el espacio de la transformación vigente al pintar, como los del camino.
- **Se interpola sin premultiplicar,** componente a componente y en sRGB: entre un rojo transparente y un azul opaco, a la mitad hay un morado a medio alfa. Una API que interpola premultiplicado **debe** agregar paradas intermedias donde cambia el alfa.
- **Sigue más allá de sus extremos** con el color de la primera y de la última parada.
- **Lineal:** la posición de un punto es su proyección en la recta de `(x0, y0)` a `(x1, y1)`. Si son el mismo punto, no pinta nada.
- **Radial:** entre dos círculos, con radios de cero en adelante. Un punto toma la posición `t` más grande cuyo círculo pasa por él, con centro y radio interpolados (o extrapolados) y radio de cero en adelante; si no hay ninguna, ahí no se pinta. Dos círculos iguales no pintan nada.

## 5. Pintar

- Cada relleno o trazo se compone sobre lo anterior con «origen encima», en los valores de sRGB, sin pasar a luz lineal.
- **El trazo se calcula en el espacio del camino y después se transforma:** con una escala desigual, el grosor también se deforma. El trazo entero es una sola figura: donde se cruza consigo mismo no se pinta dos veces.
- **La unión en inglete** pasa a bisel cuando el largo del inglete entre el grosor supera el límite.
- **Los guiones** alternan pintado y hueco, en el espacio del camino, y empiezan de nuevo en cada subcamino. La cuenta **debe** ser par y ningún largo negativo; cero largos es línea continua, y si hay largos alguno es mayor que cero. La fase es cuánto del patrón ya pasó al empezar.
- **El borde se suaviza** como sepa cada API. Es la única diferencia que se espera, y la mide la tolerancia de §8.

## 6. El escritor

- **Debe** emitir un cambio de estado sólo si algo se va a pintar o recortar con él. **Conviene** que guarde sólo alrededor de un recorte, y que numere una vez el camino y el degradado que repite.
- **No debe** emitir lo que no pinta nada: alfa cero, camino vacío, transformación que no se invierte.
- **Debe** fallar si le piden algo que la lista no puede decir (texto, sombra, mezcla), en vez de omitirlo.
- **Conviene** que redondee a 11 decimales lo que den las funciones trascendentes (`sin`, `cos`, `tan`, `acos`, `atan2`): no dan el mismo último dígito en todos los motores, y así la misma entrada da los mismos bytes.

## 7. Lo que rechaza el reproductor

**Debe** comprobar la lista entera antes de pintar, y no pintar nada si algo falla. Dice el primer problema y la posición del código de esa orden.

| Problema | Cuándo |
| --- | --- |
| `unknown_code` | El código no está en §2 |
| `truncated` | Faltan argumentos, o la lista no termina en fin |
| `bad_value` | Un valor fuera de lo que piden §1 a §5, incluidos los tramos de un camino |
| `unknown_path` · `unknown_gradient` | Se usa un número que no ha aparecido |
| `unbalanced` | Restaurar sin haber guardado, o terminar con algo guardado |
| `too_deep` | Un octavo recorte a la vez |
| `trailing` | Hay números después del fin |

No comprueba los tramos de largo cero (§3) ni lo que es sólo consejo.

## 8. Ejemplos y tolerancia

[`data/draw-list-examples-v1.json`](../data/draw-list-examples-v1.json) y una imagen por ejemplo en [`data/draw-list-examples-v1/`](../data/draw-list-examples-v1).

- `valid`: el tamaño en píxeles; `calls`, el dibujo como llamadas a un contexto 2D de canvas; `list`, lo que **debe** emitir la grabadora con esas llamadas, y su imagen, que **debe** dar todo reproductor dentro de la tolerancia. Las imágenes son RGBA de 8 bits sin premultiplicar.
- `invalid`: listas que se rechazan, con su problema y su posición.

Las imágenes las pinta [`scripts/draw-list-examples.py`](../scripts/draw-list-examples.py), que es la referencia: calcula la cobertura de cada píxel en Python puro, sin ninguna API gráfica.

**Cómo se compara.** Se mide con las dos imágenes sobre blanco y sobre negro:

- **Distintos:** de los píxeles que alguna de las dos pinta, cuántos se apartan más de 32 de 255 en algún canal, sobre blanco o sobre negro. Como mucho el **2 %**.
- **Parecido:** el SSIM medio de la luminancia (0,299 · 0,587 · 0,114) sobre blanco, en ventanas de 8 × 8 cada 4 píxeles, con constantes 6,5025 y 58,5225, sin contar las ventanas en que las dos son un mismo blanco. Al menos **0,98**.

El ejemplo que necesita otra tolerancia la lleva en su `tolerance`.

## 9. Piezas

| Pieza | Qué es |
| --- | --- |
| [`ts/nu9ve-draw-list`](../ts/nu9ve-draw-list) | La grabadora: un contexto 2D de canvas que, en vez de pintar, emite la lista |
| `Nu9veDrawList` ([`swift/`](../swift/README.md)) | El lector, y los reproductores de CoreGraphics y de Metal; macOS e iOS |
| `Nu9ve.Drawing` ([`windows/`](../windows/README.md#dibujos)) | El lector (`DrawList`, en `Nu9ve.Core.Portable`) y el reproductor de Direct2D (`DrawListCanvas`), con tarjeta de video o sin ella; Windows |
| `nu9ve-draw-list` y `nu9ve-draw-list-canvas` ([`kotlin/`](../kotlin/README.md#los-dibujos-en-un-android)) | El lector, en Kotlin puro, y el reproductor de `Canvas`; Android 12 o posterior |
