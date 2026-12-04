# Adopción por app

Qué parte de cada contrato cumple cada app. Se mudó aquí desde los contratos el 2026-11-16: un contrato cambia cuando cambia la regla, y esta página cuando una app avanza. Así fijar un contrato no deja a una app atrás porque otra registró su adopción.

Cada app actualiza su fila desde su propio repo, con un cambio aquí y su línea en el [CHANGELOG](../CHANGELOG.md). Estas tablas resumen; el estado real está en el repo de cada app y, si difieren, manda el de la app. Las apps no necesitan fijar esta página.

## macos-app-v1

[Apps de macOS de nu9ve v1](../contracts/macos-app-v1.md)

Revisar el código al actualizar; esta tabla no sustituye el estado de cada app.

| Regla | SoundShop 0.27 | nüün 0.2 | Fractos Mac 0.1 | Stalker 0.5 | Kyū 0.1 |
| --- | --- | --- | --- | --- | --- |
| 1 Barra de título | Sí | Sí | Sí: cada material salvo cristal dibuja su barra y sus controles; arrastre con ratón real sin probar | No: Configuración es un `NSWindow` con título y sin toolbar; el panel de la barra de menús no tiene barra. Falta decidir si se declara utilidad sin barra propia | Sí en código (core `de89b01`): Macintosh, Windows 9x y Terminal con `PeriodWindowBar` y los controles de Kyū en su fila; Neón con su barra propia de una fila; los demás skins con la barra y el toolbar del sistema. Sin ver en pantalla |
| 2 Ventana | Sí | Parcial: la pantalla completa recorre clases privadas | Sí, con desvío declarado: `ShellWindow` en vez de `Window`, por las esquinas cuadradas | Sí en código (build 9): mínimo 560×520 y marco recordado con `setFrameAutosaveName`; sin probar tras relanzar | Sí, con desvío declarado: `ShellWindow` de `NuMacShell` en los skins cuadrados, mínimo 980×620 y marco recordado (`KyuMainWindow`); el zoom llena la pantalla útil. Arrastre de bordes y pantalla completa sin probar a mano |
| 3 Temas | Sí | Sí | Sí; contraste probado sólo en los temas por defecto | Sí en código (2026-11-26): `Nu9veTheme` con la identidad «Девять» en Configuración, «Acerca de» y el panel (ver tema) | Sí: `Nu9veTheme`, ocho skins (washi, Neón, Cristal, Grano, Mínimo y los tres comunes), matriz de contraste y los 110 vectores. La época («Con tu color») todavía no está en Apariencia |
| 4 Menús | Sí | Parcial: menú manual sin Servicios, Ocultar otras, Mostrar todo ni Zoom | Parcial: la Ayuda abre la web; interfaz con español base e inglés parcial; menús nativos por revisar; ⇧⌘Q cierra la sesión de la app y es un atajo del sistema | Parcial (build 9): menú principal oculto (`LSUIElement`) con Stalker, Edición y Ventana, visto en la app instalada; ⌘V dentro del campo de proyecto sin probar a mano. `CFBundleDevelopmentRegion` y `CFBundleLocalizations` (`es`). Sin menú Ayuda | Parcial: menús nativos en español con Servicios, Ocultar otras, Mostrar todo, Pantalla completa (⌃⌘F) y Traer todo al frente (2026-11-27); `CFBundleDevelopmentRegion` y `CFBundleLocalizations` (`es`). La Ayuda sólo abre un aviso de atajos (⇧⌘/); sin catálogo de atajos |
| 5 Acerca de | Sí | Sí (2026-11-07): ventana propia con tema y skin, versión copiable, enlaces y `NSHumanReadableCopyright` | Sí, con sello de build (`Nu9veBuildID`) | Sí (build 9): `AboutView`/`AppIdentity` de `NuMacShell` con colores del sistema, sello `Nu9veBuildID`, abierta en la app instalada. Sin prueba que compare la versión del código con el `Info.plist`: la lee del bundle | Sí: `AboutView`/`AppIdentity` con sello `Nu9veBuildID`. La fecha de compilación sale en el formato del sistema, no en español |
| 6 Documentos | Sí | No aplica | No aplica | No aplica | No aplica: un catálogo (`.kyucatalog`) por biblioteca, sin documentos |
| 7 Ajustes | Sí | Sí | Sí: tema, paleta, material, logo, sonido y háptica; sin sincronizar con la cuenta | Sí (build 9): ⌘, en el menú principal y en el del clic derecho. Un solo formulario: «recordar la sección» no aplica | Sí: Apariencia (nu9ve-theme-v1 §4), catálogo e integraciones (comando de nüün) |
| 8 Sistema | Sí, sin pasada completa de VoiceOver | Sí, sin pasada completa de VoiceOver | Parcial: sonido y háptica sin escuchar ni probar con trackpad; sin pasada de VoiceOver | Parcial: permisos al usarlos y aviso al guardar con clic a la carpeta exacta; Reducir movimiento y VoiceOver sin revisar | Parcial: Aumentar contraste = Alto; acceso de sólo lectura a volúmenes con descripciones de privacidad. VoiceOver, Reducir movimiento y transparencia sin revisar |
| 9 Bundle y distribución | Parcial: scripts listos, nunca notarizada, sin actualizador | Parcial: sin notarización ni actualizador | Parcial: firma ad hoc, sin Developer ID, notarización ni actualizador; icono de iOS | Parcial: hardened runtime y firma de dentro hacia fuera sin `--deep`, identidad por `STALKER_SIGNING_IDENTITY`; `LSApplicationCategoryType` y `NSHumanReadableCopyright` (build 9); faltan notarización y actualizador (se actualiza con `install.sh`) | Parcial: firma ad hoc, sin Developer ID, notarización ni actualizador; motor con la std de Homebrew (macOS 26) hasta compilar con rustup |
| 10 Validación | Sí | Sí | Sí: modo QA con capturas y prueba de ventana; falta registro de pruebas físicas | Sí (build 9): `STALKER_QA_ROOT` aísla presets, `library.json`, retitle y biblioteca, y no toca el inicio de sesión (con pruebas); registro de lo no comprobado en `docs/validation.md`. Sin modo de capturas de ventana | Sí: `--qa-snapshot` y `--qa-skins` con catálogo, `HOME` y preferencias aislados. Las capturas se dejan para cerca del release (decisión del usuario, 2026-11-27) |

La columna de Fractos resume su propia tabla (`ios-fractos`: `docs/MONOREPO.md`, «Adopción del contrato de Mac»), leída el 2026-11-10 junto con su código; nadie vio la app corriendo desde esta sesión. Si las dos tablas difieren, manda la de su repo.

**NuMacShell (2026-11-16):** Kyū toma de ahí la ventana cuadrada, los bordes de arrastre, `TitleBarDragArea` y el Acerca de con `AppIdentity`, y borra su `SkinChrome.swift` (`kyu` `77a3449`). SoundBender crea su ventana principal con `ShellWindowHost` (`soundshop` `1cf31e3`). Desde el paso 2 (`29b0e90`) la hace cuadrada con su barra de época en Macintosh, Windows 9x y Terminal, usa `TitleBarDragArea` de aquí y conserva un puente propio, `MainWindowChrome` ([plan](../../soundshop/docs/plans/suite-shell.md)). El de aquí no le basta por cuatro cosas: el documento representado y el estado editado; que cerrar la ventana termine la app; conservar el marco al cambiar de barra; y mostrar el toolbar al **empezar** a salir de pantalla completa.

**Al 2026-11-27, en sus commits:** neuf usa `WindowChromeBridge` en su ventana principal (`isDark: nil`, `minimumBarWidth: 540`) y retira su puente propio (`68fc3c1`, core `b4dee11`). SoundBender pasa a `PeriodWindowBar(singleRow:)` en la principal y suma Época «Con tu color» y modo por skin en Macintosh y Windows 9x (`9bf5b90`, subido; el Original no se comparó todavía byte a byte).

**Barra de época en `NuMacShell` (2026-11-18):** las tres propuestas de ese paso están hechas ([`PeriodWindowBar.swift`](../swift/Sources/NuMacShell/PeriodWindowBar.swift), [CHANGELOG](../CHANGELOG.md)):
- `WindowChromeBridge` muestra el toolbar en cuanto empieza `willExitFullScreen`, lo quita antes de la barra de título y lo devuelve después, y conserva el marco. `ShellWindow.usesSquareCorners` también conserva el marco por su cuenta;
- la barra de los tres comunes: `PeriodEra`, `PeriodBarColors`, `PeriodWindowBar`, `PeriodCaption`, `PeriodWindowControls` con `PeriodWindowControl`, `PeriodBarBackground`, `PeriodRowBackground`, `PeriodGrowBox`, `Win9xBevel`, `ClassicPinstripes`, `WindowHandle` y `WindowHandleReader`;
- `ShellWindowHost.present` y `WindowChromeBridge` avisan de que cambiar la barra o entrar en pantalla completa relanza los `.task` y `.onAppear` de la raíz.

Se partió de la copia de SoundBender, la más factorizada: los controles son un tipo con nombre, ayuda, signo y acción, y la ventana se lee en cada clic. Se le sumaron el fondo de fila y la caja de agarre de Kyū y nüün, que eran iguales entre sí. Las tres copias coincidían en medidas, orden, glifos, fuentes, biseles, rayas y degradado de Windows 9x. Diferían en esto, y el core elige:
- **+ en una ventana fija:** nüün lo quita y SoundBender lo atenúa. El core lo atenúa, porque el contrato quiere × − + siempre visibles (tema §8).
- **Título de Macintosh:** sólo SoundBender lo corta a una línea y a 420 pt. El core también.
- **Ayuda:** el core usa la de SoundBender, con el atajo (`Cerrar ventana · ⌘W`). Nombre y ayuda se buscan como claves en las cadenas de la app, así que las traducciones de la app siguen sirviendo.
- **Terminal sin fila (Ajustes, Acerca de):** nüün ocultaba también los controles. El core deja la fila con × − + y el título, como SoundBender.
- **Colores:** cada copia los sacaba de su paleta. El core los recibe en `PeriodBarColors`, a mano o desde `ThemeRoles` (`canvas`, `surface`, `ink`, `accentText` y el degradado desde `seed`).

Quedan en cada app sus skins propios (Neón de Kyū, Gótico de nüün), `Scanlines`, `NeonGrid`, `SkinAtmosphere` y los diálogos dentro de la ventana. `NuMacShell` depende ahora de `Nu9veTheme`, que las tres apps ya tienen. Los tipos de la app con el mismo nombre (`Win9xBevel`, `WindowHandle`…) tapan a los del core, así que **nada rompe hasta que la app adopte**. Se comprobó compilando un módulo con esos nombres contra el paquete.

Qué cambia cada app para adoptarla (sin hacer; cada una en su sesión, tras `sync-core.sh`):

| App | Borra | Pasa a usar | Cambia a la vista | Comprueba |
| --- | --- | --- | --- | --- |
| **SoundBender** (`soundshop` `8a79f82`, `Sources/SoundShop/PeriodWindowBar.swift`) | `WindowControl`, `PeriodCaption`, `PeriodWindowControls`, `PeriodPromptRule`, `Win9xBevel`, `ClassicPinstripes`; `PeriodWindowMetrics` se vuelve `PeriodEra(skin.shared)` | `PeriodWindowBar(title: session.documentTitle, era:, colors:, drawsRowBackground: false, rowSpacing: 4, window: { shell.window }) { WindowTopBar(…).disabled(modal) }` en la principal. En Acerca de, Ayuda y Ajustes, `showsRow: false` y `zoomEnabled`. Colores a mano: `surface: Theme.panel`, `ink: Theme.text`, `accent: Theme.accent` y el degradado con `win9xCaption(seed:)`. `MainWindowChrome` y `startOnce` se quedan; su `setFrame` tras cambiar la barra ya es redundante | Nada, si los colores coinciden. En Terminal sin fila, el título va a 6 pt de los controles en vez de 10: pasar `rowSpacing: 10` | Las 19 capturas de su QA de shell contra HEAD, byte a byte, y las `aux-*` y `sheet-*` |
| **Kyū** (`kyu` `cd6d1c8`, `apps/macos/Sources/Kyu/SkinChrome.swift`): **adoptado el 2026-11-27** (`kyu` `df14618`, core fijado en `de89b01`). Borró su copia de `Win9xBevel`, `ClassicPinstripes`, `WindowHandle`, `WindowHandleReader` y `WindowGrowBox` (sin uso); `SkinWindowBar` usa `PeriodWindowBar` en los comunes y queda propia sólo en Neón. Sin capturas antes/después: el usuario las deja para cerca del release | `Win9xBevel`, `ClassicPinstripes`, `WindowHandle`, `WindowHandleReader`, `WindowGrowBox` (por `PeriodGrowBox`), y en `SkinWindowBar` `caption`, `barRow`, `windowControls` y los glifos de los comunes | `PeriodWindowBar(title:, era:, colors:) { KyuBarControls() }`, con su margen de 8 pt a cada lado dentro de la fila. `SkinBarBackground` dibuja con `PeriodBarBackground` los comunes. `SkinWindowBar` queda sólo para Neón | Ayuda con atajo; título de Macintosh cortado a una línea | Que `PeriodBarColors(p.roles)` dé sus colores. Usaba `roles.base` para el degradado y `p.surface`, `p.ink` y `p.accentText`; si no coinciden, el init por campos. Capturas de los tres comunes antes y después |
| **nüün** (`n-creator-utils` `f18d6bd`, `native/Nuun/Sources/Nuun/SkinChrome.swift`): **adoptado el 2026-11-26** con el resto de `NuMacShell` (su F3, `62a1c1a`; barra única del core en `e6a5275`). Capturas de QA de los skins antes y después; falta VoiceOver de × − + y aceptarlo en ventana | Lo mismo que Kyū, y `SkinWindowBar` para los comunes | `PeriodWindowBar(…, zoomEnabled: resizable, showsRow: barRow(skin)) { bar }` en `SkinnedWindow`; `PeriodGrowBox` en la esquina. Gótico se queda con su barra | Acerca de muestra + atenuado. En Terminal, Ajustes vuelve a tener × − + y título. Ayuda nueva: sumar las claves `Cerrar ventana · ⌘W`, `Minimizar ventana · ⌘M` y `Ampliar ventana · con Opción: pantalla completa` a sus cadenas en inglés | `PeriodBarColors(palette.roles)` contra su paleta; capturas de skins y VoiceOver de los tres controles |
| **Fractos** | Nada | Recibe el arreglo del puente al sincronizar | El toolbar vuelve al empezar a salir de pantalla completa | Su prueba de ventana |

