# Trabajador de separación de stems v1

Estado: **propuesta** desde el 2026-12-07. Define el **trabajador de Python** que separa una pista en stems para una app: cómo se lanza, qué contesta al sondeo, qué líneas escribe mientras trabaja, cómo termina y qué deja en su carpeta. La referencia es [`python/nu9ve-stems-worker/nu9ve_stems_worker.py`](../python/nu9ve-stems-worker/nu9ve_stems_worker.py); en Rust lo lanza y lo lee [`nu9ve-stems`](../rust/nu9ve-stems/) (`separate_worker`). Ejemplos y vectores: [`data/stems-worker-examples-v1.json`](../data/stems-worker-examples-v1.json), escritos por [`scripts/stems-worker-examples.py`](../scripts/stems-worker-examples.py).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Trabajador» es el script; «lanzador», el proceso de la app que lo corre y lee; «salida», la carpeta `--output`.

## 0. Para qué y para qué no

- **Para** que una app separe stems con el Python que la persona ya tiene, sin enlazar Python ni distribuir modelos, y que todas lean el progreso y el resultado igual.
- **Motores:** `demucs-mlx` (Demucs en Metal, sólo Apple Silicon), `demucs` (Demucs 4 en PyTorch: CUDA, MPS o CPU) y `mlx-audio-separator` (Mel-Band RoFormer de voz e instrumental, sólo Apple Silicon). Son paquetes instalados que el trabajador importa; ninguno viene con él, y los pesos los baja cada biblioteca a `--cache`.
- **No** instala nada, ni elige el Python, ni decide adónde van los stems después, ni los convierte, ni ajusta su ganancia. Eso es de la app (§8).
- **No** es la línea de órdenes de Demucs: `nu9ve-stems` también corre `demucs` directamente, con su propio progreso, sin este contrato.

## 1. La orden

```text
python3 -I nu9ve_stems_worker.py --probe [--devices]
python3 -I nu9ve_stems_worker.py --engine <motor> --model <modelo> --input <wav> --output <carpeta> --cache <carpeta>
        [--device cpu|mps|cuda] [--parent <pid>] [--watch-stdin]
```

| Argumento | Qué es |
| --- | --- |
| `--probe` | Contesta el sondeo (§2) y sale. No importa ningún motor |
| `--devices` | Sólo con `--probe`: además pregunta a PyTorch por `mps` y `cuda`. Importa `torch`, que tarda segundos |
| `--engine` | `demucs-mlx`, `demucs` o `mlx-audio-separator` |
| `--model` | `htdemucs`, `htdemucs_ft` o `htdemucs_6s` con los dos motores de Demucs; `roformer-vocals` con `mlx-audio-separator` |
| `--input` | La pista, en WAV (§1.1) |
| `--output` | Carpeta nueva o vacía; el trabajador la crea si falta |
| `--cache` | Dónde quedan los modelos: `<cache>/demucs-mlx` (`DEMUCS_MLX_CACHE_DIR`), `<cache>/torch` (`TORCH_HOME`) y `<cache>/roformer` |
| `--device` | Sólo lo usa `demucs`. Sin él, `cuda` si PyTorch lo tiene, si no `cpu`. Los motores de MLX corren en Metal y lo ignoran |
| `--parent` | Sale cuando termina ese proceso (§6) |
| `--watch-stdin` | Sale cuando se cierra su entrada estándar (§6) |

- **Debe** el lanzador: correrlo con `-I` (sin `PYTHONPATH`, sin el sitio del usuario, sin la carpeta del script en `sys.path`), con argumentos separados y sin shell. El trabajador sólo usa la biblioteca estándar hasta que corre el motor, y Python 3.9 o más nuevo.
- **Debe** el trabajador: rechazar una orden mal formada (falta un argumento, un motor o un modelo que no conoce, un modelo de otro motor, `--devices` sin `--probe`, un argumento desconocido o abreviado) con un evento `error` de código `bad_request` y la salida 2, sin tocar la salida.
- Los modelos de cada motor y los stems de cada modelo están en `models` y `engine_models` de los ejemplos.

### 1.1 La entrada

- **Debe** el lanzador: dar un WAV de 32 bits en coma flotante o PCM de 16, 24 o 32 bits, mono o estéreo, también como `WAVE_FORMAT_EXTENSIBLE`, a cualquier frecuencia. **Conviene** estéreo en coma flotante: así no se recorta nada y el motor no duplica un canal.
- **Debe** el trabajador: comprobar el encabezado antes de cargar el motor (`no_input`, `bad_input`) y leer él mismo las muestras para `demucs`, sin torchaudio ni FFmpeg. Un bloque `data` más largo que el archivo termina con el archivo.

## 2. Sondeo

Una sola línea JSON en stdout y la salida 0, haya o no motores:

```json
{"contract":"nu9ve-stems-worker/1","packages":{"demucs-mlx":"1.6.1","mlx-audio-separator":"0.1.20"},"python":"3.10.13","appleSilicon":true,"engines":["demucs-mlx","mlx-audio-separator"]}
```

