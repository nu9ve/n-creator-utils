# Desarrollo, modularidad y continuidad

Lee [CONTEXT](CONTEXT.md) y [STATUS](STATUS.md) antes de cambiar código. [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md) fija prioridades; esta página describe cómo trabajar. No volver a auditar todos los repos para una mejora pequeña.

## Dónde implementar cada cambio

| Responsabilidad | Archivos | Regla |
| --- | --- | --- |
| Invariantes, rutas relativas, hashes y IO | [tree](../engine/crates/nuun-media/src/tree.rs), `nu9ve-json`, `nu9ve-fs` | Sin dependencias de UI ni globals del importador histórico. |
| Clasificación, asignaciones, preview y política efectiva | [planner](../engine/crates/nuun-media/src/planner.rs) | La misma planificación alimenta CLI y app; no copiar reglas de rutas en Swift. |
| Montajes, identidad, espacio y capacidades | [volumes](../engine/crates/nuun-media/src/volumes.rs) | Adaptadores por plataforma; nombres de disco no son identidad. |
| Copia, verificación, limpieza y replay | [transfer](../engine/crates/nuun-media/src/transfer.rs) | Única ruta nueva de escritura/limpieza de fuentes. Pruebas de fallo obligatorias. |
| Persistencia y decisiones humanas | [catalog](../engine/crates/nuun-media/src/catalog.rs) | IDs estables, migraciones y un writer; catálogo local, recibos portables. |
| Resolución, restore, pendientes y handoff | [reads](../engine/crates/nuun-media/src/reads.rs), [handoff](../engine/crates/nuun-media/src/handoff.rs), [recovery](../engine/crates/nuun-media/src/recovery.rs), [restore](../engine/crates/nuun-media/src/restore.rs) | Mantener procedencia y relaciones; no editar proyectos ajenos. |
| Capturas y publicaciones | [captures](../engine/crates/nuun-media/src/captures.rs), [revisions](../engine/crates/nuun-media/src/revisions.rs) | Finalización/publicación explícitas; no inferirlas de un MOV o export existente. |
| Índice de proyectos y finales | [projects](../engine/crates/nuun-media/src/projects.rs) | Etapa calculada, estado declarado. Finales sólo lee nombres y tamaños. Nada aquí toca archivos. |
| Boundary de operaciones | [main](../engine/nuun-engine/src/main.rs), [save](../engine/nuun-engine/src/save.rs), [MCP](../engine/nuun-engine/src/mcp.rs), [nu9ve.py](../nu9ve.py) | JSON estructurado; stdout no mezcla logs. MCP actual sólo lectura. |
| App nativa | [Application](../native/Nuun/Sources/Nuun/Application.swift), [Presentation](../native/Nuun/Sources/Nuun/Presentation.swift), [ImportViews](../native/Nuun/Sources/Nuun/ImportViews.swift), [Settings](../native/Nuun/Sources/Nuun/SettingsView.swift), [Inbox](../native/Nuun/Sources/Nuun/InboxView.swift), [Appearance](../native/Nuun/Sources/Nuun/Appearance.swift) | Application: modelo/coordinador de una ventana. Presentation: modos, navegación, resumen y revisión común. ImportViews: Quick Look/grid. Settings/Inbox: sus superficies. Appearance: paleta/chrome. No reimplementar copy/delete. |
| Perfiles creativos | [settings](../engine/crates/nuun-media/src/settings.rs), [planner](../engine/crates/nuun-media/src/planner.rs), [layout](../engine/crates/nuun-media/src/layout.rs) | Registro local y rutas congeladas por plan. Los discos del perfil son sugerencias, no múltiples SSD por job. |
| Puente/runtime/eventos nativos | [Protocol](../native/Nuun/Sources/NuunCore/Protocol.swift), [CaptureWatcher](../native/Nuun/Sources/NuunCore/CaptureWatcher.swift) | Preservar enteros de 64 bits y errores; cero workers periódicos en idle. |
| Empaquetado | [builder](../scripts/build_media_app.py), [pyproject](../pyproject.toml) | Artefacto nuevo por build: ventana, `nuun-engine` y `nu9ve`, sin Python (F5 g). `pyproject` empaqueta sólo la CLI de utilidades. |

`manager/file.py` conserva legacy-save/download/split. No hace falta reescribirlo para agregar una vista al dashboard. Futuras extracciones de download/stems deben entregar assets/provenance por el servicio, sin acoplarse a Swift.

