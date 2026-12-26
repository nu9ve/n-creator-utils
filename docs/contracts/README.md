# Contratos del ecosistema de media

Revisado 2026-12-08: las menciones a `media/*.py` (borrado el 2026-11-29) apuntan al motor de Rust y los «Pendiente» de abajo se cotejaron con el código. Revisado 2026-11-26: la fila de Atlas y los pendientes de abajo se cotejaron con el código y con [atlas-drone-v1](atlas-drone-v1.md#estado-del-lado-nüün--2026-11-08); las secciones fechadas conservan su fecha. Actualización 2026-10-29: hay productor de handoff, recibos, servicio JSON y MCP read-only en este repo. El contrato entre apps sigue **en revisión**; Stalker y Clipper (CLI/TUI) ya lo adoptaron con los límites de su fila. Estado completo: [STATUS](../STATUS.md). Propuesta inicial: 2026-10-24. Este directorio es el índice central de almacenamiento e intercambio entre n-creator-utils, Stalker y Clipper; Atlas participa como consumidor adicional. No declara adopción de cambios en los otros repos.

Fuera de media, y para cualquier app nativa de nu9ve: [apps de macOS v1](../../vendor/nu9ve-core/contracts/macos-app-v1.md) (barra de título, menús, Acerca de, documentos, distribución y adopción). Su aspecto visual compartido (roles de color, opciones de Apariencia, skins e identidad de cada app) está en [tema visual v1](../../vendor/nu9ve-core/contracts/nu9ve-theme-v1.md), su par en Windows en [apps de Windows v1](../../vendor/nu9ve-core/contracts/windows-app-v1.md), y la base de teclado e interacción (catálogo de atajos, badges con capas por modificador, ayuda contextual y panel ⌘/) en [teclado e interacción v1](../../vendor/nu9ve-core/contracts/nu9ve-interaction-v1.md); ambos son propuestas.

Para que un agente use cualquier app de la suite: [servidores MCP v1](../../vendor/nu9ve-core/contracts/nu9ve-mcp-v1.md) (propuesta, 2026-11-09), con cuatro niveles (leer, mostrar, editar, actuar), permiso por sesión y estado por app. Parte del MCP de nove.

Para avisar por el sistema operativo con las mismas reglas en todas las apps: [avisos del sistema v1](../../vendor/nu9ve-core/contracts/nu9ve-notifications-v1.md) (propuesta, 2026-11-10), con la cola de entregas de nove en Windows como base: el aviso de la app es la verdad, el clic lleva al objeto exacto, «todo salvo excepciones», límites, caducidad y sonido.

Para que cada skin suene igual en todas las apps: [sonido de tema v1](../../vendor/nu9ve-core/contracts/nu9ve-sound-v1.md) (propuesta, 2026-11-10), con el motor de sonido v2 de Fractos como única fuente, correspondencia de señales, gestos y voces por skin, y reglas de silencio. Sin implementar fuera de Fractos.

Contrato aditivo de [cierre de proyectos](project-closeout-v1.md): decisiones, finales vinculados, descarte confirmado de renders y límites de Clipper/Final Cut.

[Transcripciones de Clipper en MEDIA](clipper-transcripts-v1.md), 2026-11-07, propuesta: Clipper exporta y nüün copia y verifica en `004_datos/clipper/transcripts/`, ligadas al video respaldado.

[Ingreso directo](ingest-flow-v1.md), 2026-11-05: tres pantallas, soporte sin proyecto editorial, una autorización del plan y progreso global.

[Identidad portable y adopción F0](suite-volume-f0.md): marcador compartido, índice transportable y lectura de discos registrados desde otra instalación.

[Copias entre discos de trabajo](suite-work-copy-v1.md), 2026-11-23, propuesta: copia verificada VIAJE → EDICION con fechas, recibo `nuun-work-copy/1` en los dos discos y copias exactas de los índices de las demás apps en la carpeta de nüün, para que nove registre el destino sin hashear. [Diseño de los cuatro flujos](../features/suite-disks-flows.md).

[Conversaciones por dispositivo](suite-conversations-v1.md), 2026-11-23, propuesta: historial de Claude Code, Codex y Claude (app) en `004_datos/conversaciones/<colección>/<device_id>/` de un MEDIA, con recibo por respaldo y copia de trabajo opcional para nove; sólo con decisión explícita por colección.

## Lectura vigente · 2026-11-06

Clipper ya ofrece retiro editorial con desregistro en CLI/TUI; nüün conserva editables y observa deps frescos, sin invocar automáticamente retire. Atlas amplió su propuesta a A1–A10 (6 noviembre), todavía sin implementación nüün. Las filas y pedidos antiguos conservan su fecha: contrastar los «Pendiente» con los cierres posteriores antes de abrir trabajo nuevo. Prioridad operativa actual en [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md); no confundir adopción en fixtures con aceptación física.

## Cierre contractual vigente · 2026-10-29

Nüün incluye delivery completo en sources/handoff, reenlaza por handoff de destino
con ACK de todos los miembros y publica revisiones Stalker project-only bajo el
mismo asset, conservando copias/recibos/historia. Usa el escritor Stalker existente
sobre una copia nueva; retitle in-place conserva sus guardas. La adopción editorial
sigue siendo explícita en Clipper CLI/TUI. Integraciones opcionales y consumidores
conocidos offline se distinguen. [Contrato exacto](media-library-v1.md#cierre-productor-clitui--29-octubre-2026),
[evidencia y límites](../STATUS.md). Las notas/filas anteriores a este cierre
conservan la evidencia de sus fechas; el consumidor multiarchivo actual consta en
[Clipper](https://github.com/nu9ve/clipper/blob/main/docs/2026-10-29-cli-tui-contract-closure.md).
Sin cambios de Studio, instalación nueva ni aceptación física.

## Cierre productor · 2026-10-28

Nüün implementa metadata aditiva de reloj/procedencia, editable_members/media_bytes,
manifest_sha256, revisiones explícitas y mapping opaco clipper_profile. Handoff,
schema y ejemplo generado describen miembros por volumen/recibo. Detalle vigente:
[productor](media-library-v1.md#productor-aditivo-de-biblioteca--28-octubre-2026).
El coordinador de retitle y el despacho de recuperación pending están implementados;
Stalker ya adoptó la capability en fixtures (ver su fila y STATUS). `archived:false` solo ya no autoriza cambiar completed.
[APIs, schema, fixtures, errores y aceptación para Stalker](stalker-retitle-v1.md).
Clipper CLI/TUI ya adoptó campos nuevos y portable handoff; ver su fila vigente
y el cierre posterior. Evidencia del productor en [STATUS](../STATUS.md).
Las filas históricas de pendientes abajo conservan origen/fecha; esta sección
sustituye el estado pendiente de reloj, miembros, manifest y mapping.

## Señal sostenida de Stalker · 2026-10-28

Revisión aditiva 1.4 del contrato propietario de captura: `mods` ahora puede
incluir flancos agregados y posición del cursor habilitado; encabezado opcional
`modifierTracking: "physical-fn/1"`. [Semántica y límites](https://github.com/nu9ve/stalker/blob/main/docs/input-events.md#ctrlfn-mantenidos-para-zoom-y-seguimiento).
Nüün conserva el bundle completo sin interpretar ni reescribir eventos.
No cambia naming, sessionID, digest, retitle ni la política de archivo/retiro.
Clipper CLI/TUI ya implementa el efecto Ctrl+Fn y Ctrl+Option sostenido;
desde la actualización revisada el 5 de noviembre está activo por defecto,
condicionado a gestos registrados válidos y desactivable por proyecto.
[Contrato y evidencia del consumidor](https://github.com/nu9ve/clipper/blob/main/docs/dynamic-framing.md#zoom-sostenido-del-cursor).
No implica controles de Studio ni aceptación larga del ecosistema.

## Autoridad y compatibilidad

| Contrato | Autoridad | Estado |
| --- | --- | --- |
| Captura, archivos, reloj y audio `stalker-clipper/1`, revisión 1.4 | [Stalker](https://github.com/nu9ve/stalker/blob/main/docs/clipper-contract.md), considerar notas locales actuales | Implementado por productor/consumidor con límites documentados en sus repos. No duplicar ese schema aquí. |
| Proyecto/timeline/perfiles y App Services | [Clipper](https://github.com/nu9ve/clipper/blob/main/apps/APP_CONTRACT.md) y [servicios](https://github.com/nu9ve/clipper/blob/main/apps/APP_SERVICES_CONTRACT.md) | Contratos existentes; no escribir proyectos desde el archivador. |
| Descubrimiento `nu9ve-inspection/1` | [inventory.py](../../manager/inventory.py) | Implementado aquí; observaciones sin garantía de importabilidad/integridad ni destinos. |
| Handoff de biblioteca `creator-media-handoff/1` | [Especificación](media-library-v1.md) + [schema](media-handoff.schema.json) | Productor en el motor de Rust (`handoff.rs`, `sources.rs`; antes `media/library.py`) y consumidor Clipper CLI/F6 implementados. Sources sigue disponible. Límites de tipos/revisiones en la fila Clipper. [Ejemplo](examples/handoff.json) usa datos ficticios. |
| Naming y carpetas de media v1 | [Especificación](media-naming-v1.md), productor [layout.rs](../../engine/crates/nuun-media/src/layout.rs) | Implementado aquí (planes esquema 2, `relayout`) y usado en el primer respaldo real. Stalker lo adoptó en 0.4 y Clipper CLI/TUI el 2026-10-25 (ver filas de adopción). |
| Transferencia, resolución, relink, dependencias y publicación | [Especificación común](media-library-v1.md) | Deps/ACK/relink y exclusión host-local de liberación implementados; lease distribuido y automatización de publicación pendientes. |
| Sobre común de intercambio `nu9ve-envelope/1` y `nu9ve-ack/1` | [Propuesta](exchange-envelope-v1.md) | Propuesta del 2026-12-03 sin implementar; la forma la decide la sesión del core y cada consumidor confirma antes de que nüün escriba los campos nuevos. |

El índice central enlaza formatos propietarios; sólo se centralizan decisiones que cruzan repos. Si un contrato propio cambia, actualizar este índice y las pruebas de compatibilidad. Cambios incompatibles requieren nueva versión mayor; adiciones opcionales se preservan/ignoran sin reinterpretar datos desconocidos. No aceptar un major desconocido ni ejecutar metadata.

## Puertas de adopción

1. Revisión de Stalker: estabilidad de `completed`, revisiones del manifest, metadata de proyecto opcional y señal de finalización.
2. Revisión de Clipper: importación de handoff, selección de biblioteca, relink integral `capture_sessions`/items/voz/eventos/colas, orden y perfil como sugerencia.
3. n-creator-utils: planner y transferencias verificadas primero; después publicar handoff a partir de recibos reales. Un JSON que pasa schema no demuestra que existan bytes correctos.
4. Fixture compartida copiada del contrato con versiones fijadas: importa por ruta, importa por biblioteca, relocaliza, abre cola y exporta sin duplicar audio. ACK con revisión y hashes.
5. Sólo entonces habilitar retiro de ubicaciones viejas, previa revisión de consumidores no integrados como Final Cut.

## Estado de adopción por app

Cada sesión de Stalker o Clipper actualiza **su fila** al terminar, con fecha y commit de su repo.

| App | Contrato / sección | Estado | Fecha · commit | Notas y límites |
| --- | --- | --- | --- | --- |
| n-creator-utils | Sources/handoff delivery completo, relink integral/ACK, publicación project-only con historial/recibos; integraciones opcionales | Implementado y probado con CLIs reales en catálogos temporales; no instalado ni aceptado físicamente | 2026-10-29 · working tree sobre `21568fa` | Retitle sobre copia nueva con escritor Stalker/FDs; ambas revisiones conservadas; adopción Clipper explícita y cola histórica bloqueante. [Contrato](media-library-v1.md#cierre-productor-clitui--29-octubre-2026), [STATUS](../STATUS.md). |
| Stalker | naming v1, `stalker-clipper/1` rev. 1.4, `stalker-coordinated-retitle/1`; revisión explícita project-only | Productor y cierre CLI real probados; UI oculta acciones sin capacidades; Stalker 0.5.0/build 8 instalado y abierto | 2026-10-29 · working tree sobre `6e5b432` | Nüün publica copia nueva con escritor Stalker/FDs/CAS y recibos reales; Clipper planifica/adopta explícitamente, conserva cola anterior bloqueante. 89 pruebas Swift, 22 de puente con deps fixture, 3 de publicación/recuperación real, 12 del consumidor con resolver fixture y 1 standalone; captura sintética sin integraciones en PATH. Originales, UUID, voz/media/eventos/reloj/opcionales intactos. Firma estable conservada; 22 casos del puente, 3 de publicación/recuperación y 1 standalone aprobados con CLI build 8 instalada. Nüün instalado coincide con checkout; Clipper CLI editable actual. Aceptación física/larga pendiente. [Contrato/evidencia](https://github.com/nu9ve/stalker/blob/main/docs/2026-10-29-contract-closure.md). |
| Clipper | naming v1, sources/handoff multiarchivo, Stalker 1.4, deps/ACK/media-release-lock/1; retiro editorial aditivo | CLI/TUI adoptado: delivery completo, revisión project-only explícita, audio por contribuciones, sync afín y retiro/desregistro propio | 2026-11-05 · working tree sobre `79becfa` | Holds activos por defecto sólo con gestos válidos; `noholdzoom` desactiva. `library retire-plan` / `retire` y TUI conservan fuentes/finales, bloquean uso/colas, journalizan y actualizan deps con `retired_projects`; sin nüün obligatorio ni autorización de liberar media. Nüün lo observa en su siguiente consulta fresca. Studio fuera de esta entrega; Neuf privado separado queda para otra entrega. Aceptación física nueva pendiente. [Contrato/evidencia](https://github.com/nu9ve/clipper/blob/main/docs/2026-11-05-project-retirement.md). |
| Atlas | [fotos de dron v1](atlas-drone-v1.md) (propuesta) + library v1 como consumidor | Atlas adaptado a árboles DCIM y nombres repetidos; nüün: **A1/A15 y A11–A14, A16 hechos y aplicados** (8 nov, [estado](atlas-drone-v1.md#estado-del-lado-nüün--2026-11-08)); A77 respondido por socket local (26 nov, [respuesta](atlas-drone-v1.md#respuesta-de-nüün-a-a77-2026-11-26)). Pendiente del lado nüün: traslado de `pending_export`, confirmar dispositivo nuevo y UI de DNG | 2026-11-05 · atlas working tree sobre `ba60ffa` | Clasificación por `Make+Model+Serial` (`FC3170` = Mavic Air 2), unidad JPG+DNG por carpeta DCIM, conservar nombres originales, archivo JPG+DNG y trabajo JPG + DNG por demanda. Pedidos A1–A10 en el contrato; 2026-11-06: política DNG/JPG respondida, clasificación de fotos útiles, qué respaldar, carpetas `_no-nadir/`. |
| Kyū | `projects` y `sources --purpose edit`, sólo lectura | Reportado por su repo; sin validar con datos reales | 2026-10-30 · `b14878f` | Fila añadida desde nüün a partir de su [STATUS](https://github.com/nu9ve/kyu/blob/main/docs/STATUS.md). No importa `camera_bundle` (RAW+JPG) y requiere `KYU_NUUN_COMMAND` fuera de un shell. Trabajo por dueño: [fotos y Kyū](../features/product-flows.md#fotos-y-kyū). |

## Interfaz local estable para las apps (sólo lectura)

```text
nuun-engine media <comando>   # el motor de Rust de la app instalada (Contents/Resources/backend/nuun-engine)
python3 nu9ve.py media <comando>   # desde el checkout: cede el proceso a nuun-engine
```

Desde el 2026-11-29 sólo responde el motor de Rust: `media/*.py` se borró ([F5 g](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/history/media-cli-callers.md)). Las otras apps encuentran la instalación de nüün por el registro de la suite (§10) y pueden usar `nuun-engine rpc` (una petición JSON por stdin) o `nuun-engine serve` (persistente); los comandos de abajo son la forma de línea de órdenes.

- **Formato de respuesta:** stdout JSON `{"ok": true, "command": …, "data": …}` o `{"ok": false, "error": {"code", "message"}}`; código de salida 0/1.
- **Catálogo:** por defecto el del usuario. `--state-dir DIR` o `NU9VE_MEDIA_HOME` dan un catálogo aislado; **las pruebas de otras apps usan siempre uno aislado con fixtures**.

| Comando | Para qué | Datos |
| --- | --- | --- |
| `projects` | Selector de proyectos | `[{project, project_id, profile, assets, updated_at}]`, más reciente primero. |
| `sources --project P [--purpose edit\|archive]` | Quick import de un proyecto | `sources[]` en orden de captura: `order, asset_id, revision, kind (file\|camera_bundle\|stalker_session\|delivery), session_id, path` (absoluto: archivo o carpeta `.stalker`), `name, volume, role, online, bytes, sha256` (de archivos), `captured_at` (hora local de inicio, sin zona) y `duration_seconds` (leídos del nombre fechado; `null` si no lo es), `alternatives[]` y `missing[]`. Aparte vienen `offline[]`, `removed_from_work[]` (borradas a mano de trabajo; apuntan al archivo) y `warnings[]` (`archive_copy_missing`). Prefiere la copia de trabajo en línea y comprueba presencia y tamaño, sin hashear. |
| `publish-revision …`, `asset-revisions ASSET` | Publicación explícita / historia | [API y límites](media-library-v1.md#publicación-explícita-de-revisión-project-only). |
| `integration-capabilities` | Discovery opcional con errores aislados | Capacidades disponibles de Clipper/Stalker; no instala/inicia apps. |
| `captures ROOT` | Estado de archivo de una biblioteca Stalker | `sessions[{path, session_id, status, archived}]`, `pending[]`. |
| `retitle-capture …`, `retitle-operations`, `cancel-plan ID` | Coordinación explícita; no son lectura/import automático | [API y capability requerida](stalker-retitle-v1.md). |
| `handoff ASSET… [--volume-id UUID]` | Intercambio portable `creator-media-handoff/1` | Ver [media-library-v1](media-library-v1.md). |
| `resolve ASSET [--revision HASH]` | Ubicaciones de un asset | Lento (identidad de cada volumen); preferir `sources`. |

Los comandos que mutan (`plan`, `apply`, `relayout`, `confirm-cleanup`, `deliver`, `restore`) sólo los inicia el usuario con un plan revisado; otra app no los llama sin esa revisión. Un campo nuevo opcional no rompe a nadie. Quitar o cambiar el significado de un campo exige nueva versión y nota aquí.

El seguimiento Sony interno de nüün (`reconcile_sony_cleanup`) sólo lee la SD
al reconectar y registra la observación de un trabajo ya revisado. El
[contrato de ingreso](ingest-flow-v1.md#seguimiento-sony--2026-11-07) define
las comprobaciones de identidad y contenido.

## Cómo actualizan este contrato otras sesiones

Una sesión de Stalker o Clipper **puede editar `docs/contracts/*.md` de este repo**, y nada más: ni código, ni pruebas, ni STATUS/PLAN.
- Actualiza su fila de adopción, con fecha y commit de su repo.
- Si toma o descubre una decisión que afecta a las tres apps (nombres, identidad, rutas, estados, señales), la registra en el contrato correspondiente con fecha, repo que la origina y compatibilidad. No reinterpreta en silencio.
- Si necesita un cambio en el productor (un campo, un comando, un bug), lo agrega a «Pendientes para n-creator-utils» en vez de editar código de este repo.
- Los textos de los prompts vigentes están en [next-sessions.md](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/next-sessions.md).

### Pendientes para n-creator-utils

| Fecha | Origen | Pedido | Estado |
| --- | --- | --- | --- |
| 2026-10-28 | Stalker · working tree sobre `774ab82` | **Despachar recuperación del productor retitle:** Stalker ya implementa capability/status/apply y journal durable. `media/retitle.py` (hoy `retitle.rs`) sólo permitía `status:not_found|applied`; tras SIGKILL parcial `pending` queda bloqueado sin camino operativo. Añadir rama explícita bajo los mismos locks editor/catálogo: validar request/resultado pendiente, revalidar archivo/planes y deps tanto para ruta original como destino journalizado, y repetir el `apply` existente con ambos FDs y el mismo ID. Después verificar/publicar ACK por el camino normal. No borrar journals, no adoptar desde status ni inventar otro lease/API. [Evidencia y reproducción](https://github.com/nu9ve/stalker/blob/main/docs/2026-10-28-coordinated-retitle.md#recuperación-explícita-y-pendiente-real-de-nüün). | Implementado en nüün: pending validado, guardas para origen/destino y apply con mismo request/FDs; evidencia en STATUS. Adopción física pendiente. |
| 2026-10-25 | Stalker `c53b87f` | **Sugerir proyecto en la importación de SD:** leer `library.json.recentSession` (`sessionID`, `path`, `project`, `country`, `createdAt`, `endedAt`; o el `manifest.project` de las sesiones recientes de la biblioteca) y, si las capturas de la SD caen el mismo día o en horas cercanas a esa sesión, proponer ese proyecto/país como valor inicial del panel de ingreso. Sólo sugerencia: el usuario confirma. | Implementado el 2026-12-26 (fixtures, sin SD real): `discover` agrega `project_suggestion` a cada clip sin proyecto, con la sesión más cercana del mismo día o a seis horas ([`day_projects.rs`](../../engine/crates/nuun-media/src/day_projects.rs)). Sale del catálogo, de las bibliotecas ya leídas y de las otras Macs, no de `recentSession`. Dos proyectos igual de cerca no sugieren nada. La persona lo acepta en Ingreso. |
| 2026-10-25 | Stalker `c53b87f` | Tolerar el renombre de una sesión `completed` **aún no archivada** (el usuario le pone proyecto después): el plan vuelve a leer el manifest al aplicar y, si cambió la ruta o el digest, replanifica en vez de copiar a medias. Nunca ocurre después de `archived: true`. | En parte (cotejado el 2026-12-08): `apply` compara los manifiestos con los del plan y rechaza con `source_changed` («Stalker manifest changed since planning») en vez de copiar a medias. No replanifica solo: la persona vuelve a revisar |
| 2026-10-25 | Stalker `d84e1e3` | Usar `~/Library/Application Support/Stalker/library.json` (`stalker-library/1`: `path`, `previous[]`, `updatedAt`, `recentSession`) como valor por defecto de «Carpeta Stalker a observar», respetando una carpeta elegida a mano. Seguir revisando `previous[]` mientras tengan sesiones `completed` sin archivar (hoy `~/Downloads`). Sólo lectura: Stalker es el único escritor. | Implementado 2026-10-26 (fixtures): actual/anteriores + carpeta manual adicional, sin modificar registro. |
| 2026-10-25 | Stalker `d84e1e3` | Proponer `manifest.project.name`/`country` (si existe, `version` 1) como sugerencia de proyecto/país al asignar una sesión Stalker en el plan, sin aplicarlo en silencio. Ignorar versiones mayores con campos desconocidos. | Implementado 2026-10-26 (fixtures): sugerencia confirmable; tags por UUID en catálogo, sin mutar manifest. |
| 2026-10-25 | Stalker `d84e1e3` | Prueba de compatibilidad: un bundle que Stalker ya nombró (`26OCT24-195850_STALKER_03-48_MX-DEBLOATEANDO-MI-TELE[].stalker`) con el mismo proyecto/país en el plan debe archivarse con el mismo nombre y no requerir `relayout`. | Cubierto el 2026-12-08 (R5) por [una prueba de Rust](../../engine/crates/nuun-media/src/relayout.rs) que conserva el nombre al archivar el bundle. |
| 2026-10-25 | Stalker `d84e1e3` | Decidir si `slug()` debe convertir `_` en `-` dentro de PAIS/PROYECTO: hoy `mi_proyecto` produce `…_MX-MI_PROYECTO[]` y `_` es el separador de la gramática. Stalker copia `layout.py` tal cual y cambiará si cambia aquí. | **Decidido 2026-11-26 por el usuario:** convertir `_` en `-` sólo en el nombre de archivo y sólo para nombres nuevos; no cambia el proyecto del catálogo, sus carpetas ni lo ya nombrado. Hecho en nüün (Python y Rust, `layout.tag`); **hecho en Stalker el 2026-11-26** (`fdc80fc`: `MediaNaming.tag`, con los mismos casos y un bundle completo `…_MX-MI-PROYECTO[].stalker`; 92 pruebas). R5 cubre en Rust el archivo de un bundle ya nombrado, sin `relayout`. [Pedido escrito en Stalker](https://github.com/nu9ve/stalker/blob/main/docs/2026-11-26-pedido-de-nuun-guion-en-nombres.md) |
| 2026-10-27 | Stalker · seguimiento solicitado tras un lote de dos sesiones | Investigar por qué las carpetas observadas/conservadas aún aparecen como `Stalker_yyyy-MM-dd_HH-mm-ss.stalker` aunque el lote tiene proyecto: revisar si proyecto/país llegan al manifest antes de `completed`, la ruta de finalización/renombre, colisiones y el estado de archivo. Confirmar que el nombre visible final usa la gramática acordada, o documentar cuándo el nombre genérico es esperado. La identidad/backup debe seguir basándose en `sessionID` + digest del manifest, nunca en el nombre de carpeta. | **Respondido 2026-11-26 por Stalker (leído en `SessionFiles.complete`, `6285357`):** es lo esperado. La carpeta toma la gramática sólo si `manifest.project` existe al completar (proyecto escrito en Stalker antes o durante la grabación); entonces se renombra con rename exclusivo antes de escribir `completed`, y un fallo o la falta de nombre libre queda en `warnings` del manifest. Un proyecto asignado después en el lote o el plan de nüün es un tag del catálogo y no toca el bundle: la carpeta sigue `Stalker_yyyy-MM-dd_HH-mm-ss.stalker` y sólo la copia de archivo lleva el nombre del plan. Para renombrar el original, «Poner proyecto a la última sesión…» o `retitle` coordinado. Identidad: `sessionID` + digest. |
| 2026-10-27 | Stalker · seguimiento solicitado tras un lote de dos sesiones | Auditar el tamaño de las pistas de micrófono, que parecen cercanas al video de pantalla: registrar por archivo bytes, duración y bitrate, contenedor/codec, sample rate, canales, bit depth y ajustes efectivos de captura; comparar archivos de la misma sesión y estimar si el tamaño corresponde a audio PCM u otra configuración. No cambiar codec/calidad hasta explicar el dato y proponer una comparación controlada. | **Respondido 2026-10-28 en Stalker ([revisión 0.5](https://github.com/nu9ve/stalker/blob/main/docs/review-v0.5.md#evidencia-de-las-grabaciones-reales), ffprobe de dos sesiones reales):** el tamaño es el esperado. `sources/mic.mov` es PCM 48 kHz/16 bits con **seis canales** (todas las entradas de la interfaz, 4.608 Mbps, ~2.07 GB/h); `mic.wav` es la voz mono (0.768 Mbps); la pantalla quieta baja a 6–8 Mbps. Sin codificación accidental. Abierta la decisión de conservar siempre las seis entradas o sólo la elegida (revisión 0.5, decisiones entre apps, punto 1). |
| 2026-11-26 | Stalker `fdc80fc` | **Vectores de nombres compartidos:** el cambio de `_` en `tag` se tuvo que copiar a mano en tres implementaciones (Python, Rust y la Swift de Stalker). Publicar casos de `slug`, `tag`, `duration`, `stamp` y `bundleName` como JSON en `docs/contracts/examples/media-naming-vectors-v1.json` (entrada → salida esperada, incluidos `_`, NFC, máx. 160 y colisión `-N[]`), probados por los dos motores de nüün. Stalker los copia a sus pruebas con el commit de origen y falla si difiere. | **Publicados 2026-11-27** en [media-naming-vectors-v1.json](examples/media-naming-vectors-v1.json) (23 de `slug`, 10 de `tag`, 11 de `duration`, 5 de `stamp`, 6 de `bundleName` con zona `America/Phoenix` y `-2[]`/`-3[]`). Los prueban `tests/test_media_naming_vectors.py` y `layout.rs` (`naming_vectors`). Encontraron que Rust no pasaba a NFC (`Ñandú` en NFD daba `N-andu`); arreglado. Para Stalker, a primera lectura de `MediaNaming.swift`: el máximo de 160 se cuenta en puntos de código tal como llegan, y Swift cuenta grafemas (`ñ`×81 en NFD es un error en nüün). Falta que Stalker los copie. |
| 2026-10-25 | Clipper (working tree sobre `e6981b1`) | **`bytes` de `camera_bundle` no es el tamaño del clip:** `sources` suma todos los paths del asset (MP4 + XML Sony, ~1.4 KB más). Agregar `media_bytes` (o `members[{path,bytes,sha256}]` de lo editable) para validar una copia sin hashear. Clipper hoy valida cámaras sólo por SHA-256. | Implementado productor nüün y adoptado CLI/TUI Clipper 2026-10-28; evidencia y límites en la matriz enlazada de Clipper. Físico/distribución pendientes. |
| 2026-10-25 | Clipper | **Zona horaria en `sources`:** `captured_at` es hora local sin zona (del nombre); Stalker da `createdAt` UTC. Agregar `captured_at_utc` o el offset para agrupar sin suponer que el Mac está en la misma zona que la cámara. | Implementado productor nüün y adoptado CLI/TUI Clipper 2026-10-28; evidencia y límites en la matriz enlazada de Clipper. Físico/distribución pendientes. |
| 2026-10-25 | Clipper | **Revisión de sesión Stalker:** documentar qué es `revision` de un `stalker_session` y exponer `manifest_sha256` en `sources`; Clipper compara el digest del manifest (sha256 de `manifest.json`) al reimportar/relink. | Implementado productor nüün y adoptado CLI/TUI Clipper 2026-10-28; evidencia y límites en la matriz enlazada de Clipper. Físico/distribución pendientes. |
| 2026-10-25 | Clipper | **`.DS_Store` dentro de bundles en trabajo:** Finder escribió uno (6148 B) en `26OCT24-195850_STALKER…[].stalker` de EDICION. `present()` no lo ve, pero `relayout`, `restore` y la verificación deben ignorar `.DS_Store`/AppleDouble y no reportarlo como cambio de membresía. | Implementado 2026-12-08 (R4): un solo criterio, `scan::finder_noise` (`.DS_Store`, `.localized`, `._*`). `relayout` verifica sólo miembros y mueve la carpeta con lo de Finder; `claim_directory` (restore, entregas, carpetas de job de esquema 1) ve vacía una carpeta que sólo tiene eso; la verificación de membresía del origen usa `scan`. Pruebas en `relayout.rs`, `restore.rs` y `transfer.rs`. Pendiente aparte: `release.rs` no borra la carpeta vacía de un bundle liberado si Finder dejó un `.DS_Store` |
| 2026-10-25 | Clipper | **Carpetas de Clipper en `<prefix>/<perfil>/<proyecto>/`:** `clipper/` (proyecto) y `renders/` (finales) son de Clipper. «Liberar trabajo» y cualquier limpieza no los tratan como raw ni los borran; antes de retirar copias de trabajo, leer dependencias en `clipper/clipper-project.json` → `media_library.assets` (lista de proyectos enlazados en `~/Downloads/clipper-projects/.linked-projects.json`). Ya existe `clipper library deps --json` (ver fila siguiente). | Implementado: liberar excluye `clipper/`, `renders/` y `.ncreator` (`release.rs`; antes `media/release.py`) y consulta deps frescos (fila siguiente) |
| 2026-10-25 | Clipper | **Consumir `clipper library deps --json` antes de «Liberar trabajo»:** no proponer retirar una copia de trabajo cuya ruta (o carpeta `.stalker`) aparezca con `in_use: true` o con `queued_exports`; si hay `offline_projects`, tratar sus dependencias como desconocidas y no liberar sin confirmación. Mismo comando para leer ACKs (`relinks[]`: `operation_id`, `asset_id`, `revision`, `from`, `to`, `still_pinned`) y registrarlos; para pedir un relink, `clipper library relink PROYECTO ASSET --to RUTA --operation-id UUID --json` (idempotente; otro payload con el mismo id = `operation_conflict`). | Implementado 2026-10-26 (fixtures): deps frescos, reenlace explícito vía CLI, ACK validado/persistido; offline/colas/proyectos antiguos desconocidos bloquean. Sin lease compartido ni aceptación real. |
| 2026-12-06 | Clipper | **Por qué está desconectado un proyecto:** cada fila de `offline_projects` trae `reason`: `volume_offline` (el disco de `/Volumes/<nombre>` no está montado) o `missing` (el disco está montado, o la ruta no está en `/Volumes`, y la carpeta ya no existe). Las dos siguen bloqueando la liberación. Para una carpeta borrada, `clipper library unlink <raíz> [--json]` (`clipper-linked-unlink/1`) quita sólo la entrada de `.linked-projects.json`. Los plazos de Clipper son por método: `storage_inventory` 600 s, `library_deps` 120 s y `retirement_plan` 90 s. | nüün sigue bloqueando con `missing`, pero el mensaje nombra la carpeta y el comando `unlink`. Sin `reason` (un Clipper anterior), igual que antes. |
| 2026-10-25 | Clipper | **Perfil de Clipper explícito:** `projects`/`sources` dan `profile: canal-a`; Clipper lo mapea a `estudio-a` por abreviatura (primera letra + código). Un campo opcional `clipper_profile` (o alias en el perfil del catálogo) evitaría la heurística. | Implementado productor nüün y adoptado CLI/TUI Clipper 2026-10-28; evidencia y límites en la matriz enlazada de Clipper. Físico/distribución pendientes. |
| 2026-11-08 | Atlas · sobre `10ba32a` | **Primer ingreso real de dron (A11–A16)**, con decisiones del usuario: nombres de nüün (no DJI) en `001_raw/dron/misiones|fotos/AAAA/MM/`, nombre original como metadato y mapa `units.ndjson` para Atlas; registro unificado de misiones desde los exports de subaereo en `~/Downloads` (sólo lo nuevo, crudo comprimido, borrar de Descargas); trabajo sólo JPG; DNG archivado y extracción a pedido para la prueba de Atlas. Primero archivar lo que hoy es copia única (534 pares en EDICION, 770 en la SD). Detalle: [atlas-drone-v1 § 2026-11-08](atlas-drone-v1.md#actualización-2026-11-08--primer-ingreso-real-y-exports). | **Hecho en nüün el 2026-11-08** (A11–A14, A16 aplicados con jobs reales); lo que queda, en [estado del lado nüün](atlas-drone-v1.md#estado-del-lado-nüün--2026-11-08) |
| 2026-11-05 | Atlas · working tree sobre `ba60ffa` | **Fotos de dron para Atlas:** clasificar `dji-drone` por EXIF (`FC3170` + XMP de vuelo) y registrar `Make+Model+Serial`; unidad JPG+DNG por carpeta DCIM (DJI repite `DJI_0342–0483` entre `101MEDIA`/`102MEDIA`); layout que conserva nombres y árbol DCIM; trabajo JPG siempre y DNG por demanda; respaldar `atlas_state.sqlite3`. Detalle y pedidos A1–A10: [atlas-drone-v1](atlas-drone-v1.md). 2026-11-06: añadidos A8 (apartar no nadir en `_no-nadir/`), A9 (respaldar ortofotos ODM), A10 (aviso de disco). | Parcial: A1 (identidad por EXIF) hecho el 2026-11-08 y política JPG/DNG aplicada; resto según [estado del lado nüün](atlas-drone-v1.md#estado-del-lado-nüün--2026-11-08) |
| 2026-10-25 | Clipper | **Desfase de reloj por dispositivo:** Clipper guarda `--clock-offset` por proyecto. Si se mide por cámara/Mac, guardarlo en el catálogo y exponerlo en `sources` para todas las apps. | Abierta |

## Otros consumidores

**Atlas:** propuesta concreta del 2026-11-05 en [atlas-drone-v1](atlas-drone-v1.md). Prompt original: «Revisa el modelo de asset/ubicación como consumidor. Conserva pares JPG+DNG, coverage exports y nombres de captura. Propón un adaptador que resuelva raíces por IDs/manifiesto sin renombrar entradas existentes, y diferencie estado humano persistente de derivados regenerables. El media manager no debe redefinir GPS, vuelo, quality o fotogrametría.»

### Retiro explícito implementado en n-creator-utils (2026-10-26)

`plan_release` persiste un plan en el catálogo; `relink_release` sólo invoca el CLI público de Clipper y verifica ACK; `apply_release` recibe ID/digest del plan almacenado, revalida copias/origen/consumidores y journaliza cada retiro. Un plan de ingreso Stalker libera el original después de verificar destinos por defecto, dentro del mismo flujo de aplicación; `retain-stalker-source` en ajustes mantiene el comportamiento manual para esa operación. La secuencia no es una transacción ACID entre discos/Clipper/catálogo: si falla una compuerta el original sigue disponible, y un retiro interrumpido se reanuda con su journal. El trabajo retirado conserva recibos históricos y se reporta por `sources` como retirado. Copias de editor/renders se preservan. Los tags de esta UI pertenecen al catálogo; no se escriben al manifiesto de Stalker. Los países opcionales por unidad se congelan en el layout sin cambiar planes anteriores.

Conservar la edición y las colas detenidas durante el retiro: aún falta un lease inter-app. El guard adicional lee proyectos/colas estándar/enlazados de Clipper para bloquear rutas antiguas ausentes en `deps`; no migra esos proyectos ni cubre consumidores desconocidos. Validación con fixtures; no declarar adopción probada en medios reales. [Procedimiento completo](../operations.md#bandeja-stalker-proyectos-y-liberar-espacio).


### Cierre CLI/TUI del 28 de octubre de 2026 (histórico, anterior a la adopción posterior)

Autoridad de captura vigente: Stalker `stalker-clipper/1` revisión 1.3, en su
working tree 0.5 sobre `c53b87f`; su fila del 25 conserva evidencia histórica.
Stalker ya delega retiro a nüün: `archived --trash` no libera. Clipper consume
los campos opcionales nuevos; hora civil/PID no redefinen sincronización ni
clasifican ventanas/juegos por sí solos.

El límite histórico «nüün no lee ACK» de la adopción del 25 queda sustituido
por la implementación de `media/clipper.py`. La exclusión actual es
`media-release-lock/1` por usuario/host, no un lease distribuido ni adopción por
Final Cut. [Protocolo](media-library-v1.md#exclusión-local-de-liberación--28-octubre-2026),
[evidencia actual](../STATUS.md). Productor de zona/evidencia, miembros/media_bytes, hash/revisión de manifest,
mapping y coordinador de retitle implementados posteriormente en este working
tree; ver cierre productor al inicio. Quedan adopción del productor Stalker,
campos nuevos en Clipper, handoff consumidor y aceptación física.

### Adopción Clipper CLI/TUI · cierre posterior del 28 octubre

La fila anterior sustituye la limitación histórica «sin consumidor handoff» y
«campos nuevos pendientes en Clipper». El productor y la recuperación pending
de Stalker/nüün ya existen; no se adoptan revisiones editoriales automáticamente.
La evidencia actual y los límites viven en la [entrega Clipper](https://github.com/nu9ve/clipper/blob/main/docs/2026-10-28-cli-tui-contract-adoption.md).
No implica distribución ni aceptación física. `delivery` de un archivo de audio/video ya se admite; multiarchivo sigue fuera.
El consumidor de adopción explícita project-only ya existe, con recibos, CAS y
colas preservadas. Retitle con referencias sigue bloqueado: esa operación no
publica nuevas revisiones desde Stalker/nüün ni implica un flujo UI de retitle.
[Estado y contratos actuales](https://github.com/nu9ve/clipper/blob/main/docs/2026-10-29-contract-coordination.md).