**Una sola fila (2026-11-26, [tema §8](../contracts/nu9ve-theme-v1.md#8-barras-del-sistema-menús-y-controles)):** `PeriodWindowBar(singleRow: true)` con `periodClearing()` y `periodPlate()`. Nace de nüün, que ya adoptó `NuMacShell` y la época con color (su F3, `62a1c1a`) y usa una sola barra en su ventana principal con su propia copia (`89606dc`, `SkinnedWindow(singleBar:)`, `PeriodClearing` y `PeriodPlate`). **Adoptado el 2026-11-26** (`n-creator-utils` `e6a5275`, core `6718418`): cambió su copia por `PeriodWindowBar(singleRow:)`, `periodClearing()` y `periodPlate()`, quitó el nombre de su fila, usa «Con tu color» por omisión, `defaultDark(era:)` con «Sistema», el marco de Macintosh con `rule` y `AboutView(systemButtonStyle: false)`. Instalada en la M1 (`f65bb6e27f56`); sin aceptar en ventana. Las demás apps con navegación en su ventana principal (SoundBender, Kyū) la adoptan cuando quieran; Ajustes, Acerca de y Ayuda siguen con dos filas. `AboutView(systemButtonStyle: false)` deja los botones al estilo del skin.

Abiertas, de SoundBender (paso 3, `8a79f82`): las alertas del sistema con un común siguen redondeadas, y el contrato las deja así (tema §8, paneles del sistema). `ShellWindowHost.present` no admite `contentViewController` ni cambiar el estilo antes de mostrar la ventana. `PeriodSheetPanel` y `windowSheet` (diálogos dentro de la ventana, como `SkinSheet` de nüün) son candidatos a `NuMacShell`, ya que dos apps los tienen. Ninguna de esas tres entra en este cambio. Kyū y SoundBender todavía no tienen columna en la tabla: la suma su sesión con lo que le falta. **SoundBender la adoptó el 2026-11-18** (`soundshop` `2ab211d`, core fijado en `91531f4`), según su fila de la tabla. 17 de sus 19 capturas salen idénticas byte a byte; las otras dos difieren por el foco, el icono del bundle de prueba o el estado de carga, nunca dentro de una barra de época. Conserva su puente propio, `MainWindowChrome`, porque a `WindowChromeBridge` le faltan tres cosas: el documento representado y editado (`representedURL`, `isDocumentEdited`), una opción para que cerrar la ventana termine la app, y poder leer la ventana (`WindowShellState.window` es interno). Conserva también su `setFrame`, que cubre la vuelta del toolbar al quitar `usesSquareCorners`. Con `drawsRowBackground: false`, la barra no dibuja la raya de acento de Terminal y SoundBender la superpone: puede valer un parámetro aparte. Las cuatro son propuestas, sin hacer.

La columna de Stalker se leyó en su código el 2026-11-18 (`stalker` `9777275`, core fijado en `bcd8d43`) y se actualizó con la build 9 (`d5c48d7`, core fijado en `2f67cc8`), comprobada en la app instalada por System Events; el detalle y el orden de los arreglos están en su [revisión de la suite](../../stalker/docs/2026-11-18-suite-y-prioridades.md#2-contra-macos-app-v1-qué-falta). Clipper y otras apps: sin revisar. Una app adopta el contrato añadiéndose aquí con lo que le falta.

## nu9ve-interaction-v1

[Teclado e interacción de las apps de nu9ve v1](../contracts/nu9ve-interaction-v1.md)

Leído en el código el 2026-11-07, sin probar a mano. Revisar al actualizar. La columna de Fractos se releyó el 2026-11-10 en la app de Mac de `ios-fractos` (`f1a7bcb`).

| Regla | curado | SoundShop | Clipper TUI | nüün | kyu | Fractos | nove · neuf | Stalker |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 Catálogo | Sí (`keyboard.ts`) | Sí, con prueba | Sí (`SHORTCUT_SPECS`), con prueba | No: atajos solo en el menú | Sin revisar | No (Mac): atajos en `AppCommands.swift` y sueltos en pantallas | Sin revisar | No: un atajo global (⌘⇧9, Carbon) y los del menú del clic derecho, sin catálogo |
| 2 Todo por teclado | Sí en la cabina | Parcial | Sí | Parcial: menús, ⌘1…⌘6, pasos de Ingreso | Parcial: cribado con 0–5, P/X/U, flechas | Parcial (Mac): menús, flechas en Trabajo y Calendario; las secciones van en ⌥⌘1… y ⌘1/⌘2 son filtros de Trabajo, no las vistas de la §8 | Sin revisar | Parcial: iniciar y detener con ⌘⇧9; el panel y Configuración sin revisar con teclado |
| 3 Badges y capas | Sí, con capa de Option | Sí en el footer; en los controles sin revisar | Barra de contexto (terminal) | No | Sin revisar | No | Sin revisar | No |
| 4 Ayuda contextual | Sí (footer) | Sí (barra de estado) | Barra de contexto | No | Sin revisar | No | Sin revisar | No |
| 5 Panel de atajos | Pestaña teclado | Sí (⌘/) | Sin revisar | No | Sin revisar | No | Sin revisar | No |
| 6 Remapeo | Sí | Sin revisar | Sin revisar | No | Sin revisar | No | Sin revisar | No: el atajo global es fijo (configurable está en su fase D) |

Una app adopta el contrato añadiéndose aquí con lo que le falta. Primeros pasos sugeridos:
- **nüün:** catálogo a partir de su menú, badges con capa de modificador, línea de ayuda en el footer del Ingreso y ⌘/. En Windows (maqueta, 2026-11-09) ya hay catálogo con pruebas de duplicados y de teclas del sistema, aceleradores y tooltips generados desde él, `AccessKey` en la navegación y panel Ctrl+/; es la referencia para portar el catálogo a la app de Mac.
- **kyu y neuf:** el recorrido completo por teclado de la §10, porque son las apps de edición más densas.

## nu9ve-controls-v1

[Controles por tipo de dato v1](../contracts/nu9ve-controls-v1.md)

Leído en el código el 2026-11-22, sin probar a mano, con los commits de [controles comunes §1](suite-ui.md#1-qué-se-leyó); el detalle por archivo está en su [§2](suite-ui.md#2-inventario-por-tipo-de-interacción). «—» es que la app no tiene ese tipo de dato. Ninguna app usa todavía controles del core: no existen.

| Regla | nüün | nove | curado | SoundBender | kyu | neuf | Stalker | Fractos (Mac) | Atlas |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2 Tema y skins | Sí | Sí | Sí | Sí | Sí: foto sobre gris neutro | No: estilos del sistema | Sí: «Девять» (2026-11-26) | Sí | Parcial: colores propios en CSS |
| 3 Números | — | Parcial: valores exactos y `∅` sí; `NumberBox` y `Slider` sin las reglas de la §3.2 | Parcial: el fino va con ⇧ y pasa a ⌥ | Parcial: perilla sin flechas, Inicio ni rueda; deshacer sin revisar | Parcial: `ParamSpec` del motor y una entrada de deshacer sí; sin fino ni flechas propias | Básico | — | — | — |
| 4 Fechas y tiempo | Parcial: fecha en la zona de quien mira sí; rangos — | Sí: zona, bordes, horario del motor y huecos | Sin revisar | Parcial: regla de tiempo sí; código de tiempo sin revisar | Sin revisar | Parcial: código de tiempo y dos relojes sí; la barra de posición es la del sistema | Básico | Parcial: mes por teclado sí; rango no | Sin revisar |
| 5 Textos largos | — | Sin revisar | — | — | — | Parcial: sin búsqueda | — | Parcial: editor sí; sin ⌘F | — |
| 6 Listas y selección | Sí: dos vacíos | Sí: `DataTable` | Sí: problemas como filtros | Sin revisar | Sí | Sin revisar | — | Sin revisar | Parcial |
| 7 Mapas, imágenes y medios | Sí: Quick Look | Sí: lienzo sin red | Sí: forma de onda | Sí | Parcial: lienzo sí; teclas de zoom sin revisar | Sin revisar | — | Parcial: sin red sin revisar | No: Leaflet de un CDN |
| 8 Voz, seguimiento y gestos | — | — | Sí: seguimiento | Parcial: háptica | Parcial: pellizco | — | — | — | — |
| 9 Estados | Sí: vacíos y desconectado | Parcial: avisos en Windows; sin conexión sin revisar | Sí: faltan y sin conexión | Sin revisar | Sí: fuera de línea | Sin revisar | Parcial: «no disponible» | Parcial: vacío, aviso y cargando; sin conexión no | Sin revisar |
| 10 Accesibilidad | Parcial | Parcial | Parcial: la más anotada | Parcial: acción ajustable | No: 9 anotaciones | Parcial | No: 1 anotación | Parcial | No |

Clipper es una TUI: cumple la §5 (buscar en la transcripción) a su manera, y el resto no aplica. video no tiene interfaz interactiva.

## nu9ve-engine-v1

[Protocolo de un motor detrás de una app v1](../contracts/nu9ve-engine-v1.md)

Leído en el código el 2026-11-16: nüün `4f6b07c`, Clipper `41084ccb`, nove `9935227`. Los casos de motor de [`data/engine-examples-v1.json`](../data/engine-examples-v1.json) se corrieron ese día contra los binarios de nüün y Clipper; nove no, porque su petición todavía no es v1. Qué falta en detalle y en qué orden está en la [§12 del contrato](../contracts/nu9ve-engine-v1.md#12-diferencias-por-app-y-camino-a-v1).

| Regla | nüün (Python y `nuun-engine`) | Clipper (Python y `clipper-core`) | nove |
| --- | --- | --- | --- |
| 1 Transporte | Sí: líneas (`rpc-serve`) y una vez (`rpc`). Los dos motores descartan líneas de más con lectura acotada a 1 MiB. Rust usa el servidor de `nu9ve-engine` | Sí: líneas (`serve`), con `nu9ve-engine` en Rust | Sí: marcos por stdio, socket y pipe; una vez (`call`) |
| 2 Petición e id | Sí: el `id` se lee antes que `method` y sólo vale entero, cadena o `null`. Los dos motores devuelven ids de 350 dígitos exactos en ambos modos (Rust con `raw_value`, sin `arbitrary_precision`). `params` se omite o es un objeto | Sí | No: `request_id`, `protocol` |
| 3 Sobre | Sí en los dos modos. Python conserva `command` en los éxitos de `rpc` | Sí | Paso 1 implementado: los clientes leen el sobre viejo y v1. El motor emite el sobre viejo. |
| 4 `engine_info` | Sí en los dos: `contract`, `protocol` (`nuun-media/1`), `engine`, `version`, `capabilities`, `ported` y `native`, más sus `writes` | Los dos motores incluyen `contract`, `version`, `capabilities` y `queue_views`. Al cliente le falta validar `contract` | No: `hello` |
| 5 `not_ported` | Sí: Rust incluye `reason`, entre ellos `method_unavailable` y `platform_unavailable` | Sí | No aplica |
| 6 Grandes, progreso, escrituras | Progreso por sondeo; escrituras sólo en una vez, sin clave. Cancelar: SIGINT en Mac; **en Windows, un evento con nombre** (`NUUN_CANCEL_EVENT`, `n-creator-utils` `5fa3bf8`), que la §6.2 no nombra, y todavía sin plazo de gracia ni Job Object ([decisión abierta](windows-shared-next.md#2-decisión-abierta-cómo-se-cancela-un-trabajador-en-windows)) | Sí: `data` ya serializado, `request_id`, `write_status` | Parcial: claves e `idempotency_key` sí; una respuesta de más de 1 MiB se pierde |
| 7 Códigos | Sí: `invalid_request`, `invalid_params`, `unknown_method` antes que `read_only` e `internal_error` (antes `operation_failed`), en Python y Rust a la vez | Sí | Parcial: `invalid_json`, `frame_size` |
| 8 Ciclo de vida | Sí | Sí | Sí: `--parent-pid`, `engine_shutdown` |
| 9 Seguridad | Sí (stdio) | Sí (stdio) | Sí: socket `0600` con uid del par; pipe con DACL y PID |
| 10 Sombra | Sí: compara tipos y el registro guarda sólo rutas, códigos, `reason` y tiempos. Quita `not_ported` de `data` antes de comparar (respuesta parcial) | Sí | No aplica: sin oráculo |
| Casos de motor (§11) | 20 de 20 en ambos motores (`7e2f561` en `n-creator-utils`). Gate de macOS con Rust 1.99.1, 23 diferenciales y sombra sobre el catálogo del dorado sin diferencias nuevas. Windows queda en CI | 20 de 20 en los dos, en su CI | Sin medir |

**nove (2026-11-16).** Contrato y ejemplos fijados desde `nu9ve/core@3bab5d6` en `8a7efd6`; lectores de Swift, C#, host del broker y `pipe-call` en `83fd776`. Las pruebas de ambos sobres pasan en Rust y Swift en Mac. Desde `42719f6`, Clippy 1.89 pasa y `.github/workflows/engine.yml` corre el gate de Mac; **Pasos 2 y 3 hechos** (`6ceb214` a `8fb870f`): el motor responde v1 a quien manda `id` y el sobre viejo a quien manda `request_id`, y Swift, el cliente del broker y MCP, `pipe-call` y C# envían `id`. El motor pasa los 20 casos de los ejemplos en modo de marcos. `8fb870f` arregla en un commit aparte las tres pruebas Swift previas (esquema 27, `calendarDefaultZone` opcional) y el formato. El gate de Mac pasa entero con Rust 1.89: fmt, clippy, pruebas, build de release, replay offline, 29 pruebas Swift, `swift format lint --strict` y `sync-core.sh --check`. **En Windows (`39d8c77`, Rust 1.89 MSVC, sin instalar):** pasos 1 a 4 de su guía. Pasan `sync-core.sh --check` (tras fijar LF en la copia), Rust 229/229, Clippy, release, replay offline, los 20 casos del core y C# 72/72; corrigió el sondeo de `pipe::call` que rompía `broker_host`. Faltan la app por named pipe, `pipe-call`, MCP, el lector de Chrome, el segundo plano y la MSIX 0.12.0.53. El paso 4, retirar el sobre viejo, llega con la primera versión de nove que publique estos clientes con C# probado en Windows ([§12.3](../contracts/nu9ve-engine-v1.md#123-nove-transición-con-los-dos-sobres)).

**SoundBender (2026-11-27).** `sb_engine_call` atiende con `nu9ve_engine::respond`, el modo en proceso de la §1, en lugar de `serve_lines` sobre un `Cursor`; una petición vacía es `invalid_request` (`136139c`, core `b4dee11`, subido). Desde `7c0ec9c` atiende también `render_master` por ese camino.

**Cliente Swift `Nu9veEngine` (2026-11-22).** En el core, no en una app: [`swift/`](../swift/README.md#nu9veengine-cliente-de-nu9ve-engine-v1), con lo que cumple en la [§12.4](../contracts/nu9ve-engine-v1.md#124-cliente-de-swift-nu9veengine). Pasa los 20 casos de motor contra su motor de prueba y, con `NU9VE_ENGINE_LIVE_PROBE`, contra `clipper-core serve` de Clipper `910a7291` (release del 21 nov): 20 de 20, más `capabilities` y `project_summary` sobre un proyecto temporal. Las leases de la §6.4 se probaron sólo contra el motor de prueba; contra `clipper-core` piden un proyecto con su mapa publicado. Consumidores: **neuf** desde el 2026-11-27 (`64d5b51`, core `912f0e9`), sobre un `clipper-core serve` vivo por app: lecturas, vistas M8, leases con `EngineLease`, escrituras con `write_status` y export y cola por `clipper-core job` ([su STATUS](../../neuf/docs/STATUS.md#motor-vivo-27-de-noviembre-primera-entrega)).

## nu9ve-fs-v1

[Escritura duradera y acceso a archivos v1](../contracts/nu9ve-fs-v1.md)

| App | Implementación | Alcance |
| --- | --- | --- |
| nüün | `nu9ve-volumes::fs` usa `nu9ve-fs` desde la copia fijada | `Full`, creación exclusiva, reemplazo, rename exclusivo bajo el candado del escritor y lectura de verificación. El motor conserva sus errores y sus comprobaciones de archivos regulares. |
| Clipper | `rpc_writes/fsio.rs` y `rpc_jobs/store.rs` usan `nu9ve-fs` desde la copia fijada | Las escrituras que siguen a Python usan `Plain`. Usa candados exclusivos y compartidos, y sondea el candado del runner. La cola distingue el fallo anterior al rename del fallo de sincronización posterior. |
| Stalker | Swift, sin el crate: `SessionFiles` en `StalkerCore/MediaNaming.swift` (leído el 2026-11-18, `9777275`) | Temporal hermano `.<nombre>.<UUID>.tmp` creado sin sobrescribir, `F_FULLFSYNC` con caída a `fsync`, rename y fsync de la carpeta; rename exclusivo con `renamex_np(RENAME_EXCL)` y conflicto si existe. **Desde el 2026-11-26** (`74b3a8b`): el temporal nace nuevo en `0600` y se escribe, sincroniza y cierra antes del rename; `fsync` reintenta `EINTR`; un fallo al sincronizar la carpeta tras el rename es `renamedNotDurable`; `presets.json` usa escritura duradera en modo `Plain`, para no vaciar la caché del disco mientras se graba. Cierra las dos diferencias de la lectura del 18 nov |
| curado | La exportación XML de rekordbox (`src-tauri/src/rekordbox_xml.rs`) usa `nu9ve_fs::atomic_write` desde la copia fijada (`2fcc0c0`, ADR-035) | `Full`. Mensajes distintos para el fallo anterior y el posterior al rename. `vendor` queda fuera de su workspace de Cargo. |

## nu9ve-json-v1

[JSON canónico, digest, ids y sobre de errores v1](../contracts/nu9ve-json-v1.md)

| App | Implementación | Prueba los vectores | Nota |
| --- | --- | --- | --- |
| nüün | Python `media/common.py` (oráculo) y Rust `nu9ve-json` | Rust: `engine/nuun-engine/tests/json_vectors.rs`, con el crate y los vectores de su copia fijada | El gate compara además el motor con el dorado de Python (`scripts/engine_golden.py --check` y 23 diferenciales en macOS) |
| Clipper | Rust `nu9ve-json` desde su copia fijada, para el sobre de `clipper-engine/1`, `sha256_hex` y `uuid4` (desde el 2026-11-16); su JSON propio sigue en `py.rs`/`pyval.rs` | No todavía: el canónico no lo usa | Compila `serde_json` con `arbitrary_precision` y `preserve_order` (§8) |
| nove | Sobre `{code, message}` propio | — | Ola 3 |

## nu9ve-loudness

[`rust/nu9ve-loudness`](../rust/nu9ve-loudness/), con sus vectores en [data/audio/](../data/audio/loudness-vectors-v1.json). Es una pieza sin contrato: la regla es BS.1770-4 y EBU Tech 3341 y 3342, y los vectores dicen qué número debe salir ([audio §5](platforms/audio.md#5-curado-y-soundbender-pieza-por-pieza)).

| App | Implementación | Prueba los vectores | Nota |
| --- | --- | --- | --- |
| curado | **Fija el crate** (`curado` `e286e93`, core `6d1d85a`): `loudness::integrated` mide con `Meter` sobre el PCM decodificado; el true peak del limitador sigue siendo el suyo | No fija `data/audio` | Sus niveles subieron entre 0,07 y 0,26 LU en su propia comparación (ruido, bombo y bajo, tono de 1 kHz, a 44,1 y 48 kHz), dentro de los 0,04–0,3 LU previstos; lo dice su CHANGELOG. Auto gain conserva −14 LUFS y puede bajar hasta unos 0,3 dB más. Falta escucharlo |
| SoundBender | **Fija el crate** (`soundshop` `9eb4ceb` y `3df4dfb`, core `d3fed8e`); su `loudness.rs`, origen del LUFS del crate, se borró. En Swift sigue `LoudnessMeter`, cada 100 ms y solo a 48 kHz | Con sus 23 dorados: integrado a 5e-5 LU o menos del manifiesto. No fija `data/audio` | Ningún dorado dura 3 s, así que el máximo de corto plazo (aquí cada 10 ms) no está comparado con Swift. El true peak aún no lo usa: lo que falta para el medidor y el limitador está en su `portable-engine.md`. **Más lento que Swift en `d3fed8e`:** 95 ms frente a 64 de `LoudnessMeter` en 3 min estéreo a 48 kHz (su cuarta medición, 2026-11-18). Medido por partes, no era la rejilla de 10 ms sino los filtros, un canal tras otro. El crate de hoy tarda la mitad con los mismos bits ([CHANGELOG](../CHANGELOG.md), 2026-11-18, `f332b48`). SoundBender lo tomó al fijar `bcd8d43` y repitió su medición: 35 ms (`41ab675`, `16ac1c8`, su quinta medición) |
| Clipper | **Fija el crate** desde el 2026-11-22 (`clipper` `0bdd1f74`, core `08744e3`): su motor mide y decide el mastering del master, y la canción de la intro, con `nu9ve-loudness`. `master_audio.py` (FFmpeg `ebur128`) queda en el Python que no se retira | No | Consumidor de medidas, no implementación ([plan](suite-adoption.md)) |

## nu9ve-midi

| App | Implementación | Verificación |
| --- | --- | --- |
| curado | **Fija el crate** (`curado` `8fb7844`, core `1114e02`; vuelto a fijar en `6d1d85a`): `crates/midi` depende de `nu9ve-midi` por la copia fijada, que trae también el perfil físico `data/midi/pioneer-ddj-sb-v1.json`; el preset de `crates/midi/presets/pioneer-ddj-sb.json` pasa a sus IDs. | La extracción reproduce los 18 gestos de la captura CoreMIDI. Falta que el usuario pruebe la build con el DDJ-SB (faders, EQ, jogs, pads, desconectar y reconectar); después, escala del jog, LEDs y soft takeover. |
| Stalker | **`Nu9veMIDI` en Swift**: escribió el target `Nu9veMIDI` (`524b511`, build 12), el puerto línea a línea del crate más luces, mapa, lectura en vivo y CoreMIDI. El core lo subió el 2026-11-27 a `swift/` (`be0cafe`), con sus pruebas y el perfil del Launchpad Pro. **Stalker usa el del core desde `9e45060`** y borró su copia | 29 pruebas en Stalker; en el core, 30 (suma la del mapa de ejemplo). Pasan los vectores del crate y el replay del DDJ-SB. QA con el Launchpad Pro real: conexión, LEDs, grupo de presets, grabar con otra app al frente y marcadores |

## nu9ve-jobs

[`rust/nu9ve-jobs`](../rust/nu9ve-jobs/) y `Engine/OneShotWorker` de [`Nu9ve.Core`](../windows/README.md), desde el 2026-11-26. Sin contrato propio: siguen [motor §6.2](../contracts/nu9ve-engine-v1.md#62-progreso-y-cancelación). Al 2026-11-29 los usan curado y Clipper en macOS; `OneShotWorker`, nadie todavía.

| App | Qué usaría | Estado |
| --- | --- | --- |
| Clipper | Todo `nu9ve-jobs`: es la app de origen (`core/src/rpc_jobs/jobkit/`) | **Hecho el 2026-11-29** (`7b750e89`, core fijado en `99e8752` con `219a51a3`): se borró `core/src/rpc_jobs/jobkit/` (unas 890 líneas) y el motor usa el crate tal cual, sin pedirle cambios. La escala de R7e y el relevo de R7h viven en `rpc_jobs/relay.rs` sobre `Transform` (`with_scale` no hace nada si ya hay un relevo, como hacía `jobkit`); el `Sink` de R7j no cambió. De paso, la publicación del export sincroniza la carpeta después del rename ([fs §3](../contracts/nu9ve-fs-v1.md)). Verificado con la toolchain 1.89.0 (fmt, clippy, 279 pruebas), `sync-core --check` y el dorado entero (60 dominios). Abierta: si también sincroniza el archivo antes del rename |
| nüün | `OneShotWorker` en su cliente de Windows, con `NUUN_CANCEL_FILE` | Sin empezar. Antes de su paso 4 de Windows: cambiar `RunAsync`/`CallCancellableAsync` de `RpcConnection.cs` por `OneShotWorker` y probarlo en el PC |
| curado | `nu9ve-jobs` para Demucs (`stems.rs`) | **Hecho en macOS y Linux** (`e286e93`, core `6d1d85a`): `spawn` y `supervise` con un `Monitor` que lee sus eventos; el watchdog es el propio ejecutable con `--curado-job-watchdog`, atendido en `main` antes de Tauri, y en sus pruebas el binario de test elige una prueba como watchdog porque libtest rechaza opciones desconocidas. El worker recibe `--group` y deja de vigilar stdin. Probado con sus pruebas de stems (cancelar incluido); falta una separación real cancelada (`real_cancel`). Windows conserva su runner |

## nu9ve-py y nu9ve-time

[`rust/nu9ve-py`](../rust/nu9ve-py/) y [`rust/nu9ve-time`](../rust/nu9ve-time/), desde el 2026-11-26, con los vectores de CPython 3.14 de [`data/py-vectors-v1.json`](../data/py-vectors-v1.json). Al 2026-11-30, `nu9ve-py` lo usa Clipper (entero, con `pynum.rs`) y `nu9ve-time` nüün.

Los vectores encontraron cinco diferencias con Python en el código que se mudó, ya corregidas aquí. Clipper y nüün ya las tomaron al adoptar:

- `str.title()`: la sigma final (`"ΣΑΣ"` → `"Σας"`, el código daba `"Σασ"`), las letras en titlecase como `ǅ`, que Python cuenta como letras con caso, y las ligaduras (`ﬁ` → `Fi`), con una tabla de titlecase sacada de Python junto a las de Unicode 15.0.
- `repr(str)` de un carácter no imprimible fuera de ASCII (`\xa0`, `\u200b`): Python lo escapa y el código lo copiaba; ahora es `None`.
- `PurePosixPath('') / 'x'` es `x` (daba `/x`), `PurePosixPath('/') / '..'` es `/..` (daba `//..`) y `PurePosixPath('.').name` es `""` (daba `.`).

| App | Qué toma | Estado |
| --- | --- | --- |
| Clipper | `nu9ve-py` en lugar de `py.rs`, `pynum.rs`, `pyval.rs` (salvo sus constantes), `paths.rs` y la parte de Unicode 15.0 de `unicode.rs`. Sus dos tipos de número (`P` y `Num`) son uno, `Num`, con operaciones `checked_*` que devuelven `None` fuera de ±2**53 | **Hecho el 2026-11-29, salvo `pynum.rs`** (`cb617e6a`, core fijado en `81abd2b` con `21df5e7f`): `py.rs`, `paths.rs`, `rpc_jobs/pyval.rs` y `unicode.rs` reexportan el crate (de unas 1 750 líneas quedan 526: fachadas, pruebas y lo propio). El crate se enlaza con `arbitrary_precision` y `preserve_order`; `py::title` devuelve `Option` y su único llamador responde `not_ported` con `None`. Se borró `core/schema/unicode-15.0.json`. El dorado entero (60 dominios) sigue igual: **ninguna de las cinco correcciones cambia una respuesta grabada**. Verificado con 1.89.0 (fmt, clippy, 281 pruebas), `core_schema --check`, `sync-core --check` y `engine-examples` 20/20. Se quedan en Clipper: `round3_repr`, los estilos de `json.dumps`, `py_max`/`py_min`, `fmax`/`fmin` y las tablas de Unicode 16.0. **`pynum.rs`, hecho el 2026-11-30** (`4c9d693e`, su 8e): `P` delega en `Num` y falla cerrado fuera de ±2**53. **`nu9ve-time` no aplica** (decisión del usuario, 29 nov): `tzif.rs` sigue la búsqueda de `zoneinfo` y `civil_datetime.rs` las formas de Pydantic (con `Z`). Pendiente del core: ver si el tiempo de medios de los proyectos de TouchDesigner (creación, duración, zonas) es una pieza común ([suite-adoption](suite-adoption.md#cada-app)) |
| nüün | `nu9ve-time` en lugar de `engine/crates/nu9ve-time` | **Hecho el 2026-11-26** (`n-creator-utils` `a24b488`, core `249aeb1`): borró su copia y usa `whole_seconds()`, `micros()` y `duration_since()`; dorado al día y 23 diferenciales iguales a Python. Lo que pedía: `wall` es ahora `jiff::civil::DateTime` (alias `Naive`) y ya no se reexporta `chrono`. Los sitios que tocan `.wall` (`nuun-media/src/layout.rs` y `missions.rs`) usan `micros()` y `whole_seconds()` en lugar de `timestamp_subsec_micros` y `with_nanosecond(0)`. `now_utc` (69 llamadas) no cambia. Su dorado contra Python debe seguir sin diferencias |

## nu9ve-mcp-v1

[Servidores MCP de las apps de nu9ve v1](../contracts/nu9ve-mcp-v1.md)

nove y nüün leídos en su código el 2026-11-09. Las demás apps no están clonadas en esta máquina: sin revisar.

| Regla | nove 0.12 (Windows) | nüün (`media mcp`) | curado | Clipper · kyu · Stalker · neuf · SoundShop · Atlas |
| --- | --- | --- | --- | --- |
| 0 Local stdio, sin HTTP | Sí | Sí | No tiene servidor (revisado: sin `mcp` en el código) | Sin revisar |
| 0 Cliente del motor en ejecución | Sí: named pipe, usuario y PID verificados | **No:** abre el catálogo con `Service` en su proceso | — | Sin revisar |
| 1 Protocolo y errores | Sí; versiones hasta 2025-06-18 | Sí; versiones hasta 2025-11-25; `serverInfo` `ncreator-media` 0.2.0, no el nombre y la versión de la app | — | Sin revisar |
| 2 Niveles | Leer, Mostrar, Editar, Actuar | Sólo Leer (7 herramientas: biblioteca, recurso, jobs, job, volúmenes, almacenamiento) | — | Sin revisar |
| 3 Permiso por sesión y registro | Sí (datos 22, 60 min, deshacer) | No aplica todavía | — | Sin revisar |
| 4 `_untrusted` e instrucciones | Sí | Parcial: instrucciones de una línea; nombres de archivo y proyecto sin marcar como datos | — | Sin revisar |
| 5 Registro e instalación | Alias MSIX `nove-mcp.exe`; Mac responde «sólo Windows» | `nu9ve media mcp` desde el checkout; sin alias ni ruta en el bundle | — | Sin revisar |
| 6 Validación | Motor real + MCP en `tests/mcp.rs`; **cliente real comprobado el 2026-11-09**: esta sesión de Claude Code llamó `nove_status` y respondió (motor en segundo plano, esquema 24) | `test_mcp_is_read_only_and_does_not_invoke_mutations` (en proceso); sin cliente real registrado | — | Sin revisar |

Primeros pasos sugeridos:

- **nüün:** que el MCP pida al lector persistente (`snapshot`) en lugar de abrir el catálogo, `serverInfo` `nuun` con la versión de la app, campos `_untrusted` para nombres de archivo y proyecto, y `show_in_app` para abrir un proyecto o un plan revisado en la ventana. Escribir `docs/mcp.md`.
- **nove:** ~~servidor también en Mac~~: desde el 2026-11-18 `nove mcp` habla con el motor por el socket Unix y confirma con un diálogo del sistema (`nove` `daea92b`), y desde el 2026-11-20 el motor publica las mismas herramientas a `nu9ve mcp` (`c7d223e`, su A55). Falta probarlo con un cliente real en la Mac. La tabla de arriba sigue siendo la lectura de Windows del 2026-11-09.
- **curado, kyu, Clipper:** empezar por Leer (biblioteca, proyectos, estado) y Mostrar; Editar sólo con registro deshacible.

## nu9ve-registry-v1

[Registro de motores v1](../contracts/nu9ve-registry-v1.md)

nove es el primero que se registra (2026-11-20). Las demás necesitan antes:

| App | Transporte que podría registrar | Falta |
| --- | --- | --- |
| nove | Socket Unix `runtime/ipc` (Mac) y pipe (Windows), ya con las comprobaciones de [motor §9](../contracts/nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario) | **Versión menor del 2026-11-25:** su motor escribe `profile_id` cuando arranca con `--profile` (A98, build 34). **En Mac, hecho** (`nove` `d430c04`, su A53): escribe y borra `nove.json` con `nu9ve-ipc` de su copia fijada, sólo con `--suite-registry`, que la app pasa desde su propio bundle y nunca en QA, demos ni pruebas. Anuncia `data_catalog_v1` y `mcp_tools_v1`. Sin probar con la app instalada. En Windows falta, como en `nu9ve-ipc` |
| nüün | Socket Unix en marcos, mientras corre `rpc-serve`, con las reglas de [motor §9](../contracts/nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario) | **En Mac, hecho** (`n-creator-utils` `0c21510`, 2026-11-23): se registra como `nuun` (`nuun-suite/1`) y sirve `data_catalog` y `data_export`; bajo QA sólo con `NU9VE_ENGINES_DIR`, y el registro se borra al cerrar. Desde `f088343` (core `f267022`) el registro lleva `library` y `profile_id`. Aceptado en ventana en un sandbox (`45b47fd`). En Windows falta el named pipe |
| Clipper | Ninguno: `serve` es stdio | Igual que nüün |

**Apps instaladas ([§10](../contracts/nu9ve-registry-v1.md#10-apps-instaladas-versión-menor-del-2026-11-28), versión menor del 2026-11-28).** Clipper es el primer cliente (29 nov). Encargos en [cada app](suite-adoption.md#el-motor-de-otra-app-por-el-registro).

| App | Papel | Estado |
| --- | --- | --- |
| nüün | Publica `installed/nuun.json` al arrancar (`Nu9veRegistry`); su motor acepta `serve` (hoy `rpc-serve`) y `--profile` | **Hecho el 2026-11-28** (`n-creator-utils` `6430bad`, core fijado en `cfc3b7f` con `54d71fb`): la app anota su instalación y el motor acepta `serve`; comprobado en vivo con la build `38d6aada1f5e` (`146918b`). El 29 nov, `serve` suma `sources`, `resolve` y el handoff para Clipper (`e83a892`) y `captures` y el retitulado para Stalker (`5eb2dee`). El motor vivo de la app abierta sigue sirviendo sólo los métodos de la suite (`nuun-suite/1`), así que las demás lanzan el instalado. Desde el 29 nov (F5 g, `e9ec688`) no queda Python en `media/` ni en el bundle; la build `2c21b4425255` está instalada en la M1. Abierta, con Clipper: con qué capacidad anuncia las lecturas de biblioteca si un día las sirve el vivo (Clipper propone, por ejemplo, `media_reads_v1`). **Pedido de Stalker:** listar `captures`, `retitle_operations` y `retitle_capture` en `ported` o `native` de `engine_info`, para que quite `checksMethods = false` |
| Clipper | Cliente en Rust (`nu9ve_ipc::installed::find`) para el worker de nüün, en lugar de `nu9ve` en el `PATH` o `nu9ve.py` | **Hecho en Mac** (`clipper` `ebd27293`, core fijado en `cfc3b7f` con `8ac5385f`): `core/src/rpc_writes/nuun.rs` usa el motor vivo sólo si su `engine_info` lista `projects`, `sources`, `volumes` y `resolve` (el de la app abierta hoy no: sirve los métodos de la suite), y si no lanza el instalado como hijo con `serve` por líneas, uno por operación. `sources` va con `purpose: "edit"`. `CLIPPER_NU9VE` gana para QA; `CLIPPER_NU9VE_STATE_DIR` lanza `--state-dir DIR serve` y nunca usa el vivo. Sin nüün, `not_installed`; un motor que no pasa §10.4, `engine_rejected` con el motivo y sin la ruta. Probado con un motor falso y `nuun.json` en carpetas temporales (6 pruebas de Rust) y con la nüün instalada (`volumes`, `projects`, sólo lectura). La CLI y el TUI preguntan al motor (`library_media`): Clipper ya no llama a `nu9ve media`. Del lado de nüün, sus pruebas de cierre ya hablan `serve` (`5c91f7c`), y desde el 29 nov las de handoff y del guardián de Clipper corren con el `EngineFixture` de nüün (Rust), sin su Python: nüün puede borrar `media/*.py` |
| Kyū | Cliente de nüün (su N2 y K3) | **Hecho el 2026-11-29** (`kyu` `bbe1457`, core fijado en `cfc3b7f`): en Rust (`nu9ve_ipc::installed::find` en `kyu-core/src/nuun.rs`), porque la llamada a nüün vive en su motor y no en Swift. Lanza `serve` como hijo, exige `nu9ve-engine/1` y `nuun-media/1`, y pide `projects` y `sources`; no usa el motor vivo, que no sirve esas lecturas. `KYU_NUUN_COMMAND` sólo para QA, una ruta sin partir. `kyu nuun.status` vio la nüün instalada (0.2.0, firmada); el motor real no se lanzó contra la biblioteca |
| Stalker | Cliente en Swift, en lugar de `NuunBackend.locate` | **Hecho el 2026-11-29** (`stalker` `9fe348a`, core fijado en `cfc3b7f` con `46e3baa`): busca nüün con `InstalledApps.find(app: "nuun")`. **Desde la build 15 (29 nov, `c338283`), todo por `serve`:** `captures`, `retitle_operations` y `retitle_capture` van por el mismo `serve` que `projects` e `integration_capabilities` (nüün `5eb2dee`); se borraron la ruta de `rpc` y `request(for:)`, y `runOnce` queda como `runLegacy` sólo para el `nu9ve.py` de sus pruebas de puente. Desde la build 16 (`499d08d`, core `5888153`) esas pruebas corren con el `EngineFixture` de nüün, sin su Python (22/22 y 2/2); para las luces lee `engines/suite.json` con `lights_v1`. Probado contra la nüün instalada con un catálogo aislado (`retitle_capture` llega a la validación de nüün: `unsafe_path`, no `read_only`); 145 pruebas y el puente 22/22. **Rodeo:** llama con `checksMethods = false`, porque nüün no lista esos tres métodos en `ported` ni `native` de su `engine_info` (los pone en `once` y `writes`, campos propios) y `EngineClient` rechaza lo que no está ahí ([motor §4](../contracts/nu9ve-engine-v1.md#4-engine_info)). Se quita cuando nüün los liste |
| nove, Clipper, neuf | Publican si otra app necesita su motor | Sin pedido |

## nu9ve-data-v1

[Catálogo de datos v1](../contracts/nu9ve-data-v1.md)

nove lo sirve desde el 2026-11-20 y nüün desde el 2026-11-23.

| App | Qué serviría | Estado |
| --- | --- | --- |
| nove | Proyectos, fuentes y datasets del [modelo de datos v1](../../nove/docs/contracts/data-model-v1.md) | **Lo sirve** (`d430c04` y `036315d`, sus A53 y A56): el registro de datasets (incluidos Atlas, Clipper y los rásters en sitio), las series de módulos (pares OTC, mercados, seguimientos web) con ids estables y las conversaciones de agentes como `personal`, sólo con su forma. Probado con Codex CLI y registro aislado en la M1 ([QA](../../nove/docs/mcp.md#nu9ve-mcp-con-un-cliente-real-2026-11-23-la-m1)). Los datos reales se leyeron en una biblioteca aislada |
| nüün | Proyectos de media y colecciones (`~/.claude`, `~/.codex`) como modalidad `files`, `personal` | **Lo sirve** por su socket registrable (`0c21510`): el catálogo local, el último índice publicado de cada disco con raíces por `volume_id`, y las colecciones vivas. Pasa `data-examples.py --server` 11/11. `nu9ve agent publish` escribió `catalog/nuun.json` en QA. Faltan claves de proyecto legibles (hoy un UUID) y la colección Agentes |
| Clipper | Proyectos y transcripts | Sin empezar |

Versión menor del 2026-11-22 ([data §9](../contracts/nu9ve-data-v1.md#9-decisiones), decisión 3): raíces con `volume_id` y `volume_path`, y la clave conocida `conversaciones`. Los validadores de referencia (`scripts/data-examples.py`) y de `nu9ve-mcp` ya los aceptan; ninguna app los usa todavía.

Uso de agentes por cuenta: [decidido el 2026-11-26](agent-usage-next.md#decisión-2026-11-26). Vive en nove hasta que haya un segundo lector. La cuenta sale de los campos de cada sesión (Claude Code `ownerAccountUuid`, Codex `creator_account_id`) como clave opaca, sin declarar nada por proyecto. Le toca a nove: leerlos, el turno nativo con `turn_basis` y los tokens de Codex por diferencia.

## nu9ve-music

[`rust/nu9ve-music`](../rust/nu9ve-music/), desde el 2026-11-22. Nadie lo usa todavía.

| App | Qué usaría | Estado |
| --- | --- | --- |
| curado | Todo: es la app de origen (`audio-engine/src/beat.rs` y `music.rs`) | **Fija el crate** (`e286e93`, core `6d1d85a`): borró sus dos archivos, que eran iguales al crate salvo el formato, y lo reexporta como `curado_audio::music`. `ANALYSIS_VERSION` sigue en 3: no se vuelve a analizar la biblioteca |
| SoundBender | BPM, primer beat y clave, en su motor en Rust, en lugar de `TempoAnalysis` y `ChromaAnalysis` de Swift | Sin empezar. Su análisis da otros números ([comparación](../rust/nu9ve-music/README.md#de-dónde-sale)): conviene volver a analizar al adoptarlo |
| Clipper | El análisis de intros, hoy en Python | Sin empezar |

## nu9ve-agent-v1

[Agente de la suite v1](../contracts/nu9ve-agent-v1.md), propuesta del 2026-11-22 (F1). El agente está completo en el core desde U7c; nüün lo trae en su bundle desde el 2026-11-23. **Actualizar solo** ([§3.1](../contracts/nu9ve-agent-v1.md#31-actualizar-solo-versión-menor-del-2026-11-29), 2026-11-29): `nu9ve agent install --by <app> --auto` desde el agente 0.3.2. **Funcionó en la M1 el 29 nov:** al abrir nüün, el agente pasó solo del 0.2.2 ad hoc al 0.3.2, y después al 0.4.0 con la build `2c21b4425255`, firmado con Apple Development (`CL6T53DD56`).

| App | Papel | Estado |
| --- | --- | --- |
| core | El agente: `nu9ve agent` en el binario `nu9ve` (U7b y U7c) | **Hecho en QA** (2026-11-22, [órdenes](../rust/nu9ve-mcp/README.md#nu9ve-agent)): identidad y clave en el llavero, carpeta, publicar, leer y emparejar (U7b); `serve` con un solo agente por máquina, kqueue y cierre ordenado; `install`, `uninstall` y `state` con la tabla de §3 y el LaunchAgent `xyz.nu9ve.agent`; el motor `suite` con sus seis herramientas (U7c). Probado con dos máquinas de QA y con `nu9ve mcp`. **Instalado en la M1** (2026-11-22, por decisión del usuario): `nu9ve agent install` desde `61e8c49`, con el LaunchAgent `xyz.nu9ve.agent` cargado, la clave en el llavero y el `device.json` «M1» que ya había creado nüün (mismo `device_id`, huella `87e6 7b6a 0478 68e2 …`). Comprobado: `state` da `running`, el motor `suite` está en `engines/` y `nu9ve mcp` lista sus cuatro herramientas de lectura; launchd lo reinicia tras un `kill -9` y no tras un `SIGTERM` (salida 0, registro borrado). Carpeta de intercambio `~/nu9ve`. **Simulado con una M4 de QA** contra ese agente real: todos los flujos de F1, y después se deshizo todo (CHANGELOG, 0.2.1). **Cada actualización pide permiso del llavero** mientras el binario no esté firmado. **Del 0.3.2 al 0.4.0 lo volvió a pedir aunque los dos están firmados igual** (nota de nüün, 29 nov): el `Info.plist` que incrusta `build.rs` desde 0.4.0 lleva `CFBundleIdentifier` `xyz.nu9ve.agent`, y `codesign` lo toma como identificador, así que el requisito designado pasó de `identifier nu9ve` a `identifier "xyz.nu9ve.agent"`. Sigue frágil: `nu9ve_sign.py` deja el requisito por omisión, que fija el CN del certificado, y volverá a preguntar al renovarlo o al firmar en la M4. **Hecho en el core el 2026-11-29:** `nu9ve_sign.py --team-requirement` firma el agente con un requisito por equipo (`identifier "xyz.nu9ve.agent" and anchor apple generic and certificate leaf[subject.OU] = "CL6T53DD56"`), con una última aprobación al cambiarlo ([prácticas §2.1](practices.md)). **Falta en nüün:** volver a fijar y pasar la ruta del agente en `build_media_app.py` (`team_requirement_paths=["Contents/Resources/backend/nu9ve"]`). **Sin verificar:** Windows entero (la tarea programada, el llavero, el pipe del motor y el cierre sin `SIGTERM`), y la etiqueta `xyz.nu9ve.agent` contra el identificador de firma (§8.3) |
| nüün | Primera app que lo trae y lo ofrece en Ajustes (decisión del usuario) | **Hecho en Mac** (`n-creator-utils` `9930fd5` y `680554f`, 2026-11-23, core `1d11d30`): el bundle lleva `Resources/backend/nu9ve`; al arrancar y al abrir Ajustes llama `nu9ve agent state`, y Ajustes → Suite ofrece «Instalar el agente», «Actualizar» (`install --by nuun`, sólo al pulsarlo) o «Arrancar»; nunca `serve`. Con el agente instalado ya no crea `device.json`. Aceptado en ventana en un sandbox con un agente de QA (`45b47fd`), sin tocar el agente de la M1. Falta Windows. **§3.1, hecho el 2026-11-29** (`a73570a`, core fijado en `81abd2b` con `3e7f903`): al arrancar, `SuiteAgent.autoUpdate` corre `nu9ve agent install --by nuun --auto` fuera del hilo principal y antes de `state`, nunca con `NU9VE_AGENT_DIR`; con `auto: update`, Ajustes dice una vez «Se actualizó el agente a …». Prueba nueva: en QA no se lanza. Comprobado en la M1 (0.2.2 → 0.3.2 → 0.4.0). Desde `21e00b6` (core `5888153`) trae el agente 0.4.0, con `nu9ve-lights`, `nu9ve-hue` y `nu9ve-kasa` en sus rutas |
| nove, Clipper y las demás | Comprobar al arrancar y ofrecerlo; usar sus capacidades. Si traen el agente en su bundle, también `--auto` al arrancar (§3.1) | Sin empezar. Con `nu9ve agent state` (o `nu9ve_mcp::agent::install::state_of` en Rust) y los métodos del motor `suite` (`devices`, `where`…) |

## nu9ve-exchange-v1

[Carpeta de intercambio v1](../contracts/nu9ve-exchange-v1.md), propuesta del 2026-11-22 (F1), con la versión menor de U7c (§7.1 y `not_found`). La escribe y la lee sólo el agente; las apps la ven a través de él.

| App | Qué aporta o usa | Estado |
| --- | --- | --- |
| core | El agente que escribe y lee (U7b y U7c) | **Completo en QA** (2026-11-22): los siete `kind`, cada uno con su firma y su estado; lo personal va con su forma salvo lo compartido; pedidos de hasta 64 MiB con `too_large`, `not_found` y `not_shared` (versión menor del 2026-11-22, con [exportar](#nu9ve-export-v1)); dueñas entregadas sin relojes (§7.1); `apps/<app>/` con `.json` y `.ndjson` línea a línea. Probado con dos máquinas de QA en una carpeta temporal. **Sin verificar:** con Syncthing entre la M1 y la M4 reales; el canal propio entre agentes no existe todavía |
| nüün | Su catálogo (necesita un transporte registrable, [registro](#nu9ve-registry-v1)), su diario de decisiones en `apps/nuun/` con `app_append`, y «Trabajar aquí» con `lease_take` | **Catálogo y «Trabajar aquí» hechos en QA** (`0c21510`, `918a53f`): el agente publica su catálogo, y en Proyectos el menú ofrece «Trabajar aquí» o «Dejar de trabajar aquí» con `lease_take` y `lease_release` (`tests/suite_lease.rs` con `nu9ve agent serve` real). Colecciones nuevas por dispositivo, `<colección>/<device_id>/…` (`8ae733a`). Falta el diario de decisiones con `app_append`, la lease en sólo lectura al abrir un proyecto y el intercambio real entre la M1 y la M4 |
| nove | «Otras máquinas» (`devices`, `where`), «disponible en todas mis máquinas» (`share` y `offer`) y el proyecto `conversaciones` | «Otras máquinas» y «Mis conversaciones» en desarrollo (A74–A75), verificados con un agente ficticio. Pendientes el intercambio real M1/M4 y compartir desde la app. [QA](../../nove/docs/STATUS.md#suite-varias-máquinas-2026-11-23) |

## nu9ve-export-v1

[Exportar un dataset v1](../contracts/nu9ve-export-v1.md), propuesta del 2026-11-22 (F1). Lo llama sólo el agente, para responder el pedido de un dataset de otra máquina.

| App | Qué aporta o usa | Estado |
| --- | --- | --- |
| core | El agente que lo pide al motor dueño (§3), `not_shared` para lo personal sin compartir, y `shared`, `share` y `unshare` en el motor `suite` (§5) | **Hecho en QA** (2026-11-22, `nu9ve` 0.2.2): probado con un motor falso que sirve `data_catalog` y `data_export` y dos máquinas de QA, también por `nu9ve mcp` (`tests/agent.rs`, `tests/suite_engine.rs`). **Sin verificar:** con un motor real de una app y entre la M1 y la M4 reales |
| nüün | `data_export` de lo pequeño que procesa (resúmenes de una tanda), y `too_large` con el disco para el raw | **Sirve el método** (`0c21510`): por ahora sólo `too_large`, con disco y ruta, o `not_found`, nunca bytes. Pasa `export-examples.py --server` 8/8. Falta entregar lo pequeño y probar un pedido entre Macs reales |
| nove | `data_export` de sus tablas y capas (GeoJSON de baches, series), y «disponible en todas mis máquinas» con `share`, `unshare` y `shared`, ofreciendo sola lo compartido (§5) | `data_export` implementado (A75), 8/8 ejemplos contra el motor aislado. Pendiente compartir desde la app y comprobar un pedido entre Macs reales. [QA](../../nove/docs/STATUS.md#suite-varias-máquinas-2026-11-23) |
| Clipper | `data_export` de sus transcripts | Sin empezar |

## nu9ve-action-v1

[Acciones largas y su progreso v1](../contracts/nu9ve-action-v1.md), propuesta del 2026-11-26, desde la [propuesta de nüün](actions-next.md). **Al 2026-11-30 lo cumplen nüün (productor y vista, con `rust/nu9ve-progress`), nove (productor), curado (productor y vista), Kyū (productor y vista) y Clipper (productor del export y de la cola); neuf lo lee con un adaptador que ya puede dejar para el export.** nove, al adoptar `Nu9veActionProgress`, pasa al monitor las claves del wire (`snake_case`), no las de su cliente (`camelCase`); es de su integración, no del contrato. Leído en los commits de cada app, sin probar a mano en ninguna.

| App | Qué aporta o usa | Estado |
| --- | --- | --- |
| core | La vista común: `Nu9veAction` y `Nu9veActionProgress` en `swift/` (2026-11-26) | Hecho: el modelo pasa los ejemplos del contrato; las vistas, en los cinco skins, sin probar a mano en una app |
| nüün | Productor (`ActionMeter` en Python, `Meter`/`ActionProgress` en Rust) y la vista de origen (`ActionProgress.swift`), que cambia por `Nu9veActionProgress` | **Adoptado el 2026-11-27** (core `6718418`). F4a (`50dda32`): registro en Rust en `action-progress:<id>` y `closure-progress:<id>` con `contract`, `progress_id`, `action`, `state`, `unit`, `cancellable` y los tres instantes; latido cada 5 s, como mucho 4 escrituras por segundo, etapas comunes o `nuun.*`, y el registro se conserva al terminar (se retira al día siguiente). F4b (`89eb694`): `action_progress {progress_id}` con `unknown` sin registro e `invalid_params`; `engine_info` declara `action_progress_v1`; pasa las peticiones de `action-examples-v1.json`. F4c (`6ed70ac`): las siete pantallas usan `ActionProgressScreen` con `ActionMonitor`, y se borró `ActionProgress.swift`. U3 (`9af83ea`): indicador en la barra y el Dock y panel compacto. U1.3 (`b982d02`): la revisión de «Copiar al otro disco» con la vista de acción. Quedan los alias `closure_progress {plan_id}` mientras haya lectores viejos. Sin aceptar en ventana **`rust/nu9ve-progress` desde el 2026-11-30** (`8dd83cc`, `de6d1bb`): `Store` sobre su catálogo y `close_abandoned` para los `running` sin latido ([encargo](suite-adoption.md#el-núcleo-del-registro-de-acción)) |
| Clipper | Productor: `ProgressPlan` con pesos (`unit` `work`), Stage y Step (`phase` y `step`) | **Productor desde el 2026-11-28** (`9b8bf9c5`, prioridad c): `clipper-core serve` responde `action_progress`, con `limits` en `engine_info`. El 29 nov fijó el contrato, sus ejemplos y su referencia (`906e0377`, core `99e8752`). **Hecho para el export el 2026-11-29** (`a66899a6`): `phase` es la etapa del proyecto (el «Stage 2/7» del TUI, leída del contador de `ProgressPlan`), `step` lleva la fracción local de la etapa y no la global, un `progress_id` ocupado da `code: "action_running"` en el resultado del trabajo (es un trabajo, no una petición de `serve`), y al cerrar se quitan `current`, `step` y `phase`. Pasa los 7 casos del contrato contra `serve` y una exportación grabada sin problemas (`record_problem`, `step_problem`). Aviso a neuf en el informe de Clipper: puede dejar su adaptador para el export. **La cola, hecha el 2026-11-30** (`b534eb25`): cada export encolado escribe su registro con `progress_id` (`queue.<id>`). **Abierta:** si `step` lleva el «Step 4/8» de las pasadas del renderer (hoy `index: 1, count: 1`). ~~**Para el core:** un `--lines` en `scripts/action-examples.py --server`~~: hecho el 29 nov; pasa los 7 casos contra `clipper-core serve` con `HOME` aislado |
| curado | Productor y vista, en TypeScript | **Desde el 2026-11-27** (`aa90a28` y `65a083d`, core `bb3a16e`, su ADR-039): importar, reanalizar y separar escriben su registro y se leen con `action_progress`; el panel muestra barra, etapa y cierre, e importar se cancela. Un chip en la barra de título y el Dock muestran el avance; Demucs manda su fracción y tiene ETA. Leído en sus commits, sin verlo corriendo desde el core |
| neuf | Lector: `Nu9veAction` y `Nu9veActionProgress` en el export y la cola de Clipper | **Desde el 2026-11-27** (`64d5b51`, core `912f0e9`): un [adaptador único](../../neuf/apps/Neuf/Neuf/ClipperJobAction.swift) traduce `clipper-job-events/1` al registro hasta que `clipper-core` responda `action_progress`; la fracción es la de Clipper y no baja |
| nove | Productor para sus trabajos largos | **Productor desde la build 36** (2026-11-27, `a3a38be`, core `f267022`): Atlas (cobertura y faltantes) y la publicación de Salidas responden `action_progress`; pasa 7/7 ejemplos del contrato por stdio, también contra el motor instalado con raíces de QA. El render de Salidas conserva su indicador local y la vista sigue siendo propia: adoptar `Nu9veActionProgress` es opcional y está pendiente. `events` sigue para su historial. Recorrido en pantalla pendiente |
| Kyū | Productor y vista: importar y exportar | **Desde el 2026-11-30** (`ec20bc3`, core `bc11c89`): el motor lleva el registro (`action.progress`) y la app lo dibuja con `Nu9veActionProgress` en pantalla, panel compacto, chip y Dock. Falta cancelar una exportación (`cancellable` es falso) y verlo a mano |

## nu9ve-profile-v1

[Perfiles en esta máquina v1](../contracts/nu9ve-profile-v1.md), propuesta del 2026-11-25 (la pieza local de los perfiles de [suite-devices §5](suite-devices.md#5-modelo)).

| App | Papel | Estado |
| --- | --- | --- |
| nove | Primer escritor: registra su biblioteca personal como `e64` y cada perfil nuevo como una biblioteca nueva; su motor lee el archivo (`profile_info`, `profiles_overview`) y dice su perfil en el registro de motores | Integrado en la build 34 (A98): fija `nu9ve-profiles`. Falta el recorrido de perfiles en la app instalada |
| nüün | Lee el archivo para saber qué perfiles hay en la máquina y en qué apps; agrega su entrada (`nuun`) a sus perfiles | **Hecho en QA** (`n-creator-utils` `25a356b`, core `f267022`): su motor fija el crate (`suite_profiles`, `suite_profiles_register`) y Ajustes → Perfiles muestra «Perfiles en esta Mac». Probado con raíces aisladas. Falta registrar los perfiles reales, cuando el usuario lo pida, y aceptar la vista en ventana |
| neuf | Escribe su entrada (`apps.neuf`) y usa la biblioteca de Clipper por perfil | **Con `Nu9veProfiles` desde el 2026-11-30** (`f4aeafa`, core `bc11c89`): `SuiteProfiles` lee, ordena y escribe con el paquete del core (la §3 entera, `forApp`, `change` bajo el candado) y conserva el `ui` y los campos desconocidos de `apps.neuf`; borró su escritor propio. `clipper_profile` pasó a `<biblioteca>/.neuf-library.json` ([abajo](#el-campo-propio-de-neuf)); el de `profiles.json` queda como respaldo de lectura. Falta el cambio entre dos bibliotecas en la GUI |
| Atlas, Clipper | Leen; agregan su entrada si trabajan por perfil | Sin empezar |
| SoundBender | Perfiles por app (C4) | **Con `Nu9veProfiles` desde el 2026-11-29** (`67e70c0`, su decisión 050). Falta probarlo a mano |

<a id="el-campo-propio-de-neuf"></a>**El campo propio de neuf** (decidido por el usuario el 2026-11-28: **va a su biblioteca**, porque `profiles.json` guarda sólo nombres y rutas, [perfiles §0](../contracts/nu9ve-profile-v1.md#0-para-qué-y-para-qué-no)). Al adoptar `Nu9veProfiles`, neuf mueve `clipper_profile` a los ajustes de la biblioteca de ese perfil y deja de escribirlo en su entrada. Lo que sigue es el porqué: `upsert_app_entry` conserva los campos que no conoce, pero ningún cambio de la §5 los escribe, y neuf guarda `clipper_profile` (el perfil creativo de sus proyectos nuevos) en su entrada. Hasta que el usuario decida, `Nu9veProfiles` lo conserva al reescribir y neuf lo puede seguir escribiendo con su código sólo para ese campo, o moverlo a su biblioteca.

## nu9ve-recording-v1

[Señal de grabación v1](../contracts/nu9ve-recording-v1.md), propuesta del 2026-11-27, a pedido de Stalker (decisión del usuario del mismo día: contrato propio del core). Stalker lo produce desde el 2026-11-27 (build 11); nadie lo lee todavía.

| App | Papel | Estado |
| --- | --- | --- |
| Stalker | Productor: `stalker.json` en sus cuatro estados y la notificación `app.nu9ve.recording.changed` | **Productor desde el 2026-11-27** (`a5c20c6`, build 11, core `39ddde6`). La app pone `preparing` desde la cuenta atrás, con el `sessionID` del manifiesto en minúsculas. El motor pone `recording` tras fijar el epoch y antes de `startCapture`, y `finalizing` al detener; la app vuelve a `idle` con la sesión escrita. Notifica después de escribir. Escribe en modo `Plain` en una carpeta `0700` que no es enlace, no pisa a otro Stalker vivo y borra su archivo al salir. En QA, la carpeta cuelga de `STALKER_QA_ROOT`. 114 pruebas: 14 nuevas con los 66 casos de los ejemplos, el ciclo del productor y un `kill -9` grabando, que deja de contar. Falta verlo a mano en una grabación real. Su lector (`StalkerCore/RecordingSignal.swift`) sube al core como `Nu9veRecording` cuando nove, nüün o Fractos vayan a leer la señal |
| Apps con sonidos (Fractos, nüün, Kyū, SoundBender, curado, Stalker) | Consumidoras de `quiet` para [sonido §6](../contracts/nu9ve-sound-v1.md#6-cuándo-calla) | **Fractos, desde el 2026-11-27** (`9dd6824`, sin subir): la Mac calla con `Nu9veRecording`; leer la señal desde una app con sandbox pide una excepción de entitlement, que falta decidir. Las demás, sin empezar: cada una calla sólo cuando graba ella misma. `quiet` calla sólo la interfaz, nunca el sonido del programa (el sampler de Stalker, la mezcla de curado o SoundBender) |
| nove, nüün | Consumidoras de `quiet` para retener avisos | Sin empezar |
| Extensión de Brave, escenario | Consumidores de `sessions` para `web.ndjson` | No existen todavía ([navegador](suite-browser.md)) |

## nu9ve-controller-map-v1

[Controladores: perfil físico v2 y mapa v1](../contracts/nu9ve-controller-map-v1.md), propuesta del 2026-11-27, desde M0 de Stalker.

| App | Papel | Estado |
| --- | --- | --- |
| Stalker | Perfil v2 del Launchpad Pro y mapa en `controllers.json` | **Cumple** (build 12), con el `Nu9veMIDI` del core desde `9e45060`. Falta a mano: reconectar el cable, «Aprender» con el aparato y el DDJ-SB |
| curado | Mapa: su preset `{slot, kind, value}` pasa a ids de su catálogo; luces del DDJ-SB con el perfil v2 | Sin empezar. El perfil v2 ya está en `nu9ve-midi` (Rust, 2026-11-27): al volver a fijar, suma `data/midi/novation-launchpad-pro-v2.json` a su lista y describe las luces del DDJ-SB como `onOff` cuando se vean en el aparato |
| SoundBender | Segunda app con controlador (C4), elegida por el usuario | **Mapa desde el 2026-11-27** (`24e5503`, core `c86a157`): `controllers/_/soundbender.json` con los ids de su catálogo (`682396b`). Sin probar con el aparato |

## nu9ve-surface-v1

[Un controlador para toda la suite v1](../contracts/nu9ve-surface-v1.md), propuesta del 2026-11-27, con el transporte decidido: socket local con marcos (§2). El agente lo sirve desde 0.3.0; Stalker y SoundBender son clientes y nüün muestra los mapas. En la M1 sigue instalado el agente **0.2.2**, que no sirve `surface_v1`: las dos apps caen a modo directo hasta instalar el 0.3.1.

| Quién | Papel | Estado |
| --- | --- | --- |
| Agente `nu9ve` | Dueño del aparato: abre, pinta, reparte acciones, sigue la página y la señal de grabación (C3) | **Hecho en el core el 2026-11-27** (0.3.0, C3a a C3c), con pruebas de apps falsas y de CoreMIDI con un aparato virtual. Sin probar con el Launchpad Pro real ni instalado en la M1. **Efectos (§4.1) y modo del aparato (§4.2) en 0.5.0, el 2026-11-29** (E0 y E1 de la [propuesta](surface-effects-next.md), core `8602f86` a `2cc0f32`): los seis efectos de `nu9ve-midi`, capas bajo las acciones y las zonas, reloj sólo con un efecto visible, mensajes juntos `0Ah`/`0Bh`, redibujo al volver el aparato o al salir de Programmer, y `SurfaceClient.effect`. Probado con el MIDI falso de `tests/surface.rs` y un agente falso en Swift. **Falta a mano con el Launchpad** (no estaba conectado): los efectos a ojo, `0Ah`/`0Bh`, las consultas `2Dh`/`2Fh` y qué manda al cambiar de modo desde Setup. **0.5.1 en el core el 2026-11-30, sin subir ni instalar** (`246e8b6`, `86bf9eb`, `ecc08cf`, `8748531`): sin el bloqueo mutuo de `MIDIPortConnectSource` que trabó al 0.5.0 en la M1, un cliente CoreMIDI por proceso (el -2 al volver una app), un vigilante del bucle y arranque de nuevo solo, `bootstrap` reintentado tras `install --auto`, sólo los puertos del perfil (no el Live Port) y un cuadro apagado al irse la última app; y el efecto `sweep` (§4.1). **Falta en la M1:** instalarlo y ver con el Launchpad que no se traba, que no da -2 al volver nüün y que apaga al cerrar |
| Stalker | Primer cliente, con su modo directo de M0 cuando no hay agente | **Cliente desde el 2026-11-27** (`a8403bc`, build 13, core `de89b01`): `SurfaceClient`, mapa migrado a `controllers/_/stalker.json` con zonas `recording` de fábrica, «Aprender» abriendo sólo la entrada y `Nu9veRecording` en lugar de su copia. QA con el agente 0.3.0, el Launchpad Pro y una segunda app: páginas, «Session», zona al grabar y caída a directo. Sus cuatro avisos los arregla el agente 0.3.1 (2026-11-28). Falta «Aprender» con el aparato y con el agente instalado |
| SoundBender | Segunda app (C4), elegida por el usuario | **Cliente desde el 2026-11-27** (`24e5503`, core `c86a157`). Sin probar con el aparato |
| nüün | Vista de conjunto: aparatos, apps, perfiles y conflictos (C4) | **Hecho el 2026-11-29** (`n-creator-utils` `adba620`, core `cfc3b7f`): vista «Controladores» de sólo lectura en `native/Nuun`, con los mapas de la suite por perfil y aparato, los conflictos y quién gana, releídos por eventos con `SurfaceMaps` y `RecordingSignalWatcher`. Instalada en la M1 (build `f9b28d0e27d2` y siguientes), sin mirar en ventana. Encargo en [nüün: controladores](suite-adoption.md#nüün-los-controladores-de-la-suite-y-sus-conflictos). **Cliente con efectos (E2) desde el 2026-11-29** (`n-creator-utils` `ae22da7` a `abad36b`, core fijado en `28c69f6`, agente 0.5.0): `hello` como `nuun` con «Poner al día» (`catchup.start` en `pad-1-8`), verde `nuun.confirm` (`pad-8-8`) y rojo `nuun.cancel` (`pad-8-1`); en la compacta el botón es «Transferir»; mapa de fábrica `controllers/_/nuun.json`; ciclo con `particles`, `converge`, `burst`, `glow` y `finish`; modo directo con sólo el botón; registro `controller`; sale apagando con `CatchupSurface.leave` (`afba853`). Pruebas con agente falso (`opensMIDI: false`). Probado a mano en la M1 con el Launchpad, donde el agente 0.5.0 se trabó (bloqueo mutuo) y dio -2 al volver nüün: arreglado en el agente 0.5.1. **Falta en nüün:** volver a fijar el core y pasar a `SurfaceClient.leave`, `Nu9veSurfaceTesting.FakeAgent` y `MIDIColor.nearest`; probar con el 0.5.1 instalado |

## nu9ve-lights-v1

[Luces de la suite v1](../contracts/nu9ve-lights-v1.md), borrador del 2026-11-29, con el plan en [luces en la suite](lights-next.md). El agente las sirve desde 0.4.0 por el motor `suite` (`lights_v1`). La M1 tiene el 0.4.0 desde el 29 nov (lo instaló solo nüün, [agente §3.1](#nu9ve-agent-v1)), firmado con Apple Development; falta aceptar «Red local» y emparejar el puente.

| Quién | Papel | Estado |
| --- | --- | --- |
| Core | Dominio `nu9ve-lights`, protocolos `nu9ve-hue` y `nu9ve-kasa`, el agente y el cliente `Nu9veLights` | **Hecho en el core el 2026-11-29** (L0a a L1, agente 0.4.0), con pruebas de un puente Hue y aparatos Kasa falsos, del agente con el protocolo falso de QA y de `Nu9veLights` contra un agente falso y contra el real en QA. Sin probar con el puente ni los Kasa reales, ni el permiso de red local con un agente firmado ([§10.1](../contracts/nu9ve-lights-v1.md#101-red-local-en-macos-15)). Kasa sólo se lee (escribir es L2) |
| Stalker | Primer cliente (L1-Stalker): acciones `lights.*`, LEDs con el color real, Configuración → Luces, `lights` en `scenes.json` y `scene.ndjson` | **Hecho el 2026-11-29 en la build 16** (`b9e6e6f`, core fijado en `5888153` con `d8d38cd`): usa `LightsClient.standard()` y sólo muestra Luces con `isAvailable`. `lights.look.select` (`look` o `look/transición`) llama a `setLook(app: "stalker", profileID: nil)`; `lights.toggle` y `lights.brightness` (pasos de 25 %) a `set(target, LightState(on:/brightness:), transition: .fast)`; `watch()` para el estado. Configuración → Luces empareja con `pair(bridge:)` y reintenta mientras responda `link_button`, avisa de la red local y edita *looks* con favoritos y «Guardar lo que hay ahora» (`library`/`writeLibrary`, capas `app` y suite). LEDs con el color del *look* o el `preview` de la luz. Verificado: `scripts/check.sh` (158 pruebas) y `swift test --filter StalkerLights` contra el agente 0.4.0 en QA (`vivo/cut` en menos de 200 ms, LED azul, el toggle apaga la sala). **Falta a mano:** la pestaña a ojo, el puente y los Kasa reales. `lights.effect.toggle` espera a L3 (`effect_start` reservado). **Color exacto, decidido por el usuario el 29 nov:** el core acepta `#rrggbb` (`MIDILight.rgb`, `rgb` en la luz de [surface §4](../contracts/nu9ve-surface-v1.md#4-mensajes) y `feedback.rgb` del perfil, agente 0.4.1). **Falta en Stalker:** volver a fijar y mandar el color del *look* en `rgb`, junto al más cercano de los nueve, que sigue en `color`. **Abierta:** si los favoritos van solos a una fila de pads; hoy el mapa de fábrica no pone *looks* y se asignan con «Aprender» |
| nüün | Edita la capa suite junto a «Controladores» (L2-nüün) | Sin empezar |

## nu9ve-device-v1

[Identidad de dispositivo v1](../contracts/nu9ve-device-v1.md), propuesta del 2026-11-22 (F0 de [varias máquinas](suite-devices.md)). nüün lo crea desde el 2026-11-22.

| App | Papel | Estado |
| --- | --- | --- |
| nüün | Lo crea al registrar el primer disco, hasta que exista el agente `nu9ve` | **Creado y nombrado en la M1** (2026-11-22, `n-creator-utils` `c85b881` y `0212b02`): `device.json` con `0600` y `host_check`; la persona lo llamó «M1» (antes «Mac 5577», mismo `device_id`). Ajustes → Discos muestra y cambia el nombre, y lo lee sin crear el archivo (`suite_device` con `peek`). Pasa la referencia del core. **Desde `680554f`** (2026-11-23), con el agente instalado sólo lee y renombra el archivo del agente: no lo crea ni reemplaza uno copiado. Falta crearlo en la M4 |
| nove, Atlas, Clipper | Lo leen para decir en qué máquina vieron un disco | Sin empezar |

## nu9ve-volume-v1

[Identidad de volumen v1](../contracts/nu9ve-volume-v1.md), propuesta del 2026-11-22 (F0). Cierra A3 cuando nüün la implemente.

| App | Papel | Estado |
| --- | --- | --- |
| nüün | Registra discos (único con rol `archive`), observa, escribe su carpeta con recibos, manifiestos, snapshot e índice, y adopta un disco en otra Mac. Muda `nu9ve-volumes` al core con este contrato | **F0 en la M1** (2026-11-22; `n-creator-utils` `c85b881`, `0212b02` y `7d7eb7b`, core fijado en `9711564`; su `docs/contracts/suite-volume-f0.md`). MEDIA502 registrado como `archive` (exFAT) y ESSD como `work` (HFS+), cada uno con marcador e índice en `.nu9ve/apps/nuun/` (7 666 y 1 960 datasets). **Aceptado en ventana:** «Adoptar este disco…» con los dos discos en un entorno con catálogo vacío; snapshot de MEDIA502 verificado; hashes y fechas iguales antes y después. **`nu9ve-volumes` mudado** al core (U2): nüün borró su copia y toma del módulo `marker` las reglas del marcador y de los estados. **Tope del índice, decidido por el usuario y hecho** (`01b4c20`): un dataset por proyectos × carpeta de primer nivel, con hash de manifiesto; MEDIA502 baja de 5,1 MiB a 20 KB (7 666 archivos en 27 grupos) y ESSD a 2,7 KB. Pasan `index_problem` de la referencia. No cambia el contrato (§13.4 se puede cerrar). **Falta:** prueba en la M4 y cotejo de MEDIA502 en Windows, con pasos en su STATUS |
| Atlas | **Sólo lo urgente** (decisión del usuario, 2026-11-22): raíces por volumen en `config/atlas.json`, para que deje de crecer atado a una ruta; su carpeta en los discos de trabajo (ESSD, XSSD). Sus flujos pasan a nove | Sin empezar. Hoy usa `/Volumes/ESSD/…` |
| nove | Raíces por volumen; «disco no conectado»; su carpeta en los discos de trabajo (excepción a su modelo §9, que decide su sesión). **F0 (A70 y A76)** | Lectura de marcadores reales en ESSD y MEDIA502 sin escritura. Escribir índice y adoptar comprobados con dos bibliotecas y un disco de QA. [Estado](../../nove/docs/STATUS.md#suite-varias-máquinas-2026-11-23) |
| Clipper | Su carpeta en los discos de trabajo | Sin empezar |

## nu9ve-artifact-v1

[Artefactos de datos v1](../contracts/nu9ve-artifact-v1.md)

nove los produce desde el 2026-11-20 y Clipper los consume.

| App | Papel | Estado |
| --- | --- | --- |
| nove | Productor: gráficas, mapas y comparaciones de «Datos» y de los benchmarks (S10) | **`artifact_export`** (`2f5468d`, core fijado en `39c1b9b`, su A57): una revisión de un dataset tabular o las velas de un par OTC. El motor dibuja el PNG sin dependencias nuevas, guarda todos los puntos en `drawn.csv` y valida con `nu9ve_artifact::open_package` antes de publicar. Lo `personal` pide `release` en un diálogo de la Mac y nunca sale por MCP. Sin mapas ni animación. Falta un recorrido nove → Clipper con un paquete real. **Salidas (A95, en integración):** exporta lienzos con PDF y `documents` (Markdown, DOCX) de la versión menor del 2026-11-24 |
| Clipper | Consumidor: overlay en la timeline (póster como imagen, cuadros como video) | `clipper overlay import-artifact` (`clipper` `0e3056f2`, core fijado en `699ccaf`): comprueba en Rust con `nu9ve-artifact` (`artifact_inspect`), póster en `data.chart`, cuadros a ProRes 4444 con `--animated`, procedencia en la escena, `personal` sólo con `--allow-personal`. Visto en un proyecto de QA con `scene-frame`; sin export completo ni TUI. Las animaciones declaradas se rechazan |
| `ai/video` | Consumidor: cuadros o animación declarada a video | Sin empezar |
| neuf | Consumidor en su proyecto | Sin empezar |

## nu9ve-bench-v1

[Registro de benchmarks v1](../contracts/nu9ve-bench-v1.md), con `rust/nu9ve-bench`, `scripts/nu9ve_bench.py` y `scripts/bench-from-atlas.py`, y desde el 2026-12-03 con [`Nu9veBench`](../swift/README.md#nu9vebench-corridas-de-nu9ve-bench-v1-desde-swift) para las apps de Swift (macOS e iOS). Una app de Swift que ya fija `swift` no suma rutas a `vendor/nu9ve-core.paths`: agrega el producto `Nu9veBench` a su target.

Clipper escribe en el registro desde el 2026-11-21.

**Versión menor del 2026-11-25 (`resources` y `soak`, §5.1 y §5.2):** cada app suma a su gate un soak de su operación más repetida (peticiones al motor, lecturas de proyecto) con un límite de pendiente de memoria, para detectar fugas o cambios raros; nove las grafica. Lo que tiene cada app hoy y lo que le toca:

| App | Qué mide hoy | Qué le toca |
| --- | --- | --- |
| Clipper | **Adoptado** (2026-11-21): fija contrato, crate, ayudante y ejemplos en `6284877` (`ad80ef2a`). `scripts/core_bench.py` (`cdb46ebe`) mide la suite dorada con los dos motores con el ayudante de Python: suite `clipper-engine`, casos `golden/<dominio>` y `compose/score`, entradas por SHA-256 de `reads.json` y del módulo de casos. Línea base de M0 en `docs/benchmarks/2026-11-21-m0-engine-baseline.{md,ndjson}` (`835f4fc5`). Benchmark de M9 en `docs/benchmarks/2026-11-23-m9-engine.{md,ndjson}` (`4caa4786`) | Flujos del TUI (`tui_flow_bench.py`) al registro, petición en caliente, caché fría y exports por rango; repetir el benchmark después de R7, que movió el export al motor |
| nüün | `scripts/engine_bench.py` (`25a356b`) escribe `bench/nuun.ndjson` con el ayudante del core: seis lecturas del dorado en Python y Rust con `response_equal`, el recorrido de un árbol de fixture y un soak de 2 000 lecturas del catálogo a un `rpc-serve` vivo (`--check-soak` para el gate) | Llevar el soak al gate y sumar las copias en GiB/s |
| Atlas | `atlas_vision/engines/bench.py`: corridas en `derived/bench/` y líneas base en `config/bench.json` | Traducido en sólo lectura por `scripts/bench-from-atlas.py` y, desde el 2026-11-24, por `nu9ve_bench::atlas` en Rust, con los mismos `run_id`; los hitos de `analysis/history/evolucion.json` entran como corridas de sólo calidad (versión menor) y `derived/bench/*.ndjson` se lee como registro. Le toca escribir el formato nuevo en su sesión |
| nove | Mediciones del worker tabular, Parquet y el `measure` de `nu9ve-algo` | S10 (A95, en integración): fuentes de sólo lectura (registros y repos de Atlas con `nu9ve_bench::atlas`), tablas `bench:runs` y `bench:quality`, comparación y unión con sesiones de agentes. **A96 (en integración):** `scripts/gate-bench.py` escribe `nove-gate` (duraciones del gate, pruebas, tamaños) y `nove-engine` (arranque, memoria en reposo y un soak de 2 000 peticiones con su pendiente) en `bench/nove.ndjson` |
| Clipper | Ver arriba | Un soak del motor (`measure_soak` con el `pid` del motor) en su gate, con `resources` |
| curado, SoundBender | Dorados de paridad y de LUFS | Traductores por escribir; su calidad es `bytes_equal` o un máximo absoluto con tolerancia |
| Fractos | Nada en el registro todavía. En Debug, `FractosRequestLedger` anota cada intento HTTP (`771bb3d9`); el plan B0–B4 está en su `docs/BENCHMARKS.md` (`f49b09bf`) | Fijar el core con `Nu9veBench` (B0, hecho en el core el 2026-12-03) y empezar B2: el modo bench de la Mac sobre fixtures, en `bench/fractos-mac.ndjson`. Los conteos de peticiones van como calidad (`requests`, `repeated_reads`, `busy_over_serial`, `reference: null`, `limit`, `le`). El simulador de iOS tiene su propia clave de máquina |

## nu9ve-notifications-v1

[Avisos del sistema de las apps de nu9ve v1](../contracts/nu9ve-notifications-v1.md)

Leído en el código el 2026-11-10; nadie probó un aviso desde esta sesión.

| Regla | nove (Windows) | nove (Mac) | nüün (Mac) | nüün (Windows) | curado | Fractos Mac | Stalker |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 Cola en el motor | Sí (`deliveries.rs`) | No: publica la app | No: publica la app | No | No | No | No: publica la app |
| 2 Catálogo de tipos | Implícito en el motor (web, OTC, prueba) | Implícito | Un tipo: tarjeta detectada. Falta fin de trabajo | No | No | No | Un tipo: sesión guardada (o guardada con problemas) |
| 3 Por defecto y control | Sí: «todo salvo excepciones» (A36), prueba de canal | Opt-in por vigilancia | Sin ajustes de avisos | No | No | No | Sin ajustes de avisos; permiso pedido al primer guardado |
| 4 Contenido | Sí: tres líneas, botón «Ver en el Buzón», argumentos validados | Parcial | Parcial: título y recomendación; sin botones | No | No | No | Parcial: título y nombre de la carpeta con detalle; sin botones |
| 5 Identidad y límites | Sí: etiqueta y grupo, 30/h, 12 h, reintentos | Identificador por aviso | Identificador por tarjeta; sin límite | No | No | No | Identificador estable por sesión (`session:<carpeta>`, 2026-11-26, `28e59a4`): uno repetido reemplaza, no duplica; sin límite |
| 6 Urgencia | Sí: recordatorio para señales de estrategia | No | No | No | No | No | No |
| 7 Sonido | Del sistema | Del sistema (pide `.sound`) | Silencioso (sólo pide `.alert`) | No | No | No | Silencioso (sólo pide `.alert`) |
| 8 Adaptador | Sí: rol `--deliver-toast`, activación COM | En la app | En la app; el clic abre Ingreso | No | No | No | En la app; el clic abre la carpeta de la sesión en Finder; protegido sin bundle real |
| 9 Validación | Automática sí; clic físico pendiente | Con ayudante ficticio; aceptación del sistema pendiente | Sin pruebas vistas | — | — | — | Sin pruebas |

Primeros pasos sugeridos:

- **nüün (Mac):** avisos de trabajo terminado y fallido con la app en segundo plano, con «Ver resultado» y «Expulsar tarjeta»; sección Avisos en Ajustes; sonido.
- **nüün (Windows):** el adaptador copiando el rol de nove con comentario de origen, cuando `plan`/`apply` estén en la ventana ([brief S9](audits/session-briefs-2026-11-10.md#s9--integración-de-sistema-en-la-ventana-de-windows)).
- **nove (Mac):** llevar el canal del sistema a la cola del motor al alcanzar el esquema actual, para que Mac y Windows compartan límites, alcance y caducidad.
- **nove (Windows):** registrar el clic físico; decidir si el canal nace encendido.
- **curado y Fractos Mac:** sólo cuando tengan algo que avisar en segundo plano.

Brief: [S18](audits/session-briefs-2026-11-10.md#s18--avisos-del-sistema-en-nüün-para-mac).

## nu9ve-sound-v1

[Sonido de tema de las apps de nu9ve v1](../contracts/nu9ve-sound-v1.md)

Leído en el código el 2026-11-10; nada escuchado.

| Regla | Fractos Mac | Fractos iOS | nüün | nove | curado |
| --- | --- | --- | --- | --- | --- |
| 1 Motor v2 | Sí, receta 3 | No: motor v1 | No | No | No |
| 2 Señales y gestos | Sí: es el origen de la tabla | Vocabulario propio de 11 acciones | No | No | No |
| 3 Voz por skin | Sí, por tema | Por tema | No | No | No |
| 4 Entrega | Motor Swift | Motor v1 | — | — | — |
| 5 Reproducción | Sí: precarga, límites, fatiga, reposo a los 20 s | `AVAudioEngine` con grupos y caché | No | No | No (tiene respuesta visual y háptica de teclado, no sonido de interfaz) |
| 6 Silencio | No: sólo en QA; no lee la preferencia del sistema | Coordinador de sesión de audio | No | No | No |
| 7 Por defecto y ajustes | Encendido por defecto (cumple la decisión); dos interruptores en Ajustes, sin volumen, sin «Silenciar» a un paso ni aviso de primera vez | Efectos, voz, volúmenes y háptica; sincroniza con su API | Parcial: Windows guarda `app.interfaceSounds`; nada suena | No | No |
| 8 Háptica | Sí, sin probar con trackpad | Sí | No | No | Háptica propia en Mac |

Primeros pasos sugeridos:

1. **Mac, con el repo de la web:** confirmar este contrato contra el motor de la web, resolver la pregunta de niveles y exportar el paquete (S19).
2. **Usuario:** confirmar las voces de los skins que Fractos no tiene (§3).
3. **Fractos:** decir en sus documentos que el v2 es el vigente; en la app de Mac, «Silenciar» a un paso, volumen y reglas de silencio.
4. **nüün Windows** como primera app consumidora (paquete): ya tiene los cinco skins y un `ThemeService` central.
5. **nüün Mac** con el motor Swift, cuando se decida dónde vive lo compartido.

## nu9ve-theme-v1

[Tema visual de las apps de nu9ve v1](../contracts/nu9ve-theme-v1.md)

**Época** ([§5](../contracts/nu9ve-theme-v1.md#época-de-los-skins-de-época), 2026-11-22): `Nu9veTheme` (Swift) y `Nu9ve.Core` (C#) la traen desde el core, y `PeriodWindowBar` de `NuMacShell` toma papel y tinta de los roles. Ninguna app la ofrece todavía en Apariencia: cada una la suma al volver a fijar el core. C# sin compilar ni probar todavía (hace falta el PC con Windows).

**Por omisión con tu color (2026-11-26, [§5](../contracts/nu9ve-theme-v1.md#época-de-los-skins-de-época)):** sin `era` guardado, cada app usa `tinted`; Macintosh empieza en claro (`defaultDark(era:)`), y sus rayas, reglas y bordes llevan el color (`PeriodBarColors.line`, que `PeriodBarColors(roles)` ya trae; `PeriodGrowBox(era:colors:)` para la caja de agarre). Le toca a cada app con Macintosh o Windows 9x al volver a fijar: su valor por omisión de la época, el modo inicial y el marco de la ventana con `line`. nüün ya ofrece la época (su F3) y su marco usa hoy `ink`. Las pruebas de C# de `Nu9ve.Core` ya corren en la Mac y pasan con los vectores nuevos.

Leído en el código el 2026-11-06, sin revisión visual. Revisar al actualizar. La columna de Stalker se releyó el 2026-11-27 en sus commits (`ffe0a8e` y `1d38e1b`, core `6d1d85a`). La columna de Fractos se releyó el 2026-11-10 en `ios-fractos` (`f1a7bcb`, app de Mac y `FractosDesign`), también sin verla.

| Regla | Fractos | curado | SoundShop | nüün | kyu | nove | neuf | Stalker |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 2 Roles | Parcial: roles propios | Parcial: roles propios | Parcial: roles propios | Sí, 15 roles desde `Nu9veTheme`; falta `secondary` | Sí, 15 roles desde `Nu9veTheme`, más `secondary` y el entorno fotográfico neutro | Sí en Windows: 15 roles desde `Nu9ve.Core`; Mac sigue con colores fijos | No: colores del sistema | Sí: 15 roles desde `Nu9veTheme` (2026-11-26, `ffe0a8e`) |
| 3 Contraste | Parcial: `mutedInk` y pruebas en Claro, Oscuro y Matrix; sin matriz | Sí, con matriz y los 110 vectores para `accent` y `onAccent` (TypeScript, 2026-11-16) | Sí, sin matriz | Sí, matriz y [110 vectores fijados](../data/theme-vectors-v1.json) con `Nu9veTheme` | Sí, matriz y los 110 vectores con `Nu9veTheme` (Gótico se prueba en la biblioteca) | Sí en Windows: matriz de sus cinco skins con sus presets y 108 colores | Parcial: texto sobre acento | Sin revisar |
| 4 Apariencia | Parcial: tema, paleta, material, logo, sonido y háptica; claves propias, no el formato común | Sí, el más completo | Parcial: preset, superficie, brillo | Parcial: presets, HSV y modo | Sí: skin, modo, color, contraste, textura y tipografía con migración | Parcial en Windows: skin, color (presets y hex) y modo en el formato común, con migración del modo | Parcial: modo | Sí: modo sistema, claro u oscuro, presets Красный (por omisión), Зона, Сепия y Бетон o uno propio, y época «Con tu color» por omisión (`1d38e1b`) |
| 5 Skins | Sí: nueve materiales (`glass`, `classicMac`, `win9x`, `terminal`, `neon`, `gothic`, `parchment`, `ledger`, `chrome`) | Parcial: cinco estilos propios, incluidos Grano (`curado`), Pixel, Gótico, Cromo y Mínimo. Macintosh, Windows 9x y Terminal pendientes | No: uno | Sí: `glass`, `classicMac`, `win9x`, `terminal`, `gothic` | Sí: washi, Macintosh, Windows 9x, Terminal, Neón, Cristal, Grano y Mínimo | Sí en Windows: Puerto, Carta náutica, Macintosh, Windows 9x y Terminal | No | Sí: Cristal (por omisión), Macintosh, Windows 9x, Terminal y Gótico, con las barras de época de `NuMacShell`; Macintosh empieza en claro |
| 7 Identidad | Sí | Parcial: falta lo de barrio | Sí | Parcial: presets suizos | Sí | Sí en Windows: Puerto y sus tres direcciones | No | Sí: «Девять» (2026-11-26), sólo visual; la app sigue llamándose Stalker |
| 8 Todas las ventanas | Sí en código (Mac): `ThemedWindowContent` da barra y atmósfera a Ajustes y Acerca de | Sin revisar | Sin revisar | Sí (2026-11-07): principal, Ajustes y Acerca de en los 5 skins | Sin revisar | Sin revisar | Sin revisar | Sí en código: Configuración, «Acerca de» y el panel de la barra; Configuración y «Acerca de» en dos filas (sin navegación). Capturas de QA en Macintosh, Windows 9x y Cristal; Gótico y VoiceOver sin probar |
| 9 Idioma | No en Mac: sólo español, sin catálogo de textos; iOS con catálogo incompleto | Parcial: selector persistente en el WebView, español base e inglés para parte de React. Faltan mensajes y menús nativos, textos dinámicos y recorrido bilingüe | No | Sí | No | Sin revisar | Sin revisar | Sin revisar |

Una app adopta el contrato añadiéndose aquí con lo que le falta. Primeros pasos sugeridos:

- **nüün:** roles, contraste y presets suizos hechos (2026-11-07). Skins Grano, Macintosh, Windows 9x y Gótico (2026-11-07). Terminal hecho; Grano retirado. Faltan la opción de Contraste y la tipografía suiza del wordmark. **Windows (2026-11-09, maqueta):** mismos roles y cinco skins portados a C# con su matriz, más una prueba de contraste por superficie con skin (`SurfaceChromeTests`). En Windows la ventana y sus botones siguen siendo del sistema ([windows-app-v1 §3](../contracts/windows-app-v1.md#3-tema)).
- **SoundBender (2026-11-16, `e1635e8`):** juego de skins completo en colores: Original (el suyo, sin cambios y por omisión, con capturas idénticas byte a byte), Cristal claro como contraste (decisión del usuario) y los tres comunes, con `Nu9veTheme` desde su copia fijada en macOS 15. El lienzo y el pincel conservan los colores del usuario. Faltan la ventana cuadrada de época, los radios y la tipografía de cada skin.
- **Identidad propia (2026-11-16, core `4b07443`):** `Nu9veTheme` ya no trae colores de ninguna app. nüün declara su ámbar y sus presets suizos en `NuunCore/ThemeIdentity.swift` (`1cd1690`), con los mismos valores. kyu ya tenía los suyos (Kyū·washi, neón) en `KyuSkin` y no cambió (`2de4e0f`). Una app que adopte el paquete conserva su original y su contraste, y suma los comunes de `ThemeSkin.commons`.
- **nüün en Windows (2026-11-16):** la base de C# se mudó a [`windows/`](../windows/README.md). Igual que en Swift, sin colores de ninguna app: nüün declara su ámbar, sus presets suizos, Cristal como original y Gótico como contraste en `Nuun.Core/Theme/NuunTheme.cs` (`cb31a06`). Usa la base desde su copia fijada, con la misma apariencia.
- **Kyū (2026-11-16):** usa `Nu9veTheme` desde su copia fijada en macOS 15. Cristal, Macintosh, Windows 9x y Terminal toman los roles comunes en contraste neutro. El fondo de la foto y de la cuadrícula se comprueba en gris neutro.
- **nove en Windows (2026-11-16, `cee0684`, [A40](../../nove/docs/decisions.md)):** adopta `Nu9ve.Core` y `Nu9ve.WinUI` desde su copia fijada (`d82eb2a`). Puerto es el original (el agua de Harbor, Mica y `#1D7A85`), Carta náutica el contraste (papel y tinta, ventana sólida, siempre claro) y Macintosh, Windows 9x y Terminal los comunes. Las tres direcciones son presets (Puerto, Atlántico, Anochecer). Las claves Harbor son los pinceles de los roles y los estados siguen las reglas de la suite (decisión del usuario). 87/87 en C# y capturas de los seis casos en QA. Falta la app de Mac, la ventana del broker vista y el alto contraste a mano.
- **neuf:** elegir su dirección de cine.
- **SoundShop:** añadir i18n.

- **curado (2026-11-27, `bcb5ca6`, core `6d1d85a`):** `src/lib/suite-theme.ts` porta `ThemeColor`, `ThemeRoles` y `ThemeSurfaces` y da los 15 roles exactos de los 110 vectores y de los 44 de época (2 473 comprobaciones). Ningún estilo lo usa todavía: falta llevar los roles comunes a sus tokens CSS. No ofrece Macintosh ni Windows 9x, así que la época no le aplica.
- **curado (revisado el 2026-11-22, core `2d45333`):** `bun test src/lib/theme.test.ts` comprueba `accent` y `onAccent` en los 110 casos y añade sus 11 bases a la matriz de los cinco estilos propios. La ruta propuesta es portar los roles a TypeScript con los mismos vectores, mantener la barra nativa de Tauri y aplicar la apariencia a la ventana y el acento al auxiliar Metal. Faltan los demás roles, los skins comunes y su verificación por sistema. La preferencia sigue en Theme v2 de curado. [Detalle](../../curado/docs/SUITE.md)

## nu9ve-icon-v1

[Ícono de las apps de nu9ve v1](../contracts/nu9ve-icon-v1.md)

Generador en [`brand/`](../brand/README.md) desde el 2026-11-29. Ningún repo guarda lo generado: cada app fija el generador y lo corre al empaquetar (decisión del usuario del mismo día). Con `AppIconStyle` en `Nu9veTheme` y `Nu9ve.Core`, `ThemePreferences.Icon` en C# y `AppIconSwitcher` en `NuMacShell`. Al 2026-11-29 los usan nüün y Stalker. Ninguna pone todavía la marca de la barra de título, que es opcional.

| Regla | nüün | nove | Stalker | SoundBender | Fractos | Clipper | curado | neuf | kyu |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 4 Genera al empaquetar desde su copia | Sí (`c2b4c2f`) | Sí (`b23ff33`) | Sí (`471a8be`) | Sí (`b6f6259`) | No | No | Sí (`9605207`) | Sí (`ec7ed19`) | Sí (`ec20bc3`) |
| 5 Apariencia → Ícono, `icon` guardado | Sí | Sí (`icon` en `theme.json`) | Sí | Sí (por perfil) | No aplica (íconos por tema) | No | No (falta Apariencia → Ícono) | Sí (`neuf.icon`) | Sí |
| 6 Bender en el paquete, original en la ventana | Sí (MediaBender; falta Windows) | Sí en Mac (DataBender; Windows no) | Sí (ScreenBender y devyat) | Sí | No | No | Sólo el Bender (BeatBender); el original, no | Sí (FilmBender) | Sí (LightBender y el sello kyū) |
| 6 Plantilla de la barra de menús | Sí, con sus estados | No aplica | Sí, con sus estados | No aplica | No aplica | No aplica | No aplica | No aplica | No aplica |
| Marca en la barra de título (`windowMark`) | No | No | No | Sí (`636ee89`, con `mark.pdf` desde `90ac1f8`) | No | No aplica | No | No | No |

Al 2026-11-30, leído en los commits de cada app; **nadie ha mirado todavía el ícono en el Dock** ni el cambio de ícono en una app instalada.

Primeros pasos sugeridos para cada app, en un cambio propio:

1. Sumar a `vendor/nu9ve-core.paths` el contrato, `brand/scripts`, `brand/sources` y `brand/fonts.json`, y volver a fijar el core.
2. En el paso de empaquetado, `python3 -I vendor/nu9ve-core/brand/scripts/make-icons.py <clave> --out <carpeta de build>` y usar de ahí el `AppIcon.icns` (o `app.ico`) del Bender como ícono del paquete y el original como recurso. Nada de lo generado entra al git de la app.
3. Ofrecer Apariencia → Ícono con los dos íconos y aplicarlo al arrancar (`AppIconSwitcher.apply` en Mac, `AppWindow.SetIcon(style.IcoPath(…))` en Windows).
4. Fractos: nada que adoptar salvo, si quiere, el Bender como su ícono por omisión.

Las fuentes de los íconos son OFL y van como trazados desde el 2026-11-29 ([§7](../contracts/nu9ve-icon-v1.md#7-fuentes)): nada que decidir al publicar. La marca de la barra de título (`mark.*`) reemplaza, cuando la app quiera, a su marca propia (SoundBender tiene `BrandMark`). **Nada que decidir para adoptarlos** (el usuario, 2026-11-29): los nombres Bender son del ícono y de la marca; si un bundle cambia de nombre es aparte, y `benders` es la marca de la línea, no una app.

## windows-app-v1

[Apps de Windows de nu9ve v1](../contracts/windows-app-v1.md)

nove y curado leídos en sus repos el 2026-11-07; nüün probado en Windows 11 el 2026-11-09 (compilación, pruebas, capturas y recorrido por UI Automation).

| Regla | nove 0.12 Windows | curado 0.1 (Tauri) | nüün 0.1 Windows (maqueta) |
| --- | --- | --- | --- |
| 0 Motor común | Sí: Rust, named pipe, pruebas de contrato | Sí: Rust + comandos Tauri | Parcial: protocolo de `media rpc-serve`, transporte probado en memoria; motor no portado (volúmenes de Mac) |
| 1 Barra de título | Sí: `TitleBar` | Barra decorada del sistema en Windows (THEMES.md) | Sí: `TitleBar`, botones del sistema teñidos, dos filas en skins de época |
| 2 Ventana | Parcial | Sin revisar | Parcial: tres modos con tamaños de Mac por DPI, compacto encima; no recuerda el marco |
| 3 Tema | Parcial: «Puerto» claro/oscuro/alto contraste en código, sin captura de alto contraste | Sí en la WebView; alto contraste sin revisar | Sí en código y capturas: cinco skins, roles y superficies probados, vectores compartidos; alto contraste sin revisar a mano |
| 4 Teclado | Parcial: menús de bandeja con teclado; catálogo y access keys sin revisar | Sí en la WebView (remapeo); access keys no aplican | Parcial: catálogo con pruebas, aceleradores, `AccessKey`, panel Ctrl+/; sin badges de Ctrl/Shift |
| 5 Acerca de | Sí | Sin revisar | Sí (maqueta) |
| 7 Ajustes | Sí | Sí | Parcial: Apariencia y Teclado |
| 8 Sistema | Sí: host, bandeja, StartupTask, avisos, Credential Manager; falta aceptación física de sesión/suspensión | Sin segundo plano | No aplica todavía: sin segundo plano |
| 9 Paquete | Parcial: MSIX con certificado de desarrollo | Parcial: instaladores generados, uso en Windows pendiente | Parcial: MSIX empaquetado sin firmar; Setup con identidad en demostración |
| 10 Validación | Sí: `NOVE_QA_ROOT`, UI Automation | Pruebas automáticas en Windows 11; GUI pendiente | Sí: `NUUN_QA_ROOT`, `qa-skins.ps1`, UI Automation; 55 pruebas |

Las demás apps no tienen cliente Windows. El [mapa de la suite](suite.md#plataformas) dice cuál podría tenerlo y con qué motor.
