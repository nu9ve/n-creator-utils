# Extensiones de la suite: ajustes, recetas, fuentes, efectos, herramientas, módulos y MCP

Estado: **propuesta** (2026-11-28), con las decisiones del usuario del mismo día (§8). Ya escritos: el catálogo como datos, [`nu9ve-commands-v1`](../contracts/nu9ve-commands-v1.md) (§7.1), y el borrador de [`nu9ve-extension-v1`](../contracts/nu9ve-extension-v1.md) con los niveles 1 a 3 y los modos de autonomía (§7.2). La pidió el usuario el mismo día: que cada persona adapte las apps sin recompilarlas, iterando con su agente, con lo que agrega verificado y visible. Ejemplos suyos:

- efectos de Clipper escritos al vuelo por el agente, que se vean y que compilen;
- descargas de canciones en nüün con yt-dlp o scdl sin fijarlos en el repo;
- fuentes abiertas en nove (NASA, datos de la ciudad) mezcladas con las capas de Atlas, respetando sus límites;
- subaéreo y cada mercado como piezas opcionales de nove, no forzadas;
- configurar por MCP acciones, entradas y salidas sin recompilar.

Leído en los repos el 2026-11-28 (core `53c21c7`): Clipper (`docs/motion-spec.md`, `src/clipper_tui/motion_spec.py`, `theme_kits.py`, `app_service_contract.py`, `native/clipper-macos-render`), nüün (`manager/file.py`, `engine/crates/nuun-recipe`, `nuun-media`, `nuun-engine/src/mcp.rs`), nove (`docs/source-connectors.md`, `docs/dataset-model.md`, `contracts/port-v1.md`, `docs/mcp.md`), SoundBender (decisiones 034, 037, 042, 049), curado (ADR-037), Stalker (escena MIDI), neuf (`scripts/validate-bundle.py`), y en el core `nu9ve-mcp-v1`, `nu9ve-engine-v1`, `nu9ve-registry-v1`, [GPU](platforms/gpu.md), [módulos](suite-modules.md), [licencias](licensing.md), [perfiles y páginas](profiles-pages-actions-next.md) y [proyectos y flujos](projects-pages-flows-next.md).

## 1. No es una sola cosa

Lo que el usuario llama «plugin» son siete niveles distintos. Cambian en cuánto poder tienen y en cómo se verifican; la misma idea los une (§2).

