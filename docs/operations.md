# Operación, instalación y debug

Estado y límites: [STATUS](STATUS.md). Estos comandos describen el código actual; no son una autorización para probar sobre tu única copia. El catálogo nuevo es independiente de `config.local.json` del legado.

## Arranque desde código

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -e .
nu9ve --help
nu9ve media --help
```

Python 3.9+ sólo para `nu9ve.py` y las utilidades de `manager/`; `media` y `save` necesitan `nuun-engine` (la app instalada o `cargo build` en `engine/`). El motor no necesita SDK cloud ni FFmpeg para copiar/verificar. FFprobe/FFmpeg siguen siendo herramientas de algunas utilidades/pruebas antiguas. App nativa: macOS 15+ y Swift 6.2+ para compilar.

macOS guarda estado en `~/Library/Application Support/n-creator-utils/media/`. `NU9VE_MEDIA_HOME` o `media --state-dir` eligen otro catálogo. Es local: no poner una SQLite WAL activa compartida en MEDIA. Usar paths físicos sin symlinks para estado/raíces; en pruebas, `/private/tmp` evita el alias `/tmp`.

## Registrar destinos

```sh
nu9ve media volumes register MEDIA9 /Volumes/MEDIA9 --role archive --prefix 001_raw
nu9ve media volumes register EDICION /Volumes/EDICION --role work --prefix 001_proyectos
nu9ve media volumes list
```

Registrar SONIDO de la misma forma para audio. La raíz ya debe existir en el disco correcto; no crear una carpeta para suplir un externo ausente. El registro modifica el catálogo local; no migra tu archivo. El default requiere volumen externo. `--allow-local` es una elección explícita para carpetas locales/fixtures, no redundancia adicional.

## Plan y ejecución

```sh
nu9ve media plan /Volumes/TARJETA --archive MEDIA9 --work EDICION \
  --project intro --profile canal-a --country mx --city oaxaca --cleanup > plan.json
# Revisar data.preview, destinos, limpieza y digest de la respuesta.
nu9ve media apply plan.json --digest DIGEST_REVISADO
```

`plan` no copia/borra media. El CLI JSON devuelve `{ok, command, data}` o un error; `apply` acepta el plan crudo o la respuesta completa de `plan`. Cambios entre revisión y ejecución pueden bloquear el job. El planner decide nombres históricos fechados y carpetas por tipo/año/mes (ver [CONTEXT](CONTEXT.md)); revisa `data.layout`/`data.preview` antes de aplicar. `nu9ve media job JOB_ID` muestra `progress` (fase, bytes copiados/verificados, MB/s). `nu9ve media relayout JOB_ID` renombra en sitio bundles Stalker de jobs terminados al naming [v1](contracts/media-naming-v1.md).

Flujo humano equivalente:

```sh
nu9ve save /Volumes/TARJETA --archive MEDIA9 --work EDICION \
  --project intro --profile canal-a --country mx --city oaxaca
nu9ve save all --archive MEDIA9 --work EDICION --project intro
```

`save` presenta resumen, rutas de destino por archivo y pide `GUARDAR`; `--dry-run` muestra el plan y `--yes` omite sólo esa confirmación estándar. Para conservar fuente: `--keep-source`. El atajo `save all mx TEXTO` equivale a `save all --country mx --project TEXTO`: el último texto ahora es **proyecto**, no ciudad. No combinar esos posicionales con `--country`/`--project`; ciudad y perfil se seleccionan con flags separados. El antiguo motor quedó como `legacy-save`, con sus riesgos intactos.

### Sólo respaldo, sin archivos de trabajo

```sh
nu9ve save all mx kasakarla-electroritual --archive MEDIA9 --no-work
# Para elegir una sola tarjeta:
nu9ve save /Volumes/EOS_DIGITAL mx kasakarla-electroritual --archive MEDIA9 --no-work
# Vista previa: no copia ni limpia. La confirmación explícita permite construir el plan archive-only.
nu9ve save /Volumes/EOS_DIGITAL mx kasakarla-electroritual --archive MEDIA9 \
  --no-work --confirm-archive-only --dry-run
