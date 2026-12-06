# Poner al día

## Qué reúne Inicio

| Pendiente | Revisión disponible | Efecto |
| --- | --- | --- |
| SD con video, fotos o audio | Una fuente por tarjeta. El proyecto general sirve de fallback. Ingreso permite asignar proyecto, perfil, país, cámara y copia de edición por unidad | Copia verificada a los destinos elegidos. La limpieza, si está en el plan, respeta la receta de la tarjeta |
| Stalker | Una fuente por biblioteca pendiente. Ingreso muestra bundles completos | Respalda sesiones terminadas. El retiro local sigue los ajustes, las dependencias y el ACK de Clipper |
| Exports de misiones | Revisión existente de Descargas | Incorpora y respalda el registro. Luego se replantean las tarjetas que lo usan. A14 sigue bloqueando la limpieza con fotos pendientes |
| Finales publicados | Un grupo por carpeta y perfil. El plan permite conservar la copia de edición | Respalda entregas y, si está autorizado, libera la copia de trabajo |
| Copias de edición pendientes | Un grupo por proyecto. Abre Biblioteca con los assets seleccionados | Prepara trabajo desde el archivo |
| Cierres y originales Stalker ya archivados | Revisión editorial o de liberación existente | Relee el respaldo y comprueba dependencias antes del retiro |
| Jobs pausados, fallidos o con acción de cámara | Actividad | Reanuda el job existente cuando corresponde. La acción física de cámara conserva su estado propio |

Las carpetas vivas ya registradas se pueden revisar desde el panel. El primer registro de una carpeta y la liberación de colecciones musicales se operan desde sus runbooks. El retiro de raws tiene revisión propia. [Música](music-flows.md) · [Cierre editorial](../contracts/project-closeout-v1.md)

## Recorrido de la primera entrega

Inicio completo usa el espacio libre y estado de los destinos del snapshot. Compacto y selección ofrecen el mismo acceso en la barra. Abrir la selección usa datos ya observados y no escanea tarjetas. Después de elegir una fila, el planeador existente abre esa fuente. «Agregar al lote» conserva el documento original revisado. Se puede volver a por otra fuente y mantener los planes preparados entre sesiones.

«Calcular impacto» consulta Rust para un conjunto de planes de ingreso de SD, Stalker o finales. El resumen muestra el espacio disponible y el estimado posterior por destino. Reserva las copias antes de contar cualquier retiro. Considera el retiro de finales de un disco registrado como potencial. Un retiro condicionado de Stalker o el formato en cámara nunca financian otra copia. La estimación puede sobrecontar archivos que el motor termine adoptando como idénticos.

## Contrato Rust

