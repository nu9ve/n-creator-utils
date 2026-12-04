# Casa / luces en Inicio

Estado: **código hecho, sin probar con aparatos reales** (2026-12-03). Pedido del usuario: en Inicio, tarjetas por foco o por habitación y una galería horizontal de escenas para poner las luces con un toque; al expandir, la sección completa y configurable. Cliente del contrato [`nu9ve-lights-v1`](../../vendor/nu9ve-core/contracts/nu9ve-lights-v1.md) a través del agente `nu9ve` (capacidad `lights_v1`); el plan de la suite está en [luces en la suite](https://github.com/nu9ve/inner-core/blob/main/docs/lights-next.md).

## Qué se ve

- **Compacta**, en la columna de acceso rápido de Inicio, bajo Enlaces (el mismo patrón que [Enlaces y tandas](product-flows.md#enlaces-y-tandas-en-descargas)):
  - encabezado «Luces» con cuántas están encendidas y el botón de expandir;
  - **galería horizontal de presets**: primero los *looks* de la vista de nüün (`lights_looks` con `app: "nuun"`: favoritos, propios, elegidos y los demás de la suite), después las escenas del puente (`hue:scene:*`) ordenadas por habitación. Cada ficha lleva su color (el `color` del *look*, o el `preview` de la habitación cuando la escena está activa) y se marca mientras está activa. Un toque la pone (`lights_look_set` con `look` o `scene`);
  - **tarjetas** en dos columnas: una por habitación, zona o grupo de la suite (con miembros que el agente conoce) y una por aparato que no está en ningún grupo. El círculo toma el `preview` del primer miembro encendido; dice brillo, «Apagada» o «No contesta». Un clic prende o apaga (sólo `on`: apagar es sólo apagar, §3). Cuatro a la vista, «Ver las N» para el resto.
- **Expandida** (ocupa la parte baja de Inicio, como Enlaces): la misma galería con lápiz en los *looks* de la suite y «Nuevo preset»; cada habitación con su fila de control y la de cada foco: interruptor, brillo, temperatura (153–500 mirek) y color, según sus capacidades. Los deslizadores mandan al soltar; el selector de color espera 150 ms entre cambios, y la cola del agente se queda con el último valor (§7). Desde el agente 0.5.3 (§2, §8): todo se pinta con `shown` (lo que el aparato confirmó más lo que va en camino, `expected`); un `failed` borra lo esperado y avisa (`rejected`: el aparato dijo que no). Un aparato con `writable: false` (un Kasa con KLAP o que el agente no sabe escribir) sale atenuado, sin controles y con el `read_only.message` del agente. Los `skipped` se listan bajo la sección, cada uno con su mensaje, y nunca se muestran como cambiados. Arriba, los puentes sin emparejar con «Emparejar» (`lights_pair`: mientras vuelve `link_button`, nüün dice que pulses el botón del puente y reintenta cada 2 s, hasta 40 s, sin bloquear las demás luces) y el aviso de Red local de macOS cuando el agente lo informa (§10.1).
- **Editor de presets**: nombre, color del botón, transición (las que da la vista) y qué luces entran. Un preset nuevo toma lo que muestran ahora las luces elegidas (por omisión, las encendidas) con `HomeLights.capture`: sólo lo que cada aparato puede, apagada es sólo `{"on": false}` y nunca color y temperatura juntos. Al editar, los estados se conservan salvo «Tomar lo que muestran las luces ahora». Se guarda en la **capa suite** (decisión del usuario del 29 nov: Stalker y nüün editan los *looks* globales) leyendo `lights_library` y mandando el documento entero con `lights_library_write`; transiciones, grupos y campos que nüün no conoce quedan como estaban. Si el archivo de la suite es inválido, nüün no lo sobrescribe y lo dice.

## Reglas que cumple

- **Sin agente, sin `lights_v1`, sin red o sin aparatos, la sección no existe** y Inicio queda como antes (contrato §0 y §8). La vigilancia (`LightsClient.watch`, que espera en el agente con `lights_events`) corre sólo mientras Inicio está en pantalla; sin agente vuelve a mirar su registro cada 20 s y nunca habla con un puente.
- Todo local: ni IPs ni claves en la UI ni en archivos de nüün; nüün no escribe la biblioteca, se la pasa al agente (escritor único, §5).
- En el sandbox usa el agente QA (`EngineEnvironment`); una corrida `--qa-…` sin su propio `NU9VE_ENGINES_DIR` no muestra luces, para que las capturas nunca enseñen las de esta Mac.
- No usa retenciones (`hold`): un toque en Inicio es un cambio que la persona quiere dejar.

## Piezas

| Pieza | Dónde |
| --- | --- |
| Tarjetas, presets, eventos, colores, captura y edición del documento (puro, probado) | `native/Nuun/Sources/NuunCore/HomeLights.swift` (`HomeLights`) |
| Estado y llamadas al agente | mismo archivo, `HomeLightsStore` (`@MainActor @Observable`) |
| Vista compacta y expandida, editor | `native/Nuun/Sources/Nuun/HomeLightsView.swift` |
| Dónde vive | `InboxView` (expandida) y `HomeQuickColumn` (compacta) |
| Pruebas con agente falso | `native/Nuun/Tests/NuunCoreTests/HomeLightsTests.swift` (16) |

## ¿Extensión de la suite o vista fija?

**Vista fija de nüün, encendida por la capacidad del agente.** Razones:

1. Una extensión de la suite ([extensiones §0](../../vendor/nu9ve-core/contracts/nu9ve-extension-v1.md#0-para-qué-y-para-qué-no)) **sólo agrega comandos** al catálogo de una app; no dibuja vistas ni corre código en v1. Tarjetas, deslizadores y un editor no caben ahí.
2. El contrato ya decide que **la biblioteca de *looks* del día a día no es una extensión** (§5); sólo un paquete de *looks* para instalar lo es, y entra en la capa suite, donde esta vista ya lo mostraría sin cambios.
3. El plan de la suite pide a nüün exactamente esto (L2-nüün: editar los *looks* globales), y el permiso real lo da el agente: la sección aparece donde hay `lights_v1` y aparatos, y en cualquier otra Mac no ocupa nada. Es «por extensión» en el sentido que importa —opcional y fuera del camino— sin inventar un mecanismo de vistas enchufables.

Lo que sí encaja como extensión más adelante: acciones `lights.look.select` en el catálogo de comandos de nüün (para el Launchpad o un flujo) y paquetes de *looks* para instalar.

## Pendiente

- **Validación con el puente Hue y los Kasa del usuario**, a mano y cuando él lo decida, con el agente 0.5.3 instalado por la build. En la regleta, el nombre «izq» está en la salida 00 pero la lámpara está en «der» (02).
- Mirar la sección en ventana (compacta y expandida, en los skins) e instalar la build; nada de eso se hizo.
- **Para la sesión del core:** publicar el agente falso de `Nu9veLightsTests` como producto de prueba (como `Nu9veSurfaceTesting`): nüün lo copió en `HomeLightsTests.swift` con su origen. Que los eventos `state` traigan `preview` (hoy nüün lo calcula de `xy`/`mirek`, también para `expected`). `LightsLook` no decodifica `states`, por eso el editor lee el archivo de la capa.
- Grupos de la suite (`suite:group:*`) se muestran pero no se crean desde nüün; ordenar favoritos (`selection` de `nuun.json`) tampoco.