## Validación proporcionada al cambio

```sh
(cd engine && TZ=America/Phoenix TMPDIR="$(cd "$TMPDIR" && pwd -P)" cargo test --workspace)
TZ=America/Phoenix TMPDIR="$(cd "$TMPDIR" && pwd -P)" python3 -m unittest discover -s tests
python3 -m compileall -q manager nu9ve.py scripts
swift test --package-path native/Nuun
git diff --check
```

No ejecutar todo repetidamente cuando ya pasó y no cambió el comportamiento. Docs: consistencia y enlaces. UI: compilar y revisar el flujo afectado con estado aislado. Cambios de integridad: primero fixture/fallo dirigido, luego suite completa de límites. El estado exacto del último pase está en [STATUS](STATUS.md), no en un conteo duplicado aquí.

**Fixture sin Python** ([`tests/nuun_fixture.py`](../tests/nuun_fixture.py)): `EngineFixture` corre el motor de Rust real sobre discos falsos, con el `nuun-engine` de la feature `fixture` (`engine/target/fixture`, compilado la primera vez; o `NUUN_FIXTURE_ENGINE=<ruta>`). Es el reemplazo de `MediaFixture` para las pruebas con Clipper y Stalker reales ([test_engine_closure.py](../tests/test_engine_closure.py)) y para las de otras apps. Las pruebas de Rust necesitan un `TMPDIR` sin enlaces: `TMPDIR="$(cd "$TMPDIR" && pwd -P)" cargo test`. Con `/var/folders`, unas 25 pruebas de `nuun-media` fallan con `unsafe_state`.

Las identidades y fallos de disco simulados viven en Rust (`volumes::test_backend`, la feature `fixture`) desde que se borró `tests/test_media_engine.py` con `media/` (F5 g); el dorado de Python quedó congelado en `tests/fixtures/engine-golden/` y sus pruebas corren con `cargo test -- --ignored`. Las pruebas antiguas siguen cubriendo el importador legado y los adaptadores externos simulados. Una prueba de bytes Sony no sustituye la prueba de cámara.

No ejecutar `hardware/test.py` o playground como suite automática. Para fixtures locales con el backend real hay registro explícito `--allow-local`; eso no demuestra redundancia ni convierte carpetas del mismo disco en discos distintos.

## Evolucionar un contrato

1. Cambiar el owner del dominio y su entrada en [contracts](contracts/README.md).
2. Versionar cambios incompatibles; conservar campos desconocidos compatibles. Añadir fixture/replay del comportamiento, no sólo del serializer.
3. El servicio valida, CLI transporta y Swift presenta. No generar otra verdad de paths, estado de copia o timeline editorial.
4. Campos numéricos como `mtime_ns` deben seguir exactos al cruzar Swift/Python. JSON válido no equivale a plan intacto.
5. Registrar adopción por consumidor. Exportar handoff aquí no significa que Clipper ya lo lea.

## Cerrar y retomar una sesión

Handoff recomendado, en pocas líneas:

```text
Objetivo / tarea de PLAN:
Estado: implementado | en curso | bloqueado | validación pendiente
Archivos/módulos tocados:
Decisiones e invariantes afectadas:
Comandos realmente ejecutados y resultado:
Pendientes/riesgos concretos:
Siguiente acción mínima:
Enlaces a STATUS, contrato o nota de decisión:
```

En otra sesión: leer CONTEXT → STATUS → tarea de PLAN → módulos relevantes. Revisar `git status` antes de editar; este checkpoint tiene cambios anteriores staged y trabajo nuevo sin seguimiento. No asumir un checkout limpio ni restagear todo.

## Prompt histórico: Ingreso compacto y expulsión de SD (implementado 2026-10-27)

Conservado como contexto de la solicitud; no es la siguiente tarea. La evidencia y aceptación restante viven en [STATUS](STATUS.md) y la prioridad vigente en [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md).