| Campo | Qué es |
| --- | --- |
| `contract` | `nu9ve-stems-worker/1` |
| `packages` | La versión instalada de cada paquete de motor que está, por su nombre de distribución, leída de sus metadatos sin importarlo |
| `python` | La versión del intérprete |
| `appleSilicon` | macOS en arm64 (un Python x86_64 bajo Rosetta no cuenta) |
| `engines` | Los motores que se pueden usar aquí, en orden de preferencia: `demucs-mlx`, `demucs`, `mlx-audio-separator`. Los de MLX sólo con `appleSilicon` |
| `mps`, `cuda` | Sólo con `--devices`: si PyTorch los ve. `false` sin el paquete `demucs` |

- **Debe** el lanzador: ignorar campos que no conoce, y tratar como inválida una respuesta que no es JSON o no cumple la tabla. Un Python que no contesta en su plazo (12 s en `nu9ve-stems`) no sirve.
- **Conviene** al lanzador: elegir el primer motor de `engines` que pueda usar la petición, y pedir `--devices` sólo para ofrecer MPS.

## 3. Eventos

Mientras separa, stdout lleva sólo eventos: un objeto JSON por línea, en UTF-8, con `stage` siempre. Los registros de las bibliotecas, tqdm y los rastros de pila van a stderr; el trabajador aparta su copia de stdout y apunta el descriptor 1 a stderr, para que lo que imprima una biblioteca nativa no se mezcle.

```text
{"stage":"loading"}
{"stage":"separating","fraction":0.0}
{"stage":"separating","fraction":0.25}
{"stage":"separating","fraction":1.0}
{"stage":"writing"}
{"stage":"complete"}
```

| `stage` | Cuándo | Campos |
| --- | --- | --- |
| `loading` | Al empezar: carga el motor y el modelo, y la primera vez baja sus pesos | — |
| `separating` | Mientras separa | `fraction` |
| `writing` | Al escribir los stems | — |
| `complete` | Último evento de una corrida buena, después de `result.json` | — |
| `error` | Último evento de una que falla (§4) | `code`, `message` |

- **Debe:** el orden es `loading`, uno o más `separating`, `writing` y `complete`; o un `error` en cualquier punto, y nada después.
- **Debe:** `fraction` es un número de 0 a 1, con cuatro decimales como mucho, de **toda** la separación: un bag de cuatro modelos (`htdemucs_ft`) dibuja cuatro barras y cada una es un cuarto. Empieza en 0, **nunca baja**, y el último `separating` antes de `writing` es 1.
- **Conviene:** no más de un `separating` cada 0,25 s ni pasos de menos de 0,005, salvo el último.
- **No debe:** llevar texto para la persona. Las frases son de la app, a partir de `stage` y `code`.
- La fracción sale de las barras de tqdm del motor, en el mismo proceso. Sin tqdm sólo hay etapas. Es una estimación: un motor que dibuja más barras de las que dice se queda en 1 hasta `writing`.

## 4. Errores y salida

| Salida | Cuándo | Último evento |
| --- | --- | --- |
| 0 | Terminó: `result.json` y los stems están | `complete` |
| 1 | Falló | `error` |
| 2 | Orden mal formada (§1) | `error` con `bad_request` |
| 3 | Terminó el proceso de `--parent` o se cerró stdin con `--watch-stdin` (§6) | `error` con `parent_gone`, si alcanzó a escribirlo |
| Una señal | El lanzador lo canceló, o lo mató el sistema (§6) | Ninguno |

| `code` | Qué pasó |
| --- | --- |
| `bad_request` | §1 |
| `no_input` | No hay archivo de entrada o no se puede leer |
| `bad_input` | La entrada no es un WAV que lee (§1.1) |
| `missing_engine` | El paquete del motor, o algo que importa (numpy, torch, mlx), no carga |
| `bad_output` | El motor dio otros stems que los del modelo, muestras no finitas o un stem de más de 4 GiB |
| `out_of_memory` | Se acabó la memoria |
| `parent_gone` | §6 |
| `failed` | Cualquier otra excepción |

- **Debe:** `message` dice qué pasó en una línea, en inglés técnico, sin rastro de pila (el rastro va a stderr). La app no lo muestra tal cual: lo guarda en su registro y elige su frase por `code`.
- Un código nuevo entra en una versión menor de este contrato; el lanzador trata uno que no conoce como `failed`.

## 5. Lo que deja

En la salida, al terminar bien:

```json
{"version":1,"contract":"nu9ve-stems-worker/1","engine":"demucs","model":"htdemucs","rate":44100,"stems":[{"name":"drums","file":"drums.wav"},{"name":"bass","file":"bass.wav"},{"name":"other","file":"other.wav"},{"name":"vocals","file":"vocals.wav"}]}
```

| Campo | Qué es |
| --- | --- |
| `version` | `1` |
| `contract` | `nu9ve-stems-worker/1` |
| `engine`, `model` | Los de la orden |
| `rate` | La frecuencia de todos los stems, la del modelo (44100 en los de hoy), entero |
| `stems` | Cada stem del modelo, en su orden, una vez: `name` y `file`, que es siempre `<name>.wav` |