| Nivel | Qué es | Ejemplos | Corre | Cómo se verifica | Hoy |
| --- | --- | --- | --- | --- | --- |
| 0 · Ajuste | Un valor | Tema, atajos, mapa del controlador | Nada | Su esquema | Capas suite → app → perfil, decididas el 27 nov ([prácticas §4](practices.md#4-lo-compartido-y-su-copia)) |
| 1 · Plantilla o receta | Datos que el motor interpreta, sin código | Overlays `clipper-motion/1`, theme kits, recetas de nüün, racks de SoundBender, presets de curado | El motor | `lint`, vista previa, imagen de referencia | Clipper ya las carga de carpetas del usuario (`CLIPPER_OVERLAY_TEMPLATES`), con 45 dorados y una guía «Para LLMs» |
| 2 · Flujo | Un grafo de acciones existentes | Flujos de nove (`port-v1`), procesos de nüün | El motor | `workflow_validate` (ciclos, tipos, unidades); nace deshabilitado | nove: documento y validación hechos, cinco `op` sin correr |
| 3 · Fuente | Un conector declarativo a datos públicos | NASA, datos abiertos de la ciudad, un mercado | El motor, con hosts fijados y límites | Corrida en seco de una petición; procedencia por revisión | nove: propuesto en `dataset-model.md`; el piloto sólo trae manifiestos curados |
| 4 · Efecto | Código de GPU compilado por el motor | Efectos de Clipper, de la escena de Stalker, de SoundBender | La GPU, desde el motor | Compilar (WGSL con `naga`), una imagen dorada y un presupuesto de tiempo | Clipper compila Metal en ejecución, pero sólo sus siete shaders; la [GPU](platforms/gpu.md#7-orden-propuesto) propone WGSL como fuente única |
| 5 · Herramienta | Un programa de afuera que la app usa | yt-dlp, scdl, demucs, ffmpeg | Un proceso aparte (`nu9ve-jobs`) | Versión registrada y un argumento de prueba | nüün las busca en el `PATH` y `doctor` las lista; no se fijan en el repo |
| 6 · Extensión con código | Código de la persona o del agente | Un descargador nuevo, una transformación, un adaptador | Un proceso aislado con permisos | Pruebas con datos de ejemplo, aprobación por hash | No existe. Sólo neuf usa `sandbox-exec`, y en QA |

Fuera de la tabla:
- **Módulo de app:** una función de primera mano que la persona prende o apaga por perfil (subaéreo, cada mercado). No es una extensión: viene con la app, o con `inner-core` si es privada. Hoy nove muestra según lo que hay en la biblioteca, sin interruptor.
- **Herramienta MCP:** no es un nivel. Es una de las caras de una acción (§2).

## 2. La idea que los une: todo es una acción del catálogo

La suite ya tiene un catálogo de acciones por app con id estable ([interacción §1](../contracts/nu9ve-interaction-v1.md#1-un-solo-catálogo), [perfiles y páginas §7](profiles-pages-actions-next.md#7-decisiones-del-usuario-2026-11-27)). La misma acción ya es un atajo, un botón y un control del aparato ([surface](../contracts/nu9ve-surface-v1.md)). La propuesta es que **una extensión sólo agregue acciones a ese catálogo**, cada una con su `input_schema`, su salida y su nivel de MCP. Desde ahí, sin recompilar:

- aparece en el menú, la paleta y Ajustes de la app;
- se puede asignar a un control del aparato;
- es un nodo de los flujos de nove o de los procesos de nüün;
- y `nu9ve mcp` la ofrece como `<app>_<acción>`, por el `mcp_tools_v1` que el motor ya publica ([MCP §4](suite-mcp.md)).

Así, «configurar por MCP acciones, entradas y salidas» es escribir una receta, un flujo o un manifiesto. El motor lo valida y lo publica como acción, y no hay que tocar el servidor MCP. Las herramientas dejan de estar fijas en el código: son datos del catálogo.

## 3. Cómo itera la persona con su agente

1. El agente escribe en la carpeta de extensiones del perfil (§4) o llama a `<app>_extension_draft` por MCP (nivel Editar, con su permiso de 60 minutos y deshacer).
2. Llama a `<app>_extension_check`: el motor valida el manifiesto, compila o lintea según el nivel, corre las pruebas de la extensión con sus datos de ejemplo y devuelve los errores con línea y columna. Es un bucle rápido y sin efectos.
3. Con `<app>_extension_preview`, la app muestra el resultado: el render de un cuadro, la hoja de contacto, la capa en el mapa o la corrida en seco de la fuente.
4. La persona **aprueba en la app**, nunca por MCP: un diálogo nativo con lo que pide (hosts, carpetas, herramientas) y el diff contra la versión anterior. La aprobación se ata al hash del manifiesto y del código. Si algo cambia, vuelve a «sin aprobar».
5. Queda habilitada para ese perfil y la app la recarga en caliente: vigila la carpeta por eventos, como el agente vigila los mapas.

Esto resuelve el choque con la decisión del 2026-11-19 (no ejecutar «un comando leído de un archivo»): nada corre por haber aparecido en una carpeta, sólo lo que la persona aprobó con ese hash.

## 4. Dónde vive

- **Carpeta:** `~/Library/Application Support/nu9ve/extensions/<app>/<id>/` con `extension.json`; en Windows, `%LOCALAPPDATA%\nu9ve\extensions\…`. En QA, bajo la raíz de QA. Habilitar es una clave de la capa de perfil: la carpeta es de la persona y el perfil dice cuáles corren. Una extensión de la suite (`extensions/suite/<id>/`) la ven todas las apps que declaren sus acciones.
- **Manifiesto** (`nu9ve-extension-v1`, borrador): `id`, `version`, `kind` (`template`, `recipe`, `flow`, `source`, `effect`, `tool`, `worker`), `app` o `suite`, `actions[]` con esquema y nivel, `permissions` (`hosts`, `read`, `write` dentro de su carpeta y de las entradas que se le dan, `tools`), `limits` (por host: peticiones por intervalo, `Retry-After`, bytes), `origin` y `license` (la [GPU](platforms/gpu.md) ya pide `origin`: «un kernel sin origen claro no entra»), `tests` y `secret_refs` (los secretos van al llavero, nunca en el archivo).
- **Herramientas:** `tools.json` de la máquina, con la ruta y la versión de cada una, que la persona instala (Homebrew o `uv tool`) y la suite sólo registra. Una extensión pide `yt-dlp >= 2026.10`, no lo trae. Como corren en un proceso aparte, sus licencias (scdl es GPL) no tocan los binarios cerrados ([licencias](licensing.md)).

## 5. Qué va en cada lugar

| Dónde | Qué |
| --- | --- |
| **core, contrato** | `nu9ve-extension-v1`: carpeta, manifiesto, estados (`draft`, `checked`, `approved`, `enabled`, `broken`), aprobación por hash, permisos, límites y cómo se vuelven acciones del catálogo y herramientas MCP |
| **core, Rust** | `nu9ve-extensions`: leer y validar el manifiesto, el hash y la aprobación, vigilar la carpeta, el limitador por host (token bucket, `Retry-After`, jitter), resolver `tools.json`, y el lanzador aislado sobre `nu9ve-jobs` (perfil de seatbelt en macOS generado desde los permisos; Job Object y AppContainer en Windows) |
| **core, Swift y C#** | La vista común: el catálogo navegable de extensiones y módulos (buscar, por tipo, por estado, en vez de una pared en Inicio), la hoja de aprobación con permisos y diff, y la insignia de estado |
| **core, GPU** | El catálogo de efectos WGSL de la [propuesta de GPU](platforms/gpu.md), con el mismo manifiesto: un efecto de la persona entra por el mismo camino que uno de la suite |
| **inner-core** | Lo que nunca se abre: un catálogo compartido o firmado entre personas, conectores que piden la cuenta de nu9ve, mercados o fuentes de pago, y la sincronización de extensiones entre máquinas ([módulos §2](suite-modules.md)) |
| **cada app** | Sus `kind` y quién los corre: Clipper sus efectos y plantillas, nüün sus descargadores, nove sus fuentes y flujos, SoundBender sus racks. Y sus módulos, prendidos por perfil |

El shell base (`NuMacShell`, `Nu9ve.WinUI`) sólo necesita dos cosas: una página de Ajustes «Extensiones y módulos» con la vista común, y que las acciones nuevas entren a menús y paleta sin recompilar. Las dos salen del catálogo de acciones.

## 6. Los casos del usuario

- **Efecto de Clipper:** `kind: effect`, un `.wgsl` con parámetros con nombre de 0 a 1 (como propone la escena de Stalker), una imagen de referencia y un presupuesto por cuadro. `check` compila con `naga` (y a MSL para el render nativo de Mac), `preview` renderiza un cuadro y la hoja de contacto, y el motor lo recarga sin reiniciar. Hoy Clipper fija sus shaders Metal por nombre y no valida los `.hook` de libplacebo: ese es su cambio.
- **Descargas en nüün:** `kind: tool`, con `tools: ["yt-dlp"]`, una acción `media.download` (entrada: URL; salida: archivo en el buzón de la biblioteca) y los argumentos como plantilla cerrada, nunca un shell libre. scdl es otra extensión con su `secret_ref` para el token de SoundCloud. nüün deja de depender del `PATH` y de variables de entorno.
- **NASA y la ciudad en nove:** `kind: source` con `http_json`, `hosts: ["api.nasa.gov"]`, `limits` (la `DEMO_KEY` de NASA permite unas 30 peticiones por hora; con clave, mil), cadencia mínima, `terms_url` y su salida como dataset de [`nu9ve-data-v1`](../contracts/nu9ve-data-v1.md) o capa geográfica de Atlas. Es lo que nove ya propone en `dataset-model.md`. Los datos de la ciudad suelen ser CKAN o ArcGIS REST: un manifiesto por portal.
- **subaéreo y mercados:** módulos de nove, apagados hasta que el perfil los prende. Lo que corre detrás (subaéreo, un mercado) se anuncia como capacidad en `engine_info`, y la interfaz muestra según lo que hay ([módulos](suite-modules.md): «si el paquete no está, la función no aparece»). Un mercado de pago va en `inner-core`.
- **MCP:** una receta o un flujo nuevos son acciones, y su herramienta MCP aparece sola (§2).

## 7. Orden propuesto

1. **El catálogo de acciones como datos** en cada motor, publicado en `mcp_tools_v1`. Es la base de todo y ya está a medias: SoundBender tiene ids estables (`682396b`) y nove su `port-v1`.
2. **`nu9ve-extension-v1` y `nu9ve-extensions`** sólo con los niveles 1 a 3 (plantillas, flujos y fuentes, sin código), más la hoja de aprobación. Primer usuario: nove con NASA; segundo: Clipper con sus plantillas, que ya existen.
3. **`tools.json` y el nivel 5**, con nüün y yt-dlp.
4. **Efectos WGSL**, con la GPU (C1 a C3 de [su orden](platforms/gpu.md#7-orden-propuesto)) y Clipper.
5. **El nivel 6**, código aislado, al final y sólo si los anteriores no alcanzan.
6. **Módulos por perfil en nove** (subaéreo, mercados), en paralelo, porque no dependen de lo anterior.

## 8. Decisiones del usuario (2026-11-28)

1. **Cuánto hace el agente solo: por modos de autonomía, por app.** La persona elige en cada app un modo, por ejemplo «preguntar», «auto» o «acceso completo», y el modo dice qué puede hacer el agente sin confirmar. La regla de fondo: **el agente hace los cambios solo, salvo los irreversibles**, que siempre piden confirmación en la app. Todo cambio reversible se puede deshacer pidiéndolo («revierte el último cambio»), como el registro de cambios del agente con deshacer que ya tienen `nu9ve-mcp` y nove. Esto reemplaza la aprobación por hash de §3 para lo reversible: el hash sigue sirviendo para saber qué versión corre y para volver a la anterior. Falta escribir los modos y qué es irreversible en cada nivel; va con `nu9ve-extension-v1` y con los niveles de [`nu9ve-mcp-v1`](../contracts/nu9ve-mcp-v1.md).
2. **Código: Python primero**, en un proceso aparte con su entorno de `uv`, para probar ya con yt-dlp. El manifiesto deja abierto el `runtime`, para sumar después JavaScript (Node o Bun) u otros.
3. **Efectos: WGSL**, como la opción C de la [GPU](platforms/gpu.md).
4. **Compartir: no por ahora, pero sí habrá catálogo.** La idea es poder ver un catálogo, bajar una extensión e integrarla fácil. Habrá dos clases:
   - **abiertas**, totalmente fáciles de instalar (yt-dlp, scdl, una fuente pública como NASA), en un catálogo público;
   - **un marketplace con cuenta**, en `inner-core`: firmado, con revisión, y con lo de pago o lo que pide la cuenta de nu9ve.
5. **Módulos de nove:** decide nove. Si detecta datos de un módulo, lo muestra solo, como hoy. Aparte, las **extensiones** le suman lo que crearon otros: otros mercados, estrategias, APIs que seguir y herramientas comunes, desde el catálogo.
6. **Borradores y cambios:** el agente puede dejar borradores y hacer cambios sin preguntar, salvo los irreversibles (punto 1). Siempre se puede pedir que revierta el último cambio.

### Lo que cambia en la propuesta

- §3, paso 4: «aprobar en la app» queda sólo para lo irreversible y para lo que el modo de la app no permite; lo demás lo hace el agente y queda en el registro de cambios con deshacer.
- §5: el catálogo público de extensiones abiertas va en el core (o en un repo público que el core lee); el marketplace con cuenta, en `inner-core`.
- §7, paso 2: los modos de autonomía entran con `nu9ve-extension-v1`, antes de la primera extensión que corra.
- **Modos, escritos el mismo día** ([`nu9ve-extension-v1` §5](../contracts/nu9ve-extension-v1.md#5-modos-de-autonomía)): Preguntar, Auto (por omisión) y Acceso completo. Irreversible es lo que el deshacer no revierte ([`nu9ve-commands-v1` §3](../contracts/nu9ve-commands-v1.md#3-reversible-e-irreversible)), y se confirma en la app en cualquier modo.