- `save_all_review {plans: [documento_json_original, ...]}` comprueba digest y registro local de cada plan, identidades de fuentes y destinos, cambios del registro DJI, solapamiento y destinos repetidos. Devuelve IDs en orden, digest del lote y capacidad estimada por volumen. El tamaño total sigue el límite de 16 MiB del RPC one-shot.
- `save_all_apply {plans, digest}` repite la revisión de destinos y ejecuta en serie los planes exactamente en el orden aprobado, con el mismo transfer que el ingreso individual. Cada hijo revalida los archivos, mantiene su journal y conserva su seguimiento de cámara/Clipper. El resultado indica qué hijos se intentaron y sus estados. Si falla o se pausa un hijo, los siguientes quedan por iniciar. La reanudación de un hijo usa Actividad.
- Desde el 2026-11-29 `save_all_apply` acepta `progress_id` (opcional): cada plan de tarjeta o de Stalker del lote escribe en ese único registro de `nu9ve-action-v1`, que no retrocede entre planes. Lo usa el Launchpad ([abajo](#desde-el-controlador--2026-11-29)).
- Los hijos iniciados conservan su estado en el catálogo. La selección y los hijos pendientes se guardan en el borrador local. Misiones, cierres y liberaciones conservan su revisión específica.

## Desde el controlador · 2026-11-29

Fase E2 de los [efectos del controlador](https://github.com/nu9ve/core-history/blob/29daad8/docs/surface-effects-next.md) (§5). nüün es cliente de [`nu9ve-surface-v1`](../../vendor/nu9ve-core/contracts/nu9ve-surface-v1.md) en el Launchpad Pro, con su mapa `controllers/_/nuun.json` (se apaga en Controladores): `catchup.start` («Poner al día») en `pad-1-8`, el paso siguiente (`nuun.confirm`, verde) en `pad-8-8` y volver (`nuun.cancel`, rojo) en `pad-8-1`. Un mapa de la primera build gana verde y rojo sólo si esos pads están libres. El ciclo y el cliente viven en [`CatchupSurface`](../../native/Nuun/Sources/NuunCore/CatchupSurface.swift); lo que hace cada pulsación, en [`ControllerCatchup.swift`](../../native/Nuun/Sources/Nuun/ControllerCatchup.swift).

Decidido por el usuario el 2026-11-29, tras probar la primera build (reemplaza la doble pulsación):

- **El botón** abre «Poner al día» al frente, como el botón de la app, aunque nüün esté al fondo, si el aparato tiene su página.
- **Verde** pulsa el botón principal de lo que se ve, un paso por pulsación: «Revisar selección» → el plan de cada pendiente sin plan (su ingreso con el flujo por omisión: «Continuar al flujo» → «Preparar plan» → «Agregar al lote») → «Calcular impacto» → «Aplicar lote». Sólo se aplica con el impacto en pantalla, y lo aplicado es sólo lo revisado. Desde el 2026-12-06, el verde no aplica mientras quede un paso elegido por revisar: abre su página y avanza de una en una; en la página, el rojo vuelve y los pads de los pendientes son sus opciones, con «Saltar este» después ([lo elegido corre completo](flow-runner.md#lo-elegido-corre-completo--2026-12-06)).
- **Rojo** vuelve un paso. Desde el primero cierra la hoja y deja la vista y el fondo en que estaba nüün. Mientras aplica, pausa.
- Verde y rojo se encienden sólo con la hoja o el ingreso abiertos.
- **Selección por omisión:** se marcan sólo los flujos claros: finales por respaldar, tarjetas que la receta reconoce (con recomendación) y bibliotecas de Stalker cuyas sesiones tienen proyecto. Lo demás se ve desmarcado la primera vez; después vale lo que elija la persona.
- **Efectos:** partículas en Inicio cuando hay pendientes. Dentro de «Poner al día» el pad de Inicio se apaga. El pad de avance indica confirmación, progreso y cierre del lote, o muestra un aviso breve si falla.
- **En la compacta** (30 nov, código local): al abrirse, el aparato sigue la página de nüün si no está fijada con «Session». En Inicio, `pad-1-8` abre «Poner al día». En Entrada y Flujo, el verde inferior es el único control de avance. Se atenúa cuando hay un requisito pendiente y la pulsación ayuda a llegar al campo de proyecto o al aviso de misión. El rojo hace la misma acción que el botón secundario del pie. Durante la copia, el pad superior sólo muestra progreso con `sweep` (agente 0.5.1) o `glow`.
- **Fuentes en Entrada de la compacta:** los seis primeros pads de la segunda fila seleccionan tarjetas o Stalker en el orden de la vista. Los dos últimos desplazan la fila a izquierda y derecha. Brillan cuando hay más fuentes en esa dirección y bajan al llegar al límite. Con más de seis fuentes, también permiten cambiar de página. Seleccionar una fuente inicia la inspección y enfoca el proyecto general si sigue pendiente. El pad superior izquierdo usa el color del tema atenuado y cambia entre compacta y completa. «Cerrar» o el pad rojo descarta la compacta. Se actualiza la fila anterior si coincide con el mapa de fábrica; los mapas personalizados conservan su distribución.
- **Miniaturas en Entrada de la compacta:** en la columna derecha, `pad-3-8` sube y `pad-4-8` baja la galería, debajo de los controles de fuentes. Brillan mientras quede contenido en esa dirección y se atenúan al llegar al límite. El aviso de misión, las fuentes y el proyecto quedan fijos. Si hay un export listo para las fotos pendientes, la acción verde incorpora y relee. La siguiente pulsación enfoca el proyecto si falta o abre Flujo si ya está completo. El mapa anterior de fábrica se migra si los pads nuevos están libres.
- Sin agente (modo directo), nüün abre el aparato y enciende sólo sus botones. Reinicio del agente, aparato que se va o cambia de modo, página y grabación de Stalker: los resuelven el agente y `SurfaceClient` (surface §4.1, §4.2 y §7).

### Pendientes en los pads y rojo en Inicio · 2026-12-04

Decidido por el usuario el 2026-12-04:

- **Pendientes de «Poner al día».** Mientras se ve el Revisar del recorrido, cada fila (las marcadas y «Otros pendientes») es un pad de las filas 3 a 6, de izquierda a derecha y de arriba abajo. El orden es el de la lista al abrirla; al marcar o desmarcar, los demás pads no se mueven. Más de 32: `pad-2-7` y `pad-2-8` cambian de página y brillan si hay más en esa dirección.
- **Color por tipo:** tarjetas azul, Stalker morado, finales naranja, copias para editar cian, cierres y liberaciones amarillo, música y conversaciones rosa, misiones, trabajos y planes sueltos blanco. Marcado a todo brillo, desmarcado atenuado, bloqueado en rojo tenue.
- **Pulsar** marca o desmarca la fila (la misma selección que Inicio), y la fila se resalta un instante. Un pendiente bloqueado parpadea en ámbar y no cambia. La fila 7 queda libre para las chispas del verde y el rojo.
- Los pads de la fila 3 y `pad-4-8` son del mapa de fábrica de Resultado y de las miniaturas; en el Revisar se iluminan y actúan como su pendiente, nunca con su otra acción. Los demás pads tienen su acción `nuun.pending.N`, que un mapa existente recibe sólo donde el control está libre.
- **También en Inicio** (mismo día): la lista «Poner al día» de Inicio va a los mismos pads, en su orden, marcados con sus casillas. Ahí las chispas de pendientes se reducen a un anillo alrededor de `pad-1-8` para que la cuadrícula se lea; `pad-1-8` sigue abriendo «Poner al día».
- **Qué pad es cuál:** con el Launchpad conectado, cada fila de Inicio y del Revisar lleva junto a su casilla un cuadrito del color de su pad con su posición (`3·2`, fila·columna), relleno si está marcada. Sólo para las filas de la página que muestra el aparato.
- **Rojo en Inicio:** atenuado mientras no corre nada. Cierra la compacta o, en la ventana completa, oculta nüün y deja al frente la app anterior.

| Pad | En el Revisar de «Poner al día» |
| --- | --- |
| `pad-3-1` … `pad-6-8` | Pendiente 1 a 32 de la página |
| `pad-2-7` / `pad-2-8` | Página anterior / siguiente |
| `pad-8-8` · verde | Siguiente paso, como antes |
| `pad-8-1` · rojo | Volver, como antes |

### Resultado en el Launchpad · 2026-12-01

| Pad | Acción en Resultado |
| --- | --- |
| `pad-1-8` · verde | Nueva ingesta |
| `pad-3-1` · rojo | Expulsar SD, si sigue montada |
| `pad-3-2` · azul | Abrir biblioteca |
| `pad-3-3` · azul | Abrir actividad |
| `pad-3-7` · verde | Ir a Inicio |
| `pad-8-1` · rojo | Cerrar compacta o volver a Inicio |
| `pad-8-8` · verde | Terminar y cerrar compacta o volver a Inicio |

Los cuatro pads de la fila 3 sólo se iluminan cuando su acción de Resultado
está disponible. Al volver a Inicio se apagan. Allí los pads superiores
conservan sus acciones de «Poner al día» y cambiar el tamaño de la ventana.

Los cuatro pads de scroll repiten al mantenerlos desde el agente 0.5.2 y en
modo directo. Suelta el pad para parar. También se detienen al llegar al borde,
salir de Entrada, perder la página, cambiar el modo del aparato o desconectarlo.
Un agente anterior resuelve un paso por pulsación. El barrido al respaldar una
SD nace en la fila inferior. El mapa agrega las acciones nuevas en controles
libres y respeta las asignaciones personalizadas.

Al extender el flujo, usa el mismo controlador de acciones para la ventana y el
Launchpad. El pad de avance ejecuta un paso de la pantalla visible, y sus luces
siguen lo que está disponible. Una alerta de un requisito debe permanecer junto
a su acción y dejar libre el espacio de las miniaturas. Una acción de navegación
sólo cambia de pantalla. La copia, el retiro y la expulsión se solicitan en sus
propios pasos y se pueden verificar por separado.

## Reapertura y copias sin retiro · 2026-11-15

Rust guarda la selección y los planes pendientes en un único `save-all.json` local con reemplazo atómico. Está fuera de SQLite para que los snapshots de cada copia no repliquen el borrador. Al abrir nüün se recupera el lote. Los ingresos ya iniciados se retoman por su job en Actividad. Una carpeta viva o entrega de trabajo interrumpida queda en el lote y puede volver a revisarse; el motor reutiliza su copia verificada. Tras aplicar, el borrador descarta las entradas atendidas y guarda un solo resumen acotado. Los recibos y journals que todavía sirven para recuperar o reanudar quedan en sus módulos propietarios.

Las copias de edición ahora se pueden preparar por proyecto y agregar al lote. Rust congela el destino, las rutas de trabajo y los recibos de archivo, y vuelve a compararlos bajo el lock de escritura antes de copiar. También se pueden agregar respaldos incrementales de carpetas vivas ya registradas. Cuando la carpeta está al día no se crea un plan nuevo. Al completar un plan de carpeta viva creado aquí, se conservan el índice, el manifiesto y un resumen en vez de la lista de trabajo y sus intenciones de versión.

En Proyectos, «Ver pendientes» filtra por proyecto usando las asignaciones que ya existen. Una SD sin inspeccionar sigue requiriendo selección e inspección explícitas. «Dependencias de Clipper» consulta por ID editorial bajo demanda. Separa cola, fuentes en uso, rutas ausentes en discos conectados y retiros registrados. El plan de liberación sigue siendo quien comprueba respaldo y dependencias para autorizar un retiro.

El export DJI aparece antes de las tarjetas. La selección de pendientes permite incorporarlo dentro de «Poner al día» con una decisión explícita. «Recalcular DJI» vuelve a preparar el plan guardado con sus parámetros originales y muestra el cambio de pendientes y ejemplos de rutas. «Usar el nuevo plan» reemplaza sólo el documento que se comparó. Después se vuelve a calcular el impacto del lote. Los planes anteriores que aún no guardaron los parámetros se revisan desde Ingreso. Si cambia el registro fuera de la app, Rust exige una nueva revisión antes de iniciar el job. Los jobs ya empezados conservan su plan y su journal.
