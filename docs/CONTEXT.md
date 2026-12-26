# Compact project context

Snapshot: 2026-12-17 (decisions from 2026-11-08 and earlier still apply). Start here, then [STATUS](STATUS.md), the [feature map](features/README.md) and [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md). This is a handoff, not a claim of release readiness.

## Product and user workflow

nüün is the macOS app in n-creator-utils, envisioned as a multitool for creative workflows. Its most developed area today is media: SD ingest, verified archive, working copies, discovery/catalog and retrieval. Stalker captures; Clipper edits/syncs/exports; Final Cut finishes manual edits; Atlas consumes drone images. Downloads/stems remain separate utility arms; the old embedded Clipper was removed. The Launchpad runs the catch-up and ingest flows. Home controls Hue and Kasa through the suite agent. The Launchpad also has fixture controls in Home when no workflow is open, with physical acceptance pending.

Typical video flow: SD → MEDIA archive + EDICION working raw → Clipper → Final Cut → finals → published → MEDIA finals. Audio normally needs MEDIA + SONIDO. Projects/profiles can be mixed on one card; project/country/city/profile are independent fields. Preserve selection order, sidecars and complete Stalker bundles.

Existing disk layout should remain useful: EDICION `001_proyectos/canal-a_raw`, `001_proyectos/canal-a`, `002_finales`; MEDIA9 `001_raw`, `002_finales`, `003_curado`. Do not reorganize old TBs to introduce the catalog. Named layout (plan schema 2, [layout.rs](../engine/crates/nuun-media/src/layout.rs), decided at plan time and part of the digest) restores the historical names `YYMONDD-HHMMSS_MODEL_MM-SS_COUNTRY-PROJECT[].EXT` and MEDIA type/year/month folders; Sony XML goes to `metadata/sony/`, camera indexes/thumbnails keep their tree under `metadata/sony/support/`. Work copies are flat in `<profile>_raw/<project>/` with only editable media and whole Stalker bundles, so a folder lists in capture order. Copies land in sibling `.ncpartial` files, are verified, then renamed without replacing anything; identical existing files are adopted, different ones block the plan. Schema-1 plans keep per-job containers. Stalker bundle folders take the same dated name (contents untouched); `media relayout` renames earlier copies in place. Contract: [naming v1](contracts/media-naming-v1.md). Single archive replica accepted by the user; further redundancy is deferred: [replication policy](features/replication-policy.md).

## Product decisions to preserve

