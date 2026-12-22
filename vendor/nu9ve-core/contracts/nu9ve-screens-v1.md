# Pantallas de una app v1

El catálogo de las pantallas de una app, cómo se capturan en sus temas, dónde quedan y cómo se revisan todas juntas. Las capturas sirven para tres cosas: revisar temas y flujos, comparar Mac y Windows, y sacar de ahí las del README, los releases y la página de producto.

El comando es [`scripts/nu9ve_screens.py`](../scripts/nu9ve_screens.py). La app de muestra y su catálogo, en [data/screens-fixture-v1](../data/screens-fixture-v1/screens.json); los ejemplos, en [data/screens-examples-v1.json](../data/screens-examples-v1.json).

## 1. Catálogo

Un `screens.json` en la raíz del repo de la app, escrito a mano, el mismo para Mac y Windows. Por `parent` es también el mapa de navegación.

```json
{
  "contract": "nu9ve-screens/1",
  "app": "muestra",
  "themes": [{ "id": "glass", "name": "Vidrio" }, { "id": "terminal", "modes": ["dark"] }],
  "reference": { "theme": "glass", "mode": "light" },
  "qa": { "env": { "MUESTRA_QA_ROOT": "{root}" }, "args": ["--demo"] },
  "screens": [
    { "id": "library", "name": "Biblioteca" },
    { "id": "player", "name": "Reproductor", "parent": "library", "importance": "main", "size": [1100, 700],
      "real_window": true, "clip": 4, "use": ["reference", "product"],
      "files": { "macos": ["apps/macos/Sources/**/Player*.swift"], "windows": ["apps/windows/**/Player*"] } }
  ]
}
```

| Clave | Qué es | Si falta |
| --- | --- | --- |
| `contract`, `app` | `nu9ve-screens/1` y el id de la app | **Obligatorias** |
| `name` | Nombre de la app | `app` |
| `themes[]` | `id` (el que guarda Apariencia), `name` y `modes`. Un tema de modo fijo dice sólo ése | **Obligatoria**, con uno o más; `modes`, los dos |
| `reference` | Tema y modo de las de referencia y de los clips | El primero, para los clips; sin él no hay copia de referencia |
| `update_after` | Cuántas pantallas por actualizar hacen que toque (§4) | 4 |
| `qa` | Variables y argumentos del modo de QA; `{root}` es una carpeta temporal vacía | Nada |
| `screens[].id` | Minúsculas, números, `.` y `-`. Igual en las dos plataformas, y no cambia aunque cambie el nombre | **Obligatoria** |
| `screens[].name` | Cómo la llama la persona | **Obligatoria** |
| `parent` | Pantalla de la que cuelga | Es una raíz |
| `importance` | `main`, `secondary` o `detail` | `secondary` |
| `platforms` | Dónde existe | Las dos |
| `files` | Globs de git, desde la raíz del repo, de lo que la dibuja en cada plataforma | No se sabe si cambió, y el comando lo dice |
| `size` | Ancho y alto del contenido, en puntos (Mac) o píxeles efectivos (Windows) | El de la app |
| `real_window` | Tiene vidrio, vibrancia o Metal: sólo vale la ventana compuesta por el sistema | `false` |
| `clip` | Segundos del clip, de 3 a 6 | Sin clip |
| `use` | `reference` (repo) y `product` (página, releases) | Ninguno |

Una clave desconocida es un error: el archivo se escribe a mano, y una mal escrita se perdería en silencio.

## 2. Reglas

- **Debe** capturarse sólo en el modo de QA, con datos de demostración. Nunca datos, rutas, nombres ni bibliotecas de la persona: hay repos públicos, y la rama de capturas también lo es.
- **No** se guardan capturas por cada feature. Si hace falta mirar algo, va a una carpeta temporal (`--out`) y se borra.
- **Se actualizan** en una revisión mensual, sólo si `status` dice que toca; o a mano; y antes de un release.
- **Sólo la última:** una captura reemplaza a la anterior.
- **Debe** aplicarse el tema en memoria, sin tocar las preferencias, y no activar la app, robar el foco ni pasar ventanas al frente.
- **Debe** decirse lo que falló. Una pantalla que falla conserva su captura anterior, marcada, y el comando sale con error.

