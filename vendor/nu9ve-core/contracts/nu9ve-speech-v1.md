# Voz a texto en esta máquina v1

Estado: **borrador** (2026-12-24). Cómo una app pide al [agente](nu9ve-agent-v1.md) que transcriba una grabación con un modelo local: qué modelos hay, dónde viven sus pesos, la cola que los corre de a uno y qué se recibe. El resultado es una [transcripción v1](nu9ve-transcript-v1.md). Las piezas son [`nu9ve-speech`](../rust/nu9ve-speech/) y el agente desde la 0.21.0 (`speech_v1`); el catálogo, [`data/models-catalog-v1.json`](../data/models-catalog-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Corredor» es el programa que carga el modelo y lo usa.

## 0. Para qué y para qué no

- **Para** transcribir un archivo de audio que ya terminó, sin que salga de la máquina y sin que cada app baje su copia de un modelo de cientos de MB.
- **No** es para subtítulos mientras se habla: eso son las líneas de [transcripción §4](nu9ve-transcript-v1.md).
- **No** dice quién habla. Las palabras no llevan `speaker_id`.
- **No** llama a la nube. Un modelo de la nube es otra cosa, con clave y con costo.

## 1. Métodos (`speech_v1`)

Son del motor `suite`, sólo para apps: no son herramientas MCP. Anunciar `speech_v1` es anunciar también `action_progress_v1`.

| Método | Recibe | Responde |
| --- | --- | --- |
| `model_local_state` | `{}` | `{models, folder}`. Cada modelo: `id`, `task`, `title`, `revision`, `license`, `commercial`, `languages`, `bytes`, `memory_bytes`, `default`, `supported` (si este sistema lo puede correr), `state` (`missing`, `installing` o `installed`), `download_bytes` (lo que falta bajar, corredor incluido) y `progress_id` de su instalación o `null` |
| `model_install` | `{progress_id, model?}` | `{progress_id, model}`. Una acción larga, con `unit` `bytes`. Si otra app ya lo está instalando, responde el `progress_id` de esa: se sigue ese |
| `model_remove` | `{model}` | `{removed}`. `action_running` si se usa o se instala |
| `transcribe` | `{progress_id, audio, model?, language?}`. `audio`, una ruta absoluta; `language`, BCP 47, y sin él se detecta | `{progress_id, model}`. Una acción larga, con `unit` `work` |
| `transcribe_result` | `{progress_id}` | `{path, bytes, sha256}` del archivo con la transcripción. `not_found` si esa acción no terminó bien |
| `action_progress` | `{progress_id}` | El registro ([acciones §2](nu9ve-action-v1.md#2-método-action_progress)) |
| `action_cancel` | `{progress_id}` | `{cancelled}`: si estaba esperando o corriendo |

Sin `model`, es el de por omisión del catálogo para `asr`.

- **Debe:** la app instala un modelo sólo cuando la persona lo pide, después de mostrarle el nombre y `download_bytes`. `transcribe` nunca baja nada: sin el modelo, responde `model_missing`.
- **Debe:** la app conserva el audio hasta que la acción termina. El agente lo lee cuando le toca, no cuando se pide.
- **Debe:** la app copia el resultado a lo suyo. El agente lo guarda un día, o hasta que el mismo `progress_id` pide otra cosa.
- Sin agente, o con uno sin `speech_v1`, una app **puede** transcribir ella misma con `nu9ve-speech`, el mismo catálogo y el mismo almacén (§3), de a una. No corre su propia copia del agente. Si no lo hace, dice que no hay transcripción local y sigue funcionando.

## 2. El catálogo

`nu9ve-models-catalog/1`: lo que la suite probó y puede bajar.

- `models`: `id`, `task` (`asr`), `title`, `runs` (`local`), `runner`, `revision`, `license`, `commercial` (si su licencia deja usarlo en una app de pago), `languages` (`["*"]`, muchos), `memory_bytes` y `files`.
- `runners`: `id`, `revision`, `title`, `license`, `program` y `builds`, uno por sistema (`os`, `arch`) con su archivo. Un sistema sin `build` usa el que la persona instaló: en macOS, el `whisper-cli` de Homebrew; si no está, `runner_missing`.
- `defaults`: el de por omisión de cada tarea.
- Un archivo es `{path, url, bytes, sha256}`.

- **Debe:** la `revision` y la URL están fijadas, nunca `main` ni `latest`.
- **Debe:** un modelo con `commercial: false` nunca es el de por omisión.
- **Debe:** quien lee el catálogo ignora los modelos con otro `runs` y rechaza entero (`bad_catalog`) uno con una URL que no es `https`, una ruta que no es un nombre simple, un `sha256` mal escrito o un `defaults` que no se sostiene.

Hoy trae Whisper large-v3-turbo (el de por omisión, 574 MB) y Whisper small (190 MB), los dos cuantizados y con licencia MIT, corridos por whisper.cpp.

## 3. El almacén

`<datos>/nu9ve/models/<id>@<revisión>/`, uno para todas las apps: `%LOCALAPPDATA%` en Windows, `~/Library/Application Support` en macOS. `NU9VE_MODELS_DIR` lo cambia; en QA es `<carpeta del agente>/models`. Los corredores viven igual, al lado.

- **Debe:** `installed.json` (`nu9ve-models-store/1`, con `id`, `revision` y `files`) se escribe al final. Una carpeta sin él, o con un archivo de otro tamaño, no está instalada. De un archivo comprimido guarda además `unpacked`, con `path` y `bytes` de todo lo que salió: si un antivirus o una limpieza quita el programa, deja de estar instalado y se vuelve a bajar.
- **Debe:** lo que se baja va a `.<id>@<revisión>.partial` y sólo entra, con un renombre, cuando su tamaño y su SHA-256 son los del catálogo. Si no lo son, se borra (`download_mismatch`). Un archivo comprimido se comprueba antes de abrirlo.
- **Debe:** una descarga cortada o cancelada sigue donde iba la próxima vez.
- El agente baja con el `curl` del sistema y abre con su `tar`: están en todo Windows 10 u 11 y en todo macOS.

## 4. Una transcripción

### 4.1 El audio

El corredor recibe WAV de 16 bits, mono, a 16 kHz. De un WAV (PCM de 8 a 32 bits o coma flotante, cualquier frecuencia y número de canales) lo hace la pieza; de lo demás (`.m4a`, `.mp3`, el sonido de un video), lo que el sistema decodifique: Media Foundation en Windows y `afconvert` en macOS. En Linux, sólo WAV.

### 4.2 El corredor

whisper.cpp corre como programa aparte, sin ventana y con prioridad baja, con la mitad de los procesadores (de 1 a 8). Da una fila por palabra; los segmentos los arma la forma normal de la transcripción. Lo que va entre corchetes o paréntesis (`[Música]`) es un evento `audio_event`, no palabras.

- `provider` es `whisper_cpp`; `model` y `revision`, los del catálogo; `language`, el pedido o el detectado; `confidence`, la media de sus partes.
- **Debe:** el documento va en su forma normal.
- Un audio sin voz es una transcripción vacía, no un error.

### 4.3 El trabajo

El audio convertido y la salida del corredor viven en una carpeta propia de esa transcripción, dentro de la del agente, y se borran al terminar, al fallar y al cancelar. Los de un agente que murió a medias se borran cuando arranca el siguiente.

## 5. La cola

- **Debe:** corre una transcripción a la vez en la máquina, en el orden en que se pidieron, venga de la app que venga: dos modelos cargados a la vez no caben en muchas máquinas. La que espera está en `running` con `stage` `preparing` y sin total. Las descargas van en otra fila, también de a una.
- **Debe:** se puede cancelar mientras espera y mientras corre. Cancelada, el corredor termina y no queda resultado.
- **Debe:** al parar, el agente cancela lo que corre y cierra su programa. Lo que quedó en `running` de un agente que murió se cierra como `failed` al arrancar el siguiente.

## 6. Errores

Al pedir: `invalid_params`, `model_unknown`, `model_missing`, `runner_missing`, `no_audio`, `action_running`, `not_found`. En el registro de la acción, con un mensaje para la persona:

| `error.code` | Qué pasó |
| --- | --- |
| `no_audio` | La grabación ya no estaba cuando le tocó |
| `bad_audio` | No se puede leer como audio |
| `download_failed` | La descarga se cortó; `resumable` |
| `download_mismatch` | Lo que llegó no es lo del catálogo, y se borró |
| `runner_failed` | El corredor no terminó bien |
| `store_failed` | No se pudo escribir en el almacén o en la carpeta del agente |

## 7. Privacidad

- **Debe:** nada del audio ni del texto sale de la máquina ni va al registro del agente. La red se usa sólo para bajar del catálogo.
- Una transcripción local no deja asiento de [uso](nu9ve-usage-v1.md): no cuesta, y ese contrato no tiene una ruta local.

## 8. Probado y sin probar

- **Probado en Windows** con un servidor y un corredor falsos en la misma máquina: instalar, seguir una descarga cortada, un archivo cambiado, la cola, cancelar, parar el agente a medias y la transcripción completa. El audio, con un `.m4a` de voz sintética decodificado y comparado con su original.
- **Con whisper.cpp y `whisper-small-q5` de verdad, en Windows:** bajar del catálogo, instalar, volver a instalar un corredor borrado y transcribir un `.m4a` de voz sintética en inglés de 22 s, sin un error en el texto. Se repite a mano con `cargo test -p nu9ve-mcp --test speech -- --ignored --nocapture`, `NU9VE_TEST_MODELS` y `NU9VE_TEST_AUDIO`.
- **Velocidad en un procesador sin AVX2** (AMD FX-6100, 3 hilos): el modelo calcula por ventanas de 30 s, unos 35 s cada una aunque el audio sea corto, y detectar el idioma cuesta una más. Esa nota tardó 58 s con el idioma dado y el equipo casi libre, y de 109 a 132 s por el agente, detectándolo y con otras compilaciones a la vez. **Conviene** que la app pase `language` si lo sabe. El avance llega por ventanas: en una nota corta salta de 0 a casi 100, así que la app muestra una espera sin porcentaje.
- **Sin probar:** una voz humana, la calidad en español, el modelo de por omisión y un procesador moderno; y macOS y Linux enteros.

## 9. Lo abierto

- El modelo de por omisión se elige con audio propio en español. Hasta entonces es Whisper large-v3-turbo, por su licencia y porque corre en todos los sistemas.
- El trabajador de Qwen (MLX, sólo Mac) puede entrar como otro corredor del mismo catálogo.
- Que otros trabajos pesados, como separar stems, pasen por la misma cola.