- `save` should finish with the SD free for new projects. Copy → verify all effective required destinations → journaled cleanup. Copy-only is optional/diagnostic, not the intended default for a card.
- If MEDIA exists but EDICION/SONIDO is absent: explicitly confirm archive-only for that operation; record work pending or deliberately skipped. Later copy from archive, without the old SD. Do not silently make this exception the profile default.
- No registered archive/work destination online: SD insertion is silent, with no deep automatic scan. Manual inspect is still allowed.
- A completed backup, work readiness, publication and source readiness are different states. Never infer two replicas from two folders on one physical disk.
- Sony (`sony_clips_then_format`): after verification the engine removes clips, thumbnails and DCIM stills and leaves camera indexes intact. The job stays `camera_action_required` until nüün observes the same card with the previous originals absent and a changed Sony index. It checks automatically on reconnect, even when a new clip reused the old filename. DJI drone/360/action ambiguity requires an explicit category. [Sony follow-up](contracts/ingest-flow-v1.md#seguimiento-sony--2026-11-07).
- Stalker must be completed; originals/raw microphone/events stay together. Work with active recording must not copy an incomplete session. A reviewed ingest plan verifies required archive/work copies, then defaults to a journaled local release in the same apply flow; it asks Clipper CLI to relink to a verified copy, checks ACK/dependencies and retains the source if any gate fails. Ajustes → Capturas can opt out and keep the original for later release from Inicio or Discos. Full SQLite snapshots protect human metadata. [Workflow and limits](operations.md#bandeja-stalker-proyectos-y-liberar-espacio).
- No silent media staging on the internal drive. Local catalog/journal metadata is expected; local media destinations require explicit registration/choice.

Cierre de proyectos (primera entrega, 2026-11-04): conservar fuentes y finales; descartar `renders/` identificados sólo mediante plan y consentimiento explícitos. Proyectos vincula finales y declara entregas completas; el cierre reutiliza recibos, Transfer y relink/ACK existentes. Editables Clipper se conservan en nüün; Clipper ya ofrece retiro editorial con desregistro por CLI/TUI, decidido desde Clipper y observado mediante deps frescos. No autoriza borrar media. Final Cut queda fuera. [Contrato y límites](contracts/project-closeout-v1.md).

Ingreso vigente (2026-11-05): Entrada → Flujo → Resultado, proyecto general como fallback, auxiliares ligados al ingreso y filas por bundle. Un botón autoriza el plan mostrado y la limpieza verificada; excepciones inline. Publicación = `subidos` o marca manual por final, sin canales. «Respaldar publicados» opera sobre finales publicados. El cierre editorial puede respaldar finales pendientes y conserva sus copias de edición para publicar después. [Ingreso](contracts/ingest-flow-v1.md), [cierre](contracts/project-closeout-v1.md).

## Estado operativo · 2026-12-17

Al 17 dic, la M1 tiene instalada la build con Inicio por pendientes, Proyectos en tarjetas y **Proyectos de código** (inventario de repos, traer, bajar, subir, grupos y commit). También tiene la cuenta de la suite con la llave del espacio y las notas de Navi que llegan por la nube a la Bandeja, y la pasada de las notas de voz del usuario. Falta que el usuario lo revise en ventana y vuelva a entrar a su cuenta. Lo siguiente grande es ver los proyectos de cada máquina en Navi ([diseño](features/code-projects.md#8-hacia-navi-y-las-otras-máquinas)). Hasta el 1 dic, la build de la M4 iba atrasada. [STATUS](STATUS.md).

El 9 dic, el usuario confirmó el cambio de luces, Acumulados y el flujo general en la M1. La aceptación de la M4 y los casos físicos específicos siguen en [STATUS](STATUS.md#por-área).

Al 8 dic, «Poner al día» (`FlowRun`) está aceptado desde el Launchpad con una SD y Stalker grabando. Se copió la SD y la captura apareció como pendiente al terminar. Los pasos sin decisiones se preparan solos: finales, cierres y Stalker con todas sus sesiones etiquetadas. Sólo piden visita los que liberan o necesitan algo de la persona. Los campos de proyecto comparten un componente y un orden del motor (`project_picks`), y un proyecto largo se puede fijar arriba (`pin_project`). [STATUS](STATUS.md#entregas-recientes).

Lo de abajo es del 1 dic y sigue vigente.

Sony, Stalker, cierre editorial y dron están en uso real; el seguimiento Sony (incluido el `FileNotFoundError` de Baches del 6 nov) quedó cerrado por observación al reconectar. El usuario completó el ingreso de una Insta360 X3 y el de MAVIC200, incluida la incorporación del export, la relectura y la expulsión del dron. A14 conserva la tarjeta si falta el export requerido. [Evidencia y aceptación pendiente](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#ingresos-físicos-y-resultado-en-el-launchpad--2026-12-01). Atlas: nüün implementa A11–A16 y responde A77 por su socket local ([estado](contracts/atlas-drone-v1.md#estado-del-lado-nüün--2026-11-08)); no cambiar el estado geoespacial de Atlas.

Motor: **sólo Rust** desde el 2026-11-29 (F5 g): se borró `media/*.py`, el bundle ya no lleva Python y `nu9ve.py media`/`save` ceden el proceso a `nuun-engine` (`nuun-engine save` es el `save` humano). La semana de uso con Rust se cumplió antes del borrado. El dorado y las respuestas de Python quedan congelados en git como referencia ([auditoría](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/history/python-retirement-audit-2026-11-29.md)); ya no hay oráculo vivo ni sombra. Lo nuevo entra en Rust (decisión del usuario, 11 nov). La detección de tarjetas es dato de receta (`engine/crates/nuun-recipe`, RPC `recipe`); las guardas de limpieza siguen en código y quedan los modelos por serial/EXIF y los bloques de Flujos generados desde la receta.

Suite: el core se fija como copia en `vendor/nu9ve-core/`. F0 (identidad de discos, índice por proyecto, adopción en sólo lectura) y F1 (agente, `data_catalog`, «Trabajar aquí», copia verificada entre discos de trabajo, conversaciones por dispositivo, claves de proyecto legibles y la colección Agentes) están en la M1; la M4 ya copió EDICION → SUBSSD. La app publica su instalación en el registro (§10) y Clipper, Kyū y Stalker lanzan `nuun-engine serve` desde ahí, sin el checkout. nüün trae el agente `nu9ve`, lo actualiza sola al abrir (agente §3.1) y lo firma con el requisito por equipo. Faltan F0 en Windows y en la M4, y emparejar M1 y M4 ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#suite-de-f0-a-f1)). Música (9 nov): SONIDO al 99 % y casi sin copia en MEDIA9; fases M1–M4 y decisiones del usuario en [music-flows](features/music-flows.md) — liberar grabaciones ya respaldadas en MEDIA7/501 por hash, conservar lo que use un set de Ableton, curado es dueño del estado de la biblioteca. Detalle por área en [STATUS](STATUS.md), orden en [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md).

Cambios externos (borrados en Clipper, intermedios eliminados a mano) no se infieren: una ausencia antes del plan no equivale a cierre y una desaparición posterior a la revisión exige replanificar. [Límites](contracts/project-closeout-v1.md#cambios-externos-y-borrados-previos--2026-11-06).

## Code map

```text
nu9ve.py save|media → nuun-engine save (human save) / nuun-engine media|rpc|rpc-serve|serve (JSON CLI/RPC/MCP)
engine/nuun-engine/src/main.rs → method dispatch; save.rs the human save flow
engine/crates/nuun-media → planner + volumes + transfer + catalog + library (tree.rs: safe tree-relative IO)
native/Nuun → WindowRoot (3 modes) / Model / JSON bridge / FSEvents
nuun-media settings.rs → creative profile registry; planner freezes profile_routes
engine/crates/nuun-recipe → devices, card families, categories, mission flows as data (frozen per plan)
manager/file.py → legacy-save + existing downloads/stems
native/windows → Windows maqueta (WinUI 3): Nuun.Core (rpc, fixtures, NuunTheme), Nuun, Nuun.Setup (el tablero de andén); la base Nu9ve.Core + Nu9ve.WinUI + Nu9ve.Stage viene de vendor/nu9ve-core/windows
engine → Rust engine (adopted 2026-11-09, the only one since 2026-11-29): ported method by method from the deleted media/cli.py
```

Use [modules](modules.md), [operations](operations.md) and [development](development.md) for details. Contracts are indexed [here](contracts/README.md); avoid new direct writes to an editor's JSON.

## Current working state

La ventana unificada de **nüün** tiene modos compacto, selección y completo. Elegir una tarjeta en Entrada inicia la inspección. Al montar una tarjeta con un destino registrado en línea, su contenido se muestra solo («Inspeccionar automáticamente», encendido por omisión desde el 17 dic). [Reglas de entrada y resultado](contracts/ingest-flow-v1.md#barra-y-montaje). The local development app installs at `~/Applications/nuun.app`. See [STATUS](STATUS.md) for current evidence and installation limits, [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md) for the next gates, and [window flow and ownership](features/nuun-window.md) for details. Check Git status and HEAD before resuming. Automated tests never use MEDIA/EDICION/SDs; any live backup is an explicit, user-requested operational run with a reviewed plan.
