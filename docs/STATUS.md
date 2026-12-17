# Estado vigente

Actualizado: 2026-12-17. **No es una release de producción.** Esta página dice qué funciona hoy, con qué evidencia y qué falta; la bitácora por entrega está en [releases/status-log-2026-10-25_2026-11-08](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-10-25_2026-11-08.md) y [releases/status-log-2026-11-09_2026-11-29](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md). Prioridades en [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md), gates de distribución en [release](release.md).

Regla para mantenerla: al cerrar una entrega se **actualiza la fila de su área** (estado, evidencia, pendiente) y se agrega, como mucho, una entrada corta en «Entregas recientes». Cuando esa sección pase de ~5 entradas, las más viejas se mueven a la bitácora de `releases/`.

## Build y pruebas

| Qué | Valor |
| --- | --- |
| App instalada en la M1 | `~/Applications/nuun.app`, **0.2.0 / `7c68565b3b7e`** (17 dic, desde `48c049b`, core `bd45181`, agente 0.12.0 dentro, Apple Development, `codesign --verify --deep --strict` en verde): U8 a C4 más la [pasada de notas de voz](#notas-de-voz-p0-y-p1--2026-12-17). Sin abrir todavía. La anterior, `1dc4cc1202ee` (U8 a C4), quedó en `app-backups/1ff0b44e.app`. El agente compartido es 0.12.0 con `nu9ve-cloud` de inner-core `9621f9b`; `cloud_space_state` pide volver a entrar (`not_logged_in`) porque el cliente ahora pide `storage:*`. [Builds anteriores](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#cadena-de-builds-y-suites-hasta-el-2026-12-08). |
| App instalada en la M4 | `~/Applications/nuun.app`, **0.2.0 / `38128a3a4d8c`** (1 dic, `ffead90`, core `e4feefa`, agente 0.5.2). Firma Apple Development y `codesign --verify --deep --strict` verificados. **Atrasada** respecto de la M1: falta instalar la build actual y la aceptación con Launchpad en la M4. La instalación anterior está en `app-backups/090a9730.app`. |
| Suites en macOS | **15 dic, `master` `d601916` con el core fijado en `6401bbb`:** `sync-core.sh --check --strict` al día; Rust del workspace con fmt y Clippy `-D warnings` en verde, 399 pruebas y 26 ignoradas, y `--ignored` 26 de 26; Python 76 (5 omitidas); `media_answers.py --check` congelado; Swift 177 en verde, en el árbol del commit y con los cambios locales sin commit de otra sesión encima; `check_localization.py` sin faltantes. Con `TZ=America/Phoenix`, `TMPDIR` físico y el toolchain 1.99.1. La ejecución en Windows queda en CI, que corre sólo a mano. Corridas anteriores en la [bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#cadena-de-builds-y-suites-hasta-el-2026-12-08). |
| Tema de macOS | macOS 15+ y Swift 6.2+. La app usa [`Nu9veTheme`](../vendor/nu9ve-core/swift/README.md) y, desde el 26 nov (F3), **`NuMacShell`** del core: ventana cuadrada, barra de los tres comunes, Acerca de e identidad. Desde el 8 dic también las [piezas Swift del core](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#las-piezas-swift-del-core-y-core-2b7f026--2026-12-08): `SkinCard`, `Scanlines`, `Nu9veButtonStyle`, `Nu9veTextFieldStyle`, `AppearanceRecord`, `Nu9veNotify` y `ShellSnapshot`. Época «Con tu color» en Macintosh y Windows 9x (Ajustes → Apariencia). Swift pasa los 15 roles y el modo resuelto en los **110 casos** de los [vectores fijados](../vendor/nu9ve-core/data/theme-vectors-v1.json). El paquete se llama `Nuun` (antes `MediaMenu`, F2). Aceptados en ventana por el usuario el 8 dic los dos íconos y la época «Con tu color»; falta la barra única con VoiceOver. |
| Motor en Windows | 16 nov, Windows 11 con Rust 1.99.1: compila, **141 pruebas** (15 omitidas: diferenciales y doradas, sin Python en el PC), fmt y clippy limpios. Pruebas C# del cliente **38 de 38** contra el binario real. [Compilación](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#el-motor-vuelve-a-compilar-y-pasar-en-windows--2026-11-16) · [ingreso en la ventana](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#ingreso-desde-la-ventana-de-windows--2026-11-16) |
| Instalar | `scripts/install_media_app.py`; se niega si la app está abierta (correcto: no se cierra por el usuario) |

## Por área

| Área | Estado | Evidencia física | Pendiente |
| --- | --- | --- | --- |
| **Identidad portable F0** | Motor Rust y Ajustes → Discos: marcador, segundo factor, índice y adopción en sólo lectura. | Ambos discos registrados y leídos con un estado local vacío, también en ventana. Índice resumido por proyecto: MEDIA9, 7 666 archivos en 27 grupos (20 KB, antes 5,1 MiB) y snapshot verificado; EDICION, 1 960 en 3 (2,7 KB). [Evidencia](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#identidad-portable-f0--2026-11-22) | Otra Mac y Windows ([pasos](#pendientes-físicos-de-f0)). |
| **Ingreso de cámara** (Entrada → Flujo → Resultado) | En uso. Flujo identifica fuente y alcance individual/lote, y permite escribir el proyecto donde se prepara el plan. El detalle y los controles de un único resultado quedan visibles al lado o encima de la vista previa. | Varios ingresos reales a MEDIA9 + EDICION desde la app. La conversión Handycam y la expulsión se probaron en la build instalada. | Plan, progreso, pausa y reanudación comprobados en ventana con imágenes. Latencia del popup comprobada en la otra Mac ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#p0--uso-diario-sin-sorpresas)). |
| **Sony α6400** | En uso. Retira clips verificados, conserva índices y observa el formato al reconectar. Corregida la lectura final de entradas retiradas que siguen listadas | Job físico `17e70e69`: 21 archivos en MEDIA9 y 4 en EDICION cotejados con sus recibos por SHA-256. Doce retiros journalizados y nueve archivos de cámara intactos. [Detalle](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#lectura-final-sony--2026-11-13) | La limpieza del clip real de prueba pasó con Rust. El retiro persistió tras remontar sin formatear. Falta observar el cierre por formato |
| **Stalker** | En uso: bandeja, bundles completos, liberación local con relink/ACK de Clipper. Proyecto por sesión desde Inicio con las sugerencias del motor (fijados primero); con todas etiquetadas, «Poner al día» prepara su plan solo | Ingresos reales completos. 7 dic: 9 sesiones etiquetadas desde Inicio, planeadas solas en «Poner al día» y aplicadas desde el Launchpad: respaldo verificado y original liberado ([entrega](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#stalker-con-proyecto-va-directo-al-plan-en-poner-al-día--2026-12-07)) 8 dic: el usuario copió una SD con Stalker grabando y observó la captura como pendiente al terminar. [Bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/2026-12-08-recorrido-launchpad.md) | Casos de recuperación y detalle del estado `finalizing`; [pedidos](contracts/README.md#pendientes-para-n-creator-utils). Respaldar sus samples ([encargo](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md#respaldar-los-samples-de-stalker-en-nüün)): **espera a Stalker**. Hoy (build 35) Stalker sólo escribe elementos `note`; sus samples siguen en `Samples/samples.json` (`stalker-samples/1`). Decisión del usuario del 14 dic: nüün no lee el formato viejo y empieza cuando Stalker publique cada sample como elemento `sound` de [`nu9ve-items-v1`](../vendor/nu9ve-core/contracts/nu9ve-items-v1.md) |
| **Dron / Atlas** | En uso de punta a punta: dispositivo por EXIF, registro de misiones, trabajo JPG, descartes y DNG a pedido. Atlas local lee `_missions/` y `units.ndjson`. La asociación de exports tardíos está disponible en el catálogo. Desde el 26 nov, el contenido de Ingreso avisa cuántas fotos esperan el export y si ya hay uno en Descargas, con «Incorporar y volver a leer». | El usuario incorporó el export, completó el ingreso y expulsó la SD. Catálogo: job `4acb67f8`, 279 fotos DJI con proyecto de misión y 839 copias registradas. [Evidencia](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#ingresos-físicos-y-resultado-en-el-launchpad--2026-12-01) | Traslado journalizado de fotos ya archivadas y actualización de mapas. Confirmar un dispositivo nuevo desde la app. UI del plan de DNG. [Contrato](contracts/atlas-drone-v1.md#estado-del-lado-nüün--2026-11-08) |
| **A77 · exports de subaereo** | `missions_ingest_v1` en el socket local de macOS. Lee el buzón de salida de nove y reaprovecha A13. [Respuesta a nove](contracts/atlas-drone-v1.md#respuesta-de-nüün-a-a77-2026-11-26) | Socket y discos de fixture. Pasaron 192 pruebas de Rust, 23 diferenciales, fmt y Clippy, y 9 pruebas enfocadas de Python. Cubren reintento sin archivo o espejo, duplicado verificado y fuente intacta. 26 nov: el registro conserva aterrizajes (antes se perdían), Home por sesión, CSV a 1 Hz y referencias de VU10, también en `units.ndjson`, con prueba sintética y una copia del export real ([dónde lee Atlas](contracts/atlas-drone-v1.md#aterrizajes-home-telemetría-y-referencias-vu9-da12-vu10--2026-11-26)). | Entrega de punta a punta cuando nove implemente su cliente. |
| **Conversaciones en Inicio** | Tarjeta por SSD portable con destino y conteos por colección. Compara metadatos con el manifiesto y pide confirmar antes de actualizar la copia, aun sin MEDIA. La repetición sin cambios conserva el manifiesto. [Flujo](features/suite-disks-flows.md#3-sugerencias-al-conectar) | Discos de fixture: detección sin MEDIA, separación por dispositivo, rechazo de otro volumen, actualización incremental y repetición sin escrituras. Rust 194 pruebas y 23 diferenciales, fmt y Clippy. Swift 32 pruebas. Python 9 pruebas enfocadas de engine y suite. | Aceptar la tarjeta en ventana con la build instalada en la M4. |
| **Cierre de proyecto** | En uso: finales, publicados, regenerables de Clipper por su `cleanup-plan`, transcripciones a MEDIA | 8 nov: cierre conjunto de Terra aplicado (`8fe6e578`) | Seis verticales de Terra por publicar; aviso opcional por verticales viejos. [Contrato](contracts/project-closeout-v1.md) |
| **Perfiles de la suite y acumulados** | Motor Rust (`suite_profiles`, `suite_profiles_register`, `storage_accumulations*`), Ajustes → Perfiles → «Perfiles en esta Mac» y Discos → «Acumulados…». Fase 1: inventario y plan en sólo lectura. Fase 2 en código (3 dic): un grupo revisado a la Papelera, con recibo ([entrega](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#acumulados-fase-2-a-la-papelera-con-recibo--2026-12-03)) | Fixtures y raíces aisladas. 26 nov: un escaneo real en sólo lectura de las carpetas de código por omisión desde la app (`20261126t064216z…`, 332 hallazgos, 257,7 GB; Rust `target/` 95,5 GB, cachés 65 GB, `node_modules` 25,4 GB). Ninguna corrida en `profiles.json` ni en la biblioteca real. [Detalle](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#perfiles-y-acumulados--2026-11-25) 8 dic: el usuario aceptó en ventana Acumulados. ([aceptación](#aceptación-en-ventana-de-lo-instalado--2026-12-08)) | Registrar los perfiles reales (pedirlo), copias en el bench, sesiones de agentes desde nove |
| **Biblioteca, Discos, cobertura** | Recuperación y entrega desde archivo. Bandeja por proyecto implementada en Swift con ubicaciones, entregas, Stalker y acceso al retiro de raws | Entrega desde MEDIA9 a EDICION (6 nov). [Diagnóstico de raws](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#diagnóstico-de-edicion-y-música--2026-11-13) (13 nov) 8 dic: el usuario aceptó en ventana la bandeja por proyecto y Reanudar/Reintentar/Ver el recibo. ([aceptación](#aceptación-en-ventana-de-lo-instalado--2026-12-08)) | Fuentes SD asignadas. Ampliar cobertura al resto del EDICION; restaurar sin SD; rehash periódico |
| **Bandeja y enlaces** ([`nu9ve-items-v1`](../vendor/nu9ve-core/contracts/nu9ve-items-v1.md)) | En la M1 desde `d10657429cf2` y en uso con la build actual (17 dic). Los enlaces son elementos `link` de `items/nuun/`. `bookmarks/v1` se migra una vez y queda de sólo lectura. Biblioteca → Bandeja junta las carpetas de todas las apps (`items_inbox`) con anotaciones, y Enlaces es la Bandeja filtrada por `link`, con los enlaces de las notas. En `master` (sin instalar), ese panel pasa a **Notas rápidas**: la entrada guarda notas (`items_save`) y reconoce sola un texto que es sólo una URL como enlace. [Flujo](features/product-flows.md#bandeja) | Pruebas en carpetas temporales y corridas del binario con `--state-dir` temporal. Ninguna corrida sobre `items/` ni sobre el catálogo reales | Abrir la app, que migra los enlaces reales, y comprobar que Enlaces los muestra completos. Aceptarla en ventana. Decidir cuándo borrar `bookmarks/v1`. 17 dic: el usuario ve en la Bandeja de la M1 notas reales de Stalker y del iPhone por Navi, juntas; pide que el origen diga «Navi» y no «Navi · móvil» ([revisión](features/ux-review-2026-12-17.md#5-notas-entre-dispositivos)). Notas de otros dispositivos: la lectura (N2) y la llave en Ajustes › Cuenta (K4) están en `master`; falta verlas con el agente 0.12 y una nota real de Navi por la nube ([N2](#notas-de-otros-dispositivos-en-la-bandeja-n2-y-core-bd45181--2026-12-16), [K4](#la-llave-del-espacio-en-ajustes--cuenta-k4-lado-de-nüün--2026-12-17)) |
| **Carpetas vivas** (música, samples, `0000_acomodar`) | M1 y M2 implementados por CLI/RPC | [Inventario SONIDO](features/music-sonido-inventory-2026-11-09.md) y [piloto de música](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#diagnóstico-de-edicion-y-música--2026-11-13) | M1 requiere SONIDO, MEDIA7/501 y EDICION. M2: ampliar a producción de Ableton tras el piloto. [Fases](features/music-flows.md#fases) |
| **Fotos / Kyū, GoPro** | Detecta y planea con fixtures | Ninguna física | Aceptación por dispositivo |
| **Zoom H6** | Rust agrupa pistas y HPRJ, y usa la hora de inicio del WAV Broadcast. Los archivos sin clasificar quedan en la SD por defecto y se pueden seleccionar para respaldo. | 16 nov: nueva vista previa sobre `H6_SD` FAT32 con 7 sesiones, 28 miembros respaldables y 6 archivos Rekordbox retenidos. Sólo lectura de medios. | Confirmar el destino SONIDO y aceptar copia, verificación y retiro en hardware. |
| **Canon EOS Rebel SL3** | Rust lee modelo y reloj de JPG y de la miniatura EXIF interna del MP4. Conserva el índice CTG como soporte de archivo con el árbol original. [Naming](contracts/media-naming-v1.md#gramática) | 16 nov: descubrimiento y vista previa de 4 JPG, 2 MP4 y 1 CTG en la SD real `EOS_DIGITAL`, con planes en catálogo temporal | Copia y limpieza físicas, RAW+JPG y otros modelos aún pendientes. |
| **Sony Handycam DCR-SR42** | Rust convierte a MP4 con verificación y recibo de ambos hashes. El histórico conserva las fechas disponibles, omite coincidencias exactas y preserva variantes. Los dos modos entran en el lote y el HDD queda protegido contra limpieza por USB. [Contrato](contracts/ingest-flow-v1.md#hdd-de-handycam-por-usb) | 16 nov: el usuario completó y expulsó la Handycam desde la app. Job `84c0b834`, 14 miembros con recibo, SHA-256 del MP4 cotejado en MEDIA9 y SHA-256 del MPG registrado. Poner al día consolidó 1.093 MP4 (25.162.797.275 bytes), job `38289011`, y se cotejaron 673 coincidencias exactas. La versión corta de `M2U00995` permanece en edición. | Probar la conversión de cámara dentro de un lote mixto. Comprobar cobertura antes de formatear en cámara. |
| **DJI 360 / acción** | El planificador pide clasificar DJI cuando la evidencia es ambigua. En un fixture mixto, el clip asignado a 360 recibió rutas de archivo y edición de su proyecto mientras la foto del dron quedó pendiente de export | Ninguna física | Inspeccionar una tarjeta real por modelo y revisar los destinos en el plan |
| **Insta360 X3** | Rust agrupa INSV con su proxy, pares INSP/DNG y FreeFrame `PRO_VID` MP4 + `PRO_LRV`. Ingreso propone sólo respaldo y permite copia de edición por unidad. [Rutas](contracts/media-naming-v1.md#originales-insta360-en-rust) | El usuario completó el ingreso real. Job `7d2f54a7`: 77 unidades Insta360 y 233 copias registradas. [Evidencia](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#ingresos-físicos-y-resultado-en-el-launchpad--2026-12-01) | Comprobar miniaturas y apertura de una muestra archivada. |
| **Recetas y Flujos** | La receta `nu9ve-default` describe familias de tarjeta (Stalker, Sony, H6, GoPro, Insta360, DJI, Canon) con su recomendación, tags de modelo, dispositivos por EXIF, categorías y flujos de misión. RPC/CLI `recipe` de sólo lectura; Flujos muestra «Lo que reconoce» desde ahí | Lectura del catálogo real con el motor instalado. Desde el 3 dic, Sony se nombra por su XML (modelo y serie) y los bloques de Flujos salen de `flows` de la receta ([entrega](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#modelos-por-metadatos-y-bloques-desde-la-receta--2026-12-03)) | Probar otra cámara Sony real y un cuerpo confirmado por serie; ver Flujos en ventana; editar la receta desde la app |
| **Launchpad** | «Poner al día» desde Inicio y acciones de Ingreso por pantalla. En Resultado hay expulsión, Biblioteca, Actividad, Inicio, Nueva ingesta, Cerrar y Terminar. Scroll sostenido con el agente 0.5.2. [Mapa y reglas](features/save-all.md#resultado-en-el-launchpad--2026-12-01) | El usuario completó los finales e64 desde MIDI y luego completó el ingreso de misiones DJI, incluida la expulsión. 7 dic: «Poner al día» con Stalker y conversaciones desde MIDI. 8 dic: el usuario confirmó el recorrido con una SD y Stalker grabando. [Bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/2026-12-08-recorrido-launchpad.md) 8 dic: el usuario aceptó con el aparato los pendientes en los pads y el rojo en Inicio. ([aceptación](#aceptación-en-ventana-de-lo-instalado--2026-12-08)) | Detalles de Resultado, scroll, barrido, reconexión y cambios de modo. |
| **Luces en Inicio** | Hue y Kasa por el agente. El Launchpad muestra focos y sus opciones en Inicio libre, con escenas de habitación en su propia entrada. | El usuario confirmó focos, colores y escenas en ventana con aparatos reales el 4 dic. Agentes falsos cubren los pads, la cesión al recorrido y el alcance de los comandos de luz. 8 dic: el usuario aceptó con el Launchpad y los focos reales el selector de 16 colores y los enchufes. ([aceptación](#aceptación-en-ventana-de-lo-instalado--2026-12-08)) | Con el agente 0.6.9, los dos KL125 conocidos siguieron listados y el reintento tras `local_network` se comprobó el 9 dic. Falta un guardado nuevo de preset con la biblioteca real. [Registro de la prueba](https://github.com/nu9ve/n-creator-utils/commit/2eaa2b1). L2: [Controladores › Luces de la suite](#luces-de-la-suite-en-controladores-l2--2026-12-15) en código; falta aceptarla en ventana. 17 dic: el usuario confirmó que grabar apaga las luces y terminar las vuelve a prender. |
| **Distribución** | Sólo instalación local de desarrollo | — | Runtime empaquetado, Developer ID, notarización. [Gates](release.md) |
| **Motor en Rust** | El único motor desde el 29 nov (F5 g). En macOS, la app usa Rust para todas las lecturas y escrituras. En el sandbox, Rust declara **93 de 93 nombres de métodos** contando el índice de discos y `storage_collections`. Incluye las lecturas persistentes, el ingreso de tarjetas, las escrituras de configuración, planes y ejecución de liberación, Stalker y finales, entrega de trabajo, recuperación, restauración, respaldo de transcripciones y `coverage`. Windows tiene el ingreso de tarjetas por RPC. [Métodos y variantes](../engine/README.md#métodos) | Imágenes montadas FAT32, ExFAT y HFS+: siete escenarios de tarjetas comparados con Python. Sony conserva el índice y espera acción de cámara. GoPro, H6, Canon y DJI con misión terminaron la limpieza. DJI sin misión conservó la fuente. Prueba de cierre con un final en HFS+, y respaldo de catálogo comprobado por hash e integridad SQLite. | Aceptación en ventana con imágenes completada para Sony, Stalker, finales publicados y Discos. Copia y limpieza Sony aceptadas por RPC con MEDIA9 y la SD físicos. Extracción y reanudación física aceptadas el 13 nov. La semana de uso diario se cumplió antes de retirar Python de media. [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#motor-en-rust--ruta) |
| **Windows (cliente)** | Cliente WinUI 3 en [`native/windows`](../native/windows/README.md): shell con `TitleBar`, cinco skins, Inicio, Ingreso (Entrada → Flujo → Resultado), Flujos, Biblioteca, Ajustes, Acerca de, compacto/completo. Base reutilizable `Nu9ve.Core` + `Nu9ve.WinUI`, desde el 2026-11-16 en `nu9ve/core` y aquí como copia fijada; la identidad de tema de nüün vive en `Nuun.Core/Theme/NuunTheme.cs`. Setup con forma de SD. Con el motor de Rust muestra los datos reales del PC (`snapshot`, destinos, tarjetas montadas, contenido con dispositivo por EXIF), registra destinos y **hace el ingreso**: tarjeta u «Otra carpeta…», destinos reales, sólo respaldo confirmado por operación, `plan_document` → revisión → `apply` con progreso del motor → pausa cooperativa → `resume` (en Resultado y en Biblioteca → Actividad). `--maqueta` para demos y QA | 16 nov, Windows 11: 38 pruebas C# (dos de ingreso con el binario real). Recorrido por UI Automation en raíz de QA con carpetas locales: pausa y reanudación, y corte del trabajador con reanudación desde Actividad tras reabrir la app; 6 de 6 copias con el mismo SHA-256. [Detalle](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#ingreso-desde-la-ventana-de-windows--2026-11-16). 9–10 nov: capturas de los cinco skins y registro de destino. MSIX **sin firmar**; Setup probado en demostración | Paso 4: SD y disco USB reales (exFAT, lector). Paso 5: expulsar, limpieza de cámara, progreso en la barra de tareas y aviso al terminar. Firma e instalación; alto contraste, escala y Narrador a mano. [Guía](../vendor/nu9ve-core/docs/platforms/windows.md) (su §1 todavía dice que nüün no lee discos) |

El motor usa `nu9ve-fs` desde su copia fijada para sincronizar, publicar y releer archivos. En macOS pasaron 161 pruebas de Rust y 23 diferenciales contra Python. [Contrato de archivos](../vendor/nu9ve-core/contracts/nu9ve-fs-v1.md).

## Pendientes físicos

<a id="pendientes-físicos-de-f0"></a>
### Pendientes físicos de F0

Los corre el usuario. Ninguno escribe en el disco salvo donde se dice.

**MEDIA9 en Windows** (cotejo del segundo factor, `nu9ve-volume-v1` §3 y §13.1):

1. En el PC, con el repo al día y el motor compilado (`cd engine && cargo build -p nuun-engine`, en Git Bash).
2. Conectar MEDIA9 y anotar la letra (p. ej. `E:`).
3. En PowerShell: `vol E:`. Anotar el número de serie, `XXXX-XXXX`.
4. En Git Bash, con un estado aparte para no tocar el catálogo del PC:
   `NU9VE_MEDIA_HOME="$TEMP/nuun-f0" NU9VE_DEVICE_FILE="$TEMP/nuun-f0/device.json" engine/target/debug/nuun-engine rpc <<< '{"id":1,"method":"suite_adopt_volume","params":{"root":"E:\"}}'`
5. Esperado: `state` `ok`, `dataset_count` 7 666, 23 proyectos, el snapshot `verified` y la raíz `disk` en `ok`. Como `fs.os` del marcador es `macos`, el serial de Windows no se compara con el de la Mac (§5.6).
6. Mismo comando con `"method":"suite_observe_volume"`: `current_fs.serial` debe ser lo que dio `vol`. Recuerda ese serial en `$TEMP/nuun-f0/suite-volumes/`, lo único que escribe y fuera del disco. Repetirlo debe dar `ok` otra vez.
7. Anotar aquí el serial, el estado y si el disco se montó con otro nombre.

**Otra Mac (M4)** (adopción en una máquina sin el catálogo de la M1). Nada escribe en los discos:

1. En la M4, `git pull` de `n-creator-utils` y build con `scripts/install_media_app.py` (o
   `scripts/sandbox.py open --app` para no tocar la nüün de la M4). El bundle trae `backend/nu9ve`.
2. Ajustes → Suite: anotar el estado del agente. Si dice «no está instalado», decidir:
   - **Sin agente** (F0 tal cual): Ajustes → Discos, escribir «M4» y «Guardar nombre». nüün crea
     `~/Library/Application Support/nu9ve/device.json` con un `device_id` distinto de `5577236d…`.
   - **Con agente**: «Instalar el agente» (instala `nu9ve` con su LaunchAgent `xyz.nu9ve.agent`). El agente crea
     `device.json`; nüün sólo lo nombra («M4» en Ajustes → Discos). Si el agente no corre, «Arrancar».
3. `cat ~/Library/Application\ Support/nu9ve/device.json`: `device_id` nuevo, `name` «M4», permisos `0600`.
4. Antes de adoptar: `shasum -a 256 /Volumes/MEDIA9/.nu9ve/volume.json /Volumes/MEDIA9/.nu9ve/apps/nuun/index.json`
   (y lo mismo en EDICION).
5. Conectar MEDIA9 y luego EDICION. Ajustes → Discos → «Adoptar este disco…» con cada raíz. Esperado:
   - MEDIA9: 7 666 archivos en 27 grupos, 23 proyectos, snapshot del catálogo verificado, estado `ok`;
   - EDICION: 1 960 archivos en 3 grupos, 3 proyectos, sin snapshot;
   - mismo sistema que el que registró y mismo serial, así que `ok` y no `suspect`.
6. Repetir el `shasum` del paso 4: debe ser igual.
7. Con el agente corriendo, opcional: `~/Library/Application\ Support/nu9ve/agent/nu9ve agent status` muestra la
   huella de la M4, que se compara con la de la M1 para emparejarlas (lo decide la persona).
8. Anotar aquí la versión de macOS, el estado del agente, el nombre con que montó cada disco y cualquier aviso.

La evidencia de lo ya corrido en la M4 (build, discos, primera copia Subaéreo, conversaciones) está en la [bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#evidencia-física-de-f0-en-la-m4).

## Notas para la sesión del core

<a id="notas-para-la-sesión-del-core-f1"></a>

- El motor `suite` de `nu9ve agent serve` no comprueba el uid del par en cada conexión (`agent/suite.rs`,
  `start`), como pide motor §9; el socket es `0600` en una carpeta `0700`, así que hoy no se nota.
- `ask_to_stop` busca el socket del agente dentro de su carpeta (`path.starts_with(dir)`), pero cuando la ruta es
  larga el socket va en `$TMPDIR/nu9ve-<hash>/suite.sock`: ahí `install` no le pediría parar por el motor.
- Intermitente previo, no de F1: `nuun-media integrations::tests::failures_stay_local_and_carry_pythons_messages`
  falló 1 de 8 corridas bajo carga (el Clipper falso agota sus 3 s).

## Límites conocidos (vigentes)

1. El digest del plan se calcula sobre su contenido, sin firma; desde el 8 dic (R1) `apply` sólo acepta un plan que este catálogo revisó con ese mismo digest (`plan_not_reviewed` si no), así que un plan armado fuera de nüün ya no se aplica. Quien escribe en el catálogo local puede igual registrar una revisión: no es una firma. Desde el 6 dic, `apply` del cierre hashea antes de retirar ([detalle](contracts/project-closeout-v1.md#planear-con-recibos-verificar-al-procesar--2026-12-06)). Desde el 8 dic (R2) un job en estado activo sin nadie con el candado de escritura se lee `interrupted` y se reanuda; no hay lease entre máquinas. [Entrega](#integración-robustez-r1r5-inicio-y-core-eb36e04--2026-12-08)
2. Los snapshots SQLite guardan decisiones humanas. Desde el 8 dic (R3) se retienen las 10 más recientes, una por día durante 30 días y una por semana durante 52, y Ajustes → Respaldos del catálogo lista, verifica y restaura uno completo (el actual se aparta antes). Falta probar la restauración con el catálogo real. La recuperación por recibos no es un respaldo completo del catálogo.
3. Clipper: relink/ACK adoptados por CLI/TUI; faltan leases de consumidor y aceptación cruzada amplia. Final Cut queda fuera.
4. Sin firma Developer ID ni runtime portable en Mac. En Windows la ventana planea, respalda, pausa y reanuda con el motor de Rust, pero sólo se probó con carpetas locales en NTFS: nada con una tarjeta ni un disco USB reales, y nunca se liberó una tarjeta desde Windows. La relectura de verificación evita la caché (11 nov), probado sólo en NTFS. Linux no validado.
5. La CI de GitHub ([`checks.yml`](../.github/workflows/checks.yml)) comprueba la copia fijada, Python, el dorado, el motor en Mac y Windows y Swift, pero **sólo corre a mano** (`workflow_dispatch`, decisión del usuario del 2026-11-16): un push no la dispara. La evidencia de la tabla es local a macOS; falta confirmar el resultado de Windows en una corrida manual. Hay un `.gitlab-ci.yml` viejo (25 oct) sin Rust; no se usa ([B2](https://github.com/nu9ve/core-history/blob/29daad8/docs/audits/fable-audit-2026-11-10.md#b2--no-hay-ci-y-el-diferencial-nunca-ha-corrido)).
6. La paridad Rust ↔ Python se mide desde el 11 nov (dorado y sombra), sólo para lo portado y sólo en lecturas sobre el catálogo real; las escrituras sólo en fixtures. Lo nuevo entra en Rust por decisión del usuario ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#motor-en-rust--ruta)).
7. ~~En un checkout limpio, `sync-core.sh --check` fallaba por tres fixtures del manifiesto que Git excluía con `bench/` en `.gitignore`~~ **Corregido el 2026-11-26:** la regla es ahora `/bench/` (sólo el registro local de `scripts/engine_bench.py` en la raíz) y `chart.csv`, `chart.png` y `atlas.ndjson` de la copia fijada quedan en git.

Esta página no autoriza operaciones sobre media real. Las pruebas automáticas usan fixtures temporales; cada corrida física es un plan revisado que el usuario pide.

## Entregas recientes

<a id="notas-de-voz-p0-y-p1--2026-12-17"></a>
### Notas de voz: P0 y P1 · 2026-12-17

De las notas que el usuario dictó en Stalker ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#notas-de-voz-que-tocan-a-nüün-revisión-del-17-dic)). Instalado en la M1 como `7c68565b3b7e`; falta verlo en ventana.

- **P0 (`a0f2789`):** al conectar cualquier tarjeta con un destino en línea se muestra su contenido sin picar nada (antes sólo DJI; «Inspeccionar automáticamente» queda encendido por omisión en Ajustes → Ingreso). El lápiz de proyecto pone el foco en el campo y Enter guarda; la barra de scroll ya no lo tapa. Inicio, picado otra vez con Luces o Notas rápidas abiertas, vuelve a Inicio. «Actualizar» en Notas rápidas y en la Bandeja pide al agente una pasada por la cuenta y relee.
- **Conversaciones (`0cfdc34`, `274d3b8`):** un solo paso «Poner al día las conversaciones» en Inicio y en «Poner al día» (la copia al SSD y luego el respaldo, en el mismo recorrido; el motor sigue dando las sugerencias por separado). El porcentaje avanza con los archivos cuando los bytes van atrás, y la copia de trabajo declara `files_total`.
- **«+ Edición» por unidad (`48c049b`):** en el selector, una insignia al pasar el puntero manda ese clip también a la copia de trabajo. Handycam deja de ser sólo respaldo en el motor (sigue sin limpiar el origen) y sus clips empiezan sin trabajo, como Insta360. [Cómo se decide archivo y trabajo](features/ingest-work-choice.md), con cuatro decisiones abiertas para el usuario.
- **Primer pad del MIDI:** la causa no es de nüün; diagnóstico para la sesión del core: el agente corre como `ProcessType = Background` y su `open -a` puede no traer la app al frente. Pendiente en el core.

**Pruebas:** Rust del workspace en verde (373 de `nuun-media`), fmt y Clippy `-D warnings`; Swift 199; Python 76; `check_localization.py` sin faltantes; `git diff --check`. Con `TZ=America/Phoenix` y `TMPDIR` físico. Nada con discos ni tarjetas reales.

### Instalada en la M1: U8 a C4 · 2026-12-17

Build `1dc4cc1202ee`, desde `5f4cc5d`, en `~/Applications/nuun.app`. Está firmada con Apple Development, sin notarizar y sin `release_ready`. La anterior se guardó como `603cfa8f.app` en `app-backups`. `codesign --verify --deep --strict` pasó, y el motor instalado anuncia los ocho métodos `code_*`.

Falta la revisión del usuario en la ventana: Inicio (U8), Flujos (U9), Proyectos (U10) y Código (C1 a C4). Para C2, traer, bajar y subir con sus remotos reales de GitHub. Las entradas de abajo que dicen «sin instalar» quedan instaladas con esta build.

### Proyectos de código: commit desde nüün (C4) · 2026-12-17

[Proyectos de código, C4](features/code-projects.md#6-fases). La tarjeta de un repo con cambios ofrece «Hacer commit…»: eliges las rutas, escribes el mensaje y nüün hace el commit sólo de eso, con tu identidad de git, tus hooks y tu firma. Lo que parece un secreto no se marca solo y pide confirmación; el motor lo rechaza sin `allow_secrets`. No sube nada: subir sigue siendo «Subir». Secretos (S5) y Respaldos (R4) esperan K4 en la suite.

**Pruebas:**

- Rust, 2 nuevas en `tempdir`: commit sólo de lo elegido, incluido un nombre con espacio y un borrado; lo demás queda igual; y se rechazan secretos, rutas sin cambios y mensajes vacíos. También qué nombres parecen secretos.
- `cargo test --workspace` en verde (370 de `nuun-media`), Swift 199, `check_localization.py` y las pruebas de Python del límite.
- La lista de lecturas del motor pasó de 32 y `engine_info` la serializa como slice. Sin ese arreglo no compilaba, y fallaban una prueba de Swift y siete de Python que llaman al motor.

Sin instalar ni probar con los repos reales.

### Proyectos de código: grupos, Inicio y pasada diaria (C3) · 2026-12-17

[Proyectos de código, C3](features/code-projects.md#6-fases).

- **Grupos:** se arman desde cero (`code_project_groups` en el catálogo). Cada grupo muestra su resumen, y un repo se mueve desde su menú. «Nuevo grupo» sugiere sin marcar los repos de la misma carpeta o del mismo dueño.
- **Inicio:** un panel «Código» con lo que hay por bajar o subir, cada uno con su botón.
- **Pasada diaria:** al abrir o despertar, si pasó un día, nüün trae todos los repos y avisa con una notificación.

**Pruebas:**

- Rust, 1 nueva: los grupos empiezan vacíos; un repo está en uno a lo sumo; renombrar, quitar y borrar; y guardar las carpetas conserva los grupos.
- Swift, 2 nuevas: sugerencias y resumen. Inicio suma `.code` a sus flujos, así que una disposición guardada vuelve al preset y conserva lo oculto y lo plegado.
- Todo en verde: `cargo test --workspace` (368 de `nuun-media`), Swift 199, `check_localization.py` y las pruebas de Python del límite.

**Sin instalar ni probar** con los repos y remotos reales. Con nüün cerrada no hay pasada diaria: es la decisión técnica abierta (el agente, más adelante).

### Proyectos de código: traer, bajar y subir (C2) · 2026-12-17

[Proyectos de código, C2](features/code-projects.md#6-fases). Desde la tarjeta: traer (fetch), bajar sólo fast-forward y subir sin force, más publicar una rama nueva si se pide. «Actualizar todo» trae todos con progreso, y con la vista abierta se trae cada 15 minutos lo que lleva ese tiempo sin fetch. Nada pide contraseña: si git la necesita, la tarjeta lo dice y ofrece la terminal. Con un conflicto o cambios que se pisarían, ofrece también el editor que la persona elige.

**Pruebas:**

- Rust, 3 nuevas con un remoto `--bare` en `tempdir`: fetch y pull fast-forward; un pull divergido que no mueve HEAD; un push rechazado que no fuerza; publicar una rama sólo si se pide; y cómo se clasifican los errores de git.
- `cargo test --workspace` en verde (367 de `nuun-media`), con el entorno de [desarrollo](development.md). Swift 197 en verde, `check_localization.py` sin faltantes y las pruebas de Python del límite en OK.

**Sin probar:** contra los remotos reales del usuario (GitHub por SSH o HTTPS con llavero) y sin instalar. Esa es la aceptación de C2.

### Proyectos de código (C1) · 2026-12-17

[Proyectos de código §6](features/code-projects.md#6-fases). Es el inventario de los repos de git de la persona, de sólo lectura y sin red:

- **Motor:** `code_projects` y `code_projects_settings`. Se corre `git status --porcelain=v2 --branch` con `GIT_TERMINAL_PROMPT=0`, `GIT_OPTIONAL_LOCKS=0`, SSH en modo batch y un tiempo límite de 10 s. La clave del repo es su remoto normalizado.
- **Pruebas:** 4 de Rust con repos en `tempdir` y un remoto `--bare` local: adelante, atrás, sin remoto, carpetas de dependencias y ocultas ignoradas, raíces elegidas y repos sueltos, más el parser y la clave del remoto.
- **App:** Proyectos ofrece «Medios / Código» cuando hay repos. Código tiene lista o cuadrícula, filtros por estado sólo con datos, insignias ↑/↓/cambios, «Sin grupo», «Mostrar en Finder» y «Carpetas» (elegir raíces, volver a las de siempre, repos sueltos).

Fetch, pull y push son C2; los grupos, C3. Los dos se presentan como próximos.

Pruebas: `cargo test --workspace` con el `TMPDIR` y la `TZ` de [desarrollo](development.md) en verde (364 de `nuun-media`). Sin ese `TMPDIR`, `project_picks_are_a_kept_read_and_pinning_is_a_write` falla igual que antes de este cambio. Swift 197 en verde, `check_localization.py` sin faltantes, y en Python `test_engine_examples`, `test_nuun_fixture` y `test_suite_storage` en OK.

No se probó contra los repos reales del usuario ni se instaló.

### Proyectos en lista o cuadrícula (U10) · 2026-12-17

[Revisión de UX §4](features/ux-review-2026-12-17.md#4-biblioteca--proyectos). Biblioteca → Proyectos:

- **Lista o cuadrícula,** recordada. Cada tarjeta lleva la vista previa de su sesión (o el símbolo de lo que más tiene), el nombre y la etapa, insignias con conteo por material y sesiones por respaldar, el perfil y la fecha. Un clic abre en un popover el mismo detalle y las mismas acciones que la lista.
- **Los estados sin proyectos no se ofrecen** (salvo el elegido y «Todos»), en vez de llevar a «Quitar filtros».
- **Filtro «Tipo»** por perfil, material y cámara, sacado de los datos ([`ProjectFacets`](../native/Nuun/Sources/NuunCore/ProjectFacets.swift)): sólo aparece lo que algún proyecto tiene.

Los proyectos de código entran como un tipo más con C1. El estilo común de tarjeta queda para el core cuando otra app lo pida. Swift 195 pruebas en verde y `check_localization.py` sin faltantes. Sin instalar.

### Lo de desarrollo, aparte (U9) · 2026-12-17

[Revisión de UX §3](features/ux-review-2026-12-17.md#3-lo-que-es-de-desarrollo-aparte). En Flujos:

- La barra lateral de arriba muestra los flujos como los vería una persona: sin el punto de madurez ni los flujos «por construir» de la receta, y Capturas Stalker sólo con una biblioteca de Stalker en esta Mac.
- Cada flujo cambia el panel «Falta» por **«Qué sigue»**: elegir el disco que nadie eligió (con el botón que lleva a donde se elige: Discos, Conversaciones o Destinos de música) o conectar el que no está. Sin nada, «Listo».
- Al pie de la barra, **En desarrollo → Lo que falta** junta, por flujo, la madurez y lo que falta construir o aceptar con equipo real.
- Lo controla un solo interruptor, Ajustes → Diagnóstico → «Mostrar lo que falta (desarrollo)», en todas las builds y encendido por omisión (`DevelopmentStatus` en [FlowsView](../native/Nuun/Sources/Nuun/FlowsView.swift)).

Swift 193 pruebas en verde y `check_localization.py` sin faltantes. Sin instalar.

### Inicio por pendientes (U8) · 2026-12-17

[Revisión de UX §2](features/ux-review-2026-12-17.md#2-inicio-todo-lo-que-tiene-algo-que-hacer-es-principal). En la columna de flujos de Inicio:

- **Sólo los flujos con algo que hacer** tienen panel, ordenados por urgencia: primero lo bloqueado, después lo que pide revisión y al final lo que se prepara solo. Los demás van a una línea «Al día» al pie; un clic en su nombre abre el panel completo en un popover, con sus ajustes y «Respaldar ahora».
- **El alto se reparte.** Cada panel muestra las filas que caben, de una en una y por turnos (`HomeWorkspace.rowBudget`), con «Ver las N» si se corta. Stalker ya no corta en tres ni deja un hueco. Si ni una fila por panel cabe, o al pedir «Ver las N», la columna se desplaza.
- **Finales vuelve** como panel con las filas de «Poner al día»; una carpeta sin publicados ofrece «Elegir carpeta…». Conversaciones lista sus sugerencias.
- **El chevron sólo aparece** si abrir el panel muestra algo más.
- **Un USB que nüün no reconoce** (familia `generic` sin dispositivo ni proyecto anterior, o leído sin pistas) ya no es chip de «Poner al día»; sigue en Ingreso → Entrada (`CatchupChips.cardActionable`). Una tarjeta genérica de una cámara que la receta no conoce tampoco entra: se ingresa desde Ingreso.
- Las notas del teléfono dicen «Navi», sin «· móvil».

Una disposición guardada antes cambia a la nueva por omisión, porque suma el panel Finales; conserva los paneles ocultos y plegados. Swift: 193 pruebas y XCTest en verde, con las nuevas de `HomeWorkspaceTests` y `CatchupChipsTests`; `check_localization.py` sin faltantes. **Sin instalar ni ver en ventana:** nüün estaba abierta en la M1.

### La llave del espacio en Ajustes › Cuenta (K4, lado de nüün) · 2026-12-17

[Encargo K4](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md#notas-entre-dispositivos), con lo que pide [§7.4](https://github.com/nu9ve/inner-core/blob/main/docs/notas-entre-dispositivos-next.md#74-lo-que-la-mac-muestra-en-ajustes--cuenta-nüün). Con sesión, Ajustes › Cuenta suma, bajo las máquinas ([vista](../native/Nuun/Sources/Nuun/AccountSpaceSettings.swift), [`SuiteAccountStore`](../native/Nuun/Sources/NuunCore/SuiteAccount.swift)), todo por el agente con `AccountSpace` del core:

- **Llave de tus archivos:** sin llave, «Crear la llave» muestra las 24 palabras numeradas, con su aviso (sin Macs ni palabras no hay remedio) y «Ya las guardé»; sólo entonces se confirma (`cloud_space_create_confirm`); «Cancelar» las suelta sin subir nada. «Recuperar con tus 24 palabras» cuenta las palabras antes de llamar (acepta números, comas y saltos de línea). Esperando aprobación, lo dice y ofrece recuperar. Con la llave: la época, quién la tiene, si falta la recuperación y si toca rotar.
- **Dispositivos nuevos:** nombre, plataforma, fecha y sus seis palabras numeradas («no son una contraseña»); «Aprobar» manda las seis que se mostraron y «Rechazar…» confirma y recuerda revocarlo también si no se reconoce.
- **Notas de otros dispositivos:** el interruptor de traerlas (`cloud_sync_set`), la última búsqueda, cada fuente con dispositivo, app, cuántas notas, la última llegada y su estado; «Buscar ahora» y «Quitar de esta Mac» si el dispositivo fue revocado, está en pausa o en conflicto.
- Con un agente anterior a 0.12 (`unknown_method`) dice que hace falta la 0.12 y no muestra aviso de error.

Evidencia: `SuiteAccountTests` suma 7 contra el `FakeAccount` del core (crear y confirmar, cancelar sin subir, recuperar con conteo, aprobar y rechazar, palabras que no coinciden, fuentes con buscar, quitar y apagar, agente anterior a 0.12). Swift 189 pruebas en verde; `check_localization.py` sin faltantes. Sin instalar, sin abrir y **sin ver la vista**. **Abierto para el core:** §7.4 pide «Esta Mac espera a otra: compara estas palabras», pero `cloud_space_state` no trae las seis palabras de esta Mac; la vista pide aprobarla desde la otra Mac sin mostrarlas. **Falta:** el agente 0.12 con `nu9ve-cloud` instalado y la prueba de K4 entre la M1 y la M4.

### Notas de otros dispositivos en la Bandeja (N2) y core `bd45181` · 2026-12-16

[Encargo N2](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md#notas-entre-dispositivos), lado de la lectura. **Core fijado en `bd45181`** (antes `6401bbb`) como cambio propio: trae elementos 1.1 (réplicas en `items/_remote/<space_id>/<device_id>/<app>/`, `read_sources`, `join`), `Nu9veAccount` 0.12 (`AccountSpace`: espacio, aprobar con seis palabras, `cloud_sync_now`), `Nu9veSealed`, `Nu9veWords`, el rol `success` de `Nu9veBanner` y sonido 1.1. Al fijar se ajustaron la prueba de vectores de tema (`successSoft`) y las de sonido: **por omisión nüün ya no calla al grabar** (`while_recording` pasa a `keep_playing`; «Mientras se graba» sigue ofreciendo callar). Apariencia › Sonidos suma «Callar al reproducir» (`quiet_while_playing`), y el audio de una nota de voz en la Bandeja cuenta como reproducción propia (`PlaybackRegistry.tracked`).

- **Motor.** `items_inbox` junta las réplicas con las carpetas locales por `(app, id)` (gana la `rev` mayor, §5.1) en una sola lectura del disco, y cada elemento que ganó desde una réplica trae `remote: {space_id, device_id, name, platform}` (el nombre y la plataforma del escritor, de su `replica.json`). Una nota de nüün de otra Mac sale con `own: false`: `items_save` y `items_delete` no la alcanzan, y se anota como cualquier elemento ajeno. Los enlaces guardados y la anotación propia se leen sólo de la carpeta local de nüün.
- **Bandeja.** Relee también con `app.nu9ve.items.changed`, el aviso del agente tras una pasada con cambios, y al abrirse pide `cloud_sync_now` sin esperar (calla si no hay agente con `cloud_v1`, sesión o sincronización). Una nota de un teléfono sigue saliendo como «Navi · móvil»; la de otra Mac, como «nüün · M1», con «Desde» en el detalle.

Evidencia: `inbox_joins_notes_from_other_devices_read_only` (motor, raíz desechable, réplicas escritas con `ReplicaWriter` del core): la nota del teléfono con su origen; una nota de nüün de otra Mac de sólo lectura (editar y borrar fallan) junto a una propia; anotar no cambia ningún archivo bajo `_remote/`; la edición en el teléfono deja una sola fila con el texto nuevo y el borrado la quita. `TrayTests` suma 1 (origen remoto y el nombre del aviso). Rust 401 pruebas y 26 ignoradas, con Clippy `-D warnings` y fmt en verde; Swift 182 y la app compila; `check_localization.py` sin faltantes; `sync-core.sh --check` al día. Sin instalar ni abrir. **Falta para verlo de verdad:** que Navi publique (N1), el agente 0.12 con `nu9ve-cloud` instalado y la Mac aprobada en el espacio, que se hace en Ajustes › Cuenta ([K4](#la-llave-del-espacio-en-ajustes--cuenta-k4-lado-de-nüün--2026-12-17)); después, la [aceptación §11](https://github.com/nu9ve/inner-core/blob/main/docs/notas-entre-dispositivos-next.md#11-aceptación-del-caso) con la latencia.

### Notas móviles de Navi en la Bandeja · 2026-12-16

[Encargo](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md#notas-moviles) del 16 dic. El receptor de Navi en la Mac escribe en `items/navi` y avisa con `app.nu9ve.navi.items.changed`. Biblioteca › Bandeja y Notas rápidas de Inicio ahora releen solas con ese aviso y al volver nüün al frente: los avisos seguidos son una sola lectura, 150 ms después del último, y una lectura más vieja no tapa a la final ([`TrayChangeSignal`, `LatestRead`](../native/Nuun/Sources/NuunCore/Tray.swift)). Se conservan el filtro, la selección y los borradores. Lo de un teléfono (`source:mobile`) sale como «Navi · móvil», con la hora de captura (`body.captured_at`) y la de llegada en el detalle. Una nota de voz sin texto todavía sale como «Nota de voz sin texto», con su audio. nüün sólo anota: no edita ni borra lo de Navi.

Evidencia: `inbox_follows_a_mobile_navi_note_without_touching_it` (motor, raíz desechable): una sola fila móvil del audio al texto, junto a una nota de nüün con el mismo id; dos lecturas iguales sin aviso; los archivos de Navi sin cambios; y la nota desaparece al borrarla Navi. `TrayTests` suma 4: el origen móvil, una ráfaga es una lectura, un aviso durante una lectura deja exactamente una más, y sólo cuenta la lectura más nueva. Rust 400 pruebas y 26 ignoradas, con Clippy `-D warnings` y fmt en verde; Swift 181; `check_localization.py` sin faltantes. Latencia sin ventana: `items_inbox` lee 300 elementos en ~18 ms, más la espera de 150 ms. Instalado en la M1 como `a02d05434073`. Falta verlo en la ventana con el receptor de Navi real; la prueba del simulador (`navi/scripts/test-transfer.sh`) no se corrió.

### Catálogo de comandos (`Nu9veCommands`) · 2026-12-15

nüün adopta [comandos v1](../vendor/nu9ve-core/contracts/nu9ve-commands-v1.md) §1 con `Nu9veCommands` del core, como nove. [`NuunCommands`](../native/Nuun/Sources/NuunCore/Commands.swift) declara una vez los 31 comandos de la barra de menús: id estable (`file.new_ingest`, `view.activity`, `ingest.apply_plan`, `app.toggle_sounds`…), título es/en (claves de la tabla de localización), grupo (el menú), atajo, nivel (`show`, `read`, `edit`, `act`; «Silenciar sonidos» es `show`, por la versión menor del 2026-12-07) y cuándo se puede (`enabled(_:in:)`, lo que antes decía `validateMenuItem`). `installMenus` recorre su `MenuLayout` y toma título y atajo de cada entrada; la barra es la misma de antes, «Silenciar sonidos» (⌥⌘S) incluido, con su estado en el título. Todos son comandos de interfaz: sin `run` ni `mcp`, y el catálogo no se sirve fuera del proceso (el método `commands`, MCP y el registro van aparte). El menú del ícono de la barra sigue escrito a mano. Faltan: verlo en ventana, una paleta o panel de atajos que lea el catálogo, y servirlo por el motor.

Evidencia: `CommandsTests` (7: el catálogo sin problema según §1–§2 y leído de vuelta igual, ids fijos, cada comando una vez y en su grupo, los atajos de antes sin repetir y canónicos, niveles, el inglés de cada título y grupo, y cuándo se puede cada uno); Swift 170 y 7 XCTest en verde; `check_localization.py` sin faltantes. No se abrió la app.

### Luces de la suite en Controladores (L2) · 2026-12-15

Decisiones del usuario del 2026-12-15: borrador con revisión antes de escribir, la capa suite y la selección de nüün, y *looks* nuevos con lo que muestran las luces. Controladores tiene una entrada «Luces de la suite» (sólo con `lights_v1`): crear, renombrar, reordenar y borrar *looks* y grupos de la suite, color y transición, favoritos y elegidos de nüün; «Revisar cambios…» y el agente escribe, *looks* primero, grupos uno a uno y la selección al final, sin pisar un archivo que otra app cambió ni uno inválido. Detalle en [Luces de la suite](features/home-lights.md#luces-de-la-suite).

Evidencia: `SuiteLightsLibraryTests` (7, agente falso en carpetas temporales: lectura sin perder campos, revisión, plan, orden de escritura, cambio de otra app, `in_use` de otra capa, archivo inválido); Swift 177 en verde; `check_localization.py` sin faltantes. QA aislada `--qa-snapshots DIR --qa-suite-lights` con `HOME` temporal y sin agente: cuatro capturas offscreen (*look*, grupo, *look* de grabación y revisión), revisadas a ojo en win9x. Falta: aceptarla en ventana y un guardado contra la biblioteca real.

### Sonidos de interfaz (`Nu9veSound`) · 2026-12-15

nüün adopta [sonido v1](../vendor/nu9ve-core/contracts/nu9ve-sound-v1.md) con `Nu9veSound` del core ([`Sounds.swift`](../native/Nuun/Sources/Nuun/Sounds.swift), el mismo pegamento que `NoveSounds` de nove). Los ajustes van en `sound` del registro de Apariencia (§7: encendido por omisión, volumen general, mezcla Interfaz/Resultados/Avisos y «Mientras se graba») y se editan en Ajustes › Apariencia. «Silenciar sonidos» está en el menú de la app (⌥⌘S) y en el de la barra, con su estado en el título; la primera vez que suena aparece una línea con Silenciar y Ajustes. Suenan `tab` al cambiar de destino (hacia donde va), el skin nuevo en su voz (`shift`) y el fin de una acción larga (`success` o `error`, también en segundo plano). Calla según la señal de grabación de la suite (`quiet`), los efectos de interfaz del sistema y VoiceOver; en QA no se abre audio. Faltan: más señales (interruptores, hojas, pasos del ingreso), el sonido de tema en los avisos del sistema (necesita el paquete de archivos del core) y la háptica.

Evidencia: `AppearanceSoundTests` (3: omisión, ida y vuelta con los nombres del contrato, lectura campo por campo sin perder otras claves); Swift 170 en verde, también sobre el árbol del commit sin los cambios de otra sesión; `check_localization.py` sin faltantes. No hay build instalada con sonidos ni se escuchó: falta oírlo en los cinco skins, con bocinas y audífonos, y que calle con Stalker grabando (§10, a mano).

### La página de la suite con las nueve apps · 2026-12-15

Decisión del usuario del 2026-12-14. Con el core en `3f04861` ([surface §12.2](../vendor/nu9ve-core/contracts/nu9ve-surface-v1.md#122-dónde-y-cómo-se-configura), agente 0.10.1), la página por omisión ([`SuitePage.proposal`](../native/Nuun/Sources/NuunCore/SuitePage.swift)) llena `left-1`…`left-8` y `bottom-1` con `{"with": "apps", "order": ["curado", "jiu", "kyu", "neuf", "nove", "nuun", "soundbender", "stalker", "fractos"]}`. Stalker va a mano en `left-8` con `stalker://controls` y el llenado la salta; grabar, nota y luces quedan igual. El color propio de nüün pasa a `yellow`. El editor lee y escribe `order`, lo reordena con arrastre, dibuja la fila de abajo y, sobre una página propia distinta de la omisión, ofrece verla para guardarla («Ahora no» se recuerda). La página del usuario no se cambia sola.

Evidencia: `SuitePageTests` (9: las nueve bajan por la columna izquierda con Fractos en `bottom-1`, `order` con repetidos y nombres desconocidos, el color propio, la omisión que nunca pisa una página propia); Swift 167, Rust 399 y `--ignored` 26 en verde. Instalada como `bd7626775029` y abierta una vez: `installed/nuun.json` con `yellow` y el agente en 0.10.1. Falta: aplicar la omisión desde el editor y verla en el Launchpad. Con menos de nueve apps registradas, `fill` las pone seguidas: hoy (nüün, Stalker y Fractos) Fractos queda en `left-2`, no en `bottom-1`.

### La cuenta de la suite en Ajustes · 2026-12-14

Con el core fijado en `b0128d3` (agente 0.10.0 en el bundle, `Nu9veAccount`): Ajustes tiene una sección «Cuenta» sólo si el agente anuncia `cloud_v1` ([agente §5.2](../vendor/nu9ve-core/contracts/nu9ve-agent-v1.md#52-la-cuenta-cloud_v1)). nüün nunca guarda un token ni una llave: todo pasa por el agente ([`SuiteAccountStore`](../native/Nuun/Sources/NuunCore/SuiteAccount.swift), [vista](../native/Nuun/Sources/Nuun/AccountSettings.swift)). Sin sesión, «Entrar» abre el navegador y espera con la URL a la vista, «Abrir», «Copiar» y «Cancelar»; con sesión, la cuenta (`principal`), esta máquina y la lista de máquinas con la actual marcada, renombrar, revocar con confirmación (revocar ésta la saca de la cuenta) y «Salir». Avisos: máquina revocada («vuelve a entrar»), el login que falló con su mensaje, «Sin conexión» con «Reintentar», y el texto de `cloud_error` tal cual; `not_logged_in` o `device_revoked` vuelven a la vista sin sesión. Una corrida de QA (`--qa-…`) sin su propio `NU9VE_ENGINES_DIR` no muestra la cuenta.

Evidencia: `SuiteAccountTests` (11) con `FakeAccount` del core: entrar y volver del navegador, cancelar, login fallido, máquina revocada desde otro lado, `device_revoked` en una llamada, `cloud_unreachable` en `cloud_devices` y su reintento, `cloud_error`, renombrar, revocar otra y ésta, salir, y un agente sin `cloud_v1` (ni una llamada); Swift 166 en verde (antes 154; la prueba en vivo se salta sin su variable), también sobre el árbol del commit sin los cambios de la otra sesión; localización sin faltantes; `nu9ve-mcp` del core en verde y `test_media_mcp_rust.py` (5) con el agente 0.10.0. A mano, sólo leyendo: `accountAgainstTheRealAgent` (`NU9VE_ACCOUNT_LIVE_ENGINES`) contra el agente 0.10.0 con su módulo en la M1 ve la sesión y esta máquina como la única de la cuenta. El agente del bundle no trae el módulo: donde no se instaló a mano la sección no aparece, como se espera. Instalada en la M1 como `14a67f9f5783` (14 dic). Falta verla en ventana en los cinco skins.

### Agente 0.9.0, la página de la suite por omisión y cerrar la ventana · 2026-12-14

Con el core fijado en `6753ace` (`ea4af31`): nüün trae el agente 0.9.0 y lo instaló al abrir (antes el 0.8.0 de Stalker). La página de la suite por omisión ([`SuitePage.proposal`](../native/Nuun/Sources/NuunCore/SuitePage.swift)) sigue el orden del usuario: grabar en `pad-1-8` y nota en `pad-1-7` (arriba a la derecha), los favoritos de luces de nüün y Stalker abajo a la izquierda, nüün en `left-1` y Stalker en `left-2` con `stalker://controls`, el resto de `left-*` con las apps instaladas, y sin `color` en los `suite.app.open`. Sólo se escribe para quien no tiene `suitePage` («Usar la de omisión» en Controladores); el `suite.json` del usuario no cambió (mismo SHA-1 antes y después de instalar). nüün publica `color: "cyan"` en `installed/nuun.json` ([registro §10.1](../vendor/nu9ve-core/contracts/nu9ve-registry-v1.md#101-dónde-y-qué)) y el editor pinta cada app con su color propio. Cerrar la última ventana (principal, Ajustes o Acerca de) manda `hidden` ([surface §7.1](../vendor/nu9ve-core/contracts/nu9ve-surface-v1.md#71-la-vida-del-aparato)); abrir una lo quita antes de `focus`, y activarse sin ventana no recupera la página. «Arrancar» en Ajustes corre `nu9ve agent start`.

Evidencia: `SuitePageTests` (8, con los ids del perfil del Launchpad Pro de la copia fijada) y `CatchupSurfaceTests` con el agente falso del core; Swift 154 en verde, también sobre el árbol del commit sin los cambios de la otra sesión; Rust 399 y 26 ignoradas, Clippy `-D warnings` y fmt en verde (con `TMPDIR` físico; con `/var/folders` falla `project_picks_are_a_kept_read_and_pinning_is_a_write` por `unsafe_state`, como antes); las pruebas de surface del agente 0.9.0 en el core (26, con `hidden` y el color); QA aislada con `nu9ve agent serve` 0.9.0 en `/tmp` y nüün `--background`: su `hello` va con `hidden` y el agente lo acepta. En la instalada: cerrar la ventana registró `escondida: true` y `página …: false`; reabrirla, `escondida: false` y `página …: true`. Falta ver en el Launchpad que vuelve la página de la suite: Stalker estaba abierta, y si tiene ventana (o una build sin `hidden`) la página pasa a ella y no a la de la suite.

### Página de la suite en Controladores · 2026-12-13

Con el core fijado en `4ad9e58` ([surface §12](../vendor/nu9ve-core/contracts/nu9ve-surface-v1.md#12-página-de-la-suite), agente 0.8.0), el Launchpad muestra una página propia con todas las apps cerradas: abrir apps, grabar y nota de voz de Stalker, y escenas. nüün es la única app que la edita: Controladores → «Página de la suite» escribe sólo `suitePage` en `controllers/suite.json`, conserva el resto del archivo y nunca sobrescribe uno inválido. Muestra la cara del Launchpad con lo puesto a mano y el relleno (apps de `installed/` y escenas favoritas), un inspector por control y «Usar la propuesta». Avisa cuando una app no está en `installed/`: hoy sólo está nüün, así que Stalker no se abre desde la página hasta que se registre.

Evidencia: `SuitePageTests` (5, en carpetas temporales) y Swift 150 en verde, también sobre el árbol del commit sin U6; Rust 399 y Clippy en verde con el core nuevo; `check_localization.py` sin faltantes. Instalada como `816d5f1937c3`. Falta: abrir nüün (instala el agente 0.8.0), ver la página en el Launchpad de verdad y aceptar el editor en ventana.

### Bandeja y enlaces como elementos · 2026-12-13

nüün adopta [`nu9ve-items-v1`](../vendor/nu9ve-core/contracts/nu9ve-items-v1.md) con el core fijado en `86568a6`. Lo que hace:

- **Migración.** Cada enlace guardado es un elemento `link` de `items/nuun/`, escrito con el `Writer` del core. `items_migrate` pasa `bookmarks/v1` del catálogo una sola vez: URL, título, etiquetas, notas, favorito y el perfil de Brave, que va en `body.browser_profile` porque no es un perfil de la suite. Es idempotente por URL aun si se pierde su registro, queda en `items_migration/v1` y la clave vieja sólo se lee. La primera Bandeja o el primer guardado la corre.
- **Motor.** `bookmark_save` crea, actualiza o borra `link` con la misma validación de URL. Con `from` agrega `derived_from` a la nota de origen. `bookmark_download` acepta un elemento.
- **Bandeja.** `items_inbox` junta las carpetas de todas las apps por `(app, id)` con las anotaciones aplicadas, por `rpc`, `rpc-serve` y `serve`. Filtra por tipo, perfil, proyecto, hecho y texto, y da las URL que aparecen en las notas con su nota. `items_annotate` mantiene una anotación de nüün por elemento y nunca edita lo ajeno. `items_delete` borra sólo lo propio y purga el registro.
- **App.** Biblioteca → [Bandeja](features/product-flows.md#bandeja) con filtros, origen (app, disparador y hora), audio y transcripción de las notas de voz, y las acciones. Enlaces pasa a ser esa vista filtrada por `link`, con «En notas», el detalle de siempre y la tanda.
- **Notas rápidas** (después de instalar `d10657429cf2`, en `master`). El panel Enlaces de Inicio pasa a ser Notas rápidas, con todos los tipos. `items_save` (sólo por `rpc`) guarda una `note` de nüün (`input: typed`, las URL del texto en `links`) o una `idea`, y edita o borra sólo las propias. Un texto que es sólo una URL HTTP o HTTPS se guarda como `link` por `bookmark_save`; una lista pegada de URL, un enlace cada una. La lista corta muestra lo no terminado: fijados, enlaces favoritos y lo más reciente. Evidencia: 2 pruebas nuevas en `items.rs` y 2 en `TrayTests`; Rust 399 y Swift 145 en verde, Swift también sobre el árbol del commit sin U6; una corrida del binario con `--state-dir` temporal guardó una nota y un enlace por `rpc`, y `rpc-serve` respondió `read_only`. Falta instalarla y aceptarla en ventana.

Evidencia:

- Rust: 10 pruebas nuevas en `items.rs` y `main.rs`: migración con fixture, idempotencia, unión con notas falsas de otra app, mismo id en dos apps, anotaciones sin tocar la carpeta ajena, purga, `derived_from`, y escrituras sólo por `rpc`.
- Swift: 4 pruebas de `TrayPage` y `TrayFilter`.
- Una corrida del binario con `--state-dir` temporal: guardar, anotar una nota de Stalker falsa y leer por `rpc-serve`, con la carpeta ajena intacta y la propia en `0700`/`0600`. Suites en [Build y pruebas](#build-y-pruebas).

Instalada en la M1 el 13 dic como `d10657429cf2`. Falta abrirla, que migra los enlaces reales, y aceptarla en ventana. No hubo QA visual: abre ventanas y no se pidió. Las capturas del producto no se tocaron.

### Avisos, cabeceras y estados vacíos (U6) · 2026-12-09

La app adopta `Nu9veBanner`, `Nu9veSectionHeader` y `Nu9veEmptyState` del core fijado. La nota del agente y el error general aparecen juntos en la superficie activa, incluida Ajustes o el diálogo abierto. Las listas usan cabeceras con sus conteos y acciones cuando corresponde. Inicio presenta estados vacíos compactos en las cabeceras de Stalker y Tandas. Se retiraron las acciones de actualización redundantes de Stalker y Ajustes → Discos. Pasaron 139 pruebas Swift, localización y QA visual aislada en Windows 9x y Terminal (Proyectos, el diálogo compacto de Acumulados e Inicio). Instalado en la M1 como `eef3e906d6d6`. Falta aceptarlo en ventana. [Tema §8](../vendor/nu9ve-core/contracts/nu9ve-theme-v1.md#8-barras-del-sistema-menús-y-controles).

### Progreso y recibo de Acumulados · 2026-12-09

Instalado en la M1 como `0fa8f69b7b71`. El envío a la Papelera usa una barra con el conteo de carpetas y muestra la carpeta en curso. La app mueve cada carpeta fuera del hilo de la interfaz y presenta un recibo compacto con lo movido y lo que sigue en su sitio. El registro del recibo se puede reintentar durante la misma sesión. Pasaron 139 pruebas Swift, localización y cuatro capturas de QA con datos de prueba (revisión, progreso, recibo y resultado parcial). El usuario confirmó la build instalada. [Acumulados](features/storage-map.md#acumulados).

### Progreso del recorrido (U7) · 2026-12-09

La vista grande usa `ActionProgressScreen` con `ActionRun` del core. En un lote, la barra muestra el total y debajo se leen el paso y su avance. «Procesando» comparte el cálculo. Un ingreso individual o una página de copia o cierre conserva el avance de su acción. Pasaron las 139 pruebas Swift. Se revisaron las capturas de QA aislada con el skin Windows 9x para un lote en ambas vistas y una copia entre discos en «Procesando». Instalado en la M1 como `0fa8f69b7b71`. El usuario confirmó la build instalada. Sigue pendiente la comprobación específica de Resultado y reconexión con Launchpad. [Recorrido](features/flow-runner.md#fase-2--progreso-y-modo-procesando).

### Acumulados por carpeta y Controladores en tres paneles · 2026-12-09

Instalado en la M1 como `c36d1ea64518`. El usuario confirmó que funcionan bien el cambio de luces, Acumulados y el flujo general. Quedan por comprobar la vista específica de Controladores, VoiceOver, Respaldos del catálogo y el Resultado con Launchpad y reconexión.

- **Acumulados:** un grupo marca sus carpetas y la tabla deja desmarcar lo que se usa o marcar otras sueltas; la revisión manda sólo lo marcado (`{selection: "everything", ids}`, que el motor ya aceptaba). [Detalle](features/storage-map.md#acumulados).
- **Controladores:** la vista queda fija a la ventana, sin scroll de página: aparatos por perfil a la izquierda (con conflictos y el interruptor de «Poner al día» en el pad), la cara del aparato al centro a la escala del panel con filtro por app, y a la derecha un inspector del aparato o del control elegido (qué hace cada app, zonas y su conflicto). Cada panel desplaza por su cuenta. Sigue siendo de sólo lectura (surface §1).

Swift en verde con 5 pruebas nuevas (`AccumulationPickTests`); textos en inglés completos.

### Integración: robustez R1–R5, Inicio y core `eb36e04` · 2026-12-08

Dos sesiones en paralelo, integradas en `master` con una sola corrida completa.

- **Robustez del motor** (`658c617`…`7a204e3`). R1: `apply` exige `reviewed-plan:<id>` con el mismo digest y sin cancelar (`plan_not_reviewed` antes de crear el job o tocar archivos); reanudar un job existente sigue permitido. R2: `apply` guarda quién corre el job (`job-runner:<id>`: pid, máquina, inicio); un job en estado activo sin nadie con `writer.lock` se informa `interrupted` (sin reescribir el registro) y la app de macOS y la de Windows ofrecen Reanudar. R3: retención de copias del catálogo y RPC `catalog_snapshots`, `catalog_snapshot_verify` (SHA-256, `integrity_check`) y `catalog_snapshot_restore` (aparta el catálogo actual con su WAL en `catalog-replaced/`), con Ajustes → Respaldos del catálogo. R4: `.DS_Store`, `.localized` y `._*` no cambian la membresía en `relayout`, `restore`, entregas ni en la verificación de origen (`scan::finder_noise`). R5: un bundle que Stalker ya nombró se archiva con el mismo nombre y sin `relayout` (no hizo falta arreglo). [Contrato de ingreso](contracts/ingest-flow-v1.md).
- **Inicio** (`67feec1`…`1b394bf`): «Poner al día» en una sola fila de alto fijo con chips por tipo (conteo, color por estado, insignia de pad; un clic abre el recorrido en ese tipo) y el botón del lote; el pie ya no repite el botón y muestra los discos sólo en compacta. Debajo, dos columnas con `Nu9veWorkspace`: flujos plegables a la izquierda (Stalker, Tandas, Conversaciones) y controles a la derecha (Luces y Enlaces); Enlaces expandido ocupa todo como Luces. La disposición se guarda según `nu9ve-workspace-v1` (menú Paneles).
- **Core fijado en `eb36e04`**: trae `Nu9veWorkspace`, `Nu9veLightsTesting`, `preview` en `state`, `LightsLook.states`, Kasa con la sonda TDP v2 y L2 (agente hasta 0.6.6), `Nu9veBanner`, `Nu9veSectionHeader`, `Nu9veEmptyState`, `ActionProgressScreen` centrada con el total de un recorrido y `Nu9veSound`. En esa integración aún quedaban U6 y U7. Se ajustaron la prueba de vectores de tema (roles `dangerSoft` e `infoSoft`), el motor de fixture de la prueba de transporte (registra la revisión del documento que cambia, por R1) y 23 textos en inglés.

Evidencia en la fila «Suites en macOS». Falta ver en ventana Inicio nuevo, los chips y Respaldos del catálogo.

### Aceptación en ventana de lo instalado · 2026-12-08

El usuario revisó en la M1, con la app instalada y el Launchpad, lo que se había instalado desde el 26 nov sin mirar, y confirmó que funciona: los dos íconos (Ajustes → Apariencia, Dock y barra de menús), Acumulados, Reanudar/Reintentar/Ver el recibo, la época «Con tu color», la bandeja por proyecto, los pendientes en los pads y el rojo en Inicio, el selector de 16 colores y los enchufes. No entraron en esa revisión y siguen abiertos: Controladores, la barra única con VoiceOver, el aviso «Se actualizó el agente», los KL125 que no aparecen, un guardado nuevo de preset con la biblioteca real, la tarjeta de conversaciones en la M4 y los detalles de Resultado (scroll, barrido, reconexión).

### Guardado de escenas · 2026-12-08

`be5446d` corrige el cierre de SwiftUI al retirar el editor tras escribir. Reproducido con la build anterior y agente simulado. Con la corrección, Guardar devuelve al catálogo con los estados escritos y Cancelar también devuelve al catálogo. Swift 124 en verde. Build firmada `6f1340790856` instalada en la M1. En el catálogo real se confirmó que el preset anterior se conservó. Queda probar un nuevo guardado con la biblioteca real. [Editor de presets](features/home-lights.md)

### Favoritos, vista del Launchpad e interruptores · 2026-12-08

Inicio muestra una sola sección Luces con insignias de pad y el nombre de la selección MIDI. La réplica 8 × 8 permanece centrada en Luces expandida. «Configurar escenas» gestiona favoritos de nüün, permite fijar una escena de Hue y abre el editor de presets de la suite. Los interruptores se confirman en el mismo pad que los selecciona; rojo en la esquina cancela. Swift 124 en verde, incluidos los favoritos de la app y los dos estados de confirmación. En la M1 se comprobó en ventana la sección única de Inicio, Luces expandida y el catálogo con controles para fijar escenas. Pendiente la confirmación con el Launchpad y los focos reales. [Diseño](features/home-lights.md#control-de-luces-desde-el-launchpad)

### Vista expandida de Luces y color confirmado · 2026-12-08

Luces expandida ocupa el contenido de la ventana. «Poner al día» y su pie salen de esa pantalla y ceden el Launchpad. Rojo vuelve de un foco a Luces y después a Inicio. Los controles visibles muestran porcentaje de brillo, temperatura en kelvin, color y encendido. La franja inferior se identifica como Launchpad. Al confirmar CIE xy la app usa la misma conversión a sRGB que el agente, incluido el rojo de Hue que se veía naranja tras el evento. Pasaron 123 pruebas Swift, incluidos la confirmación de Hue y el mapa expandido. Instalada `d6a9d82471b9`. [Diseño](features/home-lights.md#control-de-luces-desde-el-launchpad)

### Brillo global y escenas en Inicio · 2026-12-08

Los pads `8·3` a `8·6` apagan o ajustan todos los focos alcanzables al 50, 75 o 100 %. `7·8` abre Escenas, con Cálida, Neutra, Fría y presets propios. El selector individual conserva el encendido y el brillo al cambiar color o temperatura. Core `539a48d` incorpora el agente 0.6.3, que conserva el brillo cuando una escena enciende un Hue o Kasa con color. Si sólo conoce el mínimo de reposo, usa 50 %. Swift 121 pruebas, incluidos los controles en las dos marcas y el color sin encendido. Core 82 pruebas, Clippy y ejemplos del contrato en verde. Instalada `1d96b1d9bfca`; falta probar los gestos con luces reales. [Diseño y aceptación](features/home-lights.md#control-de-luces-desde-el-launchpad)

### Selector de 16 colores del Launchpad · 2026-12-08

Al elegir un foco desde Inicio, la selección de luces toma temporalmente las filas 3 a 6. Un foco a color muestra 16 muestras en las dos primeras filas del selector, con los demás ajustes admitidos debajo. Durante la selección se suspenden los comandos de Inicio, incluidos «Poner al día» y los pendientes. Un toque aplica y restaura el mapa de Inicio; rojo vuelve sin aplicar. Instalado en la M1 como `b88fe55a4b59`. Swift 120 en verde, incluida la prueba del agente falso que coteja las 16 muestras, las dos pulsaciones y el retorno de los pendientes. [Diseño y aceptación](features/home-lights.md#control-de-luces-desde-el-launchpad)

Entregas anteriores: [bitácora del 22 nov al 8 dic](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md), [del 9 al 29 nov](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md) y [del 25 oct al 8 nov](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-10-25_2026-11-08.md).
