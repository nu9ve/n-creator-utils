# Transcripción v1

Estado: **borrador** (2026-12-13). Define cómo se guarda lo que dijo una grabación: el texto, las palabras con sus tiempos, los segmentos y los eventos de audio, en un archivo que cualquier app de la suite lee igual, venga de un motor local, de uno en la nube o del sistema. Define también la **forma normal**, que convierte la salida de cualquier motor en algo ordenado y dentro del audio, y las líneas de subtítulos en vivo. La referencia es [`scripts/transcript-examples.py`](../scripts/transcript-examples.py); en Swift, `Nu9veTranscript`; en Kotlin, [`nu9ve-transcript`](../kotlin/README.md); en Rust, [`nu9ve-transcript`](../rust/nu9ve-transcript/). Ejemplos y vectores: [`data/transcript-examples-v1.json`](../data/transcript-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Escritor» es quien guarda una transcripción; «lector», quien la usa.

## 0. Para qué y para qué no

- **Para** que una nota de voz, un clip o una sesión tengan una transcripción que entienden todas las apps: para subtítulos, búsqueda, cortes o para dársela a un modelo.
- **Para** cambiar de motor (otro modelo, otro proveedor) sin cambiar a los lectores: lo propio de cada motor se queda en el escritor.
- **No** es un formato de subtítulos con estilo: cómo se ve un subtítulo (marcas, variantes, cortes de línea) es de cada app, que lo guarda en sus propios campos (§2.3).
- **No** dice qué motor usar ni en qué idioma se habla: eso viene de los ajustes de la app y del catálogo de modelos.
- **No** guarda el audio. Un elemento ([elementos v1](nu9ve-items-v1.md)) apunta al audio y a la transcripción con `files` (§5).

## 1. El archivo

Un documento JSON (UTF-8, sin BOM) por transcripción, de hasta **64 MiB**. Sin nombre ni carpeta fija: va donde lo guarda su escritor, y quien lo necesita lo encuentra por la ruta que da un elemento o el proyecto de la app.

- **Debe:** escribirse entero y de una vez (escribir a un temporal y renombrar), con los permisos del [registro §5](nu9ve-registry-v1.md#5-escribir-reemplazar-borrar) si guarda algo personal.
- **Conviene:** `<nombre>.transcript.json` junto al audio.

## 2. Un documento

```json
{
  "contract": "nu9ve-transcript/1",
  "language": "es-MX",
  "provider": "qwen3_asr_mlx",
  "model": "mlx-community/Qwen3-ASR-1.7B-8bit",
  "revision": null,
  "epoch_us": 1765648931000000,
  "duration": 4.2,
  "text": "Hola, esto es una nota.",
  "words": [
    {"start": 0.12, "end": 0.5, "word": "Hola,", "confidence": 0.98},
    {"start": 0.6, "end": 0.8, "word": "esto", "confidence": 0.95}
  ],
  "segments": [{"start": 0.12, "end": 1.6, "text": "Hola, esto es una nota."}],
  "events": [{"start": 2.0, "end": 2.5, "kind": "laughter", "text": "[risas]"}]
}
```

### 2.1 Campos

| Campo | Obligatorio | Qué es |
| --- | --- | --- |
| `contract` | Sí | `nu9ve-transcript/1` |
| `duration` | Sí | Segundos del audio transcrito, número finito ≥ 0. `0` si no se sabe |
| `text` | Sí | El texto entero, que puede tener saltos de línea. Puede ser `""` |
| `words` | Sí | Las palabras con tiempo (§2.2), en orden. `[]` si el motor no da tiempos por palabra |
| `segments` | Sí | Frases o tramos con tiempo (§2.2), en orden |
| `events` | No | Lo que suena y no es habla (risa, música, ruido), con `kind` (§2.2). Ausente vale `[]` |
| `language` | No | El idioma que se habló, BCP 47 (`es`, `es-MX`): `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`. El que se pidió o el que detectó el motor |
| `provider` | No | El motor o servicio, `^[a-z][a-z0-9_]{0,63}$` (`qwen3_asr_mlx`, `apple_speech`, `elevenlabs`) |
| `model` | No | El modelo, como lo nombra su proveedor: 1 a 256 caracteres, sin control |
| `revision` | No | La versión del modelo o de sus pesos: 1 a 128 caracteres, sin control |
| `epoch_us` | No | El instante del segundo 0 del audio con el reloj de la [grabación §5](nu9ve-recording-v1.md#5-reloj-alinear-otra-línea-de-tiempo), en µs, entero de 0 a 2⁵³−1. Con él, la palabra en `start` cae en `epoch_us + start × 1 000 000` del reloj de una sesión |

Los opcionales pueden ser `null`, que vale lo mismo que ausentes.

### 2.2 Filas

Las tres listas tienen filas con el mismo esqueleto:

| Campo | Palabras | Segmentos | Eventos | Qué es |
| --- | --- | --- | --- | --- |
| `start`, `end` | Sí | Sí | Sí | Segundos desde el inicio del audio, números finitos (un entero vale) |
| `word` | Sí | | | La palabra, con su puntuación pegada |
| `text` | | Sí | Sí | El texto del segmento o del evento |
| `kind` | | | Sí | Qué suena: hasta 64 caracteres, sin control. Conviene en minúsculas y en inglés (`laughter`, `music`, `noise`, `audio_event`) |
| `confidence` | No | No | No | De 0 a 1 |
| `speaker_id` | No | No | No | Quién habla: 1 a 64 caracteres, sin control. Sólo distingue voces dentro de esta transcripción |

### 2.3 Lo que el contrato no nombra

- **Debe:** un lector ignora los campos que no conoce, arriba y en cada fila.
- **Debe:** quien reescribe una transcripción ajena (al normalizarla, por ejemplo) conserva esos campos tal cual.
- **Conviene:** lo propio de una app en un campo `x-<app>` arriba (`"x-example-app": {...}`), para que no choque con una versión futura del contrato. Los campos sueltos que ya existen pueden quedarse mientras la app migra.

### 2.4 Validar

Un documento vale si pasa estas comprobaciones en este orden; la primera que falla da el código:

| Código | Cuándo |
| --- | --- |
| `too_large` | Más de 64 MiB |
| `bom` | Empieza con BOM |
| `not_json` | No es JSON (o trae `NaN`, `Infinity`) |
| `not_object` | No es un objeto |
| `missing_<campo>` | Falta `contract`, `duration`, `text`, `words` o `segments`, en ese orden |
| `unknown_contract` | `contract` no es `nu9ve-transcript/1` |
| `bad_duration` | No es un número finito ≥ 0 (un booleano no es número) |
| `bad_language`, `bad_provider`, `bad_model`, `bad_revision`, `bad_epoch` | El opcional no cumple §2.1 |
| `bad_text` | `text` no es texto |
| `bad_words`, `bad_segments`, `bad_events` | No es una lista, o una fila no es un objeto con lo que pide §2.2 |
| `not_canonical` | Pasa todo lo anterior pero no está en forma normal (§3) |

- **Debe:** un escritor guarda sólo documentos que dan `null`: normaliza antes de escribir.
- **Debe:** un lector que recibe `not_canonical` usa la forma normal del documento (§3) en vez de rechazarlo. Los demás códigos lo rechazan.

## 3. La forma normal

Se aplica a un documento que pasa §2.4 hasta `bad_events`:

1. **Texto de una palabra o de un segmento:** cada carácter de control (U+0000–U+001F, U+007F–U+009F) pasa a espacio; después se recortan los dos extremos de los caracteres con la propiedad `White_Space` de Unicode (U+0009–U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000–U+200A, U+2028, U+2029, U+202F, U+205F, U+3000). Nada más: los espacios de en medio quedan.
2. **Tiempos:** con `d = duration`,

   ```text
   start = max(0, start)
   end   = max(start + 0.001, end)
   si d > 0:
     start = min(start, d)                    // en un evento: min(start, max(0, d − 0.001))
     end   = min(max(start + 0.001, end), d)
   ```

   Son operaciones de doble precisión (IEEE 754) en este orden, para que todos den los mismos bits.

3. **Orden:** después, las filas de cada lista se ordenan por los `start` y `end` ya acotados. **Estable:** filas con los mismos tiempos guardan el orden en que venían. Acotar antes de ordenar hace que la forma normal de una forma normal sea ella misma.
4. **Descartar:** una palabra o un segmento cuyo texto queda vacío o cuyo `end ≤ start` sale de la lista.
5. **Segmentos de palabras:** si no queda ningún segmento y sí palabras, los segmentos se arman con las palabras en orden: una palabra empieza un segmento nuevo si `start − end de la anterior > 0.9` o si `end − start de la primera del segmento > 8.0`. Cada segmento lleva `start` de su primera palabra, `end` de la última y `text` de las palabras unidas por un espacio y recortadas como en el paso 1. Sin `confidence` ni `speaker_id`.
6. **Texto entero:** como en el paso 1, pero `\n`, `\r` y `\t` se quedan. Si queda vacío, es el `text` de los segmentos unidos por un espacio, recortado.
7. **Eventos:** ausentes o `null` pasan a `[]`. Un evento sólo pasa por los pasos 2 y 3 (acotado con su regla y ordenado): su `text` y su `kind` se quedan como vienen (el motor puede marcar así lo que oyó), y sale de la lista sólo si su texto, limpiado como en el paso 1, queda vacío.

Lo demás del documento y de cada fila (incluidos los campos de §2.3) queda igual. La forma normal de un documento en forma normal es él mismo.

- **Debe:** al comparar, los números valen por su valor (`1` es igual a `1.0`), y un `events` ausente es igual a `[]`.

## 4. Subtítulos en vivo: `captions.ndjson`

Mientras alguien habla, el motor en vivo escribe una línea por cambio. Un visor (la cámara virtual, una ventana) lee las líneas en orden.

```text
{"t":1.25,"u":0,"kind":"partial","text":"hola"}
{"t":2.0,"u":0,"kind":"final","text":"Hola, ¿qué tal?"}
{"t":2.4,"u":1,"kind":"partial","text":"bien"}
```

| Campo | Qué es |
| --- | --- |
| `t` | Segundos desde el inicio, número finito ≥ 0. Con el `epoch_us` de la transcripción que la sigue, cae en el mismo reloj |
| `u` | El número del enunciado, entero de 0 a 2⁵³−1, que crece |
| `kind` | `partial`: el texto de `u` hasta ahora, que el siguiente reemplaza. `final`: el texto de `u` ya cerrado |
| `text` | Sin caracteres de control. Un `partial` puede ser `""` |

- **Validar**, en orden: `too_large` (más de 16 KiB sin el salto de línea), `not_json`, `not_object`, `missing_t`, `missing_u`, `missing_kind`, `missing_text`, `bad_t`, `bad_u`, `bad_kind`, `bad_text`.
- **Debe, el visor:** se salta las líneas inválidas. Un `final` cierra su `u`: lo que llegue después con ese `u` se ignora. Un `partial` reemplaza al que se muestra si su `u` es igual o mayor. Muestra los `final` en orden de `u` y, después, el `partial` abierto si lo hay.
- **Debe, el escritor:** agrega líneas, nunca reescribe las de antes, y no escribe un `final` dos veces para el mismo `u`.
- **Conviene:** al terminar, el escritor guarda también la transcripción entera (§2) con los `final` como segmentos, para que la vea quien no estuvo en vivo.

## 5. Con un elemento

Una nota de voz ([elementos v1 §2.2](nu9ve-items-v1.md)) nombra sus archivos en `files`: el audio con `role: "audio"` y la transcripción con `role: "transcript"`. El `body.transcript` de la nota repite `model`, `revision` y si es `final` (`false` mientras falte la pasada de calidad), para mostrar la lista sin abrir el archivo.

## 6. Privacidad

Una transcripción es lo que dijo una persona: tiene la privacidad del elemento o del proyecto que la nombra, y nunca sale de la máquina por su cuenta.

## 7. Ejemplos

[`data/transcript-examples-v1.json`](../data/transcript-examples-v1.json), que escribe y comprueba `python3 -I scripts/transcript-examples.py --check`:

- `records`: documentos como texto, con su código (`null` es válido y en forma normal). El marcador `@PAD@` se reemplaza por `pad` veces `a` antes de leer.
- `normals`: documentos que sólo fallan en la forma normal, con su forma normal: orden, tiempos fuera del audio, filas vacías, controles, segmentos armados por pausa y por largo, el texto desde los segmentos, eventos al final y campos ajenos que se quedan.
- `captions`: líneas de `captions.ndjson` con su código.
- `views`: lo que muestra un visor después de leer unas líneas en orden.

## 8. Adopción

- **Un escritor nuevo** (una app que transcribe por primera vez) escribe este formato desde el principio, con la forma normal antes de guardar.
- **Un escritor con formato propio** puede seguir leyendo el suyo y adoptar este al escribir: si su formato ya es un superconjunto (mismos nombres de campos y de filas), basta con agregar `contract` y mover lo propio a §2.3.
- **En Swift**, `Nu9veTranscript` valida, normaliza y lee subtítulos, y `Nu9veSpeech` escribe en vivo. **En Rust**, `nu9ve-transcript` hace lo mismo que `Nu9veTranscript`, y el agente transcribe una grabación con un modelo local ([voz a texto](nu9ve-speech-v1.md)).

## 9. Lo abierto

- El id del modelo es el del [catálogo](nu9ve-speech-v1.md#2-el-catálogo) cuando transcribe el agente; en un motor propio de la app, `provider` y `model` como los nombra el motor.
- Si una transcripción de varios canales (dos micrófonos) es un documento con `channel` en cada palabra o un documento por canal.
- Las marcas de edición (lo que se corta, lo que se resalta) quedan en cada app hasta que dos las compartan.
