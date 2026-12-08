# Uso de modelos v1

Estado: **propuesta** desde el 2026-12-08. Define el **asiento de uso**: una línea JSON por cada llamada terminada a un modelo, con quién la pidió, para qué, con qué modelo, cuántos tokens y cuánto costó, nunca su contenido. Es el mismo con la clave propia de la persona o por una pasarela. Define también cómo se escribe el dinero, cómo se redondea y dónde se guardan los asientos en una máquina. La referencia es [`scripts/usage-examples.py`](../scripts/usage-examples.py); en Rust, [`nu9ve-models`](../rust/nu9ve-models/) (`money`, `usage`). Ejemplos y vectores: [`data/usage-examples-v1.json`](../data/usage-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Llamada» es una petición a un modelo; «generación», cada respuesta del proveedor dentro de una llamada (una llamada con herramientas puede tener varias). «Escritor», quien agrega asientos a una carpeta; «lector», quien los suma.

## 0. Para qué y para qué no

- **Para** saber cuánto cuesta cada tarea y cada app en todas las máquinas de la persona, y para que un cobro, cuando lo haya, se pueda comprobar contra la misma evidencia.
- **Es evidencia:** un asiento se agrega y nunca se cambia ni se borra. Una corrección es otro asiento que nombra al que corrige (`corrects`).
- **No** guarda el prompt, la respuesta, rutas, títulos, nombres de proyecto ni nada de un dataset `personal` ([datos §6](nu9ve-data-v1.md#6-privacidad)).
- **No** dice quién paga, cuánto margen hay ni cómo se reserva saldo: eso es de quien cobra. Aquí sólo están las reglas del dinero que comparten el que cobra y el que muestra.

## 1. El asiento

Un objeto JSON en una sola línea, en UTF-8, de hasta 4 KiB sin el salto de línea.

```json
{"contract":"nu9ve-usage/1","id":"0b9e5d3c-1f2a-4b6c-8d7e-9f0a1b2c3d4e","call_id":"6c1d8e2f-3a4b-4c5d-9e6f-7a8b9c0d1e2f",
 "task_key":"example-app:review:3f2a9c","attempt":1,"occurred_at":"2026-12-08T18:00:03Z",
 "device_id":"6f0c2a1e-5b7d-4c3a-9e2f-1a2b3c4d5e6f","space":"personal","profile_id":"e64",
 "app":"example-app","task":"semantic_review","purpose":"app.task","trigger":"user","parent_call_id":null,
 "route":"byok","provider":"openrouter","provider_call_id":"gen-1765216803-AbCdEfGhIjKlMnOp",
 "model_requested":"openai/gpt-5.6-terra","model_actual":"openai/gpt-5.6-terra","reasoning_effort":"medium",
 "generations":1,"finish":"stop","latency_ms":8412,
 "tokens":{"input":18234,"output":912,"reasoning":640,"cache_read":12000,"cache_write":0},
 "cost":{"status":"provider_reported","amount":"0.041230000000","currency":"USD"},"charge":null,"outcome":"ok"}
```

(En el archivo va en una sola línea; aquí se parte para leerla.)

| Campo | Obligatorio | Qué es |
| --- | --- | --- |
| `contract` | Sí | `nu9ve-usage/1` |
| `id` | Sí | UUID del asiento, en minúsculas (`8-4-4-4-12` hex). Único |
| `call_id` | Sí | UUID que pone el **cliente** antes de llamar. Es la llave de idempotencia de la llamada en todo el camino: el mismo `call_id` nunca son dos llamadas |
| `task_key` | Sí | La unidad lógica de la app, `^[a-z0-9][a-z0-9:._-]{0,127}$`. Una clave, nunca un título: el mismo `task_key` con otro `attempt` es un reintento, no trabajo nuevo |
| `attempt` | Sí | Entero de 1 a 1000. Mayor que 1, un reintento del mismo `task_key` |
| `occurred_at` | Sí | Cuándo terminó la llamada, en UTC: `AAAA-MM-DDTHH:MM:SS[.fracción]Z`, una fecha que existe |
| `device_id` | Sí | La máquina que llamó ([dispositivo](nu9ve-device-v1.md)) |
| `space` | Sí | `personal` o el id de un espacio de equipo, `^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$`. **Uno solo** por asiento |
| `profile_id` | Sí, o `null` | El perfil local que lo pidió ([perfiles §2](nu9ve-profile-v1.md)) |
| `app` | Sí | La app, `^[a-z][a-z0-9-]{0,31}$` |
| `task` | Sí | Su tarea, `^[a-z][a-z0-9_.-]{0,63}$` (`semantic_review`, `chat`) |
| `purpose` | Sí | `app.task`, `chat.response`, `summary`, `embedding`, `evaluation` o `agent.tool`. El trabajo invisible también se mide |
| `trigger` | Sí | `user`, `schedule`, `agent` (por MCP), `retry` o `system` |
| `parent_call_id` | Sí, o `null` | El `call_id` de la llamada que pidió esta (un resumen, un subagente) |
| `route` | Sí | `byok` (la clave de la persona) o `gateway` (por una pasarela que cobra) |
| `provider` | Sí | `^[a-z][a-z0-9-]{0,31}$` (`openrouter`) |
| `provider_call_id` | Sí, o `null` | El id que dio el proveedor (`gen-…`), de 1 a 128 caracteres ASCII visibles; `null` si no dio ninguno |
| `model_requested` | Sí | El modelo que se pidió, `^[A-Za-z0-9~][A-Za-z0-9._:/~-]{0,127}$` |
| `model_actual` | Sí, o `null` | El que sirvió el proveedor (puede ser otro); `null` si no respondió |
| `reasoning_effort` | Sí, o `null` | `none`, `minimal`, `low`, `medium`, `high` o `xhigh` |
| `generations` | Sí | Entero de 0 a 1000: cuántas respuestas del proveedor hubo |
| `finish` | Sí, o `null` | `stop`, `length`, `tool_calls`, `content_filter` o `error` |
| `latency_ms` | Sí | Entero de 0 a 86 400 000: desde que se mandó hasta la última respuesta |
| `tokens` | Sí | Exactamente `input`, `output`, `reasoning`, `cache_read` y `cache_write`, enteros de 0 a 10¹². **`input` incluye** los leídos y escritos de caché; **`output` incluye** los de razonamiento. Cero es un valor válido |
| `cost` | Sí | `{status, amount, currency}` (§1.1) |
| `charge` | Sí, o `null` | Sólo con `gateway`: lo que se descontó del saldo, `{amount, currency}`, con `amount` a 6 decimales |
| `outcome` | Sí | `ok`, `failed`, `cancelled` o `cache_hit` |
| `error` | No | Con `failed`, y sólo con él: el código del error, `^[a-z][a-z0-9_]{0,63}$` (`provider_balance`, `provider_timeout`) |
| `corrects` | No | El `id` del asiento que este reemplaza (§5) |
| `project_key` | No | Sólo en local: la clave del proyecto ([datos §2](nu9ve-data-v1.md#2-clave-de-proyecto-común)). **Debe:** nunca sale de las máquinas de la persona |

### 1.1 El costo

| `status` | Qué es | `amount` y `currency` |
| --- | --- | --- |
| `unpriced` | No se sabe cuánto costó | Los dos `null`. **No es cero:** se muestra como «sin precio» y no entra en ninguna suma de dinero |
| `estimated` | Calculado con los precios por token del catálogo | Cadena a 12 decimales (§3), no negativa; moneda ISO 4217 (`^[A-Z]{3}$`), la del proveedor |
| `provider_reported` | Lo que dijo el proveedor en su respuesta | Igual |
| `invoice_reconciled` | Comprobado contra la factura del proveedor | Igual |
| `disputed` | En disputa con el proveedor | Igual |

## 2. Qué es un asiento válido

Un lector comprueba en este orden y se queda con el primer problema:

1. Más de 4 KiB: `too_large`. No es JSON (sin `NaN` ni `Infinity`): `not_json`. No es un objeto: `not_object`.
2. Una clave que no está en §1, en orden de código: `unknown_field:<clave>`. **Así no entra el contenido por descuido.**
3. Cada campo de §1, en el orden de la tabla: si falta uno obligatorio, `missing_field:<campo>`; si su valor no cumple, `bad_field:<campo>`. Un booleano nunca es un número.
4. `charge` que no es `null` con `route: "byok"`: `charge_on_byok`.
5. `cache_hit` con generaciones o con un costo distinto de cero (o `unpriced`): `cache_hit_cost`. Un acierto de caché de la app cuesta cero y se registra para ver cuánto ahorra.
6. `failed` sin `error`: `failed_without_error`; `error` sin `failed`: `error_without_failure`.
7. `corrects` igual a su propio `id`: `corrects_itself`.

Los casos están en `valid` e `invalid` de los ejemplos.

## 3. El dinero

Lo mismo en Rust, TypeScript, Python y SQL, con los vectores de `money`.

### 3.1 Cómo se escribe

- **Debe:** cadena decimal `^-?(0|[1-9][0-9]*)(\.[0-9]+)?$`: sin exponente, sin signo `+`, punto como separador, un dígito a cada lado del punto, sin ceros a la izquierda, y el cero sin signo. **Nunca** un número de JSON ni un `float`.
- **Debe:** hasta 18 decimales y valor absoluto menor que 10¹⁸. Lo que no cumple es `bad_decimal`; lo que se pasa, `out_of_range`.
- **Escalas.** Costo del proveedor y precios por token: **12** decimales. Saldo, cargo y costo en la moneda del saldo: **6**. Tipo de cambio: **8**. Cantidades de uso que no son tokens: **6**. Un escritor pone exactamente los decimales de la escala (`"0.041230000000"`, no `"0.04123"`); un lector de asientos los exige (§2).

### 3.2 Cómo se redondea

Cada operación se calcula **exacta** y se redondea **una sola vez**, al final, a la escala del resultado:

- **Debe:** convertir y redondear un costo **a la mitad, lejos del cero** (`half_away`): `0.0000005 → 0.000001`, `-0.0000005 → -0.000001`, `2.5 → 3`. No al par.
- **Debe:** el cargo a la persona, **hacia arriba** (`ceiling`, hacia +∞) a 6 decimales. Así un cargo nunca queda por debajo del costo por redondeo.
- Un resultado fuera del rango de §3.1 es `out_of_range`; dividir entre cero, `division_by_zero`; una escala fuera de 0 a 18, `bad_scale`.

Las operaciones de los vectores son `parse`, `rescale`, `add`, `sub`, `mul`, `div` (con `scale` y `round`) y `provider_number` (§3.4).

### 3.3 Un ejemplo de punta a punta

Un costo de `0.041230000000` USD con un tipo de cambio congelado de `17.12345678` es `mul(…, 6, half_away) = 0.706000` MXN; con un margen de 30 %, `div(0.706000, 0.70, 6, ceiling) = 1.008572` MXN. Qué margen y qué tipo de cambio es de quien cobra, no de este contrato.

### 3.4 El costo que manda el proveedor

Si el proveedor da el costo como número de JSON (OpenRouter: `usage.cost`), **debe** leerse por su forma decimal más corta que vuelve al mismo `double` (`0.04123`, no `0.041229999999999996`) y llevarse a 12 decimales con `half_away`. Uno negativo, o que no es número, es una respuesta inválida del proveedor.

## 4. Dónde, en una máquina

```text
<datos de la suite>/usage/<carpeta>/<AAAA-MM>.jsonl
```

- **`<datos de la suite>`:** `~/Library/Application Support/nu9ve` en macOS, `%LOCALAPPDATA%\nu9ve` en Windows: la carpeta padre de la del [agente](nu9ve-agent-v1.md#1-dónde).
- **`<carpeta>`:** el `device_id` de la máquina para lo que escribe el agente; `<device_id>-<app>` para una app que llama sin agente y escribe su propio asiento. Nada más: ni rutas relativas ni mayúsculas.
- **`<AAAA-MM>`:** el mes de `occurred_at`, en UTC.
- **Debe:** cada carpeta tiene **un solo escritor**: el agente la suya, cada app la suya. Nadie escribe la carpeta de otra máquina; con la [carpeta de intercambio](nu9ve-exchange-v1.md) viajan a las demás máquinas como clase `personal`, y sólo ahí se juntan.
- **Debe:** el escritor agrega una línea completa por asiento bajo candado exclusivo del archivo (`flock` o `LockFileEx`), con `fsync` antes de soltarlo, y crea el archivo con permisos `0600` (la carpeta, `0700`). Nunca reescribe ni trunca.
- **Debe:** el asiento se escribe cuando la llamada **terminó**, bien o mal, si llegó a mandarse al proveedor. Una llamada que se negó antes (sin clave, modelo no permitido) no deja asiento.

## 5. Cómo se suma

- **Debe:** una línea que no es válida (§2) se cuenta y se salta, nunca detiene la lectura. Una última línea sin su salto (un escritor que se cayó) es inválida.
- **Debe:** un asiento que otro posterior corrige (`corrects`) no se suma; se suma el que lo corrige.
- **Debe:** `unpriced` se cuenta aparte y no entra en las sumas de dinero. Las sumas son por moneda, exactas, a 12 decimales.
- `totals` de los ejemplos dice qué da un lector con esas líneas.

## 6. Ejemplos

[`data/usage-examples-v1.json`](../data/usage-examples-v1.json), escrito por `python3 -I scripts/usage-examples.py` (con `--check` comprueba que está al día). Las apps de ejemplo se llaman `example-app`.

## 7. Adopción

- **El agente** escribe los asientos de las llamadas que hace por las apps ([`models_v1`](nu9ve-agent-v1.md#5-cómo-lo-ve-una-app)).
- **Una app sin agente** escribe los suyos con el crate `nu9ve-models` en `<device_id>-<app>/`, para que se vean después con los demás.
- **Quien cobra** (una pasarela) usa las mismas reglas de dinero y deja el mismo asiento, con `route: "gateway"` y `charge`.