```text
Trabaja en el checkout de n-creator-utils. Lee primero las instrucciones de AGENTS.md, docs/CONTEXT.md, docs/STATUS.md y la fila vigente de PLAN (`apps/nuun/PLAN.md` en el repo privado `nu9ve/bitacora`); luego docs/features/nuun-window.md y sólo los Swift/services necesarios. Conserva todo el trabajo staged, unstaged y untracked que ya existe. No lo limpies ni lo restages en bloque.

Objetivo: implementar el rediseño de Ingreso solicitado el 2026-10-27. La captura actual tiene un campo de path siempre visible y los controles se distribuyen en muchas filas.

1. En el caso común, mostrar SDs/cámaras conectadas y fuentes configuradas en un selector; «Otra…» abre el selector de carpeta/ruta. No mostrar el path como un text field permanente. Reusa los gates actuales de montaje/destino: la sugerencia no inicia deep scan hasta que el usuario elige la fuente.
2. Componer origen, perfil general, país, ciudad, archivo y SSD de trabajo en un encabezado que use como máximo dos renglones. Perfil, país/ciudad, proyecto y destino siguen siendo conceptos separados.
3. Mostrar los tres proyectos recientes como badges; «Otro…» revela entrada manual. El proyecto del lote sólo rellena las unidades sin proyecto individual y nunca sobrescribe proyectos Stalker específicos.
4. Dejar debajo las opciones existentes `Ninguno`, `Todo el lote`, `Elegir archivos` y la decisión de liberar/limpiar después de verificar. Mantener «Revisar plan» como acción primaria del pie fijo.
5. Agregar expulsión segura explícita para SD/cámara antes o después de un job. Bloquearla mientras un job la tenga como origen; no expulsar automáticamente al empezar ni al terminar, y no ofrecer la acción para MEDIA/SSD de trabajo. Actualmente no existe esta operación en el servicio: revisa primero `media/volumes.py` y crea un método estrecho en el boundary compartido que valide montaje/identidad y que no sea un destino registrado; Swift no invoca `diskutil` directamente. No añadas un borrado ni una expulsión a la ruta de transferencia.

El flujo sigue siendo seleccionar → descubrir/resumir → revisar el plan/digest → copiar y verificar destinos → limpiar/liberar sólo según el plan y ajustes. La UI no debe reimplementar planner, transfer ni limpieza. Empieza por los owners Swift listados en docs/development.md y revisa el contrato/service boundary antes de crear operaciones nuevas.

Acepta primero con fixtures temporales/estado aislado; nunca uses una SD personal como fixture. Corre checks enfocados de Python y Swift, compila un bundle nuevo y no abras/instales la app sin coordinar si hay una instancia operativa. Actualiza STATUS y PLAN con evidencia real y deja la aceptación visual de selección, compacto/completo y bloqueo de expulsión claramente indicada.
```

Para trabajo simultáneo, definir superficie y archivos antes de empezar. UI/dashboard y revisión del motor pueden avanzar en sesiones distintas si el protocolo se mantiene; cambios en `service`, catálogo o schemas requieren acordar el boundary. Los agentes de Stalker/Clipper/Atlas revisan sus propios contratos; no enviarles mensajes ni editar sus repos sin autorización del usuario.

## Mantener documentación viva

### Catálogo de pantallas

[`screens.json`](../screens.json) dice qué pantallas tiene nüün y qué archivos dibujan cada una (contrato [`nu9ve-screens-v1`](../vendor/nu9ve-core/contracts/nu9ve-screens-v1.md)). Una corrida las captura todas, en cada tema y modo, con las ventanas detrás de todo y sin tomar el foco. No se capturan pantallas en cada cambio: una vez al mes, `status` dice cuántas cambiaron, y sólo se repite si son 4 o más.

```sh
python3 vendor/nu9ve-core/scripts/nu9ve_screens.py status
```

La app que se captura se arma aparte: build de depuración, sin motor ni agente, con su propio identificador (`app.nu9ve.media.screens`). Usa un `python3` con Pillow y fonttools; la salida no puede existir ya.

```sh
python3 scripts/build_media_app.py --screens --output native/Nuun/.build/screens/nuun-screens.app
python3 vendor/nu9ve-core/scripts/nu9ve_screens.py capture --app native/Nuun/.build/screens/nuun-screens.app
python3 vendor/nu9ve-core/scripts/nu9ve_screens.py view --open
```

`--screens home,catchup` y `--themes glass` limitan la corrida. Las capturas quedan en `.nu9ve-screens/`, fuera de git.

- **Cómo se llega a cada pantalla:** [`QAScreens.swift`](../native/Nuun/Sources/Nuun/QAScreens.swift). Los datos, todos inventados, en [`QADemo.swift`](../native/Nuun/Sources/Nuun/QADemo.swift): un estudio con los discos RESPALDO, EDICION y SONIDO. Una pantalla nueva lleva su entrada en `screens.json` y su parada en `QAScreens`.
- **Aislamiento:** `qa.env` apunta el `HOME`, las preferencias y las carpetas de la suite a una raíz temporal; sin ellas la app se niega a correr. `EngineDouble` contesta en lugar del motor, y no hay cliente del agente, avisos, sonidos ni controlador. Si una pantalla pide al motor algo sin respuesta de ejemplo, el registro de la app lo dice (`no demo answer for…`).
- **El repo es público:** revisa cada imagen antes de copiarla con `reference` a `docs/screens/`.

