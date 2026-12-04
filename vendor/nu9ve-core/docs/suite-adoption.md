# Qué se extrae a `nu9ve/core` y cómo lo adopta cada app

Plan vivo desde el 2026-11-16, limpiado el 2026-11-30. Dice qué piezas están hechas, qué sigue y en qué orden, y dónde retoma cada app. No guarda historia: lo hecho en cada app está en su repo y en [adopción por app](adoption.md), lo hecho aquí en el [CHANGELOG](../CHANGELOG.md), y la versión larga de este plan, con la historia de cada fila hasta el 30 nov, en git (`git show bc11c89:docs/suite-adoption.md`). El mapa de apps está en [la suite](suite.md) y la mudanza de nüün, archivo por archivo, en [qué se muda](suite-split.md). Las reglas de siempre: cada pieza entra en un cambio propio aquí, con su prueba y su línea en el CHANGELOG, y la app de origen deja su primera copia fijada en el mismo paso ([AGENTS](../AGENTS.md)).

**Cómo se mantiene:** al integrar el informe de una sesión, su fila en [cada app](#cada-app) se **reemplaza**: estado de hoy, siguiente paso y lo que pide al core. Lo que cerró va a [adopción](adoption.md); una pieza nueva, a [hecho](#hecho). Una fila no crece con fechas.

## Hecho

Quién la usa, al 2026-11-30; el detalle, con commits, en [adopción por app](adoption.md).

| Pieza | Fecha | Quién la usa |
| --- | --- | --- |
| Contratos, datos y documentos de la suite; `sync-core.sh` con `--check`, `--strict`, `--from` y `--repo inner-core` | 2026-11-16 (dos repos, 2026-11-22) | Todas las apps con copia fijada |
| `scripts/check-boundary.sh`: nada en `rust/`, `swift/` o `windows/` nombra una app | 2026-11-16 | Gate de aquí y de nüün |
| [`NuMacShell`](../swift/README.md) (macOS 15, [por qué](../swift/README.md#macos-mínimo-15)), con `PeriodWindowBar` y la época «Con tu color» | 2026-11-16 | Fractos, Kyū, SoundBender, nüün, neuf (ventana principal) y Stalker. `windowMark` (la marca en las barras de época) y `SkinSurface` (la navegación por skin), desde el 2026-11-30: SoundBender |
| [`Nu9veTheme`](../swift/README.md) y los vectores de tema (Swift, C# y TypeScript) | 2026-11-16 | nüün, Kyū, SoundBender, Stalker y nove; curado prueba los vectores en TypeScript |
| [`nu9ve-json-v1`](../contracts/nu9ve-json-v1.md) y `rust/nu9ve-json` | 2026-11-16 | nüün, Clipper y SoundBender |
| [`nu9ve-fs-v1`](../contracts/nu9ve-fs-v1.md) y `rust/nu9ve-fs` | 2026-11-16 | nüün, Clipper y curado |
| [`nu9ve-engine-v1`](../contracts/nu9ve-engine-v1.md) (propuesta), sus ejemplos y [`nu9ve-engine`](../rust/nu9ve-engine/), con `respond` en el mismo proceso | 2026-11-16 (`respond`, 2026-11-26) | Clipper (origen) y nüün; SoundBender por `respond`. nove, en transición ([Ola 1](#ola-1--ahora)) |
| [`Nu9ve.Core` y `Nu9ve.WinUI`](../windows/README.md), con `OneShotWorker`, `EngineEnvelope` y `EngineError` | 2026-11-16 | nüün y nove en Windows |
| [`nu9ve-loudness`](../rust/nu9ve-loudness/) y sus vectores de audio | 2026-11-17 | SoundBender, Clipper y curado |
| [`nu9ve-registry-v1`](../contracts/nu9ve-registry-v1.md) (con las apps instaladas, §10), [`nu9ve-data-v1`](../contracts/nu9ve-data-v1.md), `rust/nu9ve-ipc` y `rust/nu9ve-mcp` con el binario `nu9ve` | 2026-11-19 (§10, 2026-11-28) | nove se registra y sirve el catálogo; nüün publica su instalación; Clipper, Kyū y Stalker encuentran a nüün por el registro. Nadie usa todavía `nu9ve mcp` con un cliente real |
| [`nu9ve-artifact-v1`](../contracts/nu9ve-artifact-v1.md) y `rust/nu9ve-artifact` | 2026-11-19 | nove exporta y Clipper importa |
| [`nu9ve-bench-v1`](../contracts/nu9ve-bench-v1.md), `rust/nu9ve-bench` y `scripts/nu9ve_bench.py` | 2026-11-21 | Clipper, nüün y nove |
| [`Nu9veFormat`](../swift/README.md) y `Nu9ve.Core/Format`, con sus vectores (C1 de [controles comunes](suite-ui.md#7-orden-de-extracción)) | 2026-11-22 | **Nadie todavía**; nació genérica, para los controles de C5 |
| [`nu9ve-midi`](../rust/nu9ve-midi/) (perfiles v1 y v2, luces, lectura en vivo, efectos, CoreMIDI) y `Nu9veMIDI` | 2026-11-22 (Swift, 2026-11-27) | curado (DDJ-SB), el agente y Stalker |
| [`nu9ve-music`](../rust/nu9ve-music/) | 2026-11-22 | curado (origen); falta SoundBender |
| [`Nu9veScore`](../swift/README.md) y [`Nu9veVision`](../swift/README.md) | 2026-11-22 | **Nadie todavía**; los esperan Clipper y video |
| [`nu9ve-device-v1`](../contracts/nu9ve-device-v1.md), [`nu9ve-volume-v1`](../contracts/nu9ve-volume-v1.md), `rust/nu9ve-device` y `rust/nu9ve-volumes` | 2026-11-22 | nüün y nove (volúmenes); la identidad, el agente |
| [`nu9ve-agent-v1`](../contracts/nu9ve-agent-v1.md) (con §3.1, se actualiza solo) y [`nu9ve-exchange-v1`](../contracts/nu9ve-exchange-v1.md): el agente `nu9ve` | 2026-11-22 | nüün lo trae y lo instala (0.5.1 en la M1); Stalker, SoundBender y nüün son clientes. Sin probar en la M4, Windows ni con Syncthing |
| [Prácticas comunes](practices.md), con [firmar y notarizar](practices.md#21-firmar-y-notarizar) (`scripts/nu9ve_sign.py`, con `--team-requirement`) y [apps con controlador](practices.md#7-apps-con-controlador) | 2026-11-22 (firma, 2026-11-27; controlador, 2026-11-30) | Todas; firman con el ayudante (con el requisito por equipo) nüün, SoundBender, neuf, Kyū, curado y el agente |
| [`nu9ve-profile-v1`](../contracts/nu9ve-profile-v1.md), `rust/nu9ve-profiles`, `scripts/nu9ve_profiles.py` y `Nu9veProfiles` | 2026-11-25 (Swift, 2026-11-28) | nove (primer escritor), nüün, SoundBender y neuf (`Nu9veProfiles` desde el 2026-11-30) |
| [`nu9ve-action-v1`](../contracts/nu9ve-action-v1.md), `Nu9veAction` y `Nu9veActionProgress` | 2026-11-26 | Productores: nüün, Clipper (export y cola), nove, curado y Kyū; vista común: nüün, neuf y Kyū |
| `rust/nu9ve-progress`: el núcleo del registro de acción | 2026-11-28 | nüün (2026-11-30); falta nove ([encargo](#el-núcleo-del-registro-de-acción)) |
| [`nu9ve-jobs`](../rust/nu9ve-jobs/) | 2026-11-26 | Clipper (en lugar de `jobkit`) y curado (Demucs) |
| [`nu9ve-py`](../rust/nu9ve-py/) y [`nu9ve-time`](../rust/nu9ve-time/), con vectores de CPython 3.14 | 2026-11-26 | Clipper (`nu9ve-py`, entero desde el 2026-11-30) y nüün (`nu9ve-time`); a Clipper no le aplica `nu9ve-time` |
| [`nu9ve-recording-v1`](../contracts/nu9ve-recording-v1.md), `Nu9veRecording` y `rust/nu9ve-recording` | 2026-11-27 | Stalker produce; Fractos y el agente leen |
| [`nu9ve-controller-map-v1`](../contracts/nu9ve-controller-map-v1.md) y [`nu9ve-surface-v1`](../contracts/nu9ve-surface-v1.md) con efectos (§4.1) y color exacto; `Nu9veSurface` y `Nu9veSurfaceTesting` | 2026-11-27 (efectos, 2026-11-29) | El agente 0.5.1 es el dueño del aparato; clientes: Stalker, SoundBender y nüün (E2) |
| [`nu9ve-commands-v1`](../contracts/nu9ve-commands-v1.md) y `scripts/commands-examples.py --validate` | 2026-11-28 | Stalker y Kyū (`keys.catalog`, 83 comandos con su forma); siguen SoundBender y nove ([encargo](#el-catálogo-de-comandos)) |
| [`nu9ve-lights-v1`](../contracts/nu9ve-lights-v1.md) (borrador), `nu9ve-lights`, `nu9ve-hue`, `nu9ve-kasa`, `lights_v1` en el agente y `Nu9veLights` (L0a a L1) | 2026-11-29 | Stalker (L1); sin puente ni Kasa reales todavía |
| [`nu9ve-icon-v1`](../contracts/nu9ve-icon-v1.md) y `brand/` (con `mark.pdf` vectorial desde el 2026-11-30) | 2026-11-29 | nüün, Stalker, SoundBender, nove, Kyū, neuf y curado (sólo el Bender); falta Fractos |

## Decisiones tomadas para lo que sigue

- **`nu9ve-fs`** (el usuario, el 2026-11-16):
  - La sincronización por omisión es `F_FULLFSYNC` en macOS (`File::sync_all`), porque nüün respalda media y ahí lo que importa es que los datos lleguen al disco.
  - El `fsync(2)` simple, el de Python, existe como variante explícita para los motores que comparan con Python (Clipper y las pruebas doradas de nüün).
  - Un fallo al sincronizar la carpeta **se propaga**, como en Python. Ignorarlo es justo lo que hoy hace diferir la cola de Rust de Clipper de la de Python.

- **`nu9ve-engine-v1`** (el usuario, el 2026-11-16, [§13](../contracts/nu9ve-engine-v1.md#13-decisiones-abiertas)):
  - Un imprevisto del motor es `internal_error`, no `operation_failed`.
  - En la sombra, `1` y `1.0` son respuestas distintas.
  - El registro de la sombra guarda rutas, códigos y tiempos, nunca valores.
  - En Windows, un motor se cancela primero de forma cooperativa (método o archivo, con plazo de gracia) y al final con `TerminateJobObject`. Sin `GenerateConsoleCtrlEvent`.
  - No hay progreso ni eventos dentro del canal. Un flujo de eventos es de `nu9ve-jobs`.
  - nove retira su sobre viejo en la primera versión en que todos sus clientes envían `id`.
  - El crate `nu9ve-engine` nace desde Clipper; nüün lo adopta después de cerrar sus brechas.

- **Encontrar el motor de otra app** (el usuario, el 2026-11-28): por el [registro de motores](../contracts/nu9ve-registry-v1.md), no por el checkout de su código. Lo esperaban Clipper, Kyū, Stalker y nüün (su F5 g). **Escrito el mismo día** en [registro §10](../contracts/nu9ve-registry-v1.md#10-apps-instaladas-versión-menor-del-2026-11-28), con estas decisiones del usuario: un archivo por app instalada (`installed/<app>.json`, que la app escribe al arrancar); antes de lanzar se comprueba que el motor esté dentro del bundle y sea seguro, y la firma cuando la app dice su Team ID (las ad hoc se lanzan y se dice); el motor vivo primero y, si no, el instalado como hijo con una línea de comando fija (`serve [--profile <id>]`); y si no está, `not_installed` o `engine_rejected`, sin rodeos por el `PATH` ni el checkout. [Encargos](#el-motor-de-otra-app-por-el-registro).
- **Extensiones, proyectos y páginas** (el usuario, el 2026-11-28): en [extensiones §8](suite-extensions-next.md#8-decisiones-del-usuario-2026-11-28) y [proyectos y flujos §5](projects-pages-flows-next.md#5-decisiones-del-usuario-2026-11-28). Lo principal: el agente hace solo los cambios reversibles según el modo de autonomía de cada app, y confirma los irreversibles.
- **Lo que dejó abierto la sesión del core del 28 nov** (el usuario, el mismo día), las cuatro como se recomendó:
  - `clipper_profile` de neuf va a su biblioteca, no a `profiles.json` ([adopción](adoption.md#el-campo-propio-de-neuf));
  - la versión menor de MCP v1 §3, para que su diálogo siga el modo de autonomía, se escribe al cerrar [`nu9ve-extension-v1`](../contracts/nu9ve-extension-v1.md#8-lo-que-falta-para-cerrar-el-borrador);
  - `description` dentro del comando espera a la primera app que derive sus herramientas ([comandos §7](../contracts/nu9ve-commands-v1.md#7-decisiones-abiertas));
  - el lanzador de Python con `uv` y yt-dlp (niveles 5 y 6) empieza después de cerrar el borrador de extensiones.
- **Avisos del sistema en curado** (el usuario, el 2026-11-28): sí, al terminar una tarea larga, por [`nu9ve-notifications-v1`](../contracts/nu9ve-notifications-v1.md).
- **Fractos y la señal de grabación** (el usuario, el 2026-11-28): no pide el permiso de sandbox; por ahora no se graba Fractos.
- **Luces** (el usuario, el 2026-11-29): en el core y en el agente, con nombres por capa (protocolo, dominio, dueño) y no `iot`; *looks* de la suite con catálogo por app y favoritos; restaurar al soltar con transición larga; los editan Stalker y nüün. [Propuesta](lights-next.md#2-decisiones-del-usuario-2026-11-29).
- **Stalker** (el usuario, el 2026-11-28): el MIDI crudo se graba en la sesión **sólo si hay un aparato y se usó**, y de forma compacta (sólo los cambios, sin el reloj ni la presión de canal). El micrófono virtual queda para después.

## Lo que sigue, por olas

Sólo lo abierto. Lo que cerró pasó a [hecho](#hecho).

### Ola 1 · ahora

| Pieza | Destino | Qué falta |
| --- | --- | --- |
| Adoptar [`nu9ve-engine-v1`](../contracts/nu9ve-engine-v1.md) ([§12](../contracts/nu9ve-engine-v1.md#12-diferencias-por-app-y-camino-a-v1)) | Cada app, en su repo | Clipper y nüün ya cumplen (nüün desde el 16 nov). **nove:** que sus clientes lean los dos sobres y retirar el viejo, en cuatro pasos; con `EngineEnvelope` y `EngineError` de `Nu9ve.Core` al volver a fijar |

### Ola 2 · con dos usuarios a la vista

| Pieza | Qué falta |
| --- | --- |
| `nu9ve-music` en SoundBender | Que su motor en Rust cambie `TempoAnalysis` y `ChromaAnalysis` por el crate; conviene volver a analizar ([adopción](adoption.md#nu9ve-music)) |
| `rust/nu9ve-progress` | Que nove lo adopte; nüün ya lo usa ([encargo](#el-núcleo-del-registro-de-acción)) |
| `Nu9veScore` y `Nu9veVision` | Que Clipper y video los adopten. Video no fija el core (pregunta P6 de la [GPU](platforms/gpu.md#8-preguntas-para-el-usuario)) |
| Páginas dentro de una app en surface (`pages`, `surface.page.*`, `subpage`; [§4](profiles-pages-actions-next.md#4-páginas-dentro-de-una-app-surface-y-mapas)) | SoundBender (C4) las usa primero |
| C4: piezas comunes del configurador en `swift/` (la cara del aparato, la fila con «Aprender», la insignia de estado) | Cuando SoundBender y nüün tengan su configurador; hoy cada uno el suyo |
| E3: un segundo usuario de los efectos ([orden](surface-effects-next.md#7-orden-y-encargos)) | Stalker, `burst` sobre Record al empezar a grabar |

### Ola 3 · con su condición

| Pieza | Condición |
| --- | --- |
| `data/sound/` y el motor de sonido de Fractos (`FractosSoundV2`) | Cerrar la pregunta de niveles del [contrato de sonido](../contracts/nu9ve-sound-v1.md) con el repo de la web; después, una segunda app de Mac que lo adopte |
| `ShortcutCatalog` y ayuda contextual (SoundBender) | Una segunda app con el [contrato de interacción](../contracts/nu9ve-interaction-v1.md) (Kyū, con su catálogo de teclado) |
| Controles comunes (`Nu9veControls` y los de `Nu9ve.WinUI`), en el orden C2 a C14 de [controles §7](suite-ui.md#7-orden-de-extracción) | Las preguntas de [§9](suite-ui.md#9-preguntas-para-el-usuario) ya están respondidas; falta la app de origen y el segundo usuario de cada pieza |
| GPU: `Nu9veMetal`, kernels WGSL y `motion: declared` ([propuesta](platforms/gpu.md)) | Las preguntas P1 a P6 de la [§8](platforms/gpu.md#8-preguntas-para-el-usuario) |
| Paleta y dither en TypeScript | No por ahora (el usuario, 2026-11-22) |
| `nu9ve-algo` (grafos, rejilla espacial, kNN) | Un segundo usuario además de nove: Atlas en Rust o Kyū |
| `nu9ve-action-events-v1`: las acciones de una app en la sesión de Stalker, para Clipper ([§5](profiles-pages-actions-next.md#5-eventos-de-acción-para-stalker-y-clipper)) | Apagados por omisión y por perfil (decidido); falta escribirlo |
| Catálogo de efectos (Metal, con imágenes de referencia) y `nu9ve-scene-v1` | Que Clipper y Stalker lean la escena igual |
| Luces L2 en adelante (Kasa con escritura, DTLS, DMX; [orden](lights-next.md#6-orden-y-encargos)) | Cerrar a mano L1; después nüün (editar *looks*) y curado. DTLS y DMX esperan [preguntas](lights-next.md#8-preguntas-abiertas) |
| `nu9ve-project-v1`, `schedule_upcoming` y `Nu9veNodeCanvas` ([proyectos y flujos](projects-pages-flows-next.md)) | Rumbo aprobado (2026-11-29): el contrato empieza aquí con nove y Clipper; lo demás nace en nove y sube con su segunda app |
| `nu9ve-extension-v1` y el catálogo de acciones como datos ([extensiones §7](suite-extensions-next.md#7-orden-propuesto)) | El catálogo de comandos en SoundBender y nove primero |

<a id="qué-falta-ver-a-mano"></a>
### Qué falta ver a mano

Está en código y probado con pruebas, pero nadie lo ha visto funcionar en la máquina real. Cada línea la cierra la sesión que se nombra, con su informe.

| Qué | Dónde | Quién |
| --- | --- | --- |
| Efectos del controlador ([§9](surface-effects-next.md#9-lo-que-falta-ver-a-mano-con-el-launchpad-pro)), `sweep` y el cuadro apagado al salir (agente 0.5.1) | M1, Launchpad Pro | nüün (E2, con Stalker grabando a la vez) |
| Luces L1: aceptar «Red local» con el agente firmado, emparejar el puente Hue, Kasa reales, un pad que cambie el cuarto en menos de 200 ms | M1 | Stalker |
| Stalker: pestaña Luces, `midi.ndjson` con el Launchpad, el ícono original, el respaldo con la Komplete Audio 6 | M1 | Stalker |
| El DDJ-SB (faders, EQ, jogs, pads, reconectar) y auto gain | M1 | curado |
| La build 40 de nove, recorrida, con el ícono | Mac | nove |
| La v0.32 de SoundBender (escena, perfiles, skins) y que dos builds seguidas no pidan otra vez los permisos | Mac | SoundBender |
| Kyū: la build firmada, el teclado nuevo (⌘/, ⌃1–9, capa ⇧), el progreso al importar y exportar, y RAW reales | Mac | Kyū |
| neuf: cambio de perfil entre dos bibliotecas, recarga en vivo, Appearance → Icon | Mac | neuf |
| El ícono de la suite en el Dock y el cambio de ícono, en cada app que lo adoptó; que la firma por equipo no vuelva a pedir permisos en la siguiente build (Kyū, curado, SoundBender) | Mac | Cada app |
| La marca en las barras de época con `mark.pdf` | Mac | SoundBender |
| El agente en la M4, la carpeta de intercambio con Syncthing y `nu9ve mcp` con un cliente real | M1 y M4 | Core |
| Windows: nove 27 → 40 en el PC, el paso 4 de la fase A de nüün, el C# de `Nu9ve.Core/Format` | PC | nove, nüün |

<a id="3-cómo-empieza-cada-app"></a>
## Cada app

Cada app sigue lo suyo en **sesiones de su propio repo**; la del core hace lo común ([cómo se trabaja](../README.md#cómo-se-trabaja)). Antes del siguiente paso, cada sesión revisa su fila en [CI sólo a mano](#ci-sólo-a-mano).

<a id="ci-sólo-a-mano"></a>
### CI sólo a mano

Decisión del usuario, 2026-11-16 ([AGENTS](../AGENTS.md#sesiones-que-trabajan-en-la-suite)): los workflows de GitHub no corren en cada push, porque los runners de macOS y Windows agotaban la cuota. Un repo nuevo con workflows lo hace así, en un commit propio:

1. En cada archivo de `.github/workflows/`, el bloque `on:` queda sólo en `workflow_dispatch`, con esta línea encima: `# Sólo a mano (Actions › Run workflow): un push no gasta minutos de GitHub. Decisión del usuario, 2026-11-16.`
   ```yaml
   on:
     workflow_dispatch:
   ```
2. Los gates locales (`validate.sh`, `sync-core.sh --check`, pruebas) no cambian: se corren antes de cada commit.
3. Si la documentación del repo dice que el CI corre en cada push, se corrige en el mismo commit.

Hecho en core (`f8c815f`), nüün (`c9bbce6`), nove (`896bc5d`), Clipper (`41438135`), curado (`6d641e2`) y SoundBender (`56838bb`). Kyū, Fractos, neuf y Stalker no tienen workflows. Ninguna sesión ha visto el CI en verde. El corte fuera de los repos (*Settings › Actions* o un tope de gasto en 0 USD) lo hace el usuario.

### Dónde retoma cada app

Releído en cada repo el 2026-11-30 por la tarde, con el core en `69c4b8d`. «Detrás» es cuántos commits del core hay desde el fijado. «Pide al core» es lo que la sesión del core tiene que hacer o decidir con el usuario.

| App | Core fijado | Estado | Siguiente paso en su repo | Pide al core o al usuario | Dónde retoma |
| --- | --- | --- | --- | --- | --- |
| **nüün** (`n-creator-utils`) | `ec342ac` (3 dic), al día | Build `2d59ec5ffd5d` en la M1 y `38128a3a4d8c` en la M4, con el agente 0.5.2. Recorrido único de flujos (`FlowRun`, fases 0 a 4b) en código; cierre por proyecto y retiro editorial opcional de Clipper en `master`, sin instalar. La Ola 1 de `nu9ve-engine-v1` está hecha desde el 16 nov (los 20 casos de motor en verde) y el pedido de Stalker desde el 29 nov (`captures` y `retitle_operations` por `serve`, `retitle_capture` en `SUITE_WRITES`); N1 de Kyū verificado en local el 30 nov | Probar en ventana el recorrido y E2 con el Launchpad, con Stalker grabando; el plan de copia de resultados de Atlas entre SUBSSD y ESSD ([propuesta](atlas-work-copies-next.md)). En Windows: `OneShotWorker`, F0 y el paso 4 de la fase A | **Usuario:** L2-nüün (editar *looks* de luces). **Core:** pasar a contrato el corte verificado de Atlas | [STATUS](../../../nu9ve/n-creator-utils/docs/STATUS.md) y su PLAN |
| **Stalker** | `bc11c89` (`646f2e8`), 4 detrás | Build 18: luces L1, color exacto del *look*, MIDI crudo compacto, salida limpia del controlador con `SurfaceClient.leave`, todo a nüün por `serve` | El cierre a mano de las luces y de lo que lista [qué falta ver a mano](#qué-falta-ver-a-mano); después L2 (Kasa con escritura, «EN EL AIRE» al grabar) y E3 | **Usuario:** si los *looks* favoritos van solos a una fila de pads; dónde está el módulo de DMX; el orden de KLAP; si se reabre el micrófono virtual | [Stalker en la suite](../../stalker/docs/2026-11-18-suite-y-prioridades.md) |
| **Clipper** | `69c4b8d` (`f1c15bd3`), al día | Migración a Rust y prioridades 1 a 8 cerradas: Python ya no compone ni escribe proyectos (la CLI y el TUI mandan intenciones al motor); dorado entero en verde en modo estricto. `nu9ve-py` entero (`pynum.rs` sobre `Num`, 8e) y `progress_id` en la cola (`queue.<id>`, `b534eb25`). Todo subido; la limpieza tras la 8 (docs, `checks.yml`, el manifiesto validado en `save::commit_record`), sin commit al 30 nov | Funciones creativas en Rust, primero la UX del TUI (U3, U6, U8); en la suite, `Nu9veScore`, `Nu9veVision` y `nu9ve-profile-v1`, sin empezar | **Core:** si el tiempo de medios de TouchDesigner es una pieza común (`f5f4c554`). **Usuario:** con qué capacidad anuncia nüün sus lecturas (`media_reads_v1` u otra); si `step` lleva el «Step 4/8»; `censorship` y `direct` en `project_settings_save`; el `kind` del reporte del master por tipo explícito (cambia el contrato del job de ensamble) | [Plan de cierre](../../clipper/docs/2026-11-21-rust-migration-closure.md) y su main-plan |
| **SoundBender** (`soundshop`) | `69c4b8d` (`58dae47`), al día | Todo subido. Ícono de la suite (por perfil), salida limpia del controlador, la marca en todas las barras con `mark.pdf` y la navegación con `SkinSurface` | Pruebas a mano de la v0.32 y publicarla; catálogo de comandos con `level` ([encargo](#el-catálogo-de-comandos)); continuas, pads y páginas en el controlador; la sombra con `render_track` (paso 2c); `nu9ve-music`; `WindowChromeBridge` y `AboutView` del core en lugar de sus copias; `SOUNDSHOP_QA_*` → `SOUNDBENDER_QA_*`; el consumidor de `quiet` de sonido §6; medidas de cada skin | **Core:** que `make-icons.py` diga con un mensaje claro si faltan Pillow o fontTools | [Ventana y skins de la suite](../../soundshop/docs/plans/suite-shell.md) y su roadmap |
| **kyu** | `bc11c89` (`90e11cd`), 4 detrás | Todo subido. Ícono (LightBender y el sello kyū), firma por equipo, catálogo de teclado en el motor (83 comandos con la forma de `nu9ve-commands-v1`), progreso común al importar y exportar, «Con tu color» por omisión | Abrir la build firmada y probar a mano lo de hoy; del teclado, badges con capas, «Teclas en pantalla», línea de ayuda y recorte por teclado; cancelar una exportación; aceptación con RAW reales y medidas | — | [STATUS](../../kyu/docs/STATUS.md#pendiente-en-orden) |
| **Fractos** (`ios-fractos`) | `de89b01` (`1d898c0`), 63 detrás | **3 commits sin subir**; el commit de `nu9ve.xyz` que fija (`37f51278b`) no está en su `origin/develop`. Sin cambios desde el 27 nov | Volver a fijar; `ThemedWindowBar` → `PeriodWindowBar` y borrar su copia de Macintosh y Windows 9x; `.gitattributes` con `vendor/nu9ve-core/** -text`; P0 con una cuenta real y P1 a P3 | **Usuario:** subir sus 3 commits y el de `nu9ve.xyz`; su camino a Windows | [MONOREPO](../../../nu9ve/ios-fractos/docs/MONOREPO.md) y [SUITE-DESKTOP](../../../nu9ve/ios-fractos/docs/SUITE-DESKTOP.md) |
| **neuf** | `bc11c89` (`846464e`), 4 detrás; Clipper en `ebd27293` | Todo subido. `Nu9veProfiles` adoptado, con `clipper_profile` en su biblioteca; ícono de la suite (FilmBender) e instalada el 30 nov | Probar en la GUI el cambio de perfil entre dos bibliotecas, la recarga en vivo y el ícono; `NuMacShell` en las ventanas secundarias (con `keepsWindowToolbar`); fijar Clipper en su HEAD y dejar el adaptador de `clipper-job-events/1`, que la cola ya no necesita | **Usuario:** si el bundle sin Python pasa a ser el de por omisión | [PLAN](../../neuf/docs/PLAN.md#siguiente-entrega-neuf-nativo-sin-python) |
| **nove** | `bc11c89` (`b23ff33`), 4 detrás | Todo subido. Build 40 instalada con el ícono (DataBender), sin abrir. Su informe: [`docs/suite-report-core-icon-2026-11-30.md`](../../nove/docs/suite-report-core-icon-2026-11-30.md) | Abrir y recorrer la build 40; la postura por proyecto y `workflow_runs` (migración 41); T3, T5 y T6; del core, `EngineEnvelope`, `nu9ve_sign.py`, `nu9ve-progress` y el catálogo de comandos; la Ola 1. En el PC: compilar y ensayar 27 → 40 | **Core** (propuestas): la semántica de `engine_busy` y de las peticiones vencidas en `nu9ve-engine-v1` y el crate; un hueco de acciones de la app en `PeriodWindowBar`. **Usuario:** la postura por proyecto (`UserDefaults` o espacios de trabajo del motor) | [STATUS](../../nove/docs/STATUS.md) y [Seguir en Windows](../../nove/docs/windows-next.md) |
| **curado** | `bc11c89` (`ff8d930`), 4 detrás | Todo subido. Firma por equipo (ADR-041) e ícono BeatBender en el paquete (ADR-040) | Aceptar la cámara una vez y comprobar que la siguiente build no la vuelve a pedir; el DDJ-SB a mano y auto gain; después escala del jog, LEDs y soft takeover; Apariencia → Ícono con el original; separar una pista con la ventana atrás; `real_cancel`; avisos del sistema al terminar una tarea larga (con un plugin de Tauri); los roles en sus tokens CSS | — | [STATUS](../../curado/docs/STATUS.md) y [Suite](../../curado/docs/SUITE.md) |
| **jiu** | `00e20fc` (4 dic), al día | J0: documentos, motor `jiu-core` (técnicas, productos en mm y px, preflight, `engine::call`) sobre `rust/nu9ve-brand` (ADN con capas y colaboraciones) y `scripts/validate.sh` en verde. Commits locales; sin remoto. Decisiones del usuario del 4 dic en [diseño y manufactura §7](design-next.md#7-decisiones-del-usuario-2026-12-04-y-lo-que-queda) | J1: árbol de nodos, texto a trazos, render propio, export SVG/PNG, paquete `.jiu` y biblioteca de marcas en disco ([ROADMAP](../../jiu/docs/ROADMAP.md)) | **Usuario:** crear `nu9ve/jiu`; Q16–Q18 de su [QUESTIONS](../../jiu/docs/QUESTIONS.md). **Core:** dibujar el ícono de jiu en `brand/`; D4 y D10 (GPU y escena 3D) | [STATUS](../../jiu/docs/STATUS.md) y [ROADMAP](../../jiu/docs/ROADMAP.md) |
| Atlas, video | Sin copia | Atlas: sólo lo urgente y laboratorio; sus flujos pasan a nove (el usuario, 2026-11-22) | — | Si video entra a la suite (P6 de la [GPU](platforms/gpu.md#8-preguntas-para-el-usuario)) | Sus repos |

Lo que aporta cada app a la suite está en el [inventario](#inventario-por-app) y en [la suite](suite.md#lo-que-ya-se-repite-y-podría-compartirse). El primer paso de una app sin copia no mueve código: declarar en `vendor/nu9ve-core.paths` lo que ya sigue, fijarlo, poner `--check` en su gate y apuntar sus enlaces a la copia.

## Encargos

Los que siguen abiertos van completos; los cerrados quedan en una línea, con su ancla, porque las apps los enlazan.

### El núcleo del registro de acción

Encargos del 2026-11-28 para las dos apps que escriben registros en Rust ([`nu9ve-progress`](../rust/README.md), [acciones §6](actions-next.md#6-los-dos-productores-comparados-2026-11-27)). Cada una fija `rust/nu9ve-progress` en un commit propio y cambia lo suyo en otro. ~~nüün~~ hecho el 2026-11-30 (`8dd83cc`, `de6d1bb`); **abierto en nove.**

1. **nüün** (`nuun-media/src/action.rs`): implementa `Store` sobre su catálogo (`action-progress:<id>`), con `touch` como su `UPDATE` condicional; cambia sus reglas por `open`, `apply` y `finish`, y su `Meter` llena un `Measure`. Se quedan en nüün `within`, el alias `closure-progress`, `common_stage` y sus textos. **Cambia su regla** (decisión del usuario): un registro `running` sin latido por más de 60 s ya no se reemplaza en silencio, se cierra con `close_abandoned` y queda como `failed`. Arregla de paso sus tres desvíos: `finish` ya mueve `progressed_at`, `open` no escribe `files_total: 0` si no lo sabe y `Throttle::force` al terminar un archivo.
2. **nove** (`core/src/actions.rs`): `Store` sobre su archivo con `nu9ve-fs`; `recover` usa `close_abandoned(…, Some(false), …)` para cada `running` que encuentra al arrancar; su `summary` de fallo deja de ser el de Atlas para toda acción (lo da quien lanza, o ninguno).

Clipper (`ProgressPlan`) y curado (TypeScript) no lo necesitan hoy.

### El catálogo de comandos

Encargos del 2026-11-28 ([`nu9ve-commands-v1`](../contracts/nu9ve-commands-v1.md), la base de las [extensiones §7.1](suite-extensions-next.md#7-orden-propuesto)). Cada sesión lo hace en su repo, con un commit propio. ~~Stalker~~ hecho (`3b2b83b`: ids con punto, `title`, `group` y `level`).

1. **SoundBender** (ya tiene los ids): `ShortcutCatalog` suma `level` a cada comando (`edit` para lo que deshace, `show` para cambiar de vista) y, cuando su motor lo corra, `run` y `mcp`. Su `ActionCatalogTests` comprueba también que el catálogo pasa `scripts/commands-examples.py --validate`. El `catalog` de surface sale del mismo catálogo con la proyección de la §4.
2. **nove:** un catálogo con ids para los métodos que ya ofrece como acción (`recipe_run_async`, `workflow_run`…), servido con `commands` y `commands_v1`; su `mcp_tools` se deriva de él (sin cambiar los nombres de herramientas que ya publica) y el nodo `{"op": "command"}` en sus flujos.
3. **nüün, Clipper, Kyū, curado:** al hacer su catálogo de interacción §1, que cada entrada lleve ya la forma de la §1.

### Cerrados

<a id="c3d-stalker-como-primer-cliente-de-surface"></a>
- **C3d, Stalker como primer cliente de surface:** hecho el 2026-11-27 (`a8403bc`). Para la próxima app con controlador, la guía es [prácticas §7](practices.md#7-apps-con-controlador) y el contrato [surface](../contracts/nu9ve-surface-v1.md).
<a id="nüün-los-controladores-de-la-suite-y-sus-conflictos"></a>
- **nüün, los controladores de la suite y sus conflictos:** hecho el 2026-11-29 (`adba620`): vista «Controladores» de sólo lectura con `SurfaceMaps`, por eventos.
<a id="el-motor-de-otra-app-por-el-registro"></a>
- **El motor de otra app por el registro** ([registro §10](../contracts/nu9ve-registry-v1.md#10-apps-instaladas-versión-menor-del-2026-11-28)): hecho en las cuatro. nüün publica su instalación y acepta `serve` (`6430bad`); Clipper (`ebd27293`), Kyū (`bbe1457`) y Stalker (build 15) lo encuentran con el registro. Queda el pedido de Stalker a nüün de la [fila de nüün](#dónde-retoma-cada-app).
<a id="el-agente-se-actualiza-solo"></a>
- **El agente se actualiza solo** ([agente §3.1](../contracts/nu9ve-agent-v1.md#31-actualizar-solo-versión-menor-del-2026-11-29)): hecho por nüün el 2026-11-29 (`a73570a`), y firmado con el requisito por equipo (`426bb40`): el 0.4.1 arrancó sin pedir el llavero.

<a id="sesiones-de-unificación"></a>
## Sesiones de unificación

Propuestas el 2026-11-22 y **todas hechas** ese día; están en [hecho](#hecho) y en el CHANGELOG: U1 `sync-core.sh` para dos repos, U2 `nu9ve-volumes`, U3 «Con tu color» (falta correr el C# en Windows), U4 `Nu9veVision`, U5 `Nu9veScore`, U6 `nu9ve-music`, U7 el agente (falta la M4, Windows y Syncthing; el canal propio entre agentes queda para después) y U8 la guía de prácticas.

**En las apps, a la par** (el usuario, 2026-11-22): la prioridad es **nove como base de los flujos de Atlas** (misiones, tandas, baches, tramos, tráfico), para que nove haga eso nativo y en red con nüün. Atlas sólo hace lo urgente y queda como laboratorio.

## Inventario por app

Lo que cada app repite de la suite o de otra app. Los paralelos no implican la misma API ni una extracción aprobada. El código sigue en su repo hasta que su pieza entre en una ola.

<a id="inventario-de-solapamientos-en-nüün"></a>
### nüün

Revisado el 2026-11-16. Los tamaños son líneas del archivo de nüün, salvo los intervalos indicados. Los paralelos no implican la misma API ni una extracción aprobada.

| Pieza | Archivo en nüün y tamaño | Quién más la tiene |
| --- | --- | --- |
| Roles, contraste, presets y preferencias | `NuunCore/ThemeColor.swift` pasó a `swift/Sources/Nu9veTheme`; `Nuun/Appearance.swift` conserva el estado y las vistas. El port de C# pasó a `windows/Nu9ve.Core`; nüün declara su identidad en `Nuun.Core/Theme/NuunTheme.cs`. | Kyū comparte el cálculo de los roles y conserva sus superficies y colores de dominio. SoundBender: `Sources/SoundShop/Appearance.swift`; curado: `src/lib/theme.ts`. |
| Ventana, agarres de borde y controles de skin | `native/Nuun/Sources/Nuun/ShellWindow.swift` (243), `native/Nuun/Sources/Nuun/SkinChrome.swift` (411) | core: `swift/Sources/NuMacShell/{ShellWindow,WindowChrome}.swift`, ya consumidos por Fractos; kyu conserva `apps/macos/Sources/Kyu/SkinChrome.swift`. La ventana se migra después de la semana de uso diario. |
| Acerca de e identidad de build | `native/Nuun/Sources/Nuun/AboutView.swift` (50), `native/Nuun/Sources/NuunCore/AppIdentity.swift` (74) | core: `swift/Sources/NuMacShell/{AboutView,AppIdentity}.swift`, usados por Fractos; SoundBender tiene su propio `Sources/SoundShop/AboutWindow.swift`. |
| Catálogo de atajos | `windows/Nu9ve.Core/Shell/Shortcuts.cs` (54, ya en el core) y `native/windows/Nuun.Core/Shell/ShortcutCatalog.cs` (36) | SoundBender: `Sources/SoundShop/AppCommands.swift` y `ShortcutsPanel.swift`. Se puede comparar la validación de acciones; cada catálogo conserva los atajos de su app. |
| JSON canónico, digest e id aleatorio | `media/common.py:52–61` (10) | core: `rust/nu9ve-json`; Clipper conserva su serialización Python en `core/src/rpc_jobs/pyval.rs`. La copia Python de nüün sigue como oráculo; el motor Rust ya usa el crate fijado. |
| Escritura atómica y sincronización de archivos | `engine/crates/nuun-media/src/tree.rs:251–286` (36), `engine/crates/nu9ve-volumes/src/fs.rs` (626; incluye otras operaciones) | Clipper: `core/src/rpc_writes/fsio.rs`. Las primitivas comunes viven en `nu9ve-fs`. El motor conserva las comprobaciones de rutas y usa `Full`. |
| Supervisión de subprocesos | `engine/crates/nuun-media/src/integrations.rs:390–480` (91), `native/Nuun/Sources/NuunCore/Protocol.swift` (378; incluye el protocolo) | Clipper: `core/src/rpc_jobs/supervise.rs` y submódulos. Se repiten el manejo de tuberías, salida y terminación; el lector persistente y los trabajos de Clipper tienen ciclos de vida distintos. |
| Separación de stems | `manager/file.py:885–889` (5, `split_file`) | curado: `src-tauri/native/separate.py`; SoundBender: `Sources/SoundShop/Resources/separate.py`. Lo común es lanzar Demucs y manejar su resultado; nüün no implementa el DSP. |

<a id="4-clipper-qué-de-su-rust-sirve-a-la-suite"></a><a id="inventario-de-solapamientos-en-clipper"></a>
### Clipper

Leído el 2026-11-16 en `clipper` (`main`, `0dd5d81`). `clipper-core` es un solo crate de unas 39 000 líneas, `edition = "2024"`, `rust-version = "1.89"`, cuya única dependencia es `serde_json` (con `arbitrary_precision` y `preserve_order`). Igual que nüün, porta a Rust un motor de Python método por método, con la respuesta byte a byte como criterio y `not_ported` para lo que falta. Ese camino común es la razón de casi todo el solapamiento.

| Pieza de Clipper | Qué hace | Ya existe en la suite | Qué haría falta |
| --- | --- | --- | --- |
| Sobre de `main.rs` (`{id, ok, data}` / `{id, ok: false, error: {code, message}}`) | Respuestas del protocolo `clipper-engine/1` | Es el mismo sobre de [`nu9ve-json-v1` §9](../contracts/nu9ve-json-v1.md) (`ok_envelope`, `error_envelope`) | **Hecho el 2026-11-16** (`6312f727`), sin cambios en el protocolo |
| `py::sha256_hex` (SHA-256 escrito a mano), `fsio::random_bytes`, `fsio::uuid4` | Digest de esquemas y reglas, ids | `nu9ve-json`: `digest`, `hex`, `random_bytes`, `uid` (sobre `sha2`) | **Hecho el 2026-11-16** (`6312f727`): `sha256_hex` y `uuid4` salen del crate; la copia a mano se borró |
| `py::float_repr`, `pyval::dumps` (los formatos de `json.dumps`, con indentación incluida), `round_to`, `casefold`, `strip`; `paths.rs` (`pathlib` de POSIX) | Reproducir CPython para que las respuestas coincidan con Python | `nu9ve-json::python_float_repr` y el JSON canónico; `nu9ve-time` en nüün para `datetime` | **Candidato nuevo, `nu9ve-py`**: «semántica de Python» para los dos motores que portan desde Python. El JSON canónico se queda en `nu9ve-json`. Lo de `json.dumps(indent=2)`, `round`, cadenas y `pathlib` va al crate nuevo, con vectores generados por CPython como `data/json-vectors-v1.json` |
| `rpc_writes/fsio.rs` (`atomic_write` con `mkstemp`, fsync y rename, más fsync del directorio; `locked_path` con `flock`) y otra `atomic_write` en `rpc_jobs/store.rs` | Escribir y bloquear igual que `storage.py` | `nu9ve-volumes/src/fs.rs` en nüün: `full_sync`, `sync_dir`, `create_new`, leer sin caché | **Candidato nuevo, `nu9ve-fs`**: separar de `nu9ve-volumes` la parte de archivos (lo que no es identidad de disco) y sumar escritura atómica y bloqueo. Clipper sería el segundo usuario y curado el tercero. Ojo: Clipper usa `fsync(2)` simple a propósito, para igualar a Python, mientras `File::sync_all` en macOS hace `F_FULLFSYNC`. Hay que decidirlo en el contrato |
| `rpc_jobs/supervise.rs` (≈2 500 líneas con `publication` y `sequence`) | Supervisa un proceso: grupo propio, eventos NDJSON, cancelar por señal, archivo o cola, timeout y bloqueo con SIGTERM y luego SIGKILL, y publicación atómica de lo que produjo | Nada todavía. Lo mismo, en otra forma, en los stems de curado (Demucs aislado), en `separate.py` de SoundBender y en las transferencias de nüün | **Candidato de la ola 3, `nu9ve-jobs`**: el supervisor genérico sin el manifiesto `clipper-job/1`. Entra cuando un segundo motor de Rust (curado o nüün) lo necesite. Antes hay que separar en Clipper lo genérico de lo que conoce su cola |
| `rpc_jobs/progress.rs` (progreso de FFmpeg `-progress`, archivo `fracción\tetiqueta`, ETA) | Progreso de los workers | — | Se queda en Clipper por ahora. Es candidato a acompañar a `nu9ve-jobs` si nüün o curado leen el progreso de FFmpeg |
| `ClipperScore` (DSP en Swift, según `docs/2026-11-12-native-core-migration.md`) | Análisis de audio | Las capas de audio en propuesta (`nu9ve-loudness`, `nu9ve-dsp`) | Si Clipper lo porta a Rust, que use o alimente `nu9ve-loudness` y no un tercer limitador o LUFS |
| Timeline, cortes, subtítulos, framing, multicam, overlays, miniaturas, `program_clock`, cola de exportación | El dominio editorial | — | Se queda en Clipper |

**Para Clipper, después de `nu9ve-json`:** `nu9ve-fs` primero, porque ya tiene dos `atomic_write` que no se comportan igual. `nu9ve-py` se diseña con nüün. Su sobre ya es el de `nu9ve-json`, así que `nu9ve-engine-v1` describe lo que Clipper ya habla.

Revisado el 2026-11-16 sobre `4d3ad12`. Los tamaños son líneas del archivo de Clipper, salvo los intervalos indicados. Los paralelos no implican la misma API ni una extracción aprobada.

| Pieza | Archivo en Clipper y tamaño | Quién más la tiene |
| --- | --- | --- |
| Ventana, menús y Acerca de | `apps/ClipperStudio/ClipperStudio/ClipperStudioApp.swift` (38): `WindowGroup`, `Settings` y un `CommandMenu`, con el Acerca de del sistema | core: `swift/Sources/NuMacShell`, ya en Fractos; nüün `ShellWindow.swift` y `AboutView.swift`; SoundBender `AboutWindow.swift`. ClipperStudio no tiene cromo propio que borrar: adoptar `NuMacShell` es sumar, no reemplazar |
| Atajos y ayuda contextual | TUI: `src/clipper_tui/command_help.py` (500; paleta, hoja `?` y teclas fuera de los bindings) y `SHORTCUT_SPECS` en `app.py`; Mac: tres `keyboardShortcut` en `ClipperStudioApp.swift` | SoundBender `ShortcutsPanel.swift` y `AppCommands.swift`; curado `src/lib/keyboard.ts`; nüün `Shortcuts.cs`. El de Clipper es un catálogo único para paleta, ayuda y pruebas, como pide el [contrato de interacción](../contracts/nu9ve-interaction-v1.md), pero en Textual |
| Tema | TUI: `CSS_TEMPLATE` en `src/clipper_tui/app.py`; `theme_kits.py`, `theme_components.py`, `motion_theme.py` y `ThumbnailArtDirection.swift` (1 984) son estilos del video, no de la interfaz | Ningún paralelo directo: los kits de tema de Clipper son del dominio editorial. `Nu9veTheme` sólo tocaría a ClipperStudio si adopta skins |
| JSON canónico y digest | Rust: `core/src/rpc_jobs/pyval.rs` y `core/src/py.rs` (formatos de `json.dumps`); Python: 41 llamadas `sha256`/`sha1(json.dumps(...))` en 33 módulos de `src/clipper_tui/` con separadores, `ensure_ascii` y `default=str` distintos; sólo 7 usan la forma compacta con `ensure_ascii=False` | core: `rust/nu9ve-json` (Clipper ya toma de ahí el sobre, `sha256_hex` y `uuid4`); nüün `media/common.py:52–61`. Esos digests son claves de caché y firmas internas: cambiar su forma invalida cachés, así que no conviene unificarlos sin un motivo |
| Escritura atómica y bloqueo | Python: `src/clipper_tui/storage.py:63–123` (61, `locked_path`, `atomic_write_text`, `atomic_write_json`), `media_access.py` (75) y otros `fcntl.flock`/`os.replace` sueltos (`export_queue.py`, `engine_jobs_queue.py`, `creative_profiles.py`, `media_handoff.py`, `overlay_scenes.py`, `motion_render.py`); Rust: [la tabla de arriba](#nu9ve-fs-en-clipper-qué-es-genérico-en-fsiors-y-storers) | nüün `nu9ve-volumes/src/fs.rs` (626) y `nuun-media/src/tree.rs:251–286`; curado `rekordbox_xml.rs` (`write_atomic`, 11); SoundBender `ProjectStorage.swift` (`.atomic`) |
| Supervisión de procesos | Rust: `core/src/rpc_jobs/supervise.rs` (1 258), `supervise/publication.rs` (724), `supervise/sequence.rs` (525), `rpc_jobs/progress.rs` (472); Python: `src/clipper_tui/processes.py` (185; grupo propio, `killpg`, SIGTERM y luego SIGKILL, apagado de la app) | curado `src-tauri/src/stems.rs` (1 284) y `tracking.rs` (439); nüün `nuun-media/src/integrations.rs:390–480`; SoundBender `separate.py`. Candidato `nu9ve-jobs` de la ola 3 |
| Audio: loudness y limitador | `src/clipper_tui/master_audio.py` (400): −14 LUFS y −1 dBTP con FFmpeg (mide con `ebur128`, limita con `alimiter`), con caché de medidas; `audio_features.py` decodifica con FFmpeg; `core/src/rpc_score.rs` (705) | curado `audio-engine/src/loudness.rs` (92) y `limiter.rs` (266); SoundBender `MasterLimiter.swift`. Para `nu9ve-loudness`, Clipper es consumidor de las medidas, no implementación: mide con FFmpeg |
| Audio: síntesis | `native/clipper-macos-render/Sources/ClipperScore/` (2 491 en siete archivos: DSP, batería, efectos, voces, motor), `AudioCrossfade.swift`, `GeneratedIntroAudio.swift` | Fractos `FractosSoundV2` (sonido de interfaz, otro propósito); SoundBender `SoundCore`. La decisión de pasar el compositor a Rust está tomada en Clipper; cuando ocurra, comparar con `nu9ve-dsp` antes de escribir un tercer DSP |

<a id="nu9ve-fs-en-clipper-qué-es-genérico-en-fsiors-y-storers"></a>
#### `nu9ve-fs` en Clipper: qué es genérico en `fsio.rs` y `store.rs`

Leído el 2026-11-16 en `clipper` (`main`, `4d3ad12`). Inventario previo a la extracción. Los tamaños son líneas de la función o del intervalo, en `core/src/`. La [adopción](adoption.md#nu9ve-fs-v1) recoge las llamadas que ya migraron.

| Función | Dónde y tamaño | Genérica o de Clipper | Qué la ata a Clipper o a Python |
| --- | --- | --- | --- |
| `fsync_file` | `rpc_writes/fsio.rs:16–32` (17) | Genérica | `fsync(2)` simple por `extern "C"`, reintentando EINTR como CPython. Sirve también para directorios. Es la alternativa a `full_sync` (`F_FULLFSYNC`) de `nu9ve-volumes/fs.rs`: el contrato debe ofrecer las dos y decir cuál usa cada app |
| `atomic_write` | `rpc_writes/fsio.rs:138–189` (52) | Genérica | Temporal hermano `.<nombre>.XXXXXXXX.tmp` con el alfabeto de `tempfile`, modo 0600, `create_new`, hasta 100 intentos; fsync, rename y fsync del directorio, ignorando sólo un directorio que no abre. Los ocho caracteres salen de `nu9ve_json::random_bytes`. Igual a `storage.atomic_write_text` de Python |
| `lock_exclusive` y `Held` | `rpc_writes/fsio.rs:34–79` (46) | Genérica | `.<nombre>.lock` al lado, abierto como `"a+"` de Python, `flock` exclusivo con sondeo cada 10 ms hasta un plazo. El plazo y el nombre del candado serían parámetros |
| `media_shared` | `rpc_writes/fsio.rs:81–126` (46) | Mitad y mitad | El `flock` compartido es genérico. El token del dueño en JSON, las variables de entorno y el `NotPorted` son el protocolo de `media_access.py` de Clipper |
| `random_bytes`, `uuid4` | `rpc_writes/fsio.rs:128–137` (10) | Ya en la suite | Envoltorios de `nu9ve-json` |
| `atomic_write` y `temporary_token` | `rpc_jobs/store.rs:262–326` (65) | Genérica, segunda copia | **No hace lo mismo que la de `fsio.rs`**: usa `File::sync_all` (`F_FULLFSYNC` en macOS), saca el nombre de un xorshift sobre el reloj, el pid y un contador, ignora un fsync del directorio que falla y acepta un nombre sin carpeta (`.`). Python sí propaga ese fallo. La usan también `supervise.rs:627` y `supervise/sequence.rs:305`. Al adoptar `nu9ve-fs`, las dos se vuelven una |
| `lock_path` y `Guard` | `rpc_jobs/store.rs:82–118` (37) | Genérica, segunda copia | El mismo bucle que `lock_exclusive`. El plazo sale de constantes de Clipper (`queue.lock_wait_seconds`, su máximo y su variable de entorno) y los errores son `queue_busy` y `queue_unavailable` |
| `probe_runner`, `runner_held`, `is_running` | `rpc_jobs/store.rs:120–165` (46) | Genérica en la forma | «¿Alguien tiene este `flock`?», con y sin crear el archivo. El nombre `runner.lock` y el `Runner::Absent` son de la cola. `queue.rs:55–66` repite `is_running` |
| `Queue`, `Snapshot`, `read`, `write`, `check_shape`, `view`, `ledger`, `record` | `rpc_jobs/store.rs` (el resto, unas 230) | De Clipper | El formato de `queue.json`, su revisión por SHA-256 y el libro de la cola |

Otras primitivas del mismo tipo, escritas en línea, que convendría pasar por `nu9ve-fs` cuando exista: `place`, `exclusive_move` y `stage_copy` en `rpc_jobs/supervise.rs:913–990` (78; publicar sin reemplazar con `hard_link`, con copia si cruza de volumen y rename si el sistema no tiene enlaces, como exFAT), que equivalen a `rename_new` de `nu9ve-volumes/fs.rs`; `Journal::save` en `supervise/publication.rs:347–366` (temporal de nombre fijo bajo el candado del plan); el candado del plan en `supervise/sequence.rs:236–251` (`flock` sin espera, modo 0600); y `media_gate` en `rpc_jobs/queue_ops.rs:585–603`, otro `flock` compartido sobre el candado de medios sin el token.

<a id="5-curado-audio-workers-y-otras-coincidencias"></a>
### curado

Inventario del 2026-11-16 sobre `754afc7`. Los tamaños cuentan líneas del archivo completo, incluidas sus pruebas, salvo donde se indica la función. El código sigue en su repo. [Audio en la suite](platforms/audio.md) describe las capas propuestas.

| Pieza | Archivos y tamaño en curado | Quién más lo tiene y qué conviene comparar |
| --- | --- | --- |
| LUFS y limitador | `crates/audio-engine/src/loudness.rs` (92), `limiter.rs` (266) | SoundBender `Sources/SoundCore/MasterLimiter.swift` mide BS.1770 y limita; Clipper `src/clipper_tui/master_audio.py` mide con FFmpeg. Para `nu9ve-loudness`, comparar umbrales, picos entre muestras y latencia con las mismas señales |
| Entrada y remuestreo | `crates/audio-engine/src/decode.rs` (680), `resample.rs` (191) | SoundBender `Sources/SoundShop/AudioIO.swift` usa AVFoundation; Clipper decodifica con FFmpeg en `src/clipper_tui/audio_features.py`. Para `nu9ve-audio-io`, separar PCM, metadatos y remuestreo de los límites de memoria, cancelación, forma de onda y construcción del clip. Las posiciones existentes conservan el retardo del codificador |
| Pitch y estiramiento | `crates/audio-engine/src/pitch.rs` (426) | SoundBender `Sources/SoundCore/SampleRecipe.swift` aplica `RegionTransform` fuera de tiempo real. En curado, separar el procesamiento Signalsmith del transporte y de las voces; comprobar asignaciones, anticipación y saltos antes de compartir |
| Análisis musical y sonda | `crates/audio-engine/src/music.rs` (337), `crates/audio-engine/examples/music_probe.rs` (49) | SoundBender `Tempo.swift` y `ChromaAnalysis.swift` en `Sources/SoundCore`; Clipper tiene análisis offline de intros. La sonda genera un acorde y pulsos de 120 BPM y mide análisis y render de dos decks con key lock. Sirve para diseñar casos de `nu9ve-music`, con tiempos de diagnóstico específicos de la máquina |
| Demucs y supervisión | `src-tauri/src/stems.rs` (1 284), `src-tauri/native/separate.py` (190); otro supervisor de cámara en `src-tauri/src/tracking.rs` (439) | Clipper `core/src/rpc_jobs/supervise.rs` y sus módulos ([§4](#4-clipper-qué-de-su-rust-sirve-a-la-suite)); SoundBender `Sources/SoundShop/Resources/separate.py`; la guía de audio registra también nüün. Para `nu9ve-jobs`, comparar spawn, eventos NDJSON, cancelación, espera y vigilancia del padre (stdin en Unix, handle de proceso en Windows). El modelo, manifiesto, cuotas y registro en SQLite pertenecen al adaptador de stems o a la app |
| Identidad y volúmenes | `src-tauri/src/identity.rs` (282), `src-tauri/src/relink.rs` (491) | nüün `nu9ve-volumes`. La búsqueda, los fingerprints y la identidad portable del volumen tienen límites distintos. Candidato de ola 2 |
| Escritura atómica | `src-tauri/src/rekordbox_xml.rs`, `write_atomic` (11) | Clipper `core/src/rpc_writes/fsio.rs`; SoundBender `Sources/SoundCore/ProjectStorage.swift` usa `.atomic`. La exportación XML usa un temporal con nombre fijo y rename; el bloqueo y la sincronización explícita son diferencias para `nu9ve-fs` |
| Tema y dither | `src/lib/theme.ts` (328), `src/lib/dither.ts` (37) | Fractos web `packages/styles` según [el mapa de la suite](suite.md#lo-que-ya-se-repite-y-podría-compartirse); kyu `KyuKit/ThemePalette.swift` y `Kyu/SkinChrome.swift`. Los vectores fijados dan una referencia para los roles de acento |
| Cromo de ventana | `src-tauri/tauri.macos.conf.json` (21), configuración de overlay y semáforo nativo | `swift/Sources/NuMacShell/WindowChrome.swift` y `ShellWindow.swift` en core; SoundBender `Sources/SoundShop/WindowChrome.swift`. En Tauri se comparte el contrato de comportamiento y la configuración equivalente |
| Atajos | `src/lib/keyboard.ts` (400), `src/lib/mixer-keys.ts` (206) | SoundBender `Sources/SoundShop/ShortcutsPanel.swift` tiene catálogo y badges. Comparar detección de conflictos, etiquetas por plataforma y ayuda contextual antes de extraer; los controles de mezcla quedan en la app |

La revisión no encontró una implementación propia de Acerca de ni un serializador JSON canónico. El manifiesto de stems usa `serde_json::to_vec_pretty`; su SHA-256 de archivos lee por bloques en `identity.rs`, mientras `nu9ve-json::sha256_hex` opera sobre bytes en memoria.

## Orden

Rehecho el 2026-11-30 por la tarde. Los puntos 1 y 2 son lo decidido que sigue abierto; el 3 es una **propuesta de la sesión del core, sin aprobar**: el usuario la confirma o la cambia.

1. **Lo decidido que sigue abierto:**
   - La [Ola 1](#ola-1--ahora): `nu9ve-engine-v1` en nove (nüün ya cumple desde el 16 nov).
   - nove como base de los flujos de Atlas (el usuario, 2026-11-22). nove volvió a moverse el 30 nov (core al día, build 40), pero sus T3, T5 y T6 siguen sin empezar.
   - Windows: nove en el PC (27 → 40, broker con alto contraste), el paso 4 de la fase A de nüün y lo que repiten las dos ([propuesta](windows-shared-next.md)). Sin movimiento desde el 2026-11-16.
2. **Lo que ya está pedido a las apps:** los [encargos abiertos](#encargos) (`nu9ve-progress` en nove; el catálogo de comandos en SoundBender y nove). Todas las apps menos Fractos fijaron el core el 30 nov; Fractos sigue 63 commits atrás y con 3 commits sin subir.
3. **Propuesta (2026-11-30, tarde):**
   1. **Una pasada de aceptación a mano.** Hoy hay builds instaladas sin abrir en nüün, nove, neuf, Kyū, curado y SoundBender, más el controlador y las luces. Cerrar [qué falta ver a mano](#qué-falta-ver-a-mano) antes de sumar efectos, *looks* o versiones del agente.
   2. **La Ola 1 en nove**, en su sesión (nüün ya cumple). Es lo más viejo del plan.
   3. **Clipper, ya sin migración, toma `Nu9veScore` y `Nu9veVision`**, para que esas piezas tengan usuario o se reconsideren.
   4. **Decisiones del usuario:** las de las filas de [cada app](#dónde-retoma-cada-app); las propuestas de nove para el core (`engine_busy` en el motor, un hueco de acciones en `PeriodWindowBar`); el tiempo de medios de TouchDesigner; las preguntas de GPU, licencias, varias máquinas y luces.
   5. **Decidir** si Windows sigue activo o se pausa, y qué hace Fractos con la suite (volver a fijar o salir de la lista de apps con copia).