- **Debe** el trabajador: escribir `result.json` entero o nada (temporal `result.json.tmp` y renombre), **después** de todos los stems y **antes** de `complete`. Sin `result.json`, la corrida no terminó.
- **Debe:** cada stem es un WAV de 32 bits en coma flotante (formato 3), mono o estéreo como lo da el motor, con un encabezado de **44 bytes** (`RIFF`, `fmt ` de 16, `data`) y la frecuencia de `rate`. Las muestras salen como las da el modelo, devueltas a la escala de la entrada: nunca recortadas, normalizadas ni con dither, y siempre finitas. Duran lo que la entrada, salvo el remuestreo.
- **Debe:** los stems de `htdemucs` y `htdemucs_ft` son `drums`, `bass`, `other`, `vocals`; los de `htdemucs_6s`, además `guitar` y `piano`; los de `roformer-vocals`, `vocals` e `instrumental` (la mezcla menos la voz).
- **Debe** el lanzador: aceptar el resultado sólo si es JSON de hasta 64 KiB, con `version` 1, el `engine` y el `model` que pidió, `rate` entero positivo y exactamente los stems del modelo con `file` `<name>.wav`; leer cada archivo dentro de la salida, nunca otra ruta; e ignorar campos que no conoce.
- El trabajador sólo escribe en la salida los stems, `result.json` y su temporal. No borra nada: la salida de una corrida que falló queda como estaba y la quita el lanzador.

## 6. Vida y cancelación

- **Debe** el lanzador: cancelar con **SIGTERM al grupo de procesos** del trabajador y, tras una gracia (5 s en `nu9ve-stems`), SIGKILL. El trabajador no atrapa SIGTERM: muere enseguida, sin evento, y sin `result.json` si no lo había escrito. En Windows, terminar el proceso.
- **Debe** el lanzador: no aceptar una corrida cancelada aunque haya llegado a `complete`; descartar su salida.
- **Conviene** al lanzador: correrlo en su propio grupo con un vigilante que lo termine si la app muere (en macOS y Linux, el de [`nu9ve-jobs`](../rust/nu9ve-jobs/)). Sin vigilante, el trabajador se ata a la app con:
  - `--parent <pid>`: en macOS y Linux revisa cada medio segundo que el proceso exista (y, si era su padre, que lo siga siendo); en Windows espera el proceso con `WaitForSingleObject`, que funciona también a través del lanzador de un venv. Es lo que conviene en Windows: leer stdin bloquea ahí la carga de numpy.
  - `--watch-stdin`: sale cuando su entrada estándar se cierra. El lanzador le da una tubería y la cierra o muere. **No debe** usarse con stdin en `/dev/null`: sale al instante.
  - En los dos casos sale con 3 y escribe `error` con `parent_gone` si puede.
- **Debe** el lanzador: darle una salida nueva por corrida (dos corridas en la misma carpeta mezclarían stems) y no leer los stems antes de `result.json`.

## 7. Cómo lo lee el lanzador

La referencia es `outcome` en el script de ejemplos; `nu9ve-stems` la sigue y pasa los mismos ejemplos.

1. Lee stdout por líneas. Salta una línea que no es un objeto JSON con un `stage` de la §3, y un `separating` sin `fraction` numérica de 0 a 1. Un `error` sin `code` válido es `failed`.
2. La fracción que muestra es la mayor que vio: aunque una línea traiga una menor, la barra no baja.
3. Al terminar el proceso, en este orden:
   - si el lanzador canceló: `cancelled`;
   - si hubo `error`: falló con ese `code` y `message` (el último, si hubo más de uno);
   - si salió con otro código que 0, o por una señal: falló, `crashed`, y conviene mostrar el final de stderr;
   - si salió con 0 sin `complete`: falló, `incomplete`;
   - si `result.json` falta o no cumple la §5: falló, `bad_result`;
   - si no: terminó, con los stems de `result.json`.
4. **Conviene:** guardar stderr en un archivo de la corrida y leer su final sólo para el registro de la app.

## 8. Lo que queda en la app

Qué Python prueba y en qué orden, cómo instala los paquetes y con qué versiones, dónde guarda `--cache`, la carpeta temporal de cada corrida, qué hace con los stems (moverlos, convertirlos a FLAC, ajustar la ganancia de todos por igual para que quepan sin recortar), el caché de resultados, el límite de espacio y de memoria, y todas las frases para la persona.

## 9. Ejemplos

[`data/stems-worker-examples-v1.json`](../data/stems-worker-examples-v1.json):

- `requests`: órdenes con el código que contesta el trabajador (`null` si la toma), pasadas por su propio `parse`.
- `probes`: respuestas de sondeo válidas e inválidas con su motivo.
- `runs`: corridas enteras (líneas de stdout, salida, si se canceló y `result.json`) con lo que lee el lanzador según la §7: etapas, fracción, resultado y error.
- `results`: `result.json` válidos para cada modelo de cada motor, e inválidos con su motivo.

`python3 -I scripts/stems-worker-examples.py --check` comprueba el archivo. Las pruebas del trabajador, que no necesitan ningún motor, corren con `python3 -I python/nu9ve-stems-worker/test_nu9ve_stems_worker.py`.
