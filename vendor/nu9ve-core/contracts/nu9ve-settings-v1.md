# Ajustes en cascada v1

Estado: **propuesta** (2026-12-13). Define cómo se resuelve un ajuste que puede valer distinto según dónde se pregunte: el idioma en que se habla, el modelo para una tarea, la carpeta de salida. Un clip, un proyecto, el perfil de la persona, la app y la máquina pueden decir cada uno su valor; gana el más específico que lo diga, y la respuesta dice de dónde salió. La referencia es [`scripts/settings-examples.py`](../scripts/settings-examples.py). Ejemplos y vectores: [`data/settings-examples-v1.json`](../data/settings-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Capa» es un lugar donde se guardan ajustes; «entrada», una clave con su valor en una capa.

## 0. Para qué y para qué no

- **Para** que una decisión que se repite en varias apps (en qué idioma hablo, qué modelo transcribe) se tome una vez y se pueda cambiar donde haga falta: en un proyecto, en un clip, sólo en una app.
- **Para** que la interfaz muestre «heredado del perfil» o «de esta Mac» y deje volver al valor de arriba.
- **No** reemplaza los ajustes propios de una app que nadie más lee: ésos pueden seguir donde están. Este contrato es para lo que conviene heredar.
- **No** guarda secretos (claves de API): van al llavero.
- **No** guarda nombres ni rutas de perfiles: eso es de [`profiles.json`](nu9ve-profile-v1.md#0-para-qué-y-para-qué-no).

## 1. Dónde

| Sistema | Carpeta |
| --- | --- |
| macOS | `~/Library/Application Support/nu9ve/settings/` |
| Windows | `%LOCALAPPDATA%\nu9ve\settings\` |

`NU9VE_SETTINGS_DIR` (absoluta) la reemplaza; si es relativa, no hay carpeta. En QA, la misma ruta bajo la raíz de QA de la app.

```text
settings/
├─ machine.json                   la máquina: todas las apps y todos los perfiles
├─ apps/<app>.json                una app, en todos los perfiles
├─ profiles/<profile_id>.json     un perfil, en todas las apps
├─ profiles/<profile_id>/<app>.json   un perfil dentro de una app
└─ settings.lock                  el candado de los escritores (§5)
```

- **Debe:** `<app>` cumple `^[a-z][a-z0-9-]{0,31}$` y `<profile_id>` el de [perfiles §2](nu9ve-profile-v1.md). Lo demás se ignora.
- **Debe:** carpetas `0700` y archivos `0600`.

## 2. Capas

De la más específica a la menos:

| Capa | Dónde | Quién la escribe |
| --- | --- | --- |
| `clip` | En el proyecto, junto al clip | La app dueña del proyecto |
| `project` | En el proyecto | La app dueña del proyecto |
| `profile_app` | `profiles/<profile_id>/<app>.json` | La app, o el agente por ella |
| `profile` | `profiles/<profile_id>.json` | Cualquier app o el agente |
| `app` | `apps/<app>.json` | La app, o el agente por ella |
| `machine` | `machine.json` | Cualquier app o el agente |
| `default` | El catálogo (§4) | Nadie: es del contrato |

Es el orden de [prácticas §4](../docs/practices.md#4-lo-compartido-y-su-copia) (suite → app → perfil), con el proyecto y el clip encima. Una app que no tiene proyectos, o que corre sin perfil, se salta esas capas.

### 2.1 Un archivo

```json
{"contract": "nu9ve-settings/1", "values": {"speech.language": "es", "models.asr@en": "parakeet-tdt-0.6b-v3"}}
```

Un archivo de §1 vale si pasa estas comprobaciones en orden. Si no, **cuenta como ausente**, y quien lo lee dice su problema:

`too_large` (más de 256 KiB), `bom`, `not_json` (también `NaN` o `Infinity`), `not_object`, `missing_contract`, `unknown_contract` (no es `nu9ve-settings/1`), `missing_values`, `bad_values` (no es un objeto), `too_many_values` (más de 1024).

- **Debe:** un lector ignora los campos de primer nivel que no conoce.
- Las capas `clip` y `project` guardan el mismo objeto `values` dentro del archivo de la app, donde la app quiera.

### 2.2 Las entradas de una capa

Cada entrada se mira por separado, en orden de código de su clave:

- **`bad_key`:** la clave no cumple §3.
- **`bad_value`:** la clave está en el catálogo (§4), con o sin calificador, y el valor no es de su tipo.
- **`null`:** cuenta como ausente, sin problema. Así se borra una entrada.

Una entrada con problema no cuenta y las demás sí. **Debe:** quien lee lista los problemas con su clave, para que la interfaz los muestre.

### 2.3 Resolver

Para una clave sin calificador y una lista de calificadores en orden (puede ser vacía):

1. Se recorren las capas de la más específica a la menos.
2. En cada capa, primero `<clave>@<calificador>` por cada calificador en el orden dado, y después `<clave>`. La primera entrada que cuenta gana.
3. Si ninguna capa la tiene, el valor por omisión del catálogo, con capa `default`.
4. Si tampoco hay, la clave no tiene valor.

- **Debe:** la respuesta lleva `layer`, `key` (la que ganó, con su calificador si lo tiene) y `value`.
- `false`, `0` y `""` son valores, no ausencias.
- **Calificadores:** sirven para variar un ajuste según algo que se conoce al preguntar, como el idioma: con `["es-MX", "es"]`, una capa que dice `models.asr@es` gana a la que sólo dice `models.asr`, pero una capa más específica con `models.asr` gana a una menos específica con `models.asr@es`. Una entrada con un calificador que no se pidió no cuenta.
- **Claves bajo un prefijo:** las claves sin calificador que empiezan con `<prefijo>.` en cualquier capa o con valor por omisión, en orden de código. Sirve para listas con nombre (`destinations.core`, `destinations.chat`), que después se resuelven una por una.

## 3. Claves

```text
<segmento>.<segmento>[.<segmento>…][@<calificador>]
```

- **Debe:** cada segmento cumple `^[a-z][a-z0-9_]*$`, con al menos dos; el calificador, `^[A-Za-z0-9]{1,8}(-[A-Za-z0-9]{1,8})*$` (como una etiqueta de idioma); todo, como mucho 128 bytes.
- **Debe:** las claves del catálogo (§4) son de la suite. Una app nombra las suyas con su nombre como primer segmento, con `_` en vez de `-` (`example_app.export.folder`): nadie más las escribe.
- Los valores son JSON. Una clave que no está en el catálogo acepta cualquier valor; una del catálogo, sólo el de su tipo.

## 4. Catálogo

| Clave | Tipo | Por omisión | Qué es |
| --- | --- | --- | --- |
| `speech.language` | Idioma | `es` | El idioma en que se habla: una etiqueta BCP 47 (`^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`) o `auto`, que pide detección al modelo que la tenga. No es el idioma de la interfaz |
| `models.asr` | Texto | Ninguno | El modelo de voz a texto de calidad. Conviene calificarlo por idioma (`models.asr@en`) |
| `models.llm` | Texto | Ninguno | El modelo de lenguaje para pedidos sueltos |

«Texto» es de 1 a 256 caracteres, sin control. Mientras no exista el catálogo de modelos, un modelo se nombra como lo nombra su motor; sin valor, la app usa el suyo.

- **Debe:** una clave nueva entra al catálogo con su tipo y su valor por omisión (o ninguno) en una versión menor, con sus ejemplos.

## 5. Escribir

- **Debe:** quien escribe un archivo de §1 toma `settings.lock` (`flock` exclusivo en macOS, `LockFileEx` en Windows), lo relee, cambia sólo las entradas que trae, valida y lo escribe a un temporal que renombra. Si el archivo no existía, lo crea.
- **Debe:** no escribe una entrada con problema (§2.2): se niega con el código. Escribir `null` borra la entrada.
- **Debe:** no reescribe un archivo con problema de §2.1: se niega con ese código, para no perder lo que la persona puso a mano.
- **Debe:** conserva los campos de primer nivel que no conoce y las entradas que no cambió, aunque no las entienda.
- **Debe:** sólo la app escribe sus claves propias y sus archivos `apps/<app>.json` y `profiles/<id>/<app>.json`; el agente puede escribirlos por ella cuando ella se lo pide.

## 6. Privacidad

Los ajustes no salen de la máquina por su cuenta. Una ruta o un nombre de modelo puede decir algo de la persona: no se mandan a un servicio sin pedirlo.

## 7. Ejemplos

[`data/settings-examples-v1.json`](../data/settings-examples-v1.json), que escribe y comprueba `python3 -I scripts/settings-examples.py --check`:

- `catalog`: §4 como datos.
- `folders` y `files`: la carpeta por sistema y en QA, y los archivos de las capas para una app con y sin perfil.
- `keys`: claves con su base y su calificador, o `null` si no son claves.
- `records`: archivos como texto con su problema, las entradas que cuentan y los problemas de las demás. El marcador `@PAD@` se reemplaza por `pad` veces `x` antes de leer.
- `resolves`: una clave por unas capas, con sus calificadores, y lo que da.
- `prefixes`: las claves bajo un prefijo.

## 8. Adopción

- **Una app que pregunta el idioma o el modelo** resuelve con sus capas: las de su proyecto encima, después las de §1. Sin agente, lee la carpeta ella misma.
- **Una app con ajustes propios que conviene heredar** los mueve a claves suyas (§3) cuando le toque; los demás pueden quedarse donde están.
- **El modo de autonomía** de [extensiones §5](nu9ve-extension-v1.md#5-modos-de-autonomía) sigue en su lugar por ahora.

## 9. Lo abierto

- Un aviso cuando cambia un archivo, para que una app abierta lo vea sin volver a leer.
- Los destinos de los agentes (`destinations.<id>`) entran al catálogo con el contrato que los usa.
- Si un perfil lleva sus ajustes a otra máquina por la [carpeta de intercambio](nu9ve-exchange-v1.md).
