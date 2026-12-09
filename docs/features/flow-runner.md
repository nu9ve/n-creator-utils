# Un solo recorrido para todos los flujos

Las fases 0 a 4b están implementadas. El usuario confirmó el 8 de diciembre que «Poner al día» funciona desde el Launchpad con una SD mientras Stalker graba. Se copió la tarjeta y la captura apareció como pendiente al terminar. [Estado vigente](../STATUS.md#por-área) · [Bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/2026-12-08-recorrido-launchpad.md)

El diseño nació del uso real del 1 de diciembre. Las secciones fechadas conservan el detalle de cada entrega.

## 0 · Primero: «Respaldar mix» falla con «Invalid relative path»

**Qué pasa.** En la M1, con SSD1 y MEDIA502 conectados, la fila «Respaldar mix» muestra `Invalid relative path`. Las preferencias son correctas: `mix` y `003_curado/mix`. La causa está en los nombres de `SSD1/mix`: hay carpetas con `:`, como `lucho/Ambient Dance:L`, `lucho/cheras baile:L` y `lucho/Corridazos:L`. En el Finder se ven con `/`. `rules::relative` rechaza `:` para que las rutas sigan siendo válidas en Windows, y `living::apply` y el plan de la carpeta viva lo aplican a cada ruta.

**Hecho el 2026-12-01, con la opción del usuario:** corregir el nombre, no saltar el archivo. En SSD1 los nombres no cambian. En el respaldo, `:` y `\` se guardan como `_` (`rules::portable`), y el manifiesto (`_nuun/manifest.json`, `archive_path`) conserva el nombre original.
- En macOS, `Root` lee rutas locales con `:` (`rules::relative_local`). `rules::relative` sigue rechazándolo para lo que se escribe en un disco portable.
- Si al cambiar `:` por `_` el nombre choca con otro que ya existe (`a:b` junto a `a_b`), el segundo se queda en el SSD y el plan lo lista en `unsupported`.
- El plan trae `renamed` y `renamed_count`, y la revisión del respaldo los muestra.
- Los errores de ruta ahora nombran la ruta que falló.
- Hay una prueba Rust con fixture: una carpeta con `:`, un archivo con `:` y un choque con un nombre que ya tiene `_`.
- Al revisar el código: en SSD1 hay 16 nombres con `:` y 237 archivos debajo de ellos. Falta la primera pasada real.

## 1 · El problema: cada flujo corre en un sitio distinto

Hoy:
- **Ingreso** (Fuente → Contenido → Destinos → Revisar → Ejecutar) sólo sirve para tarjetas y Stalker.
- **«Poner al día»** es una hoja aparte con su lista, «Revisar selección», «Respaldar carpeta…» y el resumen «Lote: 1 de 1 intentados». No lleva a la vista de revisión ni al progreso del ingreso.
- **Tandas de música y respaldo de mix:** hojas propias (`MusicBatchSheet`).
- **Conversaciones:** se corren desde Ajustes, en ventanas emergentes, mientras la ventana principal queda atrás sin usarse.
- **Copias entre discos, finales y cierres:** cada uno tiene su vista o su hoja.
- **El progreso** a pantalla completa existe sólo para el ingreso. En modo ventana, la vista de ingreso ocupa mucho espacio para mostrar sólo barras, la animación y detalles.

## 2 · La propuesta: «el recorrido»

**Un recorrido, cualquier flujo.** La vista de ingreso pasa a ser *la* vista para procesar flujos, no sólo para importar SDs. Tiene las mismas etapas para todo:

1. **Elegir.** Sólo cuando hace falta: fuente y contenido en tarjetas, proyecto en Stalker.
2. **Revisar.** El plan de cada paso, uno debajo de otro: `PlanReview` del ingreso, el resumen de la tanda, el respaldo de mix, conversaciones, finales y copias de trabajo.
3. **Aplicar.** El progreso común (`ActionProgress` / `ActionSnapshot`) con la animación, un paso tras otro.
4. **Resultado.** Recibos y lo que falló, en su fila.

**Dos formas de entrar:**
- **Un flujo concreto,** como «Revisar tanda» en una fila, en Flujos → «Ahora» o en una tarjeta. Es un recorrido de un solo paso.
- **«Poner al día»,** el botón del pie o el verde del Launchpad. Es un recorrido con los pasos marcados, que entra **directo en Revisar**. La hoja `SaveAllSheet` deja de ser el centro: la selección se hace en la lista de Inicio, que ya tiene casillas.

**Modelo.** Un `FlowRun` en el `Model`, con pasos `[FlowRunStep]`. Cada paso tiene:
- su tipo, que es el `SaveAllItem.Action` actual;
- su estado: por revisar, listo, aplicando, hecho o falló;
- su plan, su progreso y su resultado.

Lo que hoy hacen `runQuick`, `applySaveAllBatch` y `applyMusic` pasa a ser el «aplicar» de cada tipo. El motor no cambia: los mismos `*_plan` / `*_apply`, digests y locks.

## 3 · Ventana: un modo «procesando» intermedio

- **Pantalla completa o ventana a pantalla completa:** la ventana no se transforma. El progreso usa la vista grande.
- **Modo ventana:** al empezar a aplicar, sea con un clic o por MIDI, la ventana se anima a un modo **intermedio 4:3** de 480×360 (al principio se propuso horizontal, de 560×220; el usuario pidió 4:3 para que quepa la animación arriba). Muestra:
  - la animación, el paso actual, la barra y el conteo;
  - «Detalles», pausar y detener.

  No hay mucho que tocar mientras corre, así que no hace falta el espacio del ingreso. Al terminar, vuelve al tamaño anterior en «Resultado».
- **Compacta** (vertical, 440×700): se queda como está, para elegir fuente y destinos.
- **Implementación:** `WindowMode` (`NuunCore/WindowMode.swift`) hoy tiene `compact`, `selection` y `full`. Se agrega `processing`, con animación entre modos al cambiar de etapa. Se respeta un tamaño que el usuario haya elegido.

## 4 · Menos ventanas y hojas sueltas

- Cuando estás en un flujo, se trabaja en **la ventana principal**. Ajustes → Conversaciones sólo configura (colecciones, disco, copia de trabajo). «Respaldar ahora» abre el recorrido en la ventana principal, no una ventana emergente.
- Las hojas `MusicBatchSheet`, la revisión de copias de trabajo y la de finales pasan a ser pasos del recorrido.
- Los popovers de configuración rápida, como Destinos de música, pueden quedarse.

## 5 · Fases sugeridas

| Fase | Qué | Aceptación |
| --- | --- | --- |
| 0 | **Hecho en código:** `:` → `_` en el respaldo, y errores que nombran la ruta | Prueba Rust con fixture; falta que «Respaldar mix» corra en la M1 |
| 1 | **Hecha en código el 2026-12-01** ([FlowRun.swift](../../native/Nuun/Sources/Nuun/FlowRun.swift)); falta aceptarla en ventana. `FlowRun` y la ruta de recorrido: «Poner al día» y «Revisar tanda» entran a Revisar con los pasos rápidos (tandas, mix, conversaciones) | Capturas `--qa-snapshots`; el lote aplica igual que hoy |
| 2 | **Hecha en código el 2026-12-01** ([abajo](#fase-2--progreso-y-modo-procesando)): progreso de la tanda y del mix, «Aplicar» con la vista común y el modo de ventana `processing` | Prueba en ventana y con Launchpad |
| 3 | **Hecha en código el 2026-12-01** ([abajo](#fase-3--elegir-e-ingreso-como-recorrido-2026-12-01)): Elegir dentro del recorrido y el ingreso de tarjeta o Stalker como recorrido de un paso | El ingreso real sigue igual (puertas de [release](../release.md)); falta probarlo en ventana |
| 4 | **4a hecha en código el 2026-12-01** ([abajo](#fase-4--los-pasos-que-faltaban-2026-12-01)): copias para editar, exports de misiones, «Respaldar carpeta…», el lote guardado y «Recalcular DJI» como pasos; `SaveAllSheet` retirada. **4b hecha en código el mismo día:** conversaciones desde Ajustes como recorrido, progreso de la copia de trabajo, copia entre discos y cierre como páginas del recorrido | Ajustes sólo configura |

Mientras tanto, Flujos sigue mostrando «Falta» por flujo ([diseño](product-flows.md#flujos-con-estado-real-y-mapa-de-discos--2026-12-01)). Ningún flujo se vuelve editable ni configurable antes de funcionar y aceptarse.

## Dónde está el código hoy

- `native/Nuun/Sources/Nuun/SaveAllView.swift`: `SaveAllSheet`, `runQuick`, `apply`, `openSaveAllItem`, `saveAllItems`.
- `HomeCatchup.swift`: los pasos rápidos (`planMusic`, `applyMusic`, `runCatchupQuick`), `MusicBatchSheet` y `CatchupPanel`.
- `IngestFlow.swift`: `IngestFlow`, `StepBar` e `IngestFooter`, las etapas que se reutilizan.
- `Actions.swift`: `ActionLine` y la barra de progreso común.
- `ControllerCatchup.swift`: el verde y el rojo del Launchpad.
- `SuiteFlowsView.swift`: Conversaciones en Ajustes.
- `NuunCore/WindowMode.swift` y `Application.swift`: los modos y el cambio de ventana (`changeMode`).
- Motor: `engine/crates/nuun-media/src/living.rs` y `rules.rs`, para la fase 0.

## Fase 1 · primer corte (2026-12-01)

- **Qué entra al recorrido.** «Poner al día · N» del pie de Inicio abre Ingreso en **Revisar** con lo marcado. Las filas de música («Revisar tanda», «Revisar respaldo» en Inicio, en Tandas y en Flujos → Ahora) abren un recorrido de un solo paso.
- **Ruta.** Mientras hay un `FlowRun`, la ruta Ingreso muestra `FlowRunView` (Revisar → Aplicar → Resultado).
- **Cada paso muestra lo suyo:**
  - un paso rápido de música, su plan (`MusicPlanSummary`);
  - un plan de ingreso del lote, su texto de limpieza;
  - un paso sin plan, su botón («Asignar y planear», «Preparar plan»…). Ese botón lleva al ingreso de siempre (`preparing`), y «Agregar al lote» o el rojo desde el primer paso **vuelven al recorrido**, no a la hoja.
- **Aplicar.** Primero los pasos rápidos (`runCatchupQuick`, que encadena el respaldo de mix) y después `save_all_apply` con la revisión `save_all_review` de los planes del recorrido. Resultado dice qué pasó con cada paso. «Volver a Inicio» cierra el recorrido.
- **Completada el mismo día:**
  - **Todos los accesos abren el recorrido:** el pie de Inicio, «Poner al día…» de la barra, «Ver pendientes…» de un proyecto (filtrado por proyecto), el Launchpad y «Agregar al lote» de un ingreso empezado por su cuenta. Se puede abrir vacío.
  - **Elegir dentro del recorrido:** «Otros pendientes» con «Agregar», y × en cada paso para quitarlo. Ambos guardan la misma selección del lote que las casillas de Inicio.
  - **Verde y rojo del Launchpad** (`flowRunControllerStep`). El verde prepara el siguiente paso sin plan, una vez por visita, lee el plan de una tanda y después aplica si todo cabe. El rojo cancela si está aplicando, o cierra el recorrido y vuelve a donde estaba nüün.
  - **La hoja `SaveAllSheet` quedó como «Más opciones…»** (respaldar una carpeta, exports de misiones, el lote guardado). «Histórico Handycam…» está también en el recorrido. La fase 4a pasó esas opciones al recorrido y retiró la hoja.
- **Verificación:** `swift build`, 66 pruebas Swift, inglés sin faltantes y la captura `flow-run-review.png` con `--qa-snapshots` (pasos, otros pendientes, quitar y agregar). Sin instalar: el usuario decidió instalar al completar las cuatro fases. Falta probarlo en ventana y con el Launchpad.

## Fase 2 · progreso y modo «procesando»

Al revisar el código de la fase 1 salieron dos huecos que la fase 2 necesita cerrar:
- «Aplicar» sólo mostraba `ActionLine` en el pie. El §7 de interacción pide que la acción reemplace la pantalla.
- Los pasos de música no tenían un registro de acción que la app pudiera leer.

Se hace en tres commits:

| Paso | Qué | Estado |
| --- | --- | --- |
| a | **Motor:** `download_batch_apply` escribe un registro `nu9ve-action-v1` cuando recibe `progress_id`, y `download_batch_archive_apply` se lo pasa a `living::apply` | **Hecho el 2026-12-01** ([STATUS](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#recorrido-de-flujos-fase-2a-progreso-de-los-pasos-de-música--2026-12-01)) |
| b | **Vista «Aplicar»:** `FlowRun` sabe qué paso corre y en qué lugar de progreso (`.action` o `.conversations`). `FlowRunView` usa `ActionProgressScreen` con «Paso N de M», Detener y los pasos ya hechos marcados | **Hecho el 2026-12-01** ([STATUS](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#recorrido-de-flujos-fase-2b-aplicar-con-la-vista-de-progreso--2026-12-01)) |
| c | **`WindowMode.processing`**, 4:3 (480×360): `ActionTravel` arriba; paso, barra, conteo, «Detalles» (crece hacia abajo con pasos y log), «Vista grande» y Detener. Entra al aplicar, sea con clic o con el verde, sólo si la ventana no está a pantalla completa. Recuerda su marco y no es flotante. Al terminar vuelve al modo y marco anteriores, en «Resultado» | **Hecho en código el 2026-12-01** ([STATUS](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#recorrido-de-flujos-fase-2c-modo-de-ventana-procesando--2026-12-01)); falta probarlo en ventana y con el Launchpad |

**Cómo quedó «Aplicar» (2b):**
- La revisión cede el lugar a `ActionProgressScreen`, que lee el registro del paso en curso.
  - La tanda y el respaldo de mix se leen en `.action`, con el `progress_id` del paso a.
  - Las conversaciones, en `.conversations`.
  - Los planes de ingreso van juntos como un paso, «Planes revisados (N)», porque `save_all_apply` los aplica en una sola llamada.
- En la vista grande, `ActionProgressScreen` centra el contenido y muestra una sola barra. Para un recorrido de varios pasos, `ActionRun` calcula el total y la línea bajo la barra indica el paso en curso y ambos porcentajes cuando se conocen. El modo «procesando» usa el mismo cálculo. El ingreso individual y las páginas de copia o cierre muestran el avance de su propia acción. El respaldo de mix que se encadena tras una tanda suma un paso al vuelo.
- Abajo, una fila de pasos: hecho, falló, en curso o en espera.
- **Detener** y el rojo del Launchpad hacen lo mismo:
  - si el registro del paso dice `cancellable`, lo cancelan;
  - en cualquier caso, no empiezan el siguiente.
- La tanda y el mix no se pueden cancelar a media copia, así que con ellos Detener espera a que termine el paso en curso.
- Queda sin registro «Actualizar copia de conversaciones» (`conversations_export_working`): muestra «Preparando» hasta que el motor lo escriba.

**Cómo quedó el modo «procesando» (2c, ajustado con el usuario el mismo día):**
- `WindowMode.processing` es **4:3**, de 480×360 con mínimo de 420×320. Arriba va el viaje del skin, con espacio para la animación. Debajo van «Paso N de M», el archivo en mano, la barra, el porcentaje, los archivos y el tiempo. Al final, «Detalles», «Vista grande» y Detener.
- **«Detalles» hace crecer la ventana hacia abajo** hasta 640 de alto, conservando el borde de arriba y el ancho (`WindowMode.processingFrame`). Ahí aparecen los pasos, uno por línea, y el log del paso en curso. «Ocultar detalles» la devuelve a su alto. No cambia de modo.
- «Vista grande» o ⌘\ abren la ventana completa sin cortar el paso. En ese caso ya no vuelve sola.
- No es flotante y no entra a pantalla completa. `applyFlowRun` pide el modo al empezar, y `WindowMode.entersProcessing` sólo lo acepta desde la ventana completa que no está en pantalla completa, ni zoom, ni ocupando la pantalla. En esos casos queda la vista grande.
- Siempre abre sin detalles, donde la persona la dejó (`frame.processing`). Al llegar a Resultado vuelve al modo y al marco anteriores.
- La barra superior no repite «Cancelar» ni «Poner al día». El verde y el rojo del Launchpad siguen igual.
- **Propuesta para el core:** un cuarto tamaño de `Nu9veActionProgress`, la tira horizontal. Hoy `FlowRunProcessing` copia la forma de `ActionText.summary`, que es interno. Se extrae cuando otra app lo necesite.

## Fase 3 · Elegir e ingreso como recorrido (2026-12-01)

Corte para que el ingreso real no cambie:
- El motor recibe la misma llamada `apply`, con su registro en `.ingest`.
- La compacta y su mapa MIDI de Resultado quedan como estaban.
- Los planes del lote siguen en `save_all_apply`.

- **Elegir.** Un paso sin plan ya no sale del recorrido. Ingreso se muestra debajo de la barra «Elegir → Revisar → Aplicar → Resultado», con el nombre del paso y «Volver al recorrido» (`FlowRunChoose`).
  - El botón final dice «Agregar al recorrido» y vuelve a Revisar con el plan.
  - «Volver al recorrido», «Cerrar» o el rojo vuelven sin el plan. Lo elegido queda como borrador de la fuente.
- **Ingreso por tu cuenta en la ventana completa.** Una tarjeta o Stalker, al dar «Respaldar y liberar/conservar origen», se aplica como recorrido de un paso (`applyIngestAsRun`).
  - Aplicar usa la vista común: «Respaldando A7IV_64», Detener (el ingreso se puede cancelar) y el modo «procesando».
  - Resultado muestra el `RunStep` de siempre, con Expulsar SD, Biblioteca, Actividad, Inicio, Reanudar y «Volver a revisar».
  - Cualquiera de esas acciones, salvo expulsar, cierra el recorrido y deja Ingreso como estaba.
  - En la compacta y la de selección el ingreso aplica como antes.
- **Pendiente:**
  - probarlo en ventana con una tarjeta real;
  - en Elegir, la barra propia del ingreso todavía muestra su «Resultado», que ahí no se usa;
  - el ingreso de entregas (`delivery`) sigue fuera del recorrido.

## Fase 4 · los pasos que faltaban (2026-12-01)

**4a, hecha en código.** Todo lo que sólo hacía la hoja `SaveAllSheet` («Más opciones…») está en el recorrido, y la hoja se retiró. El botón de la barra, el Launchpad y «Ver pendientes…» ya abrían el recorrido desde la fase 1.
- **Copias para editar** (`work:`): «Preparar copias» lee `save_all_work_plan` en la fila y guarda el plan en el lote. El paso queda «Listo» con archivos, tamaño y disco, y se aplica con los demás planes en `save_all_apply`. Desde Inicio, la fila abre un recorrido de un paso, ya no Biblioteca.
- **Exports de misiones:** «Incorporar exports» (`save_all_incorporate_missions`) en su fila, como en la hoja. Es preparación en Revisar, porque cambia el plan DJI. Sin el disco de respaldo, espera.
- **«Recalcular DJI»** en cada plan con fotos de dron (`save_all_replan_dji`): muestra cuántas cambian, entran o salen, y «Usar el nuevo plan».
- **«Respaldar carpeta…»** junto a «Histórico Handycam…»: `living_plan` de la colección. Si hay algo nuevo, se suma como paso con nuevos, cambiados, tamaño y el aviso de Ableton. Si no, avisa que ya está al día.
- **El lote guardado:** un plan del borrador sin fila propia (una carpeta viva, o una tarjeta que ya no está) es un paso `SaveAllItem.Action.plan`. Aparece en Inicio y en «Otros pendientes», y se aplica con los demás.
- **Resultado** muestra por plan lo que necesita atención: el error, el catálogo sin respaldar, los archivos que cambiaron y los originales retenidos.
- Un paso que desaparece de la lista al terminar (unas conversaciones ya respaldadas) sigue en la fila de pasos y en Resultado (`FlowRun.snapshot`).
- Un cierre, una liberación local o la actividad se abren donde se revisan, y el recorrido sigue abierto.
- **Verificación:** `swift build`, 68 pruebas Swift, inglés sin faltantes y `flow-run-review.png` con un respaldo de carpeta en el borrador. `save-all.png` ya no existe.

**4b, hecha en código el 2026-12-01:**
- **Ajustes → Conversaciones sólo configura.** «Respaldar ahora» (y «Reintentar») traen la ventana principal al frente con un recorrido de un paso en Revisar. «Exportar historial a un SSD de trabajo» también es un paso (`conversations_update` sin `volume_id`). Las filas de conversaciones de Inicio y el panel rápido hacen lo mismo. El respaldo automático («Automático») sigue corriendo solo.
- **Un fallo de conversaciones queda en su paso** («Falló», con el motivo), ya no se marca «Hecho».
- **Motor:** `conversations_export_working` escribe un registro `nu9ve-action-v1` con `progress_id`, que cuenta los archivos copiados y lleva el log (el total no se conoce antes de copiar). La app lo lee en `.conversations`. Prueba Rust con fixture en `working_updates_are_per_device…`.
- **La copia entre discos y el cierre son páginas del recorrido** (`FlowRunPage`), bajo sus etapas y con «Volver al recorrido», en lugar de hojas. Revisan y aplican con su propio plan y progreso, como antes. Fuera del recorrido (Proyectos, la compacta) siguen siendo hojas.
- **Verificación:** `swift build`, 68 pruebas Swift, `cargo test` completo, inglés sin faltantes y la captura `flow-run-workcopy.png`. Sin QA en ventana. Sin instalar.

**Copia entre discos y cierre en «procesando» (pedido del usuario, el mismo día):**
- «Copiar y verificar» de la copia entre discos y «Completar y liberar» del cierre encogen la ventana a `processing` mientras copian (`beginPageProcessing`/`endPageProcessing`), con las mismas reglas: sólo desde una ventana completa que no está en pantalla completa ni ocupa la pantalla.
- Funciona dentro del recorrido (vuelve a su Revisar) y fuera de él: desde Proyectos o la compacta se abre un recorrido sólo para ese paso, que se cierra al terminar.
- La ventana muestra el título («Copiando a SUBSSD», «Completando …»), la barra, el archivo y el registro. Detener sólo se habilita cuando el registro dice que se puede cancelar.
- El estado de la copia entre discos (lo elegido, el plan, el resultado) vive en `WorkCopyRequest` del modelo, para que sobreviva al cambio de ventana. La hoja o página espera mientras la ventana está en `processing` y vuelve con su resultado.
- Verificación: `swift build`, 68 pruebas Swift, inglés sin faltantes y la captura `flow-run-processing-workcopy.png`.

**Lo que queda después de la fase 4:** instalar y probar todo en ventana, con el Launchpad y discos reales.

## Lo elegido corre completo · 2026-12-06

Decidido por el usuario el 2026-12-06, tras un «Poner al día» con la Handycam, los finales de e64, cuatro cierres y las conversaciones: «Aplicar» corrió sólo la Handycam y las conversaciones, y Resultado dejó en blanco las demás filas, sin decir que no se habían tocado. Elegir un paso es querer procesarlo.

- **Guarda** ([`FlowRunGate`](../../native/Nuun/Sources/NuunCore/FlowRunGate.swift)). Cada paso está listo, leyéndose, por preparar, por confirmar, bloqueado o aparte (un job en Actividad). «Aplicar» llega sólo cuando todo lo elegido está listo. Lo que no se quiera se quita con ×. Un bloqueado (finales sin carpeta de publicados) no detiene a los demás.
- **Lo seguro se prepara solo.** Al leer los pasos, el recorrido planea los finales de cada perfil (el mismo plan que «Preparar plan») y los cierres de proyecto (abajo). Lo que sólo copia y verifica queda listo sin visita.
- **Paso a paso** ([`FlowRunSteps.swift`](../../native/Nuun/Sources/Nuun/FlowRunSteps.swift)). Si algún paso necesita a la persona, el botón principal es «Revisar paso a paso · faltan N» y abre la página «Paso 3 de 7» del primero, en el orden del recorrido. Necesita a la persona un paso sin plan (una tarjeta, Stalker, copias para editar: «Avanzar» abre su pantalla y al agregarlo se vuelve a la página) o uno cuyo plan libera espacio, retira una edición de Clipper o manda una carpeta a la Papelera («Confirmar y seguir»). Después va al siguiente; al terminar, la lista con «Aplicar».
- **Las mismas acciones con mouse, teclado o controlador.** Avanzar (Return, `nuun.confirm`, el verde en el Launchpad), Volver (Esc, `nuun.cancel`, el rojo), Saltar este, y cada opción de la página. En el controlador, las opciones ocupan los pads de los pendientes (`nuun.pending.N`) y «Saltar este» va después de ellas. Cualquier controlador con esas acciones mapeadas en Controladores sirve; uno con sólo dos botones avanza y vuelve, y las opciones se cambian con el mouse. Dentro del recorrido, el verde sigue la acción principal (visitar, avanzar, aplicar o cerrar el resultado), no el pie del ingreso manual.
- **Opciones de un cierre** (por omisión, [`ClosureDefaults`](../../native/Nuun/Sources/NuunCore/ClosureDefaults.swift)): las entregas empiezan como en la hoja (la selección guardada, o las sugeridas publicadas o verticales sin archivar). Todas publicadas y «ya son todas» (o todas publicadas y cubriendo cada tipo requerido, aunque nadie lo haya declarado; 2026-12-06) → completar y liberar, retirar la edición de Clipper y la carpeta editorial a la Papelera. Con verticales esperando publicación → completar y liberar y retirar Clipper; la copia de edición de lo no publicado se queda. Sin declarar o con un tipo requerido faltante → sólo respaldar. «Ya son todas las entregas» en un toque declara el proyecto terminado (los requisitos pasan a ser los tipos elegidos si no los cubrían) y enciende lo de terminado. Cada cambio vuelve a planear. «Abrir el cierre completo…» lleva a la hoja para elegir entregas una por una.
- **Finales:** su opción es «Conservar la copia de edición», por paso (empieza con el ajuste de siempre).
- **Resultado:** cada fila dice qué pasó: el estado del job («Respaldo verificado · origen conservado», «… retiro completado»), «Hecho», «Falló», o «Sin aplicar» con la razón (faltaba prepararlo, bloqueado, se detuvo antes). El bloque del lote nombra cada plan con su estado.
- **Límites:** preparar un cierre guarda su selección de entregas en el catálogo (`closure_save`), igual que «Sólo respaldar…» en la hoja; no mueve nada hasta «Aplicar». Las tarjetas se siguen preparando en Ingreso, porque el proyecto y la categoría son por clip; el paso a paso las abre y vuelve.