### Comprobaciones con la app abierta

Estos modos de depuración de [`QASnapshots.swift`](../native/Nuun/Sources/Nuun/QASnapshots.swift) comprueban conducta, no imágenes. Abren ventanas de verdad y toman el foco.

| Argumento | Qué comprueba |
| --- | --- |
| `--qa-window-levels` | Compacta flotante, las demás normales; cerrar y reabrir |
| `--qa-titlebar` | Barra de título y sus controles |
| `--qa-fullscreen` | La barra sigue ahí en pantalla completa y al volver |
| `--qa-skins DIR` | Forma y zoom de la ventana en cada skin, Ajustes, Acerca de, el modo «procesando» con sus detalles y pantalla completa. `--qa-skins-only win9x,gothic` corre sólo esos; el recorrido queda en `DIR/qa-skins.log` |
| `--qa-ingest-choices DIR` | Valores por omisión y bloqueos del ingreso (Handycam, dron) |
| `--qa-simple`, `--qa-ingest`, `--qa-finals`, `--qa-closeout`, `--qa-projects`, `--qa-mission-import` (`DIR`) | Flujos completos con el motor de fixture |

Córrelos con `HOME` y `NU9VE_MEDIA_HOME` temporales. El skin se elige por argumento, sin tocar preferencias:

```sh
HOME=/tmp/nuun-qa/home NU9VE_MEDIA_HOME=/tmp/nuun-qa/home/media native/Nuun/.build/debug/Nuun --qa-skins /tmp/nuun-qa/out -appearance light -skin win9x
```

Las builds de depuración congelan la lista de capturas una vez puestos los datos de ejemplo (`capturesFrozenForQA`), así que un vigilante tardío no puede reemplazarla.

### Capturas del producto

La captura del README vive en `docs/images/nuun-compacto.png`. Al cambiar una
función importante o el diseño visible, revisa si las imágenes siguen mostrando
el producto fielmente y pregunta al usuario si quiere actualizarlas; no es
necesario hacerlo por cada ajuste pequeño. La autorización para un cambio
concreto de capturas permite completarlo sin volver a preguntar.

Para actualizarlas, usa la app real y prepara una vista representativa; prefiere
datos de ejemplo o una pantalla sin contenido personal. Revisa rutas, nombres de
proyectos, ubicaciones y miniaturas antes de guardar cualquier imagen en el
repositorio. Evita usar tarjetas o discos personales como fixtures y no ejecutes
planes de copia o limpieza para obtener una captura. Guarda los archivos en
`docs/images/`, enlázalos desde el README con texto alternativo y comprueba su
presentación y los enlaces. La del README sale de `--qa-simple DIR` (`DIR/product-compact.png`,
la ventana real con un plan de ejemplo) sobre el motor de fixture: `.venv/bin/python` con
`nuun_fixture.EngineFixture(root=R)` registra MEDIA y EDICION en `R` y monta `R/out/card`; luego
`HOME=R/home NU9VE_MEDIA_HOME=R/state NUUN_ENGINE=engine/target/fixture/debug/nuun-engine
native/Nuun/.build/debug/Nuun --qa-simple R/out -appearance light -skin glass -enginePath <ese motor>`.
Sin discos registrados el plan no se arma y la captura no sale. Lo que sigue a la captura en ese modo
puede fallar sin afectarla. Si no puede obtenerse una vista apropiada sin exponer
contenido privado, pide al usuario una vista segura antes de incorporarla.

### Documentos de referencia

- CONTEXT: objetivo, invariantes, mapa breve; cambiar sólo cuando cambia el producto.
- STATUS: hechos, evidencia, artefactos y límites de la última entrega; actualizar al cerrar sesión.
- PLAN: prioridades y aceptación, sin repetir toda la historia.
- Owner docs/contratos: semántica y decisiones durables; enlazar desde el índice.
- Notas históricas: fecha y scope visibles; no presentarlas como implementación vigente.

Una nueva feature no necesita otra guía general completa. Añadir sección al owner o una nota corta enlazada suele bastar.
