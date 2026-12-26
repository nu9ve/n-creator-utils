# Flujos de producto y cierre de trabajo · propuesta 2026-10-30

**Propuesta: nada de esta página está implementado salvo donde se indica.** Lo vigente está en [STATUS](../STATUS.md); las prioridades, en [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md). La vista de discos tiene su propia especificación: [mapa de almacenamiento](storage-map.md).

Base: `master` en `1f91256`, la landing de nüün (`landings/nuun/app/LayerStory.tsx`) en `aa0da14`, Kyū en `b14878f`. Se leyó código y documentación. Las cifras de discos y catálogo se tomaron el 2026-10-30 con `df`, `du` y SQLite `mode=ro`, sin escribir en los discos ni ejecutar flujos.

Actualización 2026-11-04: [primera entrega del cierre de proyectos](../contracts/project-closeout-v1.md). El diagnóstico original es histórico donde esa entrega lo sustituye: ya existen estados y cierre revisado de raws/renders/finales. No incluye borrar editables Clipper ni operar sobre Final Cut.

Actualización 2026-11-05: [Ingreso directo](../contracts/ingest-flow-v1.md) implementa Entrada → Flujo → Resultado, revisión agrupada, autorización única, progreso global y correcciones de proyecto/auxiliares/popup/centrado. [Cierre actualizado](../contracts/project-closeout-v1.md#actualización-vigente--2026-11-05): `subidos` o marca manual por final, sin gestión por canal. Respaldar publicados puede preceder al cierre completo; raws/renders se conservan hasta esa acción explícita.

Actualización 2026-11-07. [Completar antes de publicar](../contracts/project-closeout-v1.md#completar-antes-de-publicar--2026-11-07) permite declarar definitivas las entregas, respaldar pendientes y conservarlas en EDICION para publicar. El plan muestra qué copia, verifica, retira o deja sin acción.

## Diagnóstico histórico · 2026-10-30

Las tablas de diagnóstico/landing y los «Hoy» siguientes describen esa fecha, no el backlog actual. Ingreso, índice de discos, proyectos, publicación y cierre ya tienen entregas posteriores; consultar las actualizaciones de arriba y PLAN. La captura del README ya se actualizó el 5 noviembre. El estado actual de Atlas y A1–A10 vive en su [contrato](../contracts/atlas-drone-v1.md).

El motor de ingreso está bastante adelantado. Lo que falta para cerrar el ciclo que promete la landing son tres conceptos que hoy no existen:

1. **Un proyecto no tiene ciclo de vida.** La tabla `projects` sólo guarda `id`, `profile` y `title`. Hay estados de job, de copia de trabajo y de publicación, pero ninguno puede expresar «terminé esto». Por eso liberar espacio es una tarea manual por carpeta.
2. **El catálogo sólo conoce lo que pasó por nüün.** Conoce 19.1 GB de los 445 GB ocupados en EDICION, cerca del 4 %. `0000_acomodar` ocupa 141 GB y ningún flujo la toca. Sin un índice de todo el disco no se puede responder qué lo está llenando.
3. **El ingreso supone una fuente de una sola vez.** Sirve para una tarjeta, no para una carpeta viva como música o samples. Tampoco se puede conservar sólo una parte: toda unidad descubierta va al archivo, y la selección actual sólo decide la copia de trabajo.

## La landing contra lo implementado

| La landing dice | Estado real | Qué hacer |
| --- | --- | --- |
| Conecta la SD; muestra qué trae; no interrumpe sin discos | Implementado. Falta aceptar el popup de reconexión en físico | Aceptación física |
| Varios proyectos por tarjeta; nombre, destino y espacio antes de copiar | Implementado | — |
| «Fotos RAW y JPG viajan juntas» | nüün las agrupa como `camera_bundle`, pero [Kyū sólo importa `kind: file`](https://github.com/nu9ve/kyu/blob/main/core/crates/kyu-core/src/nuun.rs), así que los pares no llegan a Kyū | Corregir en Kyū ([fotos](#fotos-y-kyū)) |
| «Si se desconecta un disco, se pausa» | Cubierto con fixtures; faltan las pruebas físicas de desconexión en ExFAT | Aceptación física |
| «Tarjeta libre al terminar» | En Sony el job termina en `camera_action_required`: hay que formatear en la cámara | Decirlo en el copy |
| «Sin duplicados» | Sólo adopta un archivo idéntico en la misma ruta de destino; no hay deduplicación global | Fase 1 lo hace visible; ajustar el copy mientras tanto |
| «Tu editor siempre encuentra sus archivos» | Clipper reenlaza con ACK; Final Cut no participa | Cambiar «siempre» y nombrar Clipper |
| «Los videos finales vuelven a tu respaldo» y «Publicado» | `source_kind=delivery` y `set_publication` existen en el motor, sin UI ni flujo guiado | Fase 2 |
| «Termina el proyecto. Libera espacio» | Hay que escribir la carpeta y el proyecto a mano. Conserva `clipper/`, `renders/` y bibliotecas FCP, y la auditoría nunca se ha corrido en discos reales | Fases 1–3 |
| «Encuentra archivos aunque el disco esté guardado», con búsqueda por archivo, disco y estado | La tabla no tiene nombre de archivo, disco, tamaño ni estado en línea, y la búsqueda sólo mira proyecto, perfil, cámara y lugar | Fase 2 |
| «Hoy nüün brilla con video, fotos y audio» | Video y Stalker tienen uso real; fotos sólo vista previa de plan; H6 sólo fixtures; no hay flujo de audio | Suavizar hasta la fase 4 |
| «Agentes de IA · disponible» | Existe MCP stdio de sólo lectura; no hay guía ni cliente configurado | Documentar cómo conectarlo |
| «Pruébalo en tu Mac» | Requiere compilar desde código; runtime Python externo, sin notarizar | Aclarar el requisito |
| Integraciones | No menciona Kyū; el `alt` de la captura aún nombra «bandeja» | Añadir Kyū; regenerar captura al cambiar la navegación |

La landing no se modificó. Cambiar su copy es trabajo de su propio repo.

## Navegación

Cuatro pestañas desde el 2026-11-01, con Biblioteca como centro de lo que ya existe y Flujos como pestaña principal. Implementado, incluida una primera versión de Proyectos (2026-11-01) con etapa, estado declarado y renombrar; sin hoja de cierre ni liberación por proyecto:

```text
Inicio · Ingreso · Flujos · Biblioteca
                   ├─ Proyectos   qué tengo y en qué estado (fase 2, será la vista por defecto)
                   ├─ Archivos    la tabla actual (disco, tamaño y disponibilidad en fase 2)
                   ├─ Discos      mapa de almacenamiento (reemplaza Espacio)
                   └─ Actividad   la vista actual
```

| Hoy en Espacio o Actividad | Pasa a |
| --- | --- |
| Auditar una carpeta | **Comprobar** en Discos, con hashes guardados |
| Revisar y aplicar una liberación | Hoja «Revisar liberación», abierta desde Proyecto o Discos, sobre el mismo plan registrado |
| Planes guardados / reanudar | Actividad |
| Respaldar catálogo | Ajustes → Discos |
| Progreso de una operación | Indicador global en la toolbar; al mover Actividad a un subtab no debe perderse de vista |

Inicio sigue siendo la bandeja de lo que requiere atención y en la fase 2 gana una fila: «Parece terminado». En código, `Route` tiene cuatro casos y `LibrarySection` las secciones de Biblioteca, con el mismo `Model`. ⌘1 Inicio, ⌘2 Ingreso, ⌘3 Archivos, ⌘4 Actividad, ⌘5 Discos y ⌘6 Flujos: Actividad y Discos siguen donde estaban Actividad y Espacio.

## Proyecto: ciclo de vida y cierre

**Estado declarado por la persona**, nunca inferido: `activo` (por defecto), `pausado` o `terminado`.

**Comprobaciones calculadas**, siempre visibles en el detalle del proyecto:

| Comprobación | Fuente | ¿Bloquea liberar? | Hoy |
| --- | --- | --- | --- |
| Raw en archivo | Rehash actual al liberar; recibos para mostrar | Sí | Existe |
| Consumidores | Dependencias y ACK de Clipper | Sí | Existe |
| Final Cut y apps no integradas | Confirmación humana explícita | Sí, hasta confirmar | Falta |
| Finales en archivo | Jobs `delivery` | Avisa | Motor sí, UI no |
| Proyecto editable | Decisión: conservar en SSD, archivar o «no voy a reeditar» | Avisa | Falta |
| Publicación | Tabla `publications` | No | Motor sí, UI no |
| Réplica única | MEDIA quedaría como única copia | Avisa | Texto en confirmación |

**Marcar como terminado** es un solo paso y no borra nada. Liberar es una decisión aparte, en la misma hoja:

```mermaid
flowchart LR
  A[Terminar proyecto…] --> B[Hoja: comprobaciones y bytes liberables]
  B --> C[Terminar]
  B --> D[Terminar y revisar liberación]
  D --> E[Plan de liberación existente]
  E --> F[Confirmación destructiva]
  F --> G[Rehash y retiro journalizado]
  C --> H[(terminado)]
  G --> H
  H --> I[Reabrir: copiar desde MEDIA]
```

- **Sugerencia, nunca automatismo:** Inicio muestra «Parece terminado» cuando todas las variantes están publicadas, Clipper no tiene cola y el [índice](storage-map.md) no ve cambios en 30 días (configurable). Sólo ofrece abrir la hoja.
- **Reabrir** vuelve a `activo` y ofrece `deliver_work` desde MEDIA.
- **Material antiguo:** desde Discos, «Adoptar carpeta» asocia una carpeta existente a un proyecto sin moverla ni renombrarla.

Datos, en tablas aditivas del catálogo, incluidas en las instantáneas porque son decisiones humanas: `project_lifecycle(project_id, state, editable_decision, note, updated_at, closed_at)` y `project_folders(volume_id, path, project_id)`.

### Qué significa «eliminar trabajo completado»

**Decisión vigente, 2026-11-04:** se conservan fuentes originales y finales. Los intermedios identificados pueden descartarse sin respaldo, con revisión y consentimiento explícitos; esta primera entrega se limita a `renders/` de carpetas conocidas del proyecto. Los raws reutilizan recibos/verificación existentes. Editables Clipper se conservan hasta disponer de retiro con desregistro; Final Cut y lo desconocido se conservan. Esto sustituye las alternativas anteriores de archivar todos los intermedios/editables.

| Nivel | Qué retira | Requisito | Estado |
| --- | --- | --- | --- |
| 1. Copias de trabajo | Raws en SSD ya verificados en MEDIA | Plan de liberación | Existe |
| 2. Regenerables | Intermedios declarados descartables | Plan y consentimiento explícitos, sin copia | Primera entrega: `renders/` de proyectos conocidos; otros cachés pendientes |
| 3. Editable | Proyecto Clipper | Se conserva; retiro desde Clipper hasta API con desregistro | Pendiente; Final Cut fuera de alcance |
| 4. Descartes | Material que nunca se quiso guardar | [Conservar sólo lo que sirve](#conservar-sólo-lo-que-sirve) | Fase 4 |
| 5. Borrar del archivo | Última copia en MEDIA | No se ofrece en esta propuesta | Fuera de alcance |

## Conservar sólo lo que sirve

Para drones, fotos y tomas de prueba. Hoy toda unidad descubierta se archiva. Propuesta:

- **Conservar todo** sigue siendo el valor por defecto.
- **Conservar selección** archiva sólo lo marcado. Lo demás permanece en la tarjeta y la limpieza no lo toca.
- **Descartar el resto** es una acción aparte, con su propia confirmación y lista incluida en el digest del plan. Sólo se habilita cuando lo elegido ya está verificado en sus destinos.
- **Registro del descarte:** nombre, tamaño, fecha y decisión, sin bytes, para que nüün no vuelva a sugerirlo y quede constancia.

## Flujos por tipo

| Flujo | Fuente | Copias | Después | Limpieza | Hoy |
| --- | --- | --- | --- | --- | --- |
| Video de cámara | SD | MEDIA + EDICION | Clipper / Final Cut | Tras verificar; Sony termina con formato en cámara | Uso real |
| Pantalla | Stalker | MEDIA + EDICION opcional | Clipper | Original local liberado tras ACK | Uso real pequeño |
| Fotos | SD | MEDIA; trabajo opcional | Kyū | Tras verificar | Sólo vista previa |
| Audio grabado | SD (H6) | MEDIA + SONIDO | Editor / SoundShop | Tras verificar | Fixtures |
| Dron | SD | MEDIA, con categoría explícita y selección | Atlas, por handoff | Tras verificar | Fixtures; Atlas sin iniciar |
| 360 / acción | SD | MEDIA + trabajo | Clipper | Tras verificar | Fixtures |
| Entregas | Carpeta de finales | `002_finales` | `subidos` o marca manual Publicado, sin canales | Movimiento/liberación explícitos | UI de publicados y cierre; aceptación física pendiente |
| Música y samples | Carpeta viva | MEDIA, incremental | curado / SoundShop | Nunca | Motor hecho; en la app, sólo `mix` (tandas) y conversaciones |
| Descargas y stems | Proveedor / derivado | Staging, luego colección | Registrar procedencia | Nunca | CLI aislada |
| Material viejo | Carpeta del SSD | MEDIA sin renombrar | Adoptar a proyecto | Liberación explícita | Parcial |

Mezclas en una tarjeta: se resuelven por unidad, como hoy. Nunca se clasifica por marca o carpeta residual; DJI sigue pidiendo categoría.

### Fotos y Kyū

Cada app conserva lo suyo: nüün ingresa y limpia; Kyū criba, revela y exporta, y nunca borra originales.

```mermaid
flowchart LR
  SD -->|plan verificado| M[MEDIA]
  M -->|sources| K[Kyū: cribar y revelar]
  K -->|exportar con recibo| X[Carpeta de entrega]
  X -->|job delivery| F[002_finales]
  K -.->|rechazos, sólo lectura| N[nüün propone descartes o liberación]
```

Orden recomendado: **primero respaldar, después cribar**. Es el más seguro para material de clientes y el que Kyū ya soporta. También puede cribarse antes, porque Kyū lee tarjetas en sólo lectura: sus elegidas alimentarían «Conservar selección».

Falta, por dueño:

| Dueño | Cambio |
| --- | --- |
| Kyū | Implementado: `photo_sources` importa pares RAW+JPG desde `camera_bundle.editable_members`. Falta aceptar con fotos reales. |
| Kyū | Implementado: encuentra el motor instalado mediante el registro de apps y ofrece «Importar desde nüün». |
| Kyū | Exponer un deep link para abrir un proyecto y una lectura de decisiones por `nuun_asset_id` |
| nüün | Botón «Abrir en Kyū» al terminar el ingreso, sólo si Kyū está disponible, y comando estable instalado |
| nüün | «Importar entrega» desde UI y, a futuro, deep link «ingresar esta tarjeta» (pedido por Kyū) |

Los rechazos de Kyū nunca borran por sí solos: nüün los lee y arma un plan revisable. La aceptación con RAW reales sigue pendiente en ambos repos.

### Finales y `subidos`

`002_finales` en el SSD es material en uso: el usuario lo mantiene ahí hasta publicar y entonces lo mueve a su carpeta de publicados (`canal-a/03_subidos`, `blog/subidos`). Sólo eso toca respaldar y después liberar. Inicio y Flujos separan por perfil lo que está por respaldar, lo que espera publicarse y lo que ya está en respaldo. La carpeta se detecta por nombre (`subidos` o `publicados`, con o sin número) y se puede elegir por perfil. Sin carpeta, todo lo que no esté en el respaldo cuenta como por respaldar, pero no se ofrece copiar. La carpeta es la declaración de publicación de la persona; no es evidencia externa ni prueba de respaldo íntegro. También puede marcarse Publicado desde el proyecto sin mover primero a `subidos`.

**Ruta implementada (2026-11-01):** **Mover al respaldo…** arma un plan normal con SHA-256 y, en la misma ejecución, libera el disco de edición con la limpieza verificada de las tarjetas: vuelve a leer cada original, comprueba la copia y lo borra, con registro por archivo. Por defecto mueve, porque respaldar lo publicado es para recuperar espacio; **Conservar en el disco de edición**, en la revisión, lo evita. Mover exige discos físicos distintos y se bloquea si Clipper reporta que usa esos archivos. **Desde el 2026-11-04**, Clipper desconocido o con proyectos offline también conserva el origen; ya no se acepta la excepción anterior.

| En el SSD | En el respaldo |
| --- | --- |
| `canal-a/03_subidos/26-10-27-terra-6-1.mov` | `canal-a/2026/`, con el año del nombre o, si no lo trae, de la fecha de creación, porque un re-export cambia las fechas |
| `canal-a/03_subidos/shorts/…` | `canal-a/shorts/…` |
| `canal-a/03_subidos/thumbnails/…`, con sus `.txt` | `canal-a/thumbnails/…` |

- Un idéntico en el destino se adopta tras verificarlo. Uno de tamaño distinto bloquea el plan y dos finales al mismo destino también.
- Lo que el respaldo del perfil ya tiene en otra carpeta con igual nombre y tamaño no se duplica ni se borra, porque esta operación no lo verificó: el plan lo lista en `already_archived` y se queda en la carpeta.
- Sólo sale lo planeado. Un final que llegue durante la copia se queda y se avisa; las carpetas no se borran.
- El proyecto del catálogo es `finales`, por perfil. No adivina a qué proyecto pertenece cada final y no aparece entre los proyectos rápidos.

**Falta:** «Ya en respaldo» fuera de `subidos` compara nombre y tamaño; liberarlo exige el rehash del plan de liberación, no esta lectura.

**Primera entrega, 2026-11-04:** Proyectos → **Completar y liberar…** vincula finales por selección confirmada, incluidos los ya archivados. Requisitos por perfil/proyecto y declaraciones «ya publiqué» / «ya no habrá más»: `blog` inicia con horizontal; `canal-a`, con horizontal, al menos un vertical y thumbnail. Puede copiar los finales elegidos y liberar raws verificados y renders en una operación revisada. Inicio recuerda **Falta liberar trabajo** tras guardar un cierre completo pendiente. Terminar por sí solo no borra. [Contrato, límites y reanudación](../contracts/project-closeout-v1.md).

### Carpetas vivas: música y samples

Inventario real de SONIDO (9 nov): [music-sonido-inventory-2026-11-09](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/history/music-sonido-inventory-2026-11-09.md).

Las fotos y el video de cámara **no** son carpetas vivas: siguen el respaldo general por tipo que ya aplica [layout.rs](../../engine/crates/nuun-media/src/layout.rs) (`images/`, `rimages/`, `360/images/`, por año y mes). Las selecciones terminadas de fotos son entregas y van a finales, organizadas por fecha y nombre de proyecto.

Una carpeta viva es otra cosa: música, samples o bibliotecas que cambian y se respaldan muchas veces. Es un `source_kind` nuevo, distinto de una tarjeta:

- Conserva árbol y nombres; no aplica el nombrado de cámara.
- Es incremental: usa el [índice](storage-map.md) para copiar sólo lo nuevo o cambiado, con la misma verificación SHA-256.
- Nunca limpia el origen ni propaga borrados: si algo desaparece del origen, se informa.
- «Completar» significa ver qué falta por respaldar y copiar sólo eso.
- curado y SoundShop siguen leyendo sus carpetas; nada cambia para ellas.

También sirve para respaldar bibliotecas FCP o proyectos Clipper, que el planner de hoy rechaza. Una biblioteca se trata como unidad y no se copia mientras su app la tenga abierta.

### Bandeja

Biblioteca → **Bandeja** junta lo que capturan las apps de la suite ([`nu9ve-items-v1`](../../vendor/nu9ve-core/contracts/nu9ve-items-v1.md)): notas, enlaces, ideas y sonidos, con las carpetas `items/<app>/` de todas las apps unidas por `(app, id)` en el motor (`items_inbox`, [`items.rs`](../../engine/crates/nuun-media/src/items.rs)). Se filtra por tipo, perfil y proyecto, se busca por texto y se ocultan los hechos. Cada elemento muestra su origen: la app, el disparador (MIDI, atajo, ventana…) y la hora. Una nota de voz trae su audio, que se escucha ahí o se muestra en Finder, y su transcripción con el modelo que la hizo.

- **Acciones:** marcar hecho, fijar, etiquetar y mover a un proyecto (el selector de proyectos de siempre). Son **anotaciones** de nüün (`kind: annotation`, una por elemento, que se actualiza) y nunca una edición de lo que escribió otra app. Abrir funciona con cualquiera. Borrar sólo aparece en lo propio y purga el registro.
- **Migración:** la primera Bandeja o el primer guardado pasa `bookmarks/v1` del catálogo a elementos `link` una sola vez (`items_migrate`, registrada en `items_migration/v1`). Desde entonces nüün no escribe la clave vieja, que queda como respaldo de sólo lectura hasta que la persona decida borrarla. El perfil de Brave de cada enlace pasa a `body.browser_profile`. `profile_id` queda para el perfil de la suite.
- **QA:** con `--state-dir` o en el sandbox, la carpeta de elementos cuelga de la carpeta de estado. `NU9VE_ITEMS_DIR` la reemplaza.

### Enlaces y tandas en Descargas

Primer corte del 2026-12-01. Descargas es una carpeta de entrada que nüün puede revisar con permiso. El flujo de misiones conserva su revisión propia. Para música, Inicio lista carpetas inmediatas que sólo contienen pistas terminadas, con conteo y revisión de la ruta de trabajo. Una carpeta mixta, anidada o con parciales queda fuera de la sugerencia. El video descargado va a una carpeta hermana con sufijo `-videos`.

1. **Notas rápidas (antes Enlaces).** Desde el 13 dic la entrada rápida guarda lo que se escribe como una nota de nüün (`items_save`, `note` con `input: typed`, con las URL del texto en `links`). Un texto que es sólo una URL se guarda como enlace y una lista pegada de URL, como un enlace cada una. El panel lista todos los tipos (notas, enlaces, ideas y sonidos de cualquier app) con el filtro de tipo; las notas e ideas propias se editan ahí. Para los enlaces: pegar una URL o una lista, guardar título, etiquetas, notas y favoritos, y buscar o abrir cada enlace. Desde el 13 dic cada enlace es un elemento `link` de [`nu9ve-items-v1`](../../vendor/nu9ve-core/contracts/nu9ve-items-v1.md) en `items/nuun/`, y Enlaces es la [Bandeja](#bandeja) filtrada por `link`. Debajo, «En notas» lista las URL que aparecen en notas e ideas de cualquier app, con la nota de origen. «Guardar» las agrega a tus enlaces apuntando a esa nota (`derived_from`). Las etiquetas, el proyecto y «hecho» son anotaciones de nüün. Un mismo dominio puede servir para una referencia o para una descarga. Si la persona lo configura, el enlace se abre en un perfil específico de Brave. La asociación al perfil es local a esa Mac. Como primera entrada basta pegar enlaces. El botón «Guardar en nüün» desde Brave puede usar más adelante el [puente de la suite](https://github.com/nu9ve/inner-core/blob/main/docs/suite-browser.md#5-pieza-a--puente-con-brave).
2. **Preparar una tanda.** Seleccionar enlaces y confirmar por fila «Sólo guardar», «Descargar audio» o «Descargar video» según corresponda. SoundCloud propone `scdl` y YouTube `yt-dlp`. En Ajustes, «Descargadores» muestra si cada herramienta está disponible y permite elegir su ejecutable. El primer corte usa esos dos adaptadores. Cada descarga confirmada produce archivos en la carpeta de la tanda, con el enlace de origen y el resultado por URL. Las fallidas se pueden reintentar por separado. Un video de referencia sigue en Enlaces aunque quede fuera de la tanda.
3. **Pasar al SSD.** En Inicio → Tandas → Destinos de música (el botón de ajustes del panel) se eligen un SSD de trabajo y un respaldo activo, cada uno con su carpeta. «Revisar…» compara por contenido incluso cuando cambian los nombres. «Copiar al SSD y liberar Descargas» autoriza ambos pasos juntos: el motor verifica la tanda completa en el SSD y vuelve a comprobar cada pista justo antes de liberarla. Después, la app mueve a la Papelera del sistema las pistas exactas del plan y el motor confirma (`download_batch_released`) que salieron de Descargas. Desde el 2026-12-01 la app hace este paso: macOS no deja al motor escribir en `~/.Trash` sin acceso total al disco, y así falló `vergalia`. Una pista que no llegó a la Papelera deja la tanda «sin terminar», y aplicarla otra vez la retoma. La carpeta de entrada se retira si queda vacía. Los archivos ajenos al plan permanecen en Descargas. Esta decisión del usuario aplica a tandas de música de Descargas. Las tarjetas conservan sus destinos requeridos y sus reglas de limpieza.

Con el SSD de música elegido, cada tanda es también una fila de [«Poner al día»](#inicio-alrededor-de-poner-al-día--2026-12-01): la revisión de la selección lee su plan y lo muestra (presentes, por copiar) antes de que el lote lo aplique.

Aceptación física pendiente: revisar `vergalia` en la app con SSD1, probar cada descargador con una URL elegida, comprobar dos perfiles de Brave y abrir una tanda por su ruta en curado. El [diseño general de destinos por flujo](suite-disks-flows.md#destinos-por-flujo--propuesta-del-2026-12-01) sigue como propuesta. Este corte configura sólo los destinos de música desde Inicio.

4. **Respaldo de la carpeta de trabajo (2026-12-01, pedido del usuario).** Ya no hay un respaldo por tanda. La carpeta de trabajo del SSD (`SSD1/mix`) y su copia en el respaldo activo (`MEDIA502/003_curado/mix` por omisión) son **una sola carpeta viva**:
   - **Un solo sentido.** SSD → respaldo. Se copia y verifica sólo lo nuevo o cambiado, venga de una tanda o de una edición a mano. Una versión anterior pasa a `003_curado/mix/_nuun/versions/…`. Lo que se borra en el SSD **no** se borra del respaldo y el plan lo cuenta como «ya no está en el SSD». Nada vuelve del respaldo al SSD.
   - **Cuándo.** No hay sincronización en segundo plano. Con los dos discos conectados, Inicio lee por tamaño y fecha qué cambió (`download_batch_archive_plan`, sin leer contenido). Si hay algo, aparece la fila «Respaldar mix» en «Poner al día» con su plan revisado. Si no hay nada, no se guarda plan. Al aplicar una tanda en el lote con el respaldo conectado, el respaldo corre en la misma pasada.
   - **Sin el respaldo.** Las tandas se copian sólo al SSD y Descargas se libera igual. La fila se queda bloqueada con las pistas que sólo están en el SSD («Conecta MEDIA502 para respaldar»), y lo mismo en Flujos → Música.
   - Al aplicar, cada tanda terminada cuyas pistas están en el respaldo, comprobadas por hash, queda `archived`.
   - Falta, y Flujos lo lista: respaldo automático al conectar, y aceptar la primera pasada real a MEDIA502.

### Inicio alrededor de «Poner al día» · 2026-12-01

Pedido del usuario: con la data real Inicio crecía sin control (ocho sesiones Stalker, enlaces, tandas y conversaciones, cada una con su botón) y «Poner al día» dejó de ser el centro. Desde este corte:

- **Sin scroll de página.** Arriba, el panel «Poner al día», siempre visible y resaltado cuando hay pendientes. Su lista crece con las filas hasta un tercio largo de la ventana y luego se desplaza por dentro, con un aviso «N más abajo». Debajo, Stalker a la izquierda y una columna de accesos rápidos a la derecha, cada una con su propio scroll. En ventanas de menos de 860 puntos las dos van en una sola columna que se desplaza bajo el panel. El pie fijo muestra los discos con su espacio, «Elegir fuente…» y «Poner al día · N», el botón principal y el que presiona el verde del controlador.
- **Una fila por pendiente.** Tarjetas (con ver contenido y expulsar), Stalker por biblioteca (sesiones y cuántas tienen proyecto), exports de misiones, finales publicados, copias para editar, cierres, originales locales archivados, operaciones que requieren atención, **tandas de música**, **respaldo de la carpeta de trabajo de música** y las **sugerencias de la suite** (conversaciones por respaldar o copiar, trabajo entre discos). Cada fila tiene su casilla de inclusión, el mismo estado que guarda el borrador del lote, y su acción propia: hace lo que hacía su sección anterior. Las sugerencias se ocultan con × («Ahora no») y el menú contextual ofrece «No volver a preguntar».
- **Qué entra marcado.** Se mantiene la regla del 29 nov: lo claro entra marcado (tarjeta reconocida, Stalker con proyecto en todas sus sesiones, finales con carpeta de publicados) y ahora también las tandas con su SSD conectado y las conversaciones. Lo demás aparece sin marcar. Una tanda entra a la lista en cuanto hay SSD de música elegido. Si el SSD está desconectado, la fila queda bloqueada y lo dice. El respaldo de la carpeta de trabajo aparece cuando hay algo nuevo con los dos discos conectados, o bloqueado mientras queden pistas de tandas sólo en el SSD.
- **Pasos rápidos.** Tandas y conversaciones no necesitan plan de ingreso. En la hoja, al revisar la selección se leen los planes de música y cada fila dice cuántas pistas ya están y cuántas se copian. «Aplicar lote» ejecuta primero esos pasos y luego los planes de ingreso. Sin planes de ingreso, el botón es «Aplicar (N)». Con el controlador, el verde lee primero el plan de una tanda y en la pulsación siguiente la aplica.
- **Stalker compacto.** Muestra las tres sesiones más recientes y «Ver las N». Cada fila ocupa una línea de título y una de proyecto. Los proyectos recientes están en un menú de reloj y guardar, cambiar, ver y quitar son botones cuadrados.
- **Notas rápidas como acceso rápido.** La columna derecha tiene la entrada rápida (una nota, o un enlace si es sólo una URL), los seis primeros elementos sin terminar (fijados primero, luego los enlaces favoritos y después los más recientes; un enlace se abre con su perfil de Brave y lo demás abre el panel expandido con el elemento elegido) y el botón de expandir. Expandido, el gestor completo ocupa la parte de abajo y «Poner al día» queda visible arriba.

Siguen igual las secciones de Ingreso, la revisión de planes y el contrato del lote (`save_all_*`). El agrupado de las copias entre discos en una tarjeta por par (U1.2) pasa a una fila por dirección.

La lista de filas y el botón del pie quedaron reemplazados el 8 dic por una sola fila de chips ([abajo](#inicio-en-una-fila-y-dos-columnas--2026-12-08)). Las reglas de qué entra marcado y de los pasos rápidos siguen.

### Inicio en una fila y dos columnas · 2026-12-08

Pedido del usuario: «Poner al día» crecía mucho y variaba de alto; todos los avisos son el mismo catchup con distintos íconos o flujos y deben ir en una sola fila para dejar espacio al contenido.

- **Una fila de alto fijo** (`CatchupPanel`, 44 pt). Ícono de estado (verde si todo se prepara solo, ámbar si algo pide revisión, rojo si hay bloqueados), un resumen «N se preparan solos · N por revisar · N bloqueados», un chip por tipo (SD, Stalker, misiones, finales, copias para editar, cierres, tandas, conversaciones, copias entre discos, planes guardados, actividad) y el botón «Poner al día · N» (o «Retomar lote…»), que es lo que presiona el verde. El agrupado y el resumen son puros y probados: [`CatchupChips`](../../native/Nuun/Sources/NuunCore/CatchupChips.swift).
- **Cada chip** lleva su ícono, nombre y conteo (`2/3` si sólo una parte va en el lote), el color del peor estado de sus filas y la `PadBadge` de cada fila (hasta tres) con el Launchpad conectado; se resalta cuando un pad toca una de sus filas (`controllerHighlight`). «Se prepara solo» es lo que el recorrido arma sin visita: pasos rápidos, planes ya en el lote, finales, cierres y Stalker con todas sus sesiones etiquetadas. Bloqueado incluye un paso cuyo último intento falló.
- **Un clic abre el recorrido en ese tipo**: la página de su primera fila marcada (o la primera sin bloquear, que entra al recorrido; «Saltar este» la saca). Lo que corre o no se decide dentro, como antes. Si todas sus filas están bloqueadas abre el arreglo (Flujos, destinos de música); actividad abre Actividad.
- **El menú del chip** conserva lo que hacía cada fila: incluir o no, su acción propia, ver y expulsar una tarjeta, «Ahora no» y «No volver a preguntar» en las sugerencias de la suite, descartar el aviso de una operación. La actualización de la copia de conversaciones ya no pide un diálogo aparte: es un chip y se revisa en el recorrido.
- **Pie.** Ya no repite «Poner al día». En la ventana completa los discos van en la barra de título, así que el pie los muestra sólo en la compacta; queda «Elegir fuente…».
- **Dos columnas** ([`HomeColumns`](../../native/Nuun/Sources/Nuun/HomeWorkspaceView.swift)). A la izquierda los **flujos**: Stalker, Tandas y Conversaciones, cada uno con un chevron que lo pliega a una línea con su resumen y su acción («Preparar lote», «Revisar · N», «Respaldar ahora»); sin pendientes es sólo la cabecera. Stalker abierto con sesiones ocupa el alto que queda y se desplaza por dentro. A la derecha los **controles**, solos en su columna: Luces y Enlaces como widgets.
- **Expandir.** Enlaces se comporta como Luces: expandido ocupa todo el contenido, sin la cabecera de Inicio ni «Poner al día»; «Volver a Inicio», Esc o el rojo del controlador vuelven (con Enlaces abierto, el verde y los pads de pendientes no actúan).
- **Una cabecera para los cinco paneles** (`HomeSectionHeader`): símbolo, título, resumen o conteo, acciones y, en los flujos, el chevron.
- **La disposición se guarda** según [nu9ve-workspace-v1](../../vendor/nu9ve-core/contracts/nu9ve-workspace-v1.md) con `Nu9veWorkspace` (`WorkspaceModel` y `DefaultsWorkspaces`, clave `nuun.workspace.v1.home.inicio`; en QA otra suite de preferencias): el reparto de ancho entre columnas (el divisor se arrastra, doble clic iguala), el orden, los paneles ocultos y los plegados por la persona (`options.collapsed`). El menú «Paneles» de la cabecera muestra u oculta cada uno y restablece la disposición. Una ventana baja pliega Conversaciones y luego Tandas (Enlaces en la derecha) sólo hasta que el resto cabe, sin guardarlo; bajo 860 pt va una sola columna. Una disposición guardada con otra forma vuelve al preset conservando ocultos y plegados. Las reglas son puras y probadas: [`HomeWorkspace`](../../native/Nuun/Sources/NuunCore/HomeWorkspace.swift).
- **Decisión abierta.** Los paneles no se arrastran de una columna a otra ni se reordenan aún desde la vista: cada columna admite sólo sus tipos, como pidió el usuario, y el orden se cambia sólo restableciendo. El mosaico común con su marco y cabecera (`MosaicWorkspaceView`) no se usa porque los paneles de Inicio necesitan alto natural y plegado a una línea, que el contrato no describe.

### Inicio por pendientes · 2026-12-17

Reemplaza la columna de flujos de arriba (U8, [revisión](ux-review-2026-12-17.md#2-inicio-todo-lo-que-tiene-algo-que-hacer-es-principal)). Los flujos son Stalker, Finales, Tandas y Conversaciones. Sólo tienen panel los que tienen algo que hacer, del más urgente al que se prepara solo, y comparten el alto: cada uno lista las filas que caben (`HomeWorkspace.rowBudget`). Los demás quedan en la línea «Al día», y su panel se abre en un popover. Ya no hay un panel que llene la columna ni plegado por ventana baja en esta columna: si no cabe ni una fila por panel, la columna se desplaza. Luces y Notas rápidas siguen igual. [STATUS](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-12-09_2026-12-17.md#inicio-por-pendientes-u8--2026-12-17)

### Por acomodar

`0000_acomodar` es un cajón de cosas que aún no tienen lugar. No se reorganiza ni se respalda por defecto. Se revisa desde [Discos](storage-map.md#por-acomodar), carpeta por carpeta, con tres salidas:

| Resultado | Qué significa | Acción |
| --- | --- | --- |
| Ya lo tengo | Hay copia idéntica en el respaldo, aunque tenga otro nombre | Revisar liberación |
| Sirve | Sólo existe aquí y vale la pena | Asignar proyecto y respaldar |
| Ya fue | No sirve | Descartar, con confirmación y sin pasar por el respaldo |

La fase 1 ya responde «ya lo tengo»; las otras dos salidas llegan en las fases 3 y 4.

### Drones y Atlas

Selección por vuelo con «Conservar selección»; pares JPG+DNG juntos. Atlas es dueño de GPS, vuelos y derivados: nüün entrega por handoff y nunca dispara procesamiento por montar un disco. Los derivados de Atlas sólo cuentan como regenerables si Atlas o la persona lo declaran.

## Flujos

Pestaña principal por decisión del usuario (2026-11-01), en lugar de una sección de Ajustes: va a crecer y necesita espacio para entenderse. **Implementado:** vista de sólo lectura con los flujos actuales dibujados como bloques y líneas, con los discos reales y un estado honesto por bloque (automático, lo confirmas en el plan, lo haces tú, aún no disponible). Desde el 8 nov la receta efectiva ([`nuun-recipe`](../../engine/crates/nuun-recipe/src/lib.rs): familias de tarjeta, dispositivos por EXIF, tags de modelo, flujos de misión) se lee por `recipe` y Flujos la muestra en «Lo que reconoce»; el registro de dispositivos confirmados existe (`confirm-device`). Desde el 3 dic los bloques de cada flujo salen de la receta: `flows` en la plantilla, validados y completados por [`nuun_recipe::flows`](../../engine/crates/nuun-recipe/src/flows.rs) y devueltos por `recipe`; la app sólo agrega discos, cuentas y ajustes en vivo. **Sin implementar:** editar la receta desde la app (la frase y la edición de bloques, abajo) y que el Ingreso de la app planee a través de un flujo (el motor ya lo hace con `plan {"flow": …}`).

Tres niveles sobre un mismo dato. Cada uno es opcional y no se necesita el siguiente para usar el anterior.

**1. Por defecto, cero configuración.** Un flujo sugerido por tipo, editable. El Ingreso sigue siendo fuente + proyecto + revisar.

**2. Lista de flujos con una frase.** Cada flujo se activa o desactiva y se lee como una oración cuyos términos son menús:

> Las **fotos** de **tarjetas** se copian a **MEDIA**, **sin copia de trabajo**; al verificar, **limpiar la tarjeta** y **abrir Kyū**.

**3. Vista de bloques**, inspirada en Audio Hijack, pero en línea con ramas y no un lienzo libre:

```text
[Tarjeta] → [Sólo fotos] → [Elegir] ─┬→ [Copiar + verificar: MEDIA] ─┬→ [Limpiar tarjeta] → [Abrir Kyū]
                                     └→ [Copiar + verificar: EDICION]  ─┘
```

| Tipo de bloque | Ejemplos |
| --- | --- |
| Fuente | Tarjeta, Stalker, carpeta, colección |
| Filtro | Por tipo, cámara, fecha, selección manual |
| Copia | Archivo, trabajo (verificar va incluido, no es un bloque) |
| Acción local | Registrar entrega, ofrecer expulsar, abrir app |
| Salida | Limpiar origen, liberar copias |

**Desde el 26 dic el usuario pidió un grafo editable:** el diseño vigente está en [editor de flujos](flow-editor.md). Lo que sigue es la recomendación anterior.

Se recomienda bloques y no un grafo libre porque casi todos estos flujos son lineales con una bifurcación. Se dibujan con SwiftUI, sin dependencias. El lienzo libre sólo se justifica si aparecen flujos reales que no quepan.

**Reglas que no se pueden configurar:**

- Una receta **no ejecuta nada**: produce parámetros para `build_plan`. Plan, digest, revisión y `apply` no cambian, y CLI y app siguen compartiendo el motor.
- Copiar siempre verifica, y la salida sólo puede ir después de verificar todas las copias requeridas. Una receta que lo contradiga no se guarda.
- Los valores resueltos se congelan en el plan, como `profile_routes`. Editar una receta no cambia planes revisados ni copias anteriores.
- Sin destino registrado en línea no hay popup ni lectura profunda.

**Automatización, por receta:** `manual` (por defecto), `preparar` (deja el plan listo al conectar, sin lectura profunda si no hay destinos) y, después de la aceptación física, `copiar` (ejecuta sólo copias). Limpiar y liberar siempre requieren confirmación.

**Perfil y flujo son independientes.** El perfil (canal-a, blog) es el contexto creativo y decide carpetas. El flujo decide qué hacer según el tipo de archivo. Las recetas viven en el catálogo, como los perfiles.

### Editor de Flujos

Propuesta del 30 nov. La vista de bloques de SwiftUI describe los recorridos mediante bloques definidos en la propia vista. El motor ya reúne reglas de reconocimiento en `nuun-recipe`, ofrece un resumen por `recipe` y guarda la referencia y el digest de la receta efectiva en el plan. El primer paso del editor es representar el recorrido que se va a planear con datos que el motor pueda validar.

#### Casos para afinar

| Flujo | Qué falta comprobar o resolver | Qué debería poder expresar el editor |
| --- | --- | --- |
| Cámara de video y Handycam | `nu9ve save` con una SD real y lote mixto Handycam en ventana. Mantener el paso de cámara propio de Sony y la protección del HDD Handycam por USB. | Destinos por rol, selección, conversión y estado «requiere acción en cámara». |
| Fotos y Kyū | Muestra RAW+JPG hasta abrirla en Kyū. Confirmar importación por ruta y comportamiento cuando falta la copia de trabajo. | Unidad RAW+JPG, trabajo opcional, entrega al consumidor y estado de esa entrega. |
| Audio de H6 y música | Vista física de grupos WAV/HPRJ y destino SONIDO. En Ableton, abrir el set del piloto y comprobar sus dependencias antes de ampliar carpetas vivas. | Grupo de grabación, trabajo en SONIDO, respaldo incremental de una carpeta y retención de dependencias. |
| Dron y Atlas | Ingreso con export y expulsión aceptado. Queda el traslado journalizado de fotos con export tardío, mapas cuando cambian rutas, UI de DNG y entrega A77. | Esperar el export, elegir JPG o también DNG para trabajo, y mostrar los derivados o entregas pendientes. |
| 360 y acción | Ingreso real Insta360 X3 completado con el par FreeFrame MP4/LRV agrupado. Queda comprobar miniaturas y abrir una muestra archivada. DJI 360/acción requiere evidencia por cámara. | Detectar por dispositivo y agrupar compañeros sin perder el vínculo entre originales. |
| Stalker y Clipper | Casos reales `recording`, `finalizing` y `recovery`, además del reenlace con dependencias editoriales. | Fuente completa, destino de trabajo, paso de reenlace y bloqueo si falta confirmación del consumidor. |
| Finales y «Poner al día» | e64 completó desde MIDI. Afinar los grupos bloqueados por falta de carpeta de publicados y las corridas mixtas y reanudadas. | Carpeta por perfil, criterio de publicación, acciones seleccionadas del lote y motivo por cada grupo bloqueado. |
| Discos de trabajo, conversaciones y Acumulados | Vuelta entre equipos, sugerencias explicables y retiro revisado de acumulados con recibo. | Dirección y alcance de la copia, diferencia desde el último recibo y revisión de liberación como operación propia. |

Para evidencia y puertas vigentes, consultar [STATUS](../STATUS.md#por-área) y [P2](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#p2--siguientes-flujos-de-producto). El siguiente piloto operativo es una [carpeta viva de música](music-flows.md#m2--carpeta-viva-implementado-2026-11-09). Revisar novedades, versiones y referencias de Ableton en el plan, y comprobar que una segunda lectura queda al día. Para el editor, el primer caso es **un ingreso de cámara** y el segundo, **finales publicados**. El segundo obliga a representar condiciones por perfil y motivos de bloqueo fuera del recorrido de una tarjeta.

#### Configuración y personalización

- **Plantillas y variantes.** Partir de una sugerencia de la app, duplicarla, ponerle nombre, guardar un borrador, activar y restaurar una revisión anterior. Mostrar cuál coincide y por qué cuando varias variantes aplican.
- **Controles básicos.** Elegir origen, tipo y selección, destinos por rol, copia de trabajo, acción posterior y modo manual o de preparación. Las carpetas del perfil se resuelven aparte. Mostrar la ruta efectiva y las excepciones antes de planear. Ver la propuesta de [destinos por flujo](suite-disks-flows.md#destinos-por-flujo--propuesta-del-2026-12-01) para asociar los destinos de la receta a carpetas locales o discos de esta Mac.
- **Bloques e inspector.** La frase y el diagrama editan la misma definición. Cada bloque muestra parámetros, entradas y salidas válidas, requisitos y qué pasa si faltan. Orden, conexiones y condiciones pasan por validación en Rust. Guardar los ajustes visuales del lienzo por separado de lo que cambia el plan.
- **Previsualización.** Probar con una muestra, comparar con el recorrido manual y mostrar destinos resueltos, omisiones, conflictos y acciones que requieren confirmación. Conservar la revisión aplicada junto al plan y sus recibos para poder explicar el resultado después.
- **Portabilidad.** Añadir importación y exportación versionadas después de estabilizar el formato. Al importar, volver a asociar roles y carpetas en cada máquina y revisar la receta antes de activarla.

#### Orden de implementación

1. **Definición y vista de sólo lectura.** Exponer una definición validada desde Rust (hecho el 3 dic: `flows`), dibujarla con la vista actual (hecho) y materializar el plan de ingreso con los mismos parámetros que el recorrido manual (hecho en el motor el 3 dic: [`flow_plan`](../../engine/crates/nuun-media/src/flow_plan.rs); `plan` con `{"flow": id, …}` da el mismo plan, byte a byte, para archivo, trabajo, excepción y limpieza; la app lo usa desde el 26 dic). Cerrar con imágenes sintéticas y paridad del plan para archivo, trabajo, excepción y limpieza.
2. **Edición guiada.** Duplicar, validar, previsualizar, guardar y activar una variante. Probar que un cambio posterior deja intacto un plan ya revisado y que la app y la CLI pueden producir el mismo resultado.
3. **Edición visual avanzada.** Conectar bloques compatibles, inspeccionar ramas, usar teclado y deshacer. Coordinar el componente visual con la propuesta de `Nu9veNodeCanvas` que nace en nove. El modelo de flujo, los planificadores y las políticas de media siguen siendo de nüün.
4. **Extensiones.** Activar preparación y, cuando exista evidencia física, copias automáticas por receta. Agregar más tipos de pasos cuando un caso real los necesite. El plan revisado y la verificación de destinos requeridos siguen gobernando limpieza y liberación.

#### Finales y retiro editorial opcional · propuesta del 2026-12-02

La plantilla de Finales separa tres decisiones: selección definitiva de entregas, respaldo verificado y publicación. Un conjunto de verticales recién exportado se agrupa por proyecto como candidato en «Poner al día». La persona puede respaldarlo aunque siga pendiente de publicar y las copias para publicar se quedan en el SSD. El respaldo de publicados sigue funcionando por su carpeta existente. Los nombres ayudan a agrupar y a encontrar variantes para revisión. La identidad del proyecto, las confirmaciones y los recibos gobiernan los cambios de estado.

- **Nodo opcional «Retirar edición de Clipper».** La receta puede dejarlo apagado, ofrecerlo tras respaldar las entregas definitivas o esperar a que estén publicadas. Se presenta en el mismo plan revisado, con sus efectos y motivos de bloqueo. La variante de respaldo antes de publicación conserva las copias para publicar. Detectar Clipper/neuf permite ofrecer abrir el proyecto o añadir el paso. La capacidad pública de Clipper determina si el paso puede preparar un retiro. [Autoridad editorial y límites](../contracts/project-closeout-v1.md#autoridades-y-alcance).
- **Ejecución del primer corte.** Verificar finales y guardar una copia del manifiesto editorial antes de retirar. Usa el plan, el digest y el recibo públicos de Clipper. Un trabajo activo, una cola, una revisión nueva o dependencias desconocidas bloquean el paso y se muestran en Resultado. Se conservan las comprobaciones de raws y renders. El traslado opcional de la carpeta editorial inventariada a la Papelera permite retirarla de la ruta de trabajo. [Reglas vigentes](../contracts/project-closeout-v1.md#respaldo-antes-de-publicar-y-retiro-de-clipper--2026-12-02).
- **Configuración.** Flujos → Finales muestra la secuencia al centro y los ajustes de retiro al lado cuando hay espacio. También pueden cambiarse en la revisión de cada proyecto. El editor general con nodos editables y el acceso directo a Clipper/neuf quedan pendientes. El primer piloto es un grupo de verticales pendientes de publicar y otro en `03_subidos`, con y sin el paso de Clipper.

## Fases

Cada fase se puede usar por sí sola. Las primeras no pueden perder datos, por lo que pueden avanzar en paralelo a la aceptación física.

| Fase | Entrega | Riesgo | Se acepta cuando |
| --- | --- | --- | --- |
| 0 · Operativa | Ciclo físico pequeño; `coverage --no-hash` de EDICION contra MEDIA; copy de la landing | Bajo | Hay evidencia real en STATUS |
| 1 · Ver | Implementada: navegación, índice y Discos en sólo lectura | Ninguno sobre media | Explica el uso de EDICION sin leer contenido ni recalcular. Falta tu aceptación en la app y analizar MEDIA9 |
| 2 · Cerrar | Proyectos, ciclo de vida, Archivos con disco y tamaño, entregas y publicación en UI, cierre sobre liberación existente | Medio | Un proyecto real pasa de activo a terminado y liberado, y se reabre |
| 3 · Colecciones | `source_kind` colección, «Sólo aquí → respaldar», editables, regenerables, adoptar carpetas | Medio | `0000_acomodar` y la música tienen cobertura incremental |
| 4 · Tipos | Fotos con Kyū, audio, dron, conservar selección y descartes | Alto en descartes | RAW reales, H6 y DJI aceptados en físico |
| 5 · Flujos | Recetas con frase y automatización `preparar` | Bajo | Una receta genera el mismo plan que la UI manual |
| 6 · Extensión | Vista de bloques; descargas y stems en catálogo | Bajo | Según uso real |

La [revisión de app](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/history/app-review-2026-10.md) sigue vigente para DiskArbitration, progreso empujado y agrupación de la grilla; se atienden cuando toquen esas zonas.

## Decisiones tomadas en esta propuesta

Reversibles; se documentan para no volver a discutirlas sin un motivo nuevo.

- Espacio desaparece como pestaña; Actividad pasa a subtab.
- Terminar un proyecto nunca borra.
- Respaldar antes de cribar es el orden por defecto en fotos.
- Bloques en línea antes que lienzo libre.
- Colecciones sin propagar borrados.
- Hasta la fase 3, la decisión por defecto del editable es «conservar en SSD».

## Decisiones del usuario · 2026-10-30

- **Copias:** una en el respaldo y otra opcional en trabajo, que después se puede borrar. La redundancia no es prioridad; más adelante será configurable para quien tenga varios discos. La UI avisa de la réplica única sin insistir.
- **Nube:** posible producto de paga para redundancia y otras funciones, a futuro ([política](replication-policy.md#opciones-futuras-no-decididas)). No forma parte de este plan.
- **Fotos:** se quedan en el respaldo general por tipo. Las selecciones terminadas van a finales, por fecha y proyecto.
- **`0000_acomodar`:** nada hasta verla en el mapa; después, [revisarla por partes](#por-acomodar).

## Decisiones del usuario · 2026-11-01

- **Flujos es una pestaña principal**, con bloques y líneas.
- **Finales:** sólo se respalda y libera lo que está en la carpeta de publicados, en una sola acción y moviendo por defecto. El año de un master sale del nombre y, si no lo trae, de la fecha de creación.
- **Perfil:** `canal-a` sigue como ID y carpeta y `estudio-a` es su nombre visible; no se renombran carpetas. `000_acomodar/estudio-a` se revisa aparte.

## Pendiente de decidir


Destino en MEDIA para música y samples. Se decide al implementar la fase 3, con la carpeta real a la vista.

### Flujos con estado real y mapa de discos · 2026-12-01

Pedido del usuario: Flujos no mostraba el estado de cada flujo ni qué disco usa cada uno. Ahora:

- **Cada flujo muestra:**
  - **Ahora:** las mismas filas de «Poner al día» que le tocan, con su acción o «Resolver» si están bloqueadas. La barra lateral cuenta cuántas tiene cada flujo.
  - **Discos:** los que usa y para qué, conectados o no. Un papel sin disco elegido sale como «Sin elegir».
  - **Falta:** lo que aún no está construido o no se ha aceptado con equipo real. Sigue a la vista hasta que esté hecho, a propósito: los flujos no se vuelven editables ni configurables antes de funcionar. Los bloques del diagrama que no existen siguen punteados («Aún no disponible»).
- **Flujos nuevos:** Música (enlace → tanda → SSD → Papelera y respaldo de `mix`), Conversaciones y Copias entre discos. Carpetas vivas pasa de «Por construir» a «Falta probar»: el motor existe y mix y conversaciones lo usan, pero registrar una carpeta desde la app sigue pendiente.
- **Discos y flujos**, primera entrada de la barra: una fila por disco registrado con su papel y si está conectado, y cada flujo que lo usa y para qué. Un disco sin flujos lo dice. Los papeles sin disco van al final.
- La lista de flujos sigue escrita en la app ([FlowsView.swift](../../native/Nuun/Sources/Nuun/FlowsView.swift)). El estado de «Ahora» y de los discos sale de los mismos datos que Inicio.