## 3. La corrida

`capture` escribe `plan.json` en una carpeta temporal y abre la app con **`--qa-screens <carpeta>`**, el mismo argumento en Mac y Windows. La app recorre el plan en orden, muestra cada pantalla por su id y se cierra sola. En la carpeta queda `result.json`.

- `plan.json`: `{"contract": "nu9ve-screens-plan/1", "shots": [{"screen", "theme", "mode", "width"?, "height"?, "real_window", "clip"?}]}`.
- `result.json`: `{"contract": "nu9ve-screens-result/1", "version", "registered": [ids], "shots": [{"screen", "theme", "mode", "file", "method", "method_error"?, "clip"?, "clip_error"?, "error"?}]}`. `method` es `window` (compuesta por el sistema) o `view` (sólo la jerarquía de vistas). Se reescribe tras cada captura, así que un cierre inesperado conserva lo hecho.
- Un id que la app no registra es un error de esa captura, nunca una imagen de otra pantalla.
- **El entorno** de quien captura no llega a la app: sólo lo básico para abrir (`PATH`, `HOME`, idioma, carpeta temporal y, en Windows, las del sistema) y lo de `qa.env`. Lo que la app necesite de más va ahí, también `TZ`.
- **Conviene una ventana nueva por pantalla.** Una reutilizada conserva lo que dejó la anterior (paneles, desplazamiento, foco), y el resultado depende del orden y del tema. Mostrar una pantalla dos veces debe dar lo mismo.
- Si la app se cierra antes de terminar, el comando enseña lo último que escribió.

**Mac:** `ScreenRun` de `NuMacShell` hace todo menos llegar a cada pantalla. La app captura sus propias ventanas. Durante la corrida, `ScreenRun` también manda en esto:

- **Claro u oscuro** es el del plan, esté como esté la Mac. Una app que pone su propia apariencia la conserva.
- **La app no vuelve al Dock** ni se activa, aunque al abrir pida otra política de activación.
- **Una captura mala es un error:** la que sale más chica que su ventana, o de un solo color bajo la barra (menos de 1 pixel distinto en 2000). Antes se repite una vez, desde `show` y con más espera. Una pantalla que de verdad es de un color se registra con `allowsBlank`.

En Windows no hay todavía esa comprobación de la imagen.

**Windows:** `ScreenRun` de `Nu9ve.Core.Portable` recorre el plan y `scripts/windows/qa-skins.ps1` captura desde fuera con `PrintWindow`. Por cada captura `n` (desde 0), la app deja `n.ready` con `{"window": <HWND>}` o `{"error"}` y espera `n.done`. La app muestra sus ventanas sin activarlas.

### Ventana real en la Mac

| Cómo | Vidrio, vibrancia, Metal | Permiso | Detrás de otras |
| --- | --- | --- | --- |
| `cacheDisplay` | No: salen vacíos | Ninguno | Sí |
| ScreenCaptureKit sobre las ventanas **del propio proceso** | Sí | Ninguno | Sí |
| `screencapture -l <ventana>` desde otro proceso | Sí | Grabación de pantalla, para quien lo lanza | Sí |
| `CGWindowListCreateImage` | Sí | Ninguno para las propias | Sí, pero el SDK de macOS 15 ya no la ofrece |

Se usa la segunda. Si falla, se repite una vez. Si vuelve a fallar, una pantalla con `real_window` es un error, y las demás se capturan con `cacheDisplay` y `method: view`, con el motivo en `method_error`; el comando y el visor lo dicen. Lo que hace falta:

- **Una sesión gráfica.** Por SSH o sin iniciar sesión no hay ventanas que componer.
- **La ventana, abierta y con opacidad.** Con `alphaValue` 0 sale vacía.
- **Se dibuja como ventana inactiva** (botones grises, vidrio de la barra apagado), porque la app nunca se activa.
- **La escala es la de la pantalla donde está.** Se usa la de más píxeles por punto; en un monitor 1x, sale a 1x.
- Una app que deja de dibujar cuando su ventana está tapada (`occlusionState`) debe seguir dibujando durante la corrida.