```

`--no-work` elige archive-only con trabajo `skipped`: no copia al SSD, no crea entrega pendiente ni comprueba su disponibilidad. Sigue usando el planner, naming por tipo/año/mes, SHA-256 y journal del motor nuevo. Pide `SOLO MEDIA` para esta operación y después `GUARDAR`; `--confirm-archive-only` sustituye sólo la primera confirmación. `--yes` por sí solo no autoriza archive-only. No cambia la política de trabajo de próximas operaciones ni el SSD predeterminado. Es incompatible con `--work` o `--work-decision pending`. Tras verificar el archivo requerido, limpia la tarjeta según su perfil; `--keep-source` conserva los originales. `all` considera todas las tarjetas elegibles: usar una ruta si sólo quieres una.

Archivo sin SSD, explícito por operación:

```sh
nu9ve save /Volumes/TARJETA --archive MEDIA9 --work EDICION --project intro \
  --archive-only --confirm-archive-only --work-decision pending
```

`pending` registra entrega posterior al SSD y `skipped` la omite deliberadamente. La SD puede liberarse tras verificar los requeridos de ese plan. En Sony se retiran clips y fotos conservando los índices. Tras formatear en cámara y reconectar la SD, la app comprueba el trabajo en segundo plano. En un flujo sólo por CLI se puede usar `media confirm-cleanup JOB TARJETA`. País/ciudad no son campos de proyecto.

Para SD mixta, `--assignments archivo.json` acepta rutas relativas → `{project, profile, camera}`. Pares/bundles se asignan juntos. Categorías DJI: `dji-drone`, `dji-360`, `dji-action`; no hay aún registro persistente de modelos. La app permite revisar/asignar unidades y muestra rutas del plan.

## Jobs, biblioteca y pendientes

```sh
nu9ve media jobs
nu9ve media job JOB_ID
nu9ve media resume JOB_ID
nu9ve media library --work-state pending
nu9ve media deliver ASSET_ID --work EDICION
nu9ve media work-state ASSET_ID --state skipped
nu9ve media resolve ASSET_ID
nu9ve media restore ASSET_ID /ruta/destino-existente
nu9ve media handoff ASSET_ID > handoff.json
nu9ve media rename-project PROJECT_ID nuevo-titulo
```

Reintento por archivo, no rollback general. `paused`/`failed` requieren revisar error y reanudar; una operación completada no vuelve a limpiar. Recovered jobs se usan para restore/delivery, no para reanudar limpieza de una SD.

```sh
nu9ve media recover-catalog MEDIA9
```

Recovery lee recibos de archivo y vuelve a verificar bytes. No sustituye una estrategia de backup para todas las decisiones posteriores del catálogo; ver bloqueadores en STATUS. No borrar staging/contendedores de jobs a mano como solución rutinaria.

Stalker: `save CARPETA --source-kind stalker --keep-source`; sólo sesiones terminadas, bundle completo. Entregas: `--source-kind delivery --archive-only --confirm-archive-only --work-decision skipped --keep-source`. Publicación explícita: `media publication ASSET_ID RUTA_RELATIVA --channel CANAL --state published`; es metadata local, no un upload. Clipper sigue aceptando rutas por su propio flujo; el handoff nuevo necesita consumidor.

## App de desarrollo y launcher

Instalación local y actualización al código actual (no ejecuta backups):

```sh
python3 scripts/install_media_app.py
```

El `python3` con el que lo corres genera los íconos (el `make-icons.py` del core) y necesita **Pillow** y **fontTools**; además hacen falta `rsvg-convert` y `magick` de Homebrew. En la M1, ni el `.venv` del repo ni `/usr/bin/python3` (el de Xcode) traen esos módulos; el `python3` de Miniforge, primero en el PATH, sí. El script lo revisa antes de compilar: si falta algo, se detiene en un segundo, dice qué falta y, si otro `python3` del PATH lo tiene, cuál usar.

Reconstruye Swift en release y empaqueta el motor de Rust (`nuun-engine`) y el agente (`nu9ve`), sin Python desde F5 (g); instala en `~/Applications/nuun.app` (nombre visible **nüün**) y registra esa ruta en LaunchServices para Spotlight/Raycast. Si existe la instalación anterior `n creator utils.app` o `Nu9ve Media.app`, la migra al respaldo de builds fuera de Applications. Cierra la app desde su menú antes de actualizar: el instalador rechaza cualquier instancia abierta, sin cancelarla ni interrumpir un job. Conserva el bundle anterior fuera de Applications, en `~/Library/Application Support/n-creator-utils/app-backups/`. El catálogo y las preferencias se conservan; el reemplazo del bundle usa staging y restaura el anterior si falla el intercambio. Las copias anteriores no se borran automáticamente.

Busca **nuun**; la app se presenta como **nüün**. El nombre de archivo ASCII y los keywords nuun/nun se registran al instalar; la aceptación real de alias/ranking en Spotlight/Raycast sigue pendiente (el índice local no devolvió metadata durante esta sesión). No se crean ejecutables duplicados para los alias. Abrir o reabrir conserva el modo visible; cerrar la ventana deja la menubar. **⌘I** cambia la misma ventana a compacto; expandir abre completo y «Elegir archivos» abre selección intermedia. Completo admite fullscreen. `--background` inicia sólo en menubar. [Estados y límites](features/nuun-window.md).

**Firma estable** (decisión del usuario, 2026-11-26: es la base de la instalación en cada Mac). Una build ad-hoc es otra app para macOS, que vuelve a pedir acceso a discos y carpetas. Con un certificado de tu equipo (Apple Development o Developer ID Application) los permisos se conservan entre builds. El instalador elige, en orden: `--identity`, `NU9VE_SIGN_IDENTITY` y, si en el llavero hay una sola identidad «Apple Development» (`security find-identity -v -p codesigning`), esa, por su SHA-1. Si no hay ninguna o hay varias, firma ad-hoc y lo dice. `--ad-hoc` lo fuerza. Desde el 2026-11-27 esa elección y la firma son las del core ([`nu9ve_sign.py`](../vendor/nu9ve-core/scripts/nu9ve_sign.py), [prácticas §2.1](../vendor/nu9ve-core/docs/practices.md#21-firmar-y-notarizar)): de dentro hacia fuera (motor, agente y app), con runtime endurecido y `codesign --verify --deep --strict`; el registro sólo muestra el principio del SHA-1. La primera build firmada después de una ad-hoc vuelve a pedir los permisos una vez. Si `~/Applications` no existía cuando abriste Raycast, reinícialo para que vea la app.

La instalación es un snapshot: para incorporar cambios futuros vuelve a ejecutar el instalador. Ajustes → Diagnóstico muestra el build y la ruta del motor. Firma de desarrollo y ausencia de notarización siguen siendo límites de esta instalación local.

En «Ingreso», elige fuente/proyecto/MEDIA y **Copiar también al SSD para editar**:

- **Ninguno · sólo respaldo**: omite el EDICION incluso conectado, sin pendientes. Es la selección inicial.
- **Todo el lote**: respalda todo y copia también los archivos editables al SSD; índices/auxiliares siguen sólo en archivo.
- **Elegir archivos**: abre directamente selección intermedia desde compacto; pulsa **Inspeccionar archivos** si aún no hay lista; las miniaturas visibles se cargan bajo demanda. Marca las unidades que quieras editar y asigna proyecto por unidad si hace falta. Todo se respalda, incluidas las unidades sin marcar. Pares RAW/JPG y bundles se mantienen juntos. Sin marcas se requiere confirmar sólo respaldo.

Elegir una fuente o cambiar de tamaño no recorre archivos: **Inspeccionar archivos** inicia la lectura con loader y cancelación de respuestas obsoletas. **Elegir archivos** y **Preparar lote** desde Bandeja también la solicitan. En completo, fuente/expulsión, perfil/país/ciudad y archivo/SSD comparten un renglón; compacto y selección usan dos. Hay tres proyectos recientes directos, **Más recientes** y **Otro…** para uno manual; el lote respeta proyectos individuales. **Expulsar SD** es explícito, antes o después del job, y queda bloqueado durante una operación o inspección. Nunca expulsa automáticamente ni ofrece archivo/SSD como tarjeta. El grid carga hasta cuatro miniaturas simultáneas, con caché de 24 MB/160 entradas. Quick Look genera imágenes; AVFoundation toma el fotograma central de videos. Al mover el cursor sobre una miniatura de video se elige uno de seis tramos y se solicita una muestra sólo después de una breve pausa; no se copia el video al disco interno. Los auxiliares tienen placeholder y no se seleccionan para editar. Proyecto/perfil se asignan por unidad; para Stalker el lote sólo completa sesiones sin proyecto propio. Cámara avanzada y clasificación DJI siguen disponibles.

Activa **Limpiar SD tras verificar**, revisa el plan y confirma sólo respaldo cuando corresponda. La confirmación prepara el plan; **Ejecutar plan revisado** copia, verifica y después limpia. Si falla la verificación, no se autoriza la limpieza. Sony conserva su tratamiento especial. Revisa bytes, copias para editar y rutas por archivo antes de ejecutar.

En ajustes, **Apariencia** ofrece Claro/Oscuro/Sistema y matiz/saturación/brillo (HSV) del color base. Las nuevas preferencias comienzan en **Claro + #FFBB5C**. La paleta deriva fondo, tarjetas, campos, bordes, botones y barra de título; dashboard e importador comparten la misma superficie. El texto de las acciones principales elige negro/blanco según luminancia. Los cambios se aplican a SwiftUI y NSWindow, no sólo al tint. Las preferencias existentes se conservan; **Restaurar claro · #FFBB5C** aplica el nuevo preset. El modo compacto usa opciones verticales; selección y completo usan controles directos e imágenes sin tarjeta de fondo. **Al conectar una tarjeta**, el importador rápido se muestra por defecto si hay destinos registrados en línea; puedes desactivarlo desde Ajustes → Capturas. Sin destinos registrados en línea no aparece ni escanea la SD. **Probar vista del importador…** abre la misma vista compacta sin simular una conexión ni iniciar un job. La vista compacta permite nombre de lote, último proyecto y ninguna/todas/algunas copias para editar; la selección visual abre el tamaño intermedio y la revisión/ejecución puede continuar allí, sin crear otra ventana. El popup no inicia un job. Su reconexión física requiere validación separada. En Stalker se inspeccionan sólo bundles del primer nivel de la biblioteca (o el bundle elegido directamente), sin recorrer otros proyectos de Downloads.

### Perfiles y espacios de trabajo

Ajustes se divide en **Perfiles, Discos, Apariencia, Capturas y Diagnóstico**. En Perfiles crea/edita ID (`blog`), etiqueta, carpeta relativa (`blog_raw`) y discos sugeridos. La ruta es `<raíz SSD>/<prefix registrado>/<raw_dir>/<proyecto>`. La selección del perfil en la app aplica discos sugeridos; CLI debe elegirlos con sus flags habituales. La carpeta se incorpora al planner compartido y queda congelada en cada plan. No mueve backups previos. País/ciudad, proyecto y perfil siguen separados.

Boundary local para agentes/otras superficies, mediante `media rpc` (una petición JSON por proceso):

```json
{"method":"profiles","params":{}}
{"method":"save_profile","params":{"id":"blog","name":"blog","raw_dir":"blog_raw","work":"EDICION","archive":"MEDIA9"}}
```

La segunda petición cambia configuración local, no copia media. Volúmenes por ID/nombre registrado, roles validados y paths relativos sin traversal. No añade herramientas de escritura al MCP read-only.

Para construir un artefacto separado sin instalar:

```sh
swift test --package-path native/Nuun
python3 scripts/build_media_app.py --output dist/Media-dev-NUEVO.app \
  --configuration debug --skip-build
