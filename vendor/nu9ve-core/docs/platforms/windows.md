# Windows en la suite nu9ve: guía, base reutilizable y aprendizajes

Estado: **guía.** Las **reglas** están en [apps de Windows v1](../../contracts/windows-app-v1.md); esta página explica **cómo** cumplirlas, qué base de código ya existe (`Nu9ve.Core` y `Nu9ve.WinUI` en [`windows/`](../../windows/README.md)) y qué se aprendió en nove, curado y nüün. Lo que nove y nüün repiten y todavía no sube está en Windows: qué subir; el estado de cada app, en estado. Nada de esto declara una app lista para producción.

## 1. Qué hay hoy

| App | Cliente Windows | Motor | Estado comprobado | Dónde |
| --- | --- | --- | --- | --- |
| **nove** | C#/WinUI 3 nativo | Rust por named pipe | MSIX de desarrollo; host de fondo, avisos, MCP; QA por UI Automation | nove (privado) |
| **curado** | Tauri + WebView2 | Rust (`audio-engine`) | Compila y pasa pruebas en Windows 11; NSIS y MSI generados; no escuchado en Windows | `curado/docs/WINDOWS.md` |
| **nüün** | C#/WinUI 3 nativo | Rust en migración ([`engine/`](https://github.com/nu9ve/n-creator-utils/blob/master/engine/README.md)); Python en Mac | Shell, cinco skins, Ingreso/Flujos/Biblioteca/Ajustes/Acerca de. Con el motor de Rust muestra los datos reales del PC (`snapshot`, destinos, tarjetas montadas y su contenido) y registra destinos; `--maqueta` para demos. Setup con forma; MSIX empaquetado sin firmar | [`native/windows`](https://github.com/nu9ve/n-creator-utils/blob/master/native/windows/README.md) |

