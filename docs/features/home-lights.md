# Casa / luces en Inicio

Estado: **control desde Inicio en uso con Hue y Kasa** (prueba del usuario, 2026-12-04). El control desde el Launchpad está implementado y el usuario lo aceptó con el aparato y las luces reales el 2026-12-08: el selector de 16 colores y los enchufes. Pedido del usuario: en Inicio, tarjetas por foco o por habitación y una galería horizontal de escenas para poner las luces con un toque; al expandir, la sección completa y configurable. Cliente del contrato [`nu9ve-lights-v1`](../../vendor/nu9ve-core/contracts/nu9ve-lights-v1.md) a través del agente `nu9ve` (capacidad `lights_v1`); el plan de la suite está en [luces en la suite](https://github.com/nu9ve/inner-core/blob/main/docs/lights-next.md).

## Qué se ve

- **Compacta**, en la columna de controles de Inicio, sobre Enlaces ([dos columnas](product-flows.md#inicio-en-una-fila-y-dos-columnas--2026-12-08)):
  - encabezado «Luces» con cuántas están encendidas y el botón de expandir;
  - **favoritos** de nüün. La galería sólo aparece si la app tiene favoritos en `lights_looks`. Un toque aplica el preset. Los demás se consultan desde «Configurar escenas» en Luces expandida;
  - **tarjetas** en dos columnas: una por habitación, zona o grupo de la suite (con miembros que el agente conoce) y una por aparato que no está en ningún grupo. El círculo toma el `preview` del primer miembro encendido; dice brillo, «Apagada» o «No contesta». Un clic prende o apaga (sólo `on`: apagar es sólo apagar, §3). Cuatro a la vista, «Ver las N» para el resto.
- **Expandida** (ocupa el área de contenido y el Launchpad pasa a Luces, con rojo para volver): la misma galería con lápiz en los *looks* de la suite y «Nuevo preset»; cada habitación con su fila de control y la de cada foco. Los rótulos muestran brillo en porcentaje, temperatura en kelvin, color y encendido, según las capacidades. Los deslizadores mandan al soltar; el selector de color espera 150 ms entre cambios, y la cola del agente se queda con el último valor (§7). Desde el agente 0.5.3 (§2, §8): todo se pinta con `shown` (lo que el aparato confirmó más lo que va en camino, `expected`); un `failed` borra lo esperado y avisa (`rejected`: el aparato dijo que no). Un aparato con `writable: false` (un Kasa con KLAP o que el agente no sabe escribir) sale atenuado, sin controles y con el `read_only.message` del agente. Los `skipped` se listan bajo la sección, cada uno con su mensaje, y nunca se muestran como cambiados. Arriba, los puentes sin emparejar con «Emparejar» (`lights_pair`: mientras vuelve `link_button`, nüün dice que pulses el botón del puente y reintenta cada 2 s, hasta 40 s, sin bloquear las demás luces) y el aviso de Red local de macOS cuando el agente lo informa (§10.1).
- **Editor de presets**: nombre, color del botón, transición (las que da la vista) y qué luces entran. Los controles de los focos quedan a mano mientras está abierto el editor. Al guardar un preset nuevo se captura el último estado confirmado de las luces marcadas (por omisión, las encendidas) con `HomeLights.capture`: sólo lo que cada aparato puede, apagada es sólo `{"on": false}` y nunca color y temperatura juntos. Al editar, los estados se conservan salvo «Tomar lo que muestran las luces ahora». Se guarda en la **capa suite** (decisión del usuario del 29 nov: Stalker y nüün editan los *looks* globales) leyendo `lights_library` y mandando el documento entero con `lights_library_write`; transiciones, grupos y campos que nüün no conoce quedan como estaban. Si el archivo de la suite es inválido, nüün no lo sobrescribe y lo dice.

## Reglas que cumple

- **Sin agente, sin `lights_v1`, sin red o sin aparatos, la sección no existe** y Inicio queda como antes (contrato §0 y §8). La vigilancia (`LightsClient.watch`, que espera en el agente con `lights_events`) corre sólo mientras Inicio está en pantalla; sin agente vuelve a mirar su registro cada 20 s y nunca habla con un puente.
- Todo local: ni IPs ni claves en la UI ni en archivos de nüün; nüün no escribe la biblioteca, se la pasa al agente (escritor único, §5).
- En el sandbox usa el agente QA (`EngineEnvironment`); una corrida `--qa-…` sin su propio `NU9VE_ENGINES_DIR` no muestra luces, para que las capturas nunca enseñen las de esta Mac.
- No usa retenciones (`hold`): un toque en Inicio es un cambio que la persona quiere dejar.

## Piezas

| Pieza | Dónde |
| --- | --- |
| Tarjetas, presets, eventos, colores, captura y edición del documento (puro, probado) | `native/Nuun/Sources/NuunCore/HomeLights.swift` (`HomeLights`) |
| Selector y pads del Launchpad | `native/Nuun/Sources/NuunCore/HomeLightPads.swift` y `native/Nuun/Sources/Nuun/HomeLightPadStrip.swift` |
| Estado y llamadas al agente | mismo archivo, `HomeLightsStore` (`@MainActor @Observable`) |
| Vista compacta y expandida, editor | `native/Nuun/Sources/Nuun/HomeLightsView.swift` |
| Dónde vive | `InboxView` (expandida) y `HomeColumns` en `HomeWorkspaceView.swift` (compacta) |
| Pruebas con agente falso | `native/Nuun/Tests/NuunCoreTests/HomeLightsTests.swift` (16) |

## ¿Extensión de la suite o vista fija?

**Vista fija de nüün, encendida por la capacidad del agente.** Razones:

1. Una extensión de la suite ([extensiones §0](../../vendor/nu9ve-core/contracts/nu9ve-extension-v1.md#0-para-qué-y-para-qué-no)) **sólo agrega comandos** al catálogo de una app; no dibuja vistas ni corre código en v1. Tarjetas, deslizadores y un editor no caben ahí.
2. El contrato ya decide que **la biblioteca de *looks* del día a día no es una extensión** (§5); sólo un paquete de *looks* para instalar lo es, y entra en la capa suite, donde esta vista ya lo mostraría sin cambios.
3. El plan de la suite pide a nüün exactamente esto (L2-nüün: editar los *looks* globales), y el permiso real lo da el agente: la sección aparece donde hay `lights_v1` y aparatos, y en cualquier otra Mac no ocupa nada. Es «por extensión» en el sentido que importa —opcional y fuera del camino— sin inventar un mecanismo de vistas enchufables.

Lo que sí encaja como extensión más adelante: acciones `lights.look.select` en el catálogo de comandos de nüün (para el Launchpad o un flujo) y paquetes de *looks* para instalar.

## Control de luces desde el Launchpad

Controla un foco a la vez desde Inicio con el inventario y el estado del agente. En el mapa de fábrica, la fila 7 elige el foco. El último pad abre Escenas y el primero de navegación recorre más focos si los hay. Al elegir un foco con ajustes, el Launchpad presta las filas 3 a 6 al selector. Inicio muestra sólo las tarjetas, con insignias MIDI y el nombre de la selección. Luces expandida ofrece una réplica centrada de la cuadrícula física de 8 × 8.

1. Mostrar el listado de focos en la parte baja de Inicio y, si hay pads libres en la parte baja de su página del Launchpad, asignarlos a los focos alcanzables que admiten escritura. Mostrar junto a cada foco su pad y su estado. Si el agente carece de `lights_v1` o no hay focos controlables, no se asignan pads de luces. Usar posiciones libres también para paginar si hacen falta más.
2. Los pads de luces se ofrecen en Inicio y en Luces expandida, con la página de nüün activa y sin proceso, hoja ni flujo encima. Las asignaciones se pueden inspeccionar y pulsar en la réplica de Luces expandida. En Luces expandida, el recorrido y sus pendientes ceden la ventana y el controlador. Rojo vuelve del selector a Luces y, con el selector cerrado, a Inicio. Al abrir «Poner al día», Ingreso, Resultado u otra vista que use el controlador, se retiran los pads de luces y se cierra el cuadro del foco. Al volver a Inicio libre, reconstruir los pads desde el inventario actual. Respetar siempre los mapeos personalizados y las zonas de grabación de Stalker.
3. Pulsar el pad de un foco abre sus opciones sin cambiar su estado. Las filas 3 y 4 ofrecen 16 colores a un toque en los focos compatibles. Las filas 5 y 6 ofrecen encendido, apagado, brillo, temperatura y los presets que quepan, según las capacidades del aparato. En el selector, las flechas de la fila 7 sólo paginan opciones adicionales cuando se llena la cuadrícula. Una muestra de color o temperatura cambia sólo ese ajuste y conserva el estado de encendido y el brillo. Mientras está abierto el selector se suspenden «Poner al día» y los pads de pendientes. Si el aparato sólo admite encendido y apagado, el mismo pad confirma con verde para encender o rojo para apagar. Rojo en la esquina cancela. Un foco regulable sin color ofrece únicamente sus ajustes compatibles. El rojo vuelve al listado sin aplicar. Los controles de gradiente quedan fuera mientras el contrato sólo informe esa capacidad.
4. En la página del foco, mostrar también sus escenas o presets compatibles. Los presets con estado explícito para ese foco se aplican sólo a él mediante `lights_set`. Una escena Hue que el inventario identifica por habitación o grupo se ofrece en la vista de ese grupo. Para ofrecerla como escena del foco haría falta que el agente pudiera leer y aplicar su estado individual. Mostrar una sección de escenas sólo cuando haya opciones aplicables al foco.
5. Al elegir una acción, volver al listado conservando su página. Volver a comprobar el ID, el alcance y los permisos del foco antes de enviar. Usar `HomeLightsStore` y el agente para reflejar el estado confirmado, el cambio en curso o un rechazo. Si el foco desaparece o se pierde la página del Launchpad, cerrar el cuadro y descartar la selección. La confirmación de color usa la misma conversión CIE xy a sRGB que el inventario del agente, para mantener el color al pasar de una lectura a otra.

En Inicio, los cuatro pads centrales de la fila 8 aplican **0 %, 50 %, 75 % y 100 %** a los focos alcanzables. 0 % apaga y los demás niveles encienden y ajustan el brillo de los que lo admiten. Los enchufes conservan su control individual y pueden participar en un preset donde se hayan incluido expresamente.

**Escenas** muestra Cálida, Neutra y Fría, más los favoritos configurados en nüün. «Configurar escenas» reúne el catálogo, permite añadir o quitar favoritos de la app, y crear o editar presets de la suite. Fijar una escena nativa guarda una referencia en la capa de nüün. Las escenas comunes encienden los focos y usan temperatura o su color equivalente según cada capacidad. Los presets respetan sus destinos guardados. Una escena nativa Hue se elige desde la entrada de su habitación. El agente controla ambos protocolos.

Si una escena o un preset pide encender un foco con color o temperatura, el agente envía también el brillo. Usa el nivel explícito del preset o, en su ausencia, el nivel válido guardado por el foco. Si sólo se conoce el mínimo de reposo o no hay lectura, usa 50 %. [Contrato de estados](../../vendor/nu9ve-core/contracts/nu9ve-lights-v1.md#3-estados-y-lo-que-se-manda)

Aceptado por el usuario el 2026-12-08: elegir un foco y un color en dos pulsaciones sin cambiar de página, y un enchufe. Queda probar un preset y un foco blanco regulable desde el Launchpad. Comprobar que la escena de grupo conserva su alcance, que actualizar un foco deja intactos los demás, y que al abrir «Poner al día» desaparecen los controles de luces y se mantiene la selección del lote.

## Luces de la suite

L2-nüün (decisiones del usuario del 2026-12-15): **Controladores › Luces de la suite** edita los *looks* y grupos de la capa suite y la selección de nüün (`nuun.json`: lo que muestra y sus favoritos), junto a la página de la suite. Aparece sólo con un agente que anuncia `lights_v1`.

- **Borrador y revisión.** Crear, renombrar, reordenar (arrastre) y borrar *looks* y grupos, cambiar color y transición, marcar favoritos y elegidos de nüün y ordenar los favoritos sólo cambia un borrador. «Revisar cambios…» lista lo creado, renombrado, cambiado, movido y borrado; al guardar, el agente lo escribe ([contrato §5 y §5.1](../../vendor/nu9ve-core/contracts/nu9ve-lights-v1.md#5-biblioteca-por-capas)).
- **Orden de la escritura:** primero los *looks* (`lights_library_write` de la capa suite, con grupos, transiciones, `recording` y campos desconocidos como estaban), luego los grupos uno a uno (`lights_group_set`, `lights_group_delete`, `lights_groups_order` sólo si el orden que quedaría difiere) y al final la selección (`lights_library_write` de `nuun.json`, con sus *looks* propios). Así un *look* que deja de nombrar un grupo ya no está cuando se borra el grupo.
- **Sin pisar a otra app:** antes de escribir se vuelven a leer los dos archivos; si difieren de lo leído al empezar, no se escribe nada y se vuelve a leer. Un archivo inválido nunca se sobrescribe. Un `in_use` del agente (un *look* de otra app o perfil usa el grupo) se muestra tal cual; lo anterior a ese paso queda guardado.
- **Un *look* nuevo** toma el estado confirmado de las luces marcadas (por omisión, las encendidas), como el editor de Inicio. «Tomar lo que muestran las luces ahora» sólo se ofrece si el *look* pide aparatos que el agente ve: uno que nombra un grupo, habitación o zona conserva sus estados.
- **No se borra** el *look* de grabación (`recording.look`, lo cambia Stalker) ni un grupo que nombra un *look* del borrador. Un grupo necesita al menos una luz; los ids nuevos salen del nombre (`suite:group:<nombre>`, `<nombre>` para un *look*).
- Piezas: `SuiteLightsLibrary` y `SuiteLightsEditor` en [`SuiteLightsLibrary.swift`](../../native/Nuun/Sources/NuunCore/SuiteLightsLibrary.swift), la vista en [`SuiteLightsView.swift`](../../native/Nuun/Sources/Nuun/SuiteLightsView.swift); pruebas con agente falso en carpetas temporales en `SuiteLightsLibraryTests.swift` (7); el editor no está en el [catálogo de pantallas](../development.md#catálogo-de-pantallas) (las luces de Inicio sí, sin agente ni luces de esta Mac).

## Equipos del hogar para Navi (propuesta, 2026-12-17)

**Problema.** Navi en el iPhone no puede descubrir los Kasa: iOS bloquea toda difusión UDP sin el permiso de multicast de Apple (`com.apple.developer.networking.multicast`), que Navi no tiene. Por eso «Buscar» no encuentra nada nuevo y cada foco se agregó por IP. La regleta KP303 (izquierda, centro, derecha) no aparece, aunque nüün la controla. El receptor de Navi en la Mac no cambia esto: la ruta **Luces → iPhone** habla directo con cada aparato y no pasa por la Mac.

**Quién sí puede buscar.** El agente de la suite en la Mac descubre desde cada interfaz con `nu9ve-kasa` (UDP 9999 y 20002, pregunta repetida) y guarda lo encontrado en `lights-kasa.json`; el puente Hue lo encuentra por mDNS. nüün ve ese inventario por `lights_v1`.

**Propuesta: nüün le pasa a Navi el directorio del hogar.** Sólo lo necesario para que Navi ofrezca el aparato y lo verifique él mismo:

```json
{"kind": "x-nuun.home_device", "title": "Regleta",
 "body": {"protocol": "kasa", "device_id": "8006…", "address": "192.168.68.110", "subnet": "192.168.68.0/22",
          "model": "KP303(US)", "outlets": ["Izquierda", "Centro", "Derecha"], "seen_at": "2026-12-17T21:40:00Z"}}
```

- **Sin secretos.** Nunca la clave del puente Hue ni credenciales de TP-Link; Navi empareja Hue con su propio botón. La dirección es privada de la red de casa y viaja sellada con la llave del espacio.
- **Navi verifica, no confía.** Sólo ofrece los de su misma subred; antes de guardarlo pregunta `get_sysinfo` por TCP 9999 y exige el mismo `device_id`, como ya hace al recuperar un foco que cambió de IP.
- **Dos caminos, el mismo elemento.** En la red de casa, por el enlace local del receptor (sin nube). Fuera, por la fuente `items/nuun/` del agente (K5a), cuando exista. nüün escribe el elemento sólo si la persona lo activa («Compartir los equipos del hogar con Navi»).
- **El tipo** queda como `x-nuun.home_device` mientras sólo nüün lo escriba; si el agente lo publica directamente, sube al core en `nu9ve-lights-v1` como una vista del inventario.

**Decisión (2026-12-17): Navi busca solo.** Al abrir Luces o pulsar «Buscar», Navi pregunta por UDP 9999 a cada dirección de su subred Wi-Fi (hasta 1022, o su /24 en redes mayores), por unidifusión, que no necesita el permiso de multicast. Así Navi funciona completo sin nüün. Esta propuesta queda como complemento: útil fuera de casa, para equipos que no contestan por UDP o si algún día se quita el recorrido. Pedir a Apple el permiso de multicast sigue abierto.

## Pendiente

- Ver el editor de presets y la sección expandida en los skins (la sección expandida y «Configurar escenas» ya se vieron en ventana el 8 dic). El 9 dic se comprobó que los dos KL125 conocidos siguieron listados al cambiar el agente y que el reintento recuperó el descubrimiento. Falta guardar un preset nuevo con la biblioteca real. [Prueba con agente 0.6.9](https://github.com/nu9ve/n-creator-utils/commit/2eaa2b1).
- **Para la sesión del core:** publicar el agente falso de `Nu9veLightsTests` como producto de prueba (como `Nu9veSurfaceTesting`): nüün lo copió en `HomeLightsTests.swift` con su origen. Que los eventos `state` traigan `preview` (hoy nüün lo calcula de `xy`/`mirek`, también para `expected`). `LightsLook` no decodifica `states`, por eso el editor lee el archivo de la capa.
- Aceptar en ventana «Controladores › Luces de la suite» (L2) y guardar una vez contra la biblioteca real.