open dist/Media-dev-NUEVO.app --args --show
```

El builder no sobrescribe outputs existentes. `--skip-build` exige binario ya compilado; omitirlo para compilar. El motor se resuelve dentro de Resources al mover la app; las preferencias de builds antiguas no sustituyen ese snapshot. El updater/autostart de distribución siguen en [backlog](features/dashboard-launcher.md).

Build de distribución: firma Developer ID explícita; todavía requiere [gates de release](release.md). El bundle ya no depende de Python ni del checkout.

## Debug aislado

Para una sesión de prueba, elegir un `NU9VE_MEDIA_HOME` nuevo bajo `/private/tmp` antes de iniciar CLI/app. Registrar sólo directorios de fixture con `--allow-local` y usar `--keep-source`; carpetas del mismo disco no pasan la política normal de dos discos físicos. Fallos/cleanup se prueban con `FixtureVolumes`, no relajando validaciones de producción.

| Síntoma | Comprobar |
| --- | --- |
| No popup al insertar SD | Es esperado sin destinos registrados online. Con destinos, verificar identidad y que la fuente sea una tarjeta elegible; manual inspect sigue disponible. |
| `volume_identity_unavailable` | `diskutil`/`df`, permisos y montaje. No saltar la comprobación por nombre. |
| `source_changed` / `checksum_mismatch` | Revisar job, conservar archivos y no forzar limpieza; reproducción pequeña con fixture. |
| `source_has_new_material` | Lo planeado quedó verificado y limpio; aparecieron archivos nuevos en la SD durante la limpieza y **no están respaldados**. Inspeccionar la SD de nuevo y crear otro plan. |
| `destination_conflict` | Ya existe un archivo distinto con el nombre planeado (o un contenedor de plan esquema 1 sin owner). No sobrescribir ni borrar para ocultarlo; revisar cuál es cuál. |
| App ve otro catálogo/runtime | Entorno de lanzamiento, preferencias del bundle, runtime externo frente a incluido; no mezclar el catálogo temporal de UI con el normal. |
| Swift no puede escribir su module cache | El ambiente puede necesitar autorización de build fuera del sandbox. No es una razón para desactivar validaciones del motor. |

No hay aún un comando que exporte un bundle completo de diagnóstico/redacción ni rotación integral de logs. Jobs/progress/eventos viven en SQLite; el JSON RPC da errores con código. Evitar compartir catálogos/planes crudos sin revisar paths y metadata personal.

MCP local: `nu9ve media mcp`; stdio JSON-RPC, sólo búsqueda/resolución/jobs/volúmenes. No abre un puerto ni expone escritura. [Boundary y herramientas](../engine/nuun-engine/src/mcp.rs).

### Mapa de discos

**Biblioteca → Discos** muestra qué ocupa cada disco registrado y cualquier carpeta añadida con **Añadir carpeta…**. Esa carpeta nunca es destino ni activa el aviso de tarjetas. La especificación está en [mapa de almacenamiento](features/storage-map.md).

- **Analizar / Actualizar** sólo lee nombres, tamaños y fechas. No abre archivos ni escribe en el disco; el índice vive en `storage-index.sqlite3`, junto al catálogo, y se puede borrar sin perder nada más que los hashes guardados.
- **Comprobar** lee contenido sólo de lo que puede coincidir con el respaldo, empezando por lo más grande, y guarda cada hash. Requiere el respaldo conectado y analizado. Se detiene si inicias una copia; lo ya calculado se conserva.
- Un disco desconectado se sigue consultando con los datos de su último análisis y su fecha. **Sin contar** es el uso del disco que el recorrido no alcanzó.

```bash
nu9ve media storage-scan EDICION
```

```bash
nu9ve media storage-tree EDICION --path 0000_acomodar
```

```bash
nu9ve media storage-compare EDICION --path 0000_acomodar
```

### Bandeja Stalker, proyectos y liberar espacio

La bandeja lee `~/Library/Application Support/Stalker/library.json` (`stalker-library/1`) y revisa la biblioteca actual y `previous[]`. Una carpeta manual de Ajustes → Capturas se añade a esas ubicaciones; no oculta las antiguas. Si no hay registro ni carpeta elegida, prueba `~/Movies/Stalker`. Sólo se inspeccionan bundles del primer nivel; las rutas ausentes/errores son visibles y hay actualización manual. Los eventos de las bibliotecas y del registro actualizan la bandeja sin sondeo periódico. Un registro creado cuando su directorio padre aún no existía requiere actualizar manualmente o reabrir.

Cada sesión terminada pendiente muestra preview de su video de pantalla, fecha, duración y pistas cuando el manifiesto lo permite, además de proyecto y país. «Preparar lote» abre una biblioteca y prepara todas sus sesiones pendientes en un plan revisable; el proyecto puede asignarse por sesión con los tres proyectos recientes o texto libre. Una raíz de biblioteca equivale a un plan; varias raíces se procesan por separado. El `manifest.project` versión 1 es una sugerencia confirmable; sin él se muestra «Sin proyecto». Las etiquetas se guardan por UUID en el catálogo, resisten el renombre del bundle y **no escriben el manifiesto**. Cada sesión terminada también conserva las acciones individuales «Guardar» / «Guardar y preparar». El país también se congela por unidad. No se infiere un proyecto por proximidad con otra grabación.

1. En Bandeja, asignar proyectos y preparar la sesión/biblioteca.
2. En Ingreso, elegir MEDIA y ninguna/todas/algunas copias de trabajo; revisar el plan. Por defecto, **Ejecutar plan revisado** copia, verifica y después revisa Clipper/reenlaza con ACK antes de retirar cada original local. El bundle completo queda en MEDIA y, si se eligió, EDICION.
3. Ajustes → Capturas → **Conservar el original Stalker después del respaldo** deja esa sesión para liberarla manualmente después. También se conserva automáticamente si Clipper no está disponible, hay proyectos/colas desconocidos, falla el reenlace o cambia una copia/origen durante la revisión. La respuesta del plan muestra por sesión qué se liberó y qué quedó retenido.
4. Para una sesión archivada anteriormente o retenida por la política/una compuerta, abrir **Inicio** → «sesiones archivadas con original local» → **Revisar liberar local…**. En la hoja de liberación, revisar rutas, bytes y bloqueos. Si hace falta, **Reenlazar Clipper al destino verificado** pide el cambio al CLI de Clipper y valida su ACK. Para un original Stalker se prefiere una copia completa y verificada del EDICION; si no existe, se propone MEDIA. No se editan JSON de Clipper desde nüün.
5. **Liberar copias del plan…** es la acción manual para esos casos y pide una confirmación propia. Sólo retira archivos mostrados tras rehash de MEDIA, relectura del origen y comprobación actual de dependencias; el registro permite reanudar tras interrupción. Las carpetas vacías se retiran; metadata Finder ignorada puede dejar una carpeta mínima.

La aplicación no puede hacer una transacción ACID entre discos, catálogo y Clipper. Es un flujo único y journalizado: las copias se verifican primero, Clipper confirma los relinks después, y cada retiro se registra antes de borrar. Si se detiene a mitad, el respaldo permanece y el original que falte se conserva o se reanuda desde el mismo plan.

**Antes de liberar, cerrar edición y exportaciones de Clipper.** No hay un lease compartido con consumidores; no es seguro editar/importar fuentes simultáneamente durante el retiro. Los proyectos/consumidores externos no registrados (por ejemplo Final Cut) requieren revisión humana.

Ajustes → Capturas permite elegir el **ejecutable de Clipper** (por ejemplo el `bin/clipper` de su entorno), o se busca `clipper` en PATH, `~/.local/bin` y Homebrew. Sin CLI válido, proyectos desconectados, colas que aún fijan originales, respuestas desconocidas o ACK incompleto, la liberación automática queda bloqueada y conserva el original. «Actualizar dependencias del plan» permite revalidar después de resolver el bloqueo. Los planes pendientes siguen en Actividad → Planes guardados / reanudar.

El guard de proyectos antiguos revisa sólo lectura los proyectos del directorio estándar `~/Downloads/clipper-projects` (o `CLIPPER_PROJECTS_ROOT`), los del primer nivel de Downloads, el registro de proyectos enlazados y snapshots de la cola. Un proyecto antiguo que usa una ruta pero no está adoptado en la biblioteca **bloquea** la liberación: requiere adopción/relink en Clipper; nüün no lo migra silenciosamente. Un proyecto en una ubicación desconocida/no registrada no puede descubrirse de forma garantizada. Jobs fallidos/cancelados con snapshots conservados se tratan conservadoramente como dependencias; terminar o retirar la cola antes de liberar.

### Material anterior en EDICION y catálogo completo

En **Biblioteca → Discos**, elegir una carpeta de un SSD registrado. **Comprobar** compara su contenido con MEDIA, aunque los nombres difieran; ver [Mapa de discos](#mapa-de-discos). **Respaldar…** lleva al ingreso con limpieza desactivada y sólo archivo: sirve para una carpeta de raws que admita el planner. Carpetas de proyectos de editor/Final Cut siguen rechazadas por ese planner; no es un backup general de bibliotecas editoriales. Antes de liberar cualquier archivo sin cobertura, archivarlo primero. **Revisar liberación…** verifica contenido actual en MEDIA, incluso con nombres históricos diferentes. Retira sólo media editable/bundles completos; conserva `clipper/`, `renders/`, bibliotecas FCP y auxiliares ajenos. No es una eliminación recursiva del proyecto. Las ubicaciones de trabajo retiradas siguen en los recibos históricos y `sources` las reporta como retiradas.

La auditoría por CLI `media coverage` sigue disponible y no reutiliza hashes entre corridas.

**Ajustes → Discos → Respaldar catálogo y perfiles** guarda una instantánea consistente SQLite en `.ncreator/catalog-backups/`, con recibo SHA-256 y lectura de verificación. Incluye todas las tablas: proyectos/aliases/asociaciones, perfiles, etiquetas Stalker, configuración de integración, decisiones de trabajo/publicación, operaciones y ACKs. También se genera tras `apply` de ingreso y antes/después de liberar. Si falla el backup previo, no comienza el retiro; si falla el posterior, se informa que el retiro ya terminó y que falta guardar el estado final. No incluye preferencias visuales de macOS, informes derivados ni bases privadas de Stalker/Clipper. No hay rotación automática de snapshots.

Para recuperar esas decisiones, con nüün y sus workers cerrados: verificar SHA-256 contra el recibo y `PRAGMA integrity_check` del snapshot; copiarlo como `catalog.sqlite3` a un **directorio de estado nuevo**, sin mezclar WAL/SHM anteriores, y elegir ese estado mediante `--state-dir` / `NU9VE_MEDIA_HOME`. Conserva rutas e identidades de los discos registrados. `recover-catalog` desde recibos sigue siendo una alternativa con menos metadata humana; no sustituye esa instantánea.

CLI/RPC comparten el mismo boundary: `capture-libraries`, `tag-capture`, `backup-metadata`, `plan-release`, `relink-release`, `apply-release`, `release-plans`. La liberación acepta sólo ID + digest de un plan registrado en este catálogo, no una lista arbitraria de archivos ni un informe de cobertura.