nüün en Windows **lee** discos con el motor de Rust, que tiene su propio backend de volúmenes de Windows, y el motor ya planea, copia con verificación sin caché y reanuda tarjetas por línea de comandos. La **ventana** todavía no planea ni aplica: `RpcEngine` responde `not_on_windows` ([STATUS](https://github.com/nu9ve/n-creator-utils/blob/master/docs/STATUS.md#por-área)). Nada se ha probado con una tarjeta real.

## 2. Stack y versiones

Las apps nativas de la suite en Windows usan **lo mismo que nove**, para que una pieza sirva en varias sin traducirla:

| Pieza | Versión fijada | Nota |
| --- | --- | --- |
| .NET | 10 (`net10.0-windows10.0.22000.0`) | `TreatWarningsAsErrors`, `Nullable` |
| Windows App SDK | 1.8.260921001 | `TitleBar`, `AppWindow`, `InputNonClientPointerSource` |
| Win2D | `Microsoft.Graphics.Win2D` 1.3.2 | Direct2D desde C#. Sólo en `Nu9ve.Drawing`, que referencia quien pinta una [lista de dibujo](../../contracts/nu9ve-draw-list-v1.md): las demás apps no lo cargan |
| Pruebas | xUnit 2.9.3, Test SDK 17.14.1 | sin UI; contrato contra el motor real donde corre |
| Mínimo | Windows 11 (22000) | Windows 10 no se promete |
| Apps web | Tauri 2 + WebView2 (curado) | mismo tema por variables CSS |

Un paquete nuevo se decide y se anota aquí antes de usarlo. Ni nüün ni nove dependen del Community Toolkit: las *settings cards* y los controles con skin son propios.

## 3. Capas reutilizables

```mermaid
flowchart TB
  subgraph Suite["Base de la suite (windows/ de nu9ve/core)"]
    P["Nu9ve.Core.Portable (net10.0)<br/>tema puro, superficies por skin, atajos, ventana,<br/>formato, sobre y marco del motor, registro, comandos"]
    C["Nu9ve.Core (Windows)<br/>named pipe, Job Object;<br/>re-exporta la parte portable"]
    W["Nu9ve.WinUI<br/>ThemeService, NuSurface/NuButton/NuToggle,<br/>NuBanner, NuSectionHeader, NuEmptyState,<br/>NuNavigationTabs, PeriodWindowBar, WindowChrome, Storage"]
  end
  subgraph App["Cada app"]
    AL["App.Client (net10.0)<br/>DTOs, modelos de vista,<br/>transporte por stdio"]
    AC["App.Core<br/>cliente del motor, DTOs, catálogo de atajos,<br/>textos de códigos"]
    A["App WinUI<br/>páginas, AppState"]
    S["Setup con identidad"]
  end
  P --> C
  P --> AL
  C --> W
  C --> AC
  AL --> AC
  W --> A
  AC --> A
  W --> S
```

| Capa | Qué tiene | Qué **no** tiene |
| --- | --- | --- |
| `Nu9ve.Core.Portable` (`net10.0`) | `ThemeColor`, `ThemeRoles` (port literal de Swift), `ThemeSkin` con medidas, `ThemePreferences` (formato común, validación por campo), `SurfaceChrome` (cómo dibuja cada skin un panel, botón, píldora, tarjeta, la cápsula de la navegación y un aviso), `ShortcutRules`, `Layout` (canaleta, encaje en monitor), `Treemap`, `InstallerArguments`, `WindowShapes`, `Format`; del motor, el sobre v1, los errores, el marco de 4 bytes sobre un `Stream` (`EngineFrame`) y el registro; las reglas del catálogo de comandos (`CommandCatalogRules`) | APIs de Windows, WinUI, los métodos del motor de ninguna app |
| `Nu9ve.Core` (Windows) | Lo que sólo existe en Windows: el cliente del named pipe (`EnginePipeClient`, `EnginePipeEndpoint`) y el trabajador de una vez con Job Object (`OneShotWorker`). Referencia la parte portable, así que quien lo referencia ve todo como antes de partirlo | WinUI |
| `Nu9ve.WinUI` | `ThemeService` (roles → pinceles compartidos, alto contraste del sistema, Mica), controles con skin, avisos (`NuBanner`), secciones (`NuSectionHeader`, `NuEmptyState`), navegación en cápsula (`NuNavigationTabs`), barra de ventana con la época (`PeriodWindowBar`), franja de título de época, `WindowChrome` (esquinas DWM, botones del sistema teñidos), `Storage` configurable por app, constructores `UI.*`, animación de transferencia | Catálogos o rutas de una app |
| `Nu9ve.Drawing` | El reproductor de [nu9ve-draw-list-v1](../../contracts/nu9ve-draw-list-v1.md) con Direct2D (Win2D), aparte para que sólo cargue Win2D quien lo usa; el lector está en `Nu9ve.Core.Portable` | Controles: la app decide en qué superficie pinta y cuándo |
| `App.Core` | Lo propio: los métodos de su motor, DTOs tolerantes, maqueta, catálogo de atajos, textos de los códigos | UI |

- Las vistas **eligen un rol** (`SurfaceKind.Panel`, `TextRole.Heading`); el skin decide cómo se ve. Ningún `switch` de skin vive en una página ([tema §1](../../contracts/nu9ve-theme-v1.md#1-tres-capas)).
- `Nu9ve.Core.Portable`, `Nu9ve.Core` y `Nu9ve.WinUI` viven en [`windows/`](../../windows/README.md) de `nu9ve/core`, y cada app los toma de su copia fijada. No traen colores ni textos de ninguna app: cada una pasa su identidad a `ThemeService.Install`.

## 4. Ventana y barra

- **`TitleBar` de Windows App SDK** con `ExtendsContentIntoTitleBar`. Los botones del sistema quedan a la derecha (minimizar, maximizar con Snap Layouts, cerrar); la app nunca los dibuja.
- `PeriodWindowBar` (de `Nu9ve.WinUI`) arma la barra: la franja de época detrás de la `TitleBar`, la marca (`NuMark`, desde el `mark-20@3x.png` que genera el paso de íconos) y el nombre en `LeftHeader`, a 12 del borde, la navegación (`NuNavigationTabs`) en `Content` y las acciones en `RightHeader`. Con un skin de época que lleva franja de título (Macintosh, Windows 9x), la navegación y las acciones bajan a una segunda fila, igual que `SkinWindowBar` en Mac: la navegación no se lee sobre rayas ni sobre un degradado. `SingleRow` deja todo en la franja, como la barra de una fila del tema §8.
- **Franja de época** (`SkinCaption`) detrás de la `TitleBar`: degradado con el color del usuario (Windows 9x), rayas con caja blanca en el título (Macintosh), dintel (Gótico), regla de fósforo (Terminal). Los botones del sistema se tiñen para leerse encima (`WindowChrome.TintCaptionButtons`); en alto contraste se liberan. Una ventana secundaria sin `ExtendsContentIntoTitleBar` conserva la barra del sistema, que ignora la transparencia: ahí `WindowChrome.Apply` le da el canvas y la tinta del tema en colores opacos.
- **Navegación centrada** (`NuWindowCentered`): se centra en la ventana mientras quepa; al estrecharse deja el centro antes que recortarse. Sobre la franja de 32, `NuNavigationTabs.OnCaption` le quita relleno para que quepa.
- **Esquinas:** Cristal conserva las redondeadas de Windows 11; los skins de época piden `DWMWCP_DONOTROUND`. **Fondo:** Mica sólo en Cristal y con «Efectos de transparencia» activo; si no, canvas sólido.
- **Modos:** mismos tamaños que Mac en DIPs (440×700, 780×820, 1180×900), escalados por `RasterizationScale` y encajados en el área de trabajo del monitor. Compacto queda siempre encima, como en Mac.
- La barra cede por pasos con una regla pura probada (`TitleBarFit`): primero los discos, luego el subtítulo, luego las etiquetas de navegación (quedan iconos con nombre accesible).

## 5. Tema en WinUI

- `ThemeService.Install(Application.Resources)` registra pinceles `Nu.<rol>` y los mismos objetos bajo claves del sistema. Cambiar el color cambia `SolidColorBrush.Color`: todo se repinta sin reconstruir. Cambiar el skin lanza `Changed(skinChanged: true)` y la app reconstruye la vista actual (formas y fuentes).
- **Claves del sistema:** sobrescribir sólo `AccentFillColorDefaultBrush` no llega a los controles, porque sus plantillas resuelven dentro de `XamlControlsResources`. Hay que nombrar las claves propias del control (`SliderTrackValueFill`, `SliderThumbBackground`, `TextControlBorderBrushFocused`, `ToggleSwitchFillOn`…). Comprobado en la captura de Ajustes: el deslizador pasó del azul del sistema al ámbar.
- **Alto contraste:** mandan los colores del sistema (`UISettings.UIElementColor`). `AccessibilitySettings.HighContrastChanged` **no** se puede suscribir en una app de escritorio (0x80070490); el cambio llega por `UISettings.ColorValuesChanged`.
- **Tipografía por rol** con fuentes que todo Windows 11 tiene: Georgia (Cristal, la serif de Mac), Tahoma (Windows 9x), Lucida Console (Macintosh), Cascadia Mono (Terminal), Palatino Linotype (Gótico). Las OFL del contrato (Jersey 15, Pixelify Sans, UnifrakturMaguntia) siguen pendientes de empaquetar.
- **Vectores compartidos:** [`theme-vectors-v1.json`](../../data/theme-vectors-v1.json) tiene 110 casos (5 skins × 2 modos × 11 colores) con el hex de cada rol. C#, Swift (`Nu9veTheme`) y TypeScript (curado) leen el mismo archivo.

## 6. Teclado

- Un catálogo por app (`ShortcutCatalog`) genera los `KeyboardAccelerator`, las tooltips «Título (Ctrl+K)», `AutomationProperties.AcceleratorKey` y el panel Ctrl+/. Las pruebas fallan si dos acciones activas a la vez comparten tecla o si una pisa una tecla del sistema (`ShortcutRules.Reserved`).
- `AccessKey` en la navegación: al pulsar Alt aparecen los KeyTips del sistema, que son la capa de Alt nativa ([interacción §3](../../contracts/nu9ve-interaction-v1.md#3-badges-de-teclas)).
- La puntuación no tiene nombre en `VirtualKey`: coma 188, barra 191, barra invertida 220, corchetes 219/221.
- Un atajo de vista fuera de su vista dice «no disponible» en vez de no hacer nada ([interacción §7](../../contracts/nu9ve-interaction-v1.md#7-respuesta-al-usar-una-tecla)).

## 7. Motor y contratos

| | nove | nüün |
| --- | --- | --- |
| Transporte | Frames JSON de hasta 1 MiB por named pipe con ACL del usuario | Una línea JSON por mensaje por stdin/stdout de `media rpc-serve` |
| Sobre | Propio | `{"ok": true, "data"}` / `{"ok": false, "error": {code, message}}` (`ProtocolBoundary`) |
| DTOs | Escritos a mano en Swift y C# | Lectura tolerante (`JsonNode`): un campo ausente toma un valor neutro |
| Pruebas | Contra el motor real en raíces temporales | Transporte con flujos en memoria; contrato real pendiente hasta portar volúmenes |

- La app de Windows **presenta y pide**; no recalcula planes, copias ni limpieza.
- **Piezas de Rust para un motor en Windows**:
  - `nu9ve_ipc::pipe` sirve y llama a un named pipe con las reglas de [motor §9](../../contracts/nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario), tomadas de `pipe.rs` de nove: un nombre nuevo en cada arranque, `FILE_FLAG_FIRST_PIPE_INSTANCE`, una DACL sólo del usuario, `PIPE_REJECT_REMOTE_CLIENTS`, el usuario del cliente comprobado y siempre una instancia escuchando. El motor pasa un `handler` de bytes a bytes; su cola y el `engine_busy` siguen siendo suyos. Cómo se usa: [rust/README.md](../../rust/README.md#registro-y-nu9ve-mcp).
  - `nu9ve_ipc::pipe::StreamServer` y `connect` sirven y abren un pipe que sigue abierto, con mensajes en los dos sentidos y las mismas reglas; `nu9ve_ipc::watch` avisa de cambios en carpetas, aunque todavía no existan, sin temporizador.
  - `nu9ve_midi::winmm::WinMidi` es el `MidiSystem` de Windows, por WinMM, con la misma API que `CoreMidi` ([nu9ve-midi](../../rust/nu9ve-midi/README.md#abrir-el-aparato)).
  - `nu9ve_ipc::installed` encuentra y comprueba el motor de otra app sin que esté abierta ([registro §10.6](../../contracts/nu9ve-registry-v1.md#106-en-windows)). Lo que le toca a la app que lo ofrece: un alias en su manifiesto para el motor, y publicar su `team_id`, que es el final del nombre de familia de su paquete.
  - `nu9ve-jobs` corre un trabajo como grupo en un Job Object, con la misma API que en Unix.
  - El agente reparte archivos entre máquinas y se anuncia en la red ([canal §9](../../contracts/nu9ve-link-v1.md#9-sistemas)), y sus avisos son archivos en `%LOCALAPPDATA%\nu9ve\agent\notices\`.
  - Las dos usan `windows-sys` 0.61.2, ya fijado por `nu9ve-fs`, `nu9ve-json` y `nu9ve-volumes`: no hay licencias nuevas.
- Una maqueta (`FixtureEngine`) tiene la forma del motor real (copiada de `_snapshot`, `source_cards`/`card_hint` y `recipe`), usa nombres `-DEMO` y lo dice en pantalla. Nunca toca un disco.

## 8. Datos, QA y diagnóstico

- `Storage.Configure("<app>", "<APP>_QA_ROOT", development)`: con la variable, todo va bajo esa raíz; sin ella, Debug y Release usan carpetas separadas en `%LOCALAPPDATA%\<app>`. Variables por app: `NOVE_QA_ROOT`, `NUUN_QA_ROOT`; para curado se propone `CURADO_QA_ROOT`.
- Escrituras atómicas (temporal + `File.Move`). Un error antes de la primera ventana queda en `last-start-error.txt`; uno después, en `last-ui-error.txt`. No contienen datos del usuario.
- Scripts de `scripts/windows/`:

| Script | Para qué | Origen |
| --- | --- | --- |
| `qa-skins.ps1` | Cada skin × página (y compacto) con raíz de QA temporal; par de `--qa-skins` de Mac | nuevo |
| `capture-window.ps1` | Captura con `PrintWindow` (sirve con WinUI y ventanas tapadas) | nove |
| `ui-invoke.ps1` | Recorrer e invocar por UI Automation, el árbol de Narrador | nove |
| `make-icons.ps1` | `-App <clave>`: corre el generador de `brand/` en el PC (`py -3 -I`) y deja `app.ico` por variante y los logos del MSIX; `-Source <png>`: lo mismo desde otro PNG, con System.Drawing | nove (escritor de .ico) |
| `index-assets.ps1` | Registra los logos en `resources.pri`: sin eso la barra de tareas achica el ícono y le pone una placa del color de acento. Con `-New` lo crea para una app que no es WinUI | — |
| `package-msix.ps1` | `-NoSign` empaqueta en `dist\windows\unsigned\` y valida el manifiesto; `-Identity` sube la revisión sobre la instalada; comprueba los `Assets\…` del manifiesto antes de `makeappx` | nove |

## 9. Paquete e instalador con identidad

- **MSIX** por usuario, versión monotónica por build, datos sin virtualizar en `%LOCALAPPDATA%\<app>`. nüün usa la misma identidad que en Mac (`app.nu9ve.media`).
- **Setup propio**, opcional y junto al MSIX ([contrato §9](../../contracts/windows-app-v1.md#instalador-con-identidad)). El de nüün (`NuunSetup.exe`):
  - Ventana sin marco recortada con `SetWindowRgn` en la **forma de la SD de su icono** (`WindowShapes.SdCard`), arrastre por la cabecera con `InputNonClientPointerSource` y − × propios a la derecha.
  - Un solo ornamento: los tres contactos de la tarjeta. Se viste con los cinco skins de la app.
  - Dice qué, dónde, tus datos, permisos y atribuciones **antes** de instalar.
  - Instala con `PackageManager.AddPackageByUriAsync`, con porcentaje real, Cancelar y errores traducidos (certificado no confiable, versión más nueva, app abierta, dependencia faltante).
  - Esc cancela o cierra; Enter es la acción principal.
  - `--quiet --package x.msix` devuelve códigos estables (0 instalado, 1 falló, 2 argumentos, 3 cancelado).
  - Sin paquete es una **demostración rotulada** y no escribe nada en el sistema.
- Cada app elige su forma según su identidad ([tema §7](../../contracts/nu9ve-theme-v1.md#7-identidad-de-cada-app)), sin marcas protegidas. Propuestas por decidir: nove con la vela latina o la rosa de los vientos; curado con un disco o un cassette; kyu con el visor de una cámara.
- Una app de Tauri se empaqueta igual: `package-msix.ps1 -Built <carpeta>` en vez de `-Project`, y su Setup con `-SetupProject`. Con el NSIS de Tauri se personalizan icono, cabecera, barra lateral, idiomas y plantilla. Ver [curado/docs/SUITE-WINDOWS.md](https://github.com/nu9ve/curado/blob/main/docs/SUITE-WINDOWS.md).
- El tema de un instalador NSIS (paleta y tipografía por defines, alto contraste, la app abierta no se cierra a la fuerza, `/DEMO`) está en [`windows/installer`](../../windows/installer/README.md), con un ejemplo que compila cada macro. Entra en una plantilla de Tauri por su ranura `installerHooks`.

### Piezas comunes del Setup y scripts

Lo que nüün y nove repetían vive en el core desde el 2026-12-20: las piezas del Setup en `Nu9ve.WinUI.Setup` (argumentos con `--demo` y rechazo de lo desconocido, identidad leída del manifiesto, errores en palabras con el nombre de la app como parámetro, `PackageInstaller`, `ShapedWindow`, `QuietConsole` y la vista previa de skins sin guardar) y los scripts en `scripts/windows/` (`package-msix`, `trust-dev-cert`, `make-icons`, `release`, `capture-window`, `ui-invoke`, `qa-skins`). Qué hace cada uno y cómo se llama: [windows/README.md](../../windows/README.md#setup-con-identidad-nu9vewinuisetup). La ventana dibujada, su música y sus páginas están en [`Nu9ve.Stage`](../../windows/README.md#escena-de-un-setup-nu9vestage).

- **Centrar una vez.** `ShapedWindow.Apply` centra la ventana y se llama al cargar; al cambiar de escala (`XamlRoot.Changed`, que también llega al minimizar y restaurar) se llama `ShapedWindow.Reshape`, que rehace tamaño y región sin moverla de donde la dejó la persona.
- **Borde de DWM.** Una ventana recortada con `SetWindowRgn` conserva en Windows 11 un borde de 1 px redondeado en su rectángulo, fuera de la región. `ShapedWindow.Apply` y `Reshape` piden `DWMWA_BORDER_COLOR` (34) = `DWMWA_COLOR_NONE` (`0xFFFFFFFE`) y `DWMWA_WINDOW_CORNER_PREFERENCE` (33) = `DWMWCP_DONOTROUND`. Visto en nove; nüün no lo tenía.
- **Los `.ps1` en UTF-8 con BOM.** Windows PowerShell 5.1 lee un archivo sin BOM con la página de códigos del sistema y rompe los acentos de los mensajes.
- **Un certificado para la suite.** `CN=nu9ve dev (local)`, exportado como `nu9ve-dev.cer`: se confía una vez por equipo, no una por app.
- **Sin firmar, aparte.** `package-msix.ps1 -NoSign` deja el paquete en `<Dist>\unsigned\`: el Setup (`SetupArguments.PackageBeside`) y `release.ps1` toman el `.msix` más nuevo de `<Dist>` y nunca deben tomar uno sin firma.
- **Un solo archivo.** Un Setup de WinUI sí cabe en un `.exe`: `PublishSingleFile` con `IncludeAllContentForSelfExtract`, que extrae todo a `%TEMP%\.net\<Setup>` la primera vez. Las dos propiedades van en el `.csproj` (las pone `SetupPayload.targets`) y no con `-p:`, que llegaría a las bibliotecas. En ese modo `AppContext.BaseDirectory` es la carpeta extraída: lo que está junto al Setup se busca desde `Environment.ProcessPath`. .NET repone un archivo extraído que falta, pero no revisa uno cambiado: por eso `SetupPayload` compara la huella.
- **Íconos en el PC.** `brand/scripts/make-icons.py` corre en Windows con Pillow, fontTools y `resvg-py` ([nu9ve-icon-v1 §8](../../contracts/nu9ve-icon-v1.md#8-regenerar)); el paso de empaquetado de la app lo llama con `make-icons.ps1 -App <clave>` y pasa `<salida>\<clave>\bender\msix` a `-Assets` y `<salida>\<clave>` a `-Icons`. Las fuentes se bajan a `%LOCALAPPDATA%\nu9ve\brand-fonts`.
- **Pendiente.** Las reglas puras viven en `Nu9ve.WinUI/Setup` y se prueban enlazadas desde `Nu9ve.Setup.Tests`; podrían mudarse a `Nu9ve.Core.Portable/Shell` en un cambio propio. `ThemeService.Preview` (recalcular sin escribir `theme.json`) sigue propuesta: `SetupThemePreview` usa el rodeo de apuntar `Storage` a una carpeta inexistente. Sin probar: la ventana con forma de la base en un Setup, `Reshape` al pasar a otro monitor, la instalación con un paquete firmado, el paso de UAC, Narrador escuchado y alto contraste; el generador de `brand/` en Windows con `resvg-py` (escrito, sin correr todavía).

## 10. Aprendizajes con evidencia

| Problema observado | Causa | Regla |
| --- | --- | --- |
| La app moría al abrir (`TypeInitializationException`) | `ThemeService.Current` se creaba antes que las tablas estáticas declaradas después | Singleton perezoso (`current ??= new()`); nada estático depende del orden de declaración |
| `Application.Resources` lanzaba `0x8000FFFF` | No existe todavía en el constructor de `App` | Instalar recursos en `OnLaunched`, antes de la primera ventana |
| `HighContrastChanged` lanzaba `0x80070490` | Requiere `CoreWindow` | Releer alto contraste en `UISettings.ColorValuesChanged` |
| Un botón quedaba con el aspecto del sistema | `Loaded` llegó antes de la plantilla dentro de un panel propio | Enlazar el cromo en `OnApplyTemplate`; aplicar texto y fuente aunque falte la plantilla |
| `NETSDK1152` al publicar | La biblioteca WinUI era autocontenida y con MSIX tooling | Sólo la app ejecutable es autocontenida |
| El `.csproj` no cargaba | `--quiet` dentro de un comentario XML | Sin `--` en comentarios XML |
| Deslizadores azules con tema ámbar | Las plantillas leen claves propias del control | Sobrescribir las claves por control, no sólo el acento |
| Las tarjetas elegidas eran elipses | Usaban el radio de cápsula de Cristal | Una tarjeta seleccionable es `Card`/`CardSelected`, con el radio del panel |
| Texto ilegible al presionar | El relleno presionado cambiaba sin recalcular el texto | Prueba de contraste por cada `SurfaceKind` × skin × modo × color (`SurfaceChromeTests`) |
| Barra propia con regiones de paso a mano (nove) | — | Usar `TitleBar` |
| Tareas huérfanas al desinstalar (nove) | Task Scheduler no se va con el MSIX | `StartupTask` del manifiesto, deshabilitado hasta Ajustes |
| `Invoke-CommandInDesktopPackage` sin entorno (nove) | No hereda variables | Probar el paquete instalado lanzando su exe por ruta con la variable de QA |
| Instalación «perdida» en `Packages\…\LocalCache` (curado) | Un agente empaquetado como MSIX virtualiza `AppData` de sus hijos | Construir desde el agente; **instalar a mano** desde el Explorador |
| CRLF rompía el formateo (curado) | `core.autocrlf=true` | `.gitattributes` con LF |
| Python colgado antes de cargar numpy (curado) | Un hilo bloqueado en stdin síncrono | El worker vigila el proceso padre, no stdin |
| Enlaces a otros repos rotos en Windows | Rutas relativas pensadas para la disposición de carpetas de Mac (`../../../../ai/<app>`) | Nombrar el repo y la ruta dentro de él (`<app>: docs/decisions.md`); un enlace relativo vale sólo si ambos repos están en la misma carpeta |

## 11. Lista para una app nueva en Windows

1. Motor común y protocolo único; la UI presenta y pide ([contrato §0](../../contracts/windows-app-v1.md#0-principio-dos-apps-nativas-un-producto)).
2. Fijar `windows/Directory.Build.props`, `windows/Nu9ve.Core.Portable`, `windows/Nu9ve.Core` y `windows/Nu9ve.WinUI` con `sync-core.sh` y referenciarlos desde `vendor/nu9ve-core/windows/` ([cómo](../../windows/README.md#en-una-app)).
3. `Storage.Configure` con su carpeta y su `<APP>_QA_ROOT`; `UI.Shortcuts = Catalog.Get`.
4. Implementar el skin original, luego los tres comunes y luego el de contraste ([tema §5](../../contracts/nu9ve-theme-v1.md#juego-de-skins-por-app)).
5. Catálogo de atajos con sus pruebas; `AccessKey` en la navegación.
6. Pruebas: vectores de tema, contraste por superficie y contrato contra el motor real.
7. QA: `qa-skins.ps1`, un recorrido con `ui-invoke.ps1` y revisión a mano de lo que no se automatiza (Narrador escuchado, escala 150 %, alto contraste).
8. MSIX con `-NoSign` para validar y Setup con su forma; firma y confianza del certificado son pasos explícitos.

## 12. Pendiente o no verificado

- nüün: motor en Windows (adaptador de volúmenes, runtime de Python empaquetado), contrato contra `media/service.py` real, firma e instalación del MSIX, Setup con un paquete real, recordar el marco por modo, tema de `TextBox`/`ComboBox` en skins de época, fuentes OFL, sonidos de tema, capa de badges con Ctrl/Shift, inglés.
- Alto contraste, escala 125/150/200 % y Narrador escuchado: **no** revisados a mano en nüün.
- `nu9ve-ipc` y `nu9ve-midi` en Windows: **pruebas y clippy pasan en el PC** (2026-12-20; el named pipe con 7 pruebas sobre pipes reales). Falta probar WinMM con un aparato real (SysEx largo, luces, enchufar y desenchufar). La vida de un registro en Windows está escrita y sin verificar con cargo: `process` lee la hora de inicio con `GetProcessTimes` y `runs_as_current_user` compara el SID del proceso con el del usuario, así que un registro de este usuario ya puede estar vivo ahí. En la Mac hay que pasar clippy y las pruebas de los dos crates para confirmar que la parte de Unix no cambió (`client.rs` sólo sumó la rama de Windows; `is_live` pasa por `runs_as_current_user`, que en Unix es la misma comparación de uid).
- **El workspace de Rust en Windows** (2026-12-20): `cargo clippy --workspace --all-targets -- -D warnings` pasa. Los 12 fallos de `cargo test --workspace` por supuestos de Unix están arreglados en el código, **sin verificar todavía con cargo en el PC**:
  - `nu9ve-bench`: `process_sample` mide en Windows (`GetProcessMemoryInfo` y `GetProcessTimes`), y `append` abre el registro también para leer, porque Windows sólo pone candado a un manejador que lee o escribe datos.
  - `nu9ve-items`: `rebuild` de una réplica suelta `writer.lock` justo antes del cambio de carpetas, porque Windows no renombra una carpeta con un archivo abierto dentro; la réplica tiene un solo escritor (§3.2).
  - `nu9ve-link`: la prueba de `modified_text` usa centenas de ns, lo que guarda el reloj de Windows.
  - `nu9ve-mcp`: la ruta dentro de un disco (`where`) junta sus nombres con `/` en todos los sistemas, y la prueba del plist compara la ruta del log como la une el sistema.
  - `nu9ve-recording` y `nu9ve-surface`: la hora de inicio y el usuario de un proceso vienen de `nu9ve-ipc` (arriba).
  - En la Mac hay que pasar clippy y las pruebas de `nu9ve-bench`, `nu9ve-items`, `nu9ve-link`, `nu9ve-mcp`, `nu9ve-recording`, `nu9ve-surface` y `nu9ve-ipc`, para confirmar que la parte de Unix no cambió.
- **El agente `nu9ve` en Windows** sirve el motor `suite` por named pipe, guarda sus claves en el Administrador de credenciales y se instala, actualiza, para y quita. Sus pruebas corren en el PC sobre pipes reales (`agent`, `suite_engine`, `cloud`, `lights`, `models` y `two_engines`). Instalado en el PC con su tarea programada, sin administrador ni ventana. Terminar la tarea cierra sólo su consola oculta, no el agente: se para con `engine_shutdown`, o el instalador lo termina por su pid. Falta verlo arrancar al iniciar sesión; con el módulo de la cuenta a su lado anuncia `cloud_v1` ([agente §5.2](../../contracts/nu9ve-agent-v1.md#52-la-cuenta-cloud_v1)); lo que no tiene está en [su README](../../rust/nu9ve-mcp/README.md).
- **El controlador de la suite en Windows** ([surface §2.1](../../contracts/nu9ve-surface-v1.md#21-en-windows)): el agente lo sirve desde 0.19.0 y `nu9ve-surface` conecta. Sus pruebas pasan en el PC sobre pipes reales, con un MIDI falso; abrir y traer al frente una app MSIX se vio con Paint. Falta un controlador real; lo demás sin probar está en [el README del agente](../../rust/nu9ve-mcp/README.md#la-superficie-en-windows). No hay cliente en C#: una app lo usa desde su motor en Rust. **Antes de instalar un agente 0.19 en un PC**, la app con controlador tiene que hablar `nu9ve-surface-v1`: una que sólo suelta el aparato al ver `surface_v1` se queda sin él. Desde 0.20.0 la página de la suite abre también apps sin empaquetar (`open` en su registro).
- **Voz a texto en Windows** ([contrato](../../contracts/nu9ve-speech-v1.md)): el agente 0.21.1 instala el modelo y transcribe una grabación con whisper.cpp, sin Python. Un `.m4a` se lee con Media Foundation. Probado con whisper.cpp y el modelo `small` reales; en un procesador sin AVX2 es lento (§8 del contrato).
- **Los sonidos en Windows** ([sonido §4](../../contracts/nu9ve-sound-v1.md#4-cómo-llegan-los-sonidos-a-cada-app)): `nu9ve-sound-export` escribe el paquete en el PC, sin Mac. Falta escucharlo.
- **El cliente del agente y la cuenta en C#** ([guía](../../windows/README.md#el-agente-y-la-cuenta)): `AgentLink`, `AccountClient`, `SuiteAccountStore`, `AgentOffer` y sus vistas. Probado en el PC con la cuenta falsa, con el agente 0.16.1 real en carpetas de QA (instalar, y leer la cuenta sin sesión) y con las vistas dibujadas en Cristal y Terminal. Falta una sesión real, Narrador y verlo dentro de una app; ninguna lo usa todavía.
- Motor de nüün en Windows: ver [¿Pasar el motor a Rust?](https://github.com/nu9ve/n-creator-utils/blob/master/docs/platforms/rust-engine.md) para la opción de un motor común; MCP de cada app: [nu9ve-mcp-v1](../../contracts/nu9ve-mcp-v1.md).