### Clips

Sólo en la Mac, sólo en el tema de `reference`, y desde la ventana real. Salen un MP4 (hasta 1280 px y 1.5 MB, para la web) y un GIF (hasta 800 px y 2 MB, para un README); si pesan más, se prueba con menos calidad, y si aun así no caben, el clip falla. El video no tiene transparencia: las esquinas redondeadas de la ventana salen negras. Se graban cuadro por cuadro: con un flujo de ScreenCaptureKit, macOS cambia los botones de la ventana por su aviso de que se está compartiendo.

### Herramientas

`cwebp` es indispensable: sin él, el comando lo dice y no abre la app. Sin `ffmpeg` se guardan las imágenes y cada clip cuenta como fallido; `--no-clips` los omite. Las imágenes van en WebP, a 1600 px de ancho como máximo y calidad 82.

## 4. Índice y qué cambió

```text
.nu9ve-screens/            fuera de git (trae su .gitignore)
  macos/index.json
  macos/<tema>-<modo>/<pantalla>.webp  .mp4  .gif
  windows/…
  index.html  comments.json
```

`index.json` (`nu9ve-screens-index/1`) trae `app`, `name`, `platform`, `captured_at`, `themes`, `screens`, `shots` y `failed`. Cada captura lleva su `screen`, `theme`, `mode`, `file`, medidas, `bytes`, `method`, `version`, `commit`, `captured_at`, `sources` (el resumen del contenido de sus `files`) y `build` (el del ejecutable y sus bibliotecas). `core` es el commit de `nu9ve/core` fijado en la última corrida completa. Un lector acepta un índice sin `build` ni `core`.

Si los `files` de una pantalla cambiaron y `build` es el mismo, `capture` avisa: probablemente falta compilar.

`status` recalcula ese resumen con git sobre la copia de trabajo. Cuenta un cambio sin commit; no cuenta un rebase que deja el contenido igual. Una pantalla está por actualizar si cambió, no tiene captura o le faltan temas. Toca actualizar cuando son `update_after` o más. Si cambió el core fijado, lo dice sin contarlo: puede tocar todas las pantallas o ninguna. También dice qué globs no coinciden con nada y qué capturas son de pantallas que ya no están.

## 5. Dónde viven

- **Rama principal:** sólo las de referencia, de 6 a 10, en un tema (`reference` las copia a `docs/screens/<plataforma>/`).
- **El catálogo completo se queda en la máquina**, en `.nu9ve-screens/`, fuera de git: son varios MB. Sólo está el último juego.
- **Rama `capturas`, sólo si la persona la pide:** el catálogo completo de las dos plataformas, en **un solo commit que se reemplaza**. `branch` la prepara en local, sin tocar la copia de trabajo: pone las de aquí y conserva las de la otra plataforma. `bring` baja las de la otra. Se borra al terminar de comparar.
- **Subirla** es un paso aparte que pide la persona. `branch` escribe la orden, con `--force-with-lease`: si la otra plataforma subió entretanto, git la rechaza; se corre `git fetch` y `branch` otra vez.
- Un clon normal baja también esa rama. Donde estorbe: `git clone --single-branch`.

## 6. Visor y comentarios

`view` escribe `index.html` y lo sirve en `127.0.0.1`, con una dirección que lleva un secreto. Vistas: por tema, por app, mapa, y Mac junto a Windows; acepta carpetas de varias apps.

Los comentarios quedan en `comments.json` (`nu9ve-screens-comments/1`), junto a las capturas: `{"id", "app", "platform", "screen", "theme"?, "mode"?, "text", "at"}`. Sin `theme` ni `mode`, valen para todos. No van a ninguna rama.

El servidor existe porque una página abierta como archivo no puede escribir en el disco. Abierta así también sirve: guarda los comentarios en el navegador y los copia como Markdown o los descarga.
