# Windows a la par de la Mac

Estado: **en código, sin probar** (18 dic, lotes 1 a 5 en `master`). Las fases W0 a W5 y la mitad de W7 están escritas; el motor y el cliente **compilan** en el PC (lote 1 en `f49295b`, lote 2 en `772989d`, lote 3 en su commit de integración), pero **nada se abrió en ventana ni se probó con equipo real**, y no se corrieron pruebas (decisión del usuario para estos lotes). El estado por fase está en el [§0](#0-estado-por-fase-lotes-1-a-3). Los §1 a §3 son la línea base de antes del lote 1. El documento dice cómo es hoy la app de Mac, qué tiene el cliente de Windows y en qué orden cerrar la diferencia, una pieza a la vez. Las reglas de plataforma están en [apps de Windows v1](../../vendor/nu9ve-core/contracts/windows-app-v1.md) y la guía en [Windows en la suite](../../vendor/nu9ve-core/docs/platforms/windows.md). El estado con evidencia, en [STATUS](../STATUS.md#por-área), y la prioridad entre áreas, en el [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md).

**Principio.** El objetivo es la paridad en **capacidades, flujos y calidad de interacción**: cada pantalla de Mac tiene su par en Windows, con los mismos nombres, el mismo orden y las mismas acciones. El chrome sigue al sistema (`TitleBar`, botones de ventana a la derecha, Explorador, Papelera de reciclaje). La lógica no se reescribe en C#: si Windows necesita algo, va al motor y la Mac lo hereda (`windows-app-v1` §0).

## 0. Estado por fase (lotes 1 a 3)

Tres lotes el 18 dic, cada uno con sesiones en paralelo y una integración que compila. «Compila» quiere decir lo que dicen las integraciones: `cargo build`, `clippy -D warnings --all-targets` y `fmt` del motor; `dotnet build` de `Nuun`, `Nuun.Core.Tests` y `Nuun.Setup` con 0 errores y 0 avisos (`TreatWarningsAsErrors`). **Ninguna pantalla se abrió, no corrió ninguna prueba (ni Rust ni C#) y nada tocó una SD, un disco USB, la bandeja real ni un aviso real.** La última evidencia ejecutada en Windows sigue siendo la del 16 nov (ingreso de carpetas locales en una raíz de QA, 38 de 38 pruebas C#).

| Lote | Integración | Qué trajo |
| --- | --- | --- |
| 1 | `f49295b` | Motor que compila en Windows (`living`, conversaciones, `eject_card`, `storage_scan` y `storage_compare`, raíces de Acumulados y Código). Shell: transporte con `OneShotWorker`, atajos y modos de la Mac, barra, `Nuun/Ui`, Biblioteca de seis subpestañas, Ajustes como ventana. Biblioteca: Proyectos (Medios y Código), Archivos, Bandeja y Actividad. |
| 2 | `772989d` | Ingreso de cinco pasos con miniaturas, asignación por unidad, `ProjectPicker`, tabla del plan, expulsar y vigilante de tarjetas. Inicio por pendientes con «Poner al día», su recorrido y la ventana `processing`. Sistema: área de notificación, avisos, progreso en la barra de tareas, sonidos, `nuun://show`. Flujos con sus diez flujos. |
| 3 | `e1328ec` | Motor: misiones con el `GZipStream` de .NET por PowerShell; descargas con `yt-dlp.exe`; cierre y liberación cuando no hay Clipper configurado (con Clipper, `platform_unavailable`); una sola regla para `~` (`user_home`). Discos completo: escanear, comparar, Acumulados con la Papelera de reciclaje, «Copiar al otro disco…» y «Revisar liberación…». Ajustes: perfiles de la suite, Conversaciones y la decisión `suspect`/`duplicate` en pantalla. Tandas en Inicio (`MusicPanel`). Acumulados por repo en Código. Pulido: ganchos de la ventana, `nuun://` sin paquete, accesibilidad, paquete y estos documentos. |
| 4 | `0b5b225` | Motor: DNG y liberar colecciones a la Papelera de reciclaje con `IFileOperation`; en una unidad sin Papelera (extraíble o de red) no se borra y responde `recycle_bin_unavailable`; si Windows iba a borrar para siempre, aborta. `relayout` con la regla de Clipper. Recorridos: Finales («Mover al respaldo…», «Preparar plan»), Completar y liberar según `engine_info.writes`, Conversaciones desde Inicio con la ventana `processing`, «Copiar al otro disco» en «Poner al día», `ProjectsPage.Search` para `nuun://`, Ctrl+Alt+S como `app.toggle_sounds`. Skins: controles del sistema con radios y colores por skin, Apariencia igual a la Mac, abrir al iniciar sesión oculta en el área de notificación (`StartupTask` o `HKCU\…\Run`), `qa-skins.ps1` con 20 pantallas por skin. |
| 5 | (este commit) | Inglés, como la Mac: la pieza común `Loc` (`T`, `F` y `Count`, con el texto en español como clave) lee la tabla de la Mac (`en.lproj/Localizable.strings`) y las de Windows por área (`Nuun.Core/Localization/en*.strings`). Toda la ventana pasa por `Loc`: Ingreso, Inicio, «Poner al día», Flujos, Biblioteca, Discos, Ajustes, la bandeja, los avisos, los atajos, los errores del motor por su código y el Setup. Ajustes → Idioma (Sistema, Español, English) con «Reiniciar nüün ahora». Conversaciones en Ajustes usa el recorrido de Inicio. `scripts/windows/check-localization.ps1` busca claves sin inglés y textos que no pasan por `Loc` (sin correr aún). |

| Fase | Estado | Hecho | Falta |
| --- | --- | --- | --- |
| **W0** Base | Compila | Motor en Windows (lote 1). Sin Python en `AppState`, `RpcConnection` ni Ajustes. `OneShotWorker` y `EngineEnvelope` del core. Textos de «maqueta» sólo donde de verdad lo es. Job manual `windows-client` en `checks.yml`. | Correr las pruebas: las de Rust en el PC y las 38 de C# contra el binario. No consta ninguna corrida del job manual. |
| **W1** Shell | Compila | Ctrl+1 a Ctrl+6 desde `ShortcutCatalog`. Seis subpestañas. Badge de atención con la cuenta de la Mac. Marco por modo y `processing`. Barra con chips de disco, acción larga con Cancelar y «Poner al día…». Piezas en `Nuun/Ui` (`PageHeader`, `SectionHeader`, `EmptyState`, `Banner`, `ActionFooter`, `SkinDialog`, `Space`). Ajustes en ventana con las once secciones. Acerca de con los datos reales. | Ver cada pantalla en los cinco skins junto a las de Mac (`qa-skins.ps1`). Llevar las piezas de `Nuun/Ui` a `Nu9ve.WinUI` del core. `TextBox` y `ComboBox` con skin. Las fuentes OFL. |
| **W2** Ingreso | Compila | Cinco pasos de la Mac con barra de pasos. Miniaturas, selección múltiple, asignación por unidad y «+ Edición». `ProjectPicker` con fijados. Tabla del plan con los nombres reales. Expulsar en el motor (`CM_Request_Device_EjectW`) y en la ventana. El vigilante de tarjetas abre el importador rápido. Actividad y Archivos completos. | **La corrida física** (una SD y un disco USB reales, con un plan revisado que pide el usuario). F0 en Windows. Histórico Handycam. `missions_incorporate`. |
| **W3** Inicio | Compila | Mosaico de dos columnas con divisor recordado. Paneles de Código, Notas rápidas, Stalker, Finales, Conversaciones y Tandas (revisar, copiar y respaldar, con «Destinos de música», desde el lote 3). El recorrido Elegir · Revisar · Aplicar · Resultado, con su página por paso y la ventana `processing`. | Abrirlo y recorrerlo. Lo que el motor no declara en Windows queda deshabilitado con su motivo. |
| **W4** Biblioteca | Compila (Discos completo desde el lote 3) | Proyectos (lista y cuadrícula, filtros, menú y fila expandida), Bandeja (filtros, detalle con audio, etiquetas y borrado), Código, Archivos, Actividad y el mapa de Discos con `storage_overview` y `storage_tree`. Respaldos del catálogo en Ajustes. | Verlo en ventana. «Liberar copias verificadas» y «Reenlazar Clipper» de Revisar liberación siguen la decisión del §8.2. Controladores espera a W6. La señal de cambios de la Bandeja (§8.4); por ahora relee al activar la ventana. |
| **W5** Flujos | Compila | Barra de 210 con los diez flujos, tubería de la receta, Ahora, discos y qué sigue, Finales y «Lo que falta» detrás del interruptor. Desde el lote 3 recibe la ventana en vez de `Activation`. | Verlo en ventana. «Mover al respaldo…» y «Preparar plan» de Finales siguen deshabilitados con su motivo. |
| **W6** Suite | No empezó | — | Todo depende del **core**: el agente en named pipe, su instalación por usuario, MIDI en Windows y el registro de instalación. Sin eso no hay Suite, Cuenta, Luces, Controladores ni Launchpad. |
| **W7** Sistema | Compila | Área de notificación con el menú de la Mac y «Salir», que pausa la copia y guarda el marco. Cerrar no detiene un trabajo, y Ajustes se cierra al ocultar la ventana. Avisos con activación COM. Progreso en la barra de tareas. Sonidos por skin, sin paquete de sonidos. `nuun://show` con proyecto, archivo, disco y ruta; sin paquete, se registra por usuario en `HKCU\Software\Classes\nuun`. Accesibilidad: nombres en los botones de sólo ícono, letras Alt (barra fija, pies de página automáticos), pestañas como un tab stop con flechas, colores del sistema en alto contraste, y «Efectos de animación» respetado en la animación de copia. Paquete con versión que sólo sube, íconos por variante, Setup con `--package` y `trust-dev-cert.ps1`. | **El paquete de sonidos** (`Assets\sounds`). Los íconos por variante, que se generan en una Mac. Firmar, instalar en una máquina limpia y abrir desde el Setup. Alto contraste, escalas de 125/150/200 % y Narrador **revisados a mano**. Host en segundo plano. Revisar el inglés en ventana (lote 5). |

**Lo que queda, por dueño:**
- **Core (W6):** el agente de la suite en Windows (named pipe, instalación por usuario, MIDI, registro de instalación).
- **Usuario y PC:** la corrida física de una SD y un disco USB reales (W2.7), con un plan revisado que el usuario pide; F0 en Windows; la primera vez de la ventana en los cinco skins; firmar e instalar el MSIX.
- **Recursos:** el paquete de sonidos de la suite y los dos `.ico` por variante, generados en una Mac (los pasos están en el [README](../../native/windows/README.md#paquete-y-setup)).
- **Motor, sin portar a Windows (lote 4):** `retitle_capture` y `publish_revision` siguen sólo en Unix (dependen de Stalker en Unix). Cierre, liberación y `relayout` quedan declarados en Windows sólo sin Clipper configurado (§8.2). La Papelera de reciclaje usa vtables COM escritas a mano: compila, pero sólo una corrida dirá si el orden de los slots es correcto.

## 1. Línea base medida (18 dic, en el PC, antes del lote 1)

| Qué | Resultado |
| --- | --- |
| Repo | `master` en `cdf8729`, core fijado en `9154751`. |
| Herramientas | .NET SDK 8, 10 y 11; Rust 1.99.1 de `rust-toolchain.toml` (rustup no tiene un `default`, así que `cargo` sólo funciona dentro de `engine/`). |
| **Motor en Windows** | **No compila.** `conversations.rs` y `download_batches.rs` usan `crate::living`, que sólo existe en macOS (`#[cfg(target_os = "macos")]` en `lib.rs`). Desde el 16 nov nadie compiló el motor en Windows, y la CI sólo corre a mano. Sin el binario, la ventana cae a la maqueta. |
| Cliente WinUI | Compila (`dotnet build native\windows\Nuun`). Sólo falló la copia final porque había un `Nuun.exe` abierto. |
| Pruebas C# | `Nuun.Core.Tests`: 29 pasan y 9 se omiten, porque las de contrato necesitan `nuun-engine.exe`. |
| Actividad | Desde el 20 nov, 127 commits tocaron `native/Nuun` y 7 tocaron `native/windows`. La última función de Windows es `5fa3bf8` (16 nov, ingreso con el motor de Rust); lo demás son retoques de 1 a 4 líneas. |
| Tamaño | Mac: unas 26 500 líneas de Swift en 48 vistas. Windows: unas 3 700 líneas de C# en 6 páginas. |

## 2. Cómo es la app de Mac (la referencia)

### 2.1 Ventana y modos

Es una sola ventana con un solo `Model` ([`WindowMode.swift`](../../native/Nuun/Sources/NuunCore/WindowMode.swift), [`Application.swift`](../../native/Nuun/Sources/Nuun/Application.swift)).

| Modo | Tamaño | Mínimo | Qué muestra | Comportamiento |
| --- | --- | --- | --- | --- |
| `compact` | 440×700 | 400×560 | Ingreso (`IngestFlow`); pie con discos en Inicio | Flotante (`.floating`), sigue al usuario entre Spaces. Sin marco guardado, se centra al 75 % del ancho y 56 % del alto de la pantalla. |
| `selection` | 780×820 | 640×560 | Ingreso con galería | Hoy sólo la usa QA. |
| `full` | 1180×900 | 760×600 | `MainView` con las cuatro pestañas | Ventana normal, con pantalla completa y la barra visible. |
| `processing` | 480×360 (640 de alto con «Detalles») | 420×320 | `FlowRunProcessing` mientras se aplica «Poner al día» | Sólo desde `full` sin pantalla completa; crece hacia abajo desde su borde superior. |

Más reglas:
- Cada modo guarda su marco (`frame.<modo>`).
- El cambio de modo se anima 0,24 s, salvo con Reducir movimiento. ⌘\\ alterna completa ↔ compacta.
- Al cerrar, la app sigue en la barra de menús (`.accessory`) y el Dock sólo aparece con una ventana abierta.
- Ajustes (760×600) y Acerca de (360×400) son ventanas aparte.

### 2.2 Barra superior y navegación

**Barra.** `WindowTopBar` va en la fila del `NSToolbar` unificado, de 30 pt de alto.
- **Izquierda:** la marca de 14 pt y «nüün» en la fuente de display del skin.
- **Centro:** las pestañas en cápsula. Debajo de 900 pt quedan sólo los íconos, y siempre centradas en el centro absoluto de la ventana.
- **Derecha:**
  - un chip por disco registrado (en línea o desconectado, con espacio libre si cabe);
  - «Poner al día…» (sólo fuera de completa);
  - el indicador de acción larga con Cancelar;
  - Ajustes y el cambio de modo.
- Los chips de disco ceden lugar antes que las pestañas.

**Pestañas** (`Route`).

| Pestaña | Ícono | Atajo | Contenido |
| --- | --- | --- | --- |
| Inicio | `tray.full` | ⌘1 | Pendientes, Poner al día, Luces y Notas rápidas. Lleva un badge de atención. |
| Ingreso | `sdcard` | ⌘2 | Cinco pasos, o el recorrido de «Poner al día» si hay uno abierto. |
| Flujos | `point.3.connected.trianglepath.dotted` | ⌘6 | Barra lateral de 210 pt con los flujos y su detalle. |
| Biblioteca | `square.stack` | — | Seis subpestañas en un segmentado. ⌘3, ⌘4 y ⌘5 saltan a Archivos, Actividad y Discos. |

**Subpestañas de Biblioteca:** Proyectos, Archivos, Bandeja, Discos, Controladores y Actividad.

**Ajustes:** barra lateral de 170 pt con once secciones: Perfiles, Discos, Suite, Cuenta (sólo con el agente), Conversaciones, Ingreso, Capturas, Respaldos del catálogo, Apariencia, Idioma y Diagnóstico. Recuerda la última.

### 2.3 Sistema visual

**Radios por skin** (`ThemeSkin`, idénticos en Swift y en `Nu9ve.Core` de Windows).

| Skin | Control | Panel | Píldora | Hoja | Ventana |
| --- | --- | --- | --- | --- | --- |
| Cristal (original) | 7 | 10 | cápsula | 14 | redondeada (sistema) |
| Macintosh | 6 | 0 | 4 | — | cuadrada |
| Windows 9x | 0 | 0 | 0 | — | cuadrada |
| Terminal | 0 | 0 | 0 | — | cuadrada |
| Gótico (contraste) | 1 | 2 | 1 | 3 | cuadrada |

- **Control:** botones, campos, selecciones pequeñas, la lista de Ajustes y `SkinSelect`.
- **Panel:** tarjetas, paneles flotantes y hojas dentro de la ventana.
- **Píldora:** pestañas, `StepBar`, badges y chips.
- **Valores fijos en la app:** 16 en el `ActionFooter` de Cristal; 8, 6, 5, 4, 3 y 2 en miniaturas y selecciones.
- **Banners:** radio de control + 2.
- **Sombras:** ninguna, salvo la sombra dura (2,2) de Macintosh y la de la ventana.

**Medidas.**
- Página: padding de 20 horizontal y 14 arriba.
- `ActionFooter` flotante: padding 14×8, espacio 9.
- Botón: 11×5 (8×3 en pequeño). Campo: 8×5.
- Banner: padding 10.
- Estado vacío: ícono de 28 pt y una línea en `callout` atenuado.

**Fuentes.**
- Display por skin: serif del sistema en Cristal, Silom, Tahoma Bold, Menlo Bold y Luminari.
- Tamaños de display: 22, 17, 15 y 13. El encabezado de página es `title2`.
- Cuerpo en `callout` y `caption`, con dígitos monoespaciados para números.
- Terminal: todo monoespaciado.

**Superficies.**
- Cristal: Liquid Glass en macOS 26, y en las anteriores `surface` al 95 % con línea al 50 %.
- Macintosh: borde de tinta y sombra dura.
- Windows 9x: bisel.
- Gótico: línea con regla interior de acento.
- Terminal: scanlines de 1 pt cada 3 pt.

**Barras de época** (`PeriodWindowBar`).
- Fila de 30 pt (36 en Gótico), con un caption de 20 pt en Macintosh y 22 pt en Windows 9x.
- Controles × − + a la izquierda, dibujados por skin, y caja de redimensionar.

**Tema.**
- 18 roles más `seed`.
- Claro, Oscuro y Sistema. Macintosh y Windows 9x son claros y Gótico y Terminal oscuros, salvo la época «Con tu color».
- Presets: Ámbar #FFBB5C, Navaja #D52B1E, Acero #8A99A8 y Glaciar #7CC6E6, más H/S/V.
- Dos íconos de app: Bender y Original.
- Vectores compartidos en `vendor/nu9ve-core/data/theme-vectors-v1.json` (110 casos) y `theme-era-vectors-v1.json` (44).

**Hojas y avisos.**
- `skinSheet`: hoja del sistema en Cristal; en los skins cuadrados, una capa dentro de la ventana con fondo al 50 %/30 % y margen de 40.
- `Nu9veBanner` en cuatro tonos, arriba de la ventana.
- Progreso en tres tamaños (pantalla, panel compacto y chip de la barra) más el badge del Dock.
- Avisos del sistema: hasta 30 por hora, nunca con nüün al frente.
- Sonidos por gesto y por skin, con mezcla en Ajustes y ⌥⌘S para silenciar.

### 2.4 Qué hace cada sección

Los nombres son los de la app. El detalle por vista, con sus métodos RPC, está en los documentos de cada feature ([mapa](README.md)).

- **Inicio** ([`InboxView`](../../native/Nuun/Sources/Nuun/InboxView.swift), [`HomeWorkspaceView`](../../native/Nuun/Sources/Nuun/HomeWorkspaceView.swift)).
  - Mosaico de dos columnas con divisor arrastrable (flujos al 62 %); una sola columna por debajo de 860 pt.
  - Columna izquierda: los paneles con algo que hacer (Stalker, Finales, Tandas, Conversaciones y Código), ordenados por urgencia y con el alto repartido. Lo que está al día se resume en una línea «Al día».
  - Columna derecha: arriba «Poner al día» en dos filas (resumen con su botón y «Elegir fuente…», luego una ficha por tipo de pendiente), y debajo Luces y Notas rápidas, que se pueden ampliar.
  - Menú «Paneles» para mostrar y ocultar.
- **Poner al día** ([save-all](save-all.md), [recorrido](flow-runner.md)).
  - Etapas Elegir · Revisar · Aplicar · Resultado, un paso a la vez.
  - Cada paso tiene su página («Paso 3 de 7») con opciones y efectos escritos.
  - La ventana `processing` muestra el avance mientras aplica.
  - Se puede recorrer con el Launchpad.
- **Ingreso** ([ventana](nuun-window.md), [ingreso v1](../contracts/ingest-flow-v1.md)).
  - Pasos Fuente y proyecto → Contenido → Destinos → Revisar → Copiar, agrupados como Entrada → Flujo → Resultado.
  - Grilla de miniaturas (QuickLook y fotogramas de video), selección múltiple y panel de asignación (proyecto, perfil, cámara, descartar, «+ Edición», DNG).
  - `ProjectPicker` con fijados.
  - Tabla del plan con marcas por unidad.
  - Progreso por fase y destino; después, expulsar, reanudar y nueva ingesta.
- **Flujos** ([`FlowsView`](../../native/Nuun/Sources/Nuun/FlowsView.swift)).
  - Diez flujos de producto más «Discos y flujos».
  - Por flujo: tubería de bloques, lo pendiente, discos y siguiente paso, y lo que reconoce la receta.
  - Finales configura sus carpetas y su retiro.
  - «Lo que falta» va detrás del interruptor de desarrollo.
- **Biblioteca.**
  - **Proyectos:** Medios y Código; lista o cuadrícula; filtros por estado y tipo; menú por proyecto (renombrar, clave de la suite, completar y liberar, trabajar aquí, estado, vincular); y al expandir, ubicaciones, Clipper y restauración.
  - **Archivos:** tabla de respaldos con copiar al SSD, restaurar y exportar.
  - **Bandeja:** elementos de todas las apps, con filtros, detalle, audio y anotaciones.
  - **Discos:** treemap por seguridad o por contenido, analizar y comparar carpetas, «Copiar al otro disco…» y «Acumulados…».
  - **Controladores:** aparatos MIDI, sus mapas y conflictos, la página de la suite y las luces de la suite.
  - **Actividad:** jobs, reanudar y descartar avisos.
- **Ajustes:** las once secciones del 2.2. Las que tienen más peso:
  - Discos: alta, adopción F0 y publicación del índice.
  - Suite: el agente.
  - Cuenta: login, llave del espacio y notas de otros dispositivos.
  - Respaldos del catálogo.
  - Apariencia: tema, color, skin, época, sonidos e ícono.
  - Diagnóstico: el interruptor de desarrollo y el transporte.

### 2.5 Menús, atajos y sistema

- **Menús:** nüün, Archivo, Edición, Ver, Ingreso y Ventana, todos desde el catálogo de comandos (`NuunCore/Commands.swift`).
- **Ícono en la barra de menús:** Abrir, Importador rápido, Cancelar operación, Ajustes, Silenciar y Salir. Marca «…» cuando trabaja y «•» cuando algo pide atención.
- **Al montar una SD:** se abre el compacto (`NSWorkspace` didMount).
- **Stalker:** FSEvents vigila su biblioteca.
- **Enlaces `nuun://show`:** los usa el MCP para llevar la app a un lugar.

## 3. Qué tenía Windows antes del lote 1, frente a la Mac

Línea base del 18 dic por la mañana. Lo que cambió desde entonces está en el [§0](#0-estado-por-fase-lotes-1-a-3).

| Área | Mac | Windows antes del lote 1 |
| --- | --- | --- |
| Modos de ventana | compacto, selección, completo y procesando, con marco por modo | Compacto (siempre encima) y completo. Sin selección ni procesando, y sin recordar el marco. |
| Barra | Marca, pestañas centradas, chips de disco, indicador de acción, Ajustes y modo | `TitleBar` con marca, pestañas, chips (sólo desde 1260 px), atajos, Ajustes y modo. Sin indicador de acción ni «Poner al día…». Macintosh y Windows 9x van en dos filas, como pide el contrato. |
| Pestañas | Inicio ⌘1, Ingreso ⌘2, Flujos ⌘6, Biblioteca (⌘3, ⌘4 y ⌘5 a subpestañas) | Inicio Ctrl+1, Ingreso Ctrl+2, Flujos **Ctrl+3**, Biblioteca **Ctrl+4**. Los atajos no coinciden con los de Mac. |
| Inicio | Mosaico por pendientes, Poner al día, Luces y Notas | Tarjetas de «Requiere atención» (con un «Descartar aviso» que no hace nada), tarjetas conectadas, proyectos y discos. Su banner dice que respaldar «todavía no está disponible», y no es cierto. |
| Poner al día | Recorrido completo, con ventana de proceso y Launchpad | No existe. |
| Ingreso | Cinco pasos, miniaturas, asignación por unidad, tabla del plan, expulsar, misiones y Handycam | Entrada → Flujo → Resultado con tarjeta o carpeta, destinos, `discover` sin miniaturas, `plan_document`, `apply`, pausa y `resume`. Expulsar es un mensaje, y las etiquetas del plan dicen «MEDIA» y «SSD» fijas. |
| Flujos | Diez flujos con tubería, pendientes, discos y receta | Sólo la lista «Lo que reconoce» de la receta. |
| Biblioteca | Seis subpestañas | Tres (Proyectos, Discos y Actividad). Proyectos es una lista simple. En Discos, el treemap usa proporciones de la maqueta aun con datos reales. |
| Ajustes | Ventana con once secciones | Página con Apariencia (skin, color, modo), Teclado, Motor y Acerca de. Faltan época, ícono, sonidos y todo lo demás. |
| Acerca de | Ventana del core | Página que siempre dice «· maqueta». |
| Sistema | Ícono en la barra de menús, avisos, sonidos, montaje de SD, FSEvents y `nuun://` | Instancia única y atajos. Sin bandeja, avisos, sonidos, detección de montaje ni vigilancia de Stalker. |
| Transporte | `rpc-serve` para leer y `rpc` por escritura | Igual, pero con la rama de Python todavía primera, el evento `NUUN_CANCEL_EVENT` sin Job Object y el `OneShotWorker` del core sin usar. |
| Paquete | Instalación de desarrollo | MSIX sin firmar y un Setup probado sólo en demostración. `Installer.cs` cita `scripts\windows\trust-dev-cert.ps1`, que no existe. |

**Lo visual que ya coincide.** Los radios, los roles, los skins, la derivación de color y los presets salen de la misma base (`Nu9ve.Core`). Lo que falta es usarlos igual:
- Los tokens `Space4…Space32` existen y ninguna página los usa.
- Las fuentes de display no son las mismas en todos los skins: Macintosh usa Lucida Console en vez de un par de Silom, y Gótico usa Palatino en vez de Luminari. Faltan las fuentes OFL que el core ya anota como pendientes.
- `TextBox` y `ComboBox` conservan el estilo del sistema dentro de los skins de época.

## 4. Lo que bloquea desde el motor y el core

La interfaz no puede llegar a la par si el motor no ofrece el método en Windows. `writes_for` en [`main.rs`](../../engine/nuun-engine/src/main.rs) lo deja explícito.

| Grupo | Métodos | En Windows | Qué hace falta |
| --- | --- | --- | --- |
| Portables | lecturas del catálogo, `items_*`, `code_project*`, `storage_accumulations*`, `project_picks`/`pin_project`, `catalog_snapshot*`, `save_all_review`/`draft`/`work_plan`, `work_copy_*`, `suite_device`, `suite_profiles*`, `conversations_settings`/`status`, `closure_save`/`closure_link` | Disponibles (con el motor compilado) | Sólo interfaz. |
| Con backend de volúmenes | `register_volume`, `plan*`, `apply`, `resume`, `restore`, `deliver_work`, `plan_release`, `review_release`, `plan_finals*`, `storage_add_folder`, `storage_overview`, `suite_*_volume`, `coverage`, `save_all_apply` | Disponibles; probados sólo en NTFS | Corrida física con una SD y un USB reales. |
| Sólo macOS | `eject_card`, `storage_scan`, `storage_compare`, `missions_incorporate`, `save_all_incorporate_missions`, `dng_*`, `living_*`, `conversations_backup_*`, `conversations_run`, `conversations_export_working`, `collection_release_*`, `download_batch_*`, `bookmark_download` | `not_ported` / `platform_unavailable` | Portar al backend de Windows: expulsar con `CM_Request_Device_Eject`, recorrer sin la API de Mac y `yt-dlp` en Windows. |
| Sólo Unix | `closure_plan`, `closure_apply`, `apply_release`, `relink_release`, `retitle_capture`, `publish_revision`, `relayout` | `platform_unavailable` | La exclusión de Clipper y el renombrado atómico en Unix. Decidir si aplica en Windows (§8). |
| Agente de la suite | Luces, Cuenta y nube, notas de otros dispositivos, Launchpad, `suite_lease`, registro de instalación | El servidor del agente es un socket Unix (`nu9ve-mcp` `agent/serve.rs`, `#[cfg(unix)]`); MIDI sólo con CoreMIDI | En el **core**: un agente en named pipe (reglas del motor §9), instalado como tarea de inicio y con MIDI en Windows (WinMM o `Windows.Devices.Midi2`). |

## 5. Equivalencias de plataforma (decididas por el contrato o propuestas aquí)

| Mac | Windows |
| --- | --- |
| `NSToolbar` unificado | `TitleBar` de Windows App SDK; las épocas pintan detrás y bajan a una segunda fila cuando tienen caption (ya hecho). |
| Ventana cuadrada en épocas | `DWMWCP_DONOTROUND` (ya hecho); los botones de ventana siguen siendo del sistema, a la derecha. |
| Liquid Glass | Mica en Cristal con transparencia activa, y Acrylic en lo flotante. |
| Compacto `.floating` | `AppWindow` con `OverlappedPresenter.IsAlwaysOnTop` (ya hecho). |
| `NSStatusItem` | Ícono del área de notificación (`Shell_NotifyIcon` v4) desde un host por usuario, como nove (`windows-app-v1` §8). |
| Dock badge y progreso | `ITaskbarList3` (progreso y overlay en la barra de tareas). |
| `UNUserNotificationCenter` | `AppNotificationManager`, donde el clic lleva al elemento exacto. |
| Montaje (`NSWorkspace` didMount) | `DeviceWatcher` o `WM_DEVICECHANGE`, y después volver a leer `source_cards`. |
| FSEvents (Stalker) | `FileSystemWatcher` o `ReadDirectoryChangesW`. |
| QuickLook y AVFoundation | `IShellItemImageFactory` / `StorageFile.GetThumbnailAsync` para fotos y video, y la vista previa del Explorador. |
| «Mostrar en Finder» | «Mostrar en el Explorador» (`explorer /select,`). |
| Papelera (`trashItem`) | Papelera de reciclaje (`IFileOperation` con `FOFX_RECYCLEONDELETE`). |
| `NSOpenPanel` / `NSSavePanel` | `FolderPicker` / `FileSavePicker`. |
| Llavero | Credential Manager, aunque nüün no guarda secretos: los guarda el agente. |
| `nuun://` | Protocolo registrado en el MSIX; sin paquete, la app lo registra por usuario en `HKCU\Software\Classes\nuun` al abrir (lote 3). |
| ⌘ | Ctrl. ⌘Q pasa al menú de la bandeja, y ⌃⌘F es F11. |
| Ajustes en ventana aparte | Ventana secundaria con el mismo tema (contrato §3), Ctrl+, y la sección recordada. |
| Terminal de macOS | Windows Terminal (`wt -d`) y el editor de preferencia. |

## 6. Fases

Cada fase cierra con su criterio. Ninguna toca media real: pruebas en raíces temporales (`NUUN_QA_ROOT`) y, para lo físico, un plan revisado que el usuario pide.

### W0 · Recuperar la base (bloquea todo)

1. **El motor vuelve a compilar en Windows.**
   - Separar de `living` lo que usan `conversations.rs` y `download_batches.rs`, o dejar ese uso detrás del mismo `cfg`.
   - Criterio: `cargo build`, `cargo test`, `fmt` y `clippy -D warnings` limpios en el PC, y en la Mac sin cambios.
2. **Las pruebas de contrato C# vuelven a correr** contra el binario real. Criterio: 38 de 38, ninguna omitida.
3. **CI:** un job manual (`workflow_dispatch`) que compile y pruebe `native/windows`, para que esto no vuelva a pasar en silencio. Sigue la decisión del usuario: sólo a mano.
4. **Limpiar lo viejo:**
   - quitar la rama de Python de `AppState`, `RpcConnection` y Ajustes → Motor;
   - corregir los textos de Inicio, Biblioteca y Acerca de que dicen «maqueta» o «todavía no»;
   - quitar el comentario de `media/service.py` en los `.csproj`.
5. **Transporte del contrato:**
   - usar `OneShotWorker` del core (Job Object, `NUUN_CANCEL_FILE` y `TerminateJobObject` tras el plazo de gracia);
   - adoptar `EngineEnvelope` y `EngineException` en vez del sobre propio.

   Ya estaba en el PLAN como «`OneShotWorker`».
6. **Al core**, como nota para su sesión:
   - la fila de nüün en `windows-app-v1` §0 y en la guía §1 sigue diciendo Python o maqueta;
   - falta `trust-dev-cert.ps1`.

### W1 · Shell y sistema visual uno a uno

1. **Navegación igual a la de Mac.**
   - Atajos: Ctrl+1 Inicio, Ctrl+2 Ingreso, Ctrl+3 Archivos, Ctrl+4 Actividad, Ctrl+5 Discos, Ctrl+6 Flujos, desde un catálogo único como `NuunCore/Commands.swift`.
   - Biblioteca con sus seis subpestañas (al principio, las que falten con su estado vacío de la suite).
   - Badge de atención en Inicio.
   - Etiquetas sólo con ícono por debajo del ancho de la regla.
2. **Modos.**
   - Marco recordado por modo con `AppWindow`, restaurado sólo dentro de los monitores disponibles.
   - El modo `processing`, para W3.
   - Al cambiar de modo, el compacto abre Ingreso, como en Mac.
3. **Barra.**
   - El indicador de acción larga con Cancelar.
   - «Poner al día…» fuera de completa.
   - Chips de disco con la misma regla de ceder que en Mac.
4. **Piezas del sistema visual** en `Nu9ve.WinUI`, o propuestas al core si la Mac ya las tiene allí:
   - `PageHeader`;
   - `SectionHeader` con conteo por skin;
   - `EmptyState`;
   - `Banner` en cuatro tonos;
   - `ActionFooter` flotante;
   - hoja con skin (`ContentDialog` o una capa dentro de la ventana para los skins cuadrados);
   - `SkinSelect`;
   - `TextBox` y `ComboBox` con skin;
   - `ScrollHints`.

   Las páginas usan los tokens `Space*`, no números sueltos.
5. **Ajustes como ventana** con barra lateral y las once secciones en su orden. Las secciones sin motor o sin agente muestran por qué. En Apariencia faltan época, ícono de la app, sonidos y «Restaurar claro».
6. **Acerca de** con los hechos del paquete y sin «maqueta».
7. **QA visual:** `qa-skins.ps1` captura cada skin × página. Se comparan contra las de la Mac, pantalla por pantalla, con el [catálogo común](../development.md#catálogo-de-pantallas).

**Criterio:** cada pestaña, subpestaña y sección de Ajustes existe con el nombre y el orden de Mac; las capturas de los cinco skins se revisan junto a las de Mac.

### W2 · Ingreso completo y la corrida física

1. Los cinco pasos de Mac con `StepBar` y los modos Rápido y Guiado.
2. Contenido con grilla de miniaturas, filtros, selección múltiple, vista previa con Espacio y el panel de asignación. `ProjectPicker` con `project_picks` y `pin_project`, y `project_preview`.
3. Tabla del plan con las marcas de trabajo y de origen, y los nombres reales de los destinos.
4. Expulsar. Primero en el motor (`eject_card` en el backend de Windows); después, «Expulsar SD» en Fuente y en Resultado.
5. Detectar el montaje de una tarjeta y abrir el compacto, si Ajustes → Ingreso lo pide.
6. Actividad completa con `dismiss_job`, y Archivos con `deliver_work`, `restore`, `handoff` y `set_work_state`.
7. **Pasos 4 y 5 de la fase A** (ya en el PLAN):
   - corrida física con una SD y un disco USB reales;
   - confirmación de limpieza de cámara;
   - progreso en la barra de tareas;
   - aviso al terminar con «Expulsar» y «Ver resultado».

   La pide el usuario, con un plan revisado.
8. F0 en Windows ([pasos en STATUS](../STATUS.md#pendientes-físicos-de-f0)).

### W3 · Inicio por pendientes y «Poner al día»

1. Mosaico de dos columnas: «Poner al día» arriba a la derecha, y los paneles con pendientes repartiendo el alto a la izquierda.
2. Panel por panel, según lo que ya tiene motor:
   - **Código y Notas rápidas:** portables, se pueden hacer ya.
   - **Stalker:** `capture_overview` y `save_capture_tags` son portables. La Papelera va por la API de Windows.
   - **Finales:** portable.
   - **Conversaciones:** requiere portar sus escrituras.
   - **Tandas:** requiere portar `download_batch_*`.
3. El recorrido: Elegir · Revisar · Aplicar · Resultado, con la página por paso y la ventana `processing`. `save_all_review`, `draft` y `work_plan` son portables; `save_all_apply` necesita el backend de volúmenes, que Windows ya tiene.
4. Portar al backend de Windows lo que el recorrido usa y hoy es sólo de macOS: `living_*`, `conversations_*`, `missions_incorporate` y `save_all_incorporate_missions`.

### W4 · Biblioteca

1. **Proyectos:** lista y cuadrícula, filtros con conteo, menú por proyecto con las acciones portables, y la fila expandida con `sources`, `clipper_project_status` y la restauración.
2. **Bandeja:** `items_inbox`, `items_annotate`, `items_save` e `items_delete`, todos portables. El audio de una nota de voz se reproduce con `MediaPlayerElement`. Para refrescar, la señal `app.nu9ve.items.changed` necesita un equivalente en Windows (§8).
3. **Proyectos de código:** `code_project*`, todo portable. Las herramientas preferidas son Windows Terminal y el editor.
4. **Discos:** el treemap con `storage_overview` y `storage_tree` reales. `storage_scan` y `storage_compare` se portan al backend de Windows. También «Copiar al otro disco…» (portable) y «Acumulados…» (portable, con la Papelera de reciclaje). Las raíces por omisión de Windows (`%USERPROFILE%\code`, cachés de `%LOCALAPPDATA%`) van al motor.
5. **Respaldos del catálogo:** portable.
6. **Controladores:** espera a W6.

### W5 · Flujos

- La barra lateral de diez flujos, `DiskFlowMap`, la tubería por bloques y «Lo que reconoce».
- Finales con sus carpetas y su retiro.
- «Lo que falta» detrás del interruptor de Ajustes → Diagnóstico.

Los bloques salen de `flows` de la receta, así que no se escribe nada a mano por plataforma.

### W6 · Suite y agente en Windows (depende del core)

1. **En el core:**
   - el agente `nu9ve` en named pipe (reglas de motor §9, ACL del usuario);
   - su instalación por usuario (tarea de inicio del MSIX);
   - `nu9ve-midi` con un backend de Windows;
   - el registro de instalación (`installed/nuun.json`) en Windows.
2. **En nüün:** Ajustes → Suite (instalar, actualizar, arrancar), Cuenta y llave del espacio, las notas de otros dispositivos en la Bandeja, Luces en Inicio, Controladores, la página de la suite y «Trabajar aquí».
3. **Launchpad:** «Poner al día» por MIDI en Windows.

### W7 · Sistema, accesibilidad y distribución

- Ícono en el área de notificación con el mismo menú, más «Salir». Cerrar la ventana no detiene un trabajo.
- Avisos con activación y progreso en la barra de tareas.
- Sonidos por skin.
- Protocolo `nuun://` para el MCP.
- Alto contraste, escalas de 125/150/200 % y Narrador escuchado.
- MSIX firmado e instalado en una máquina limpia, y el Setup con un paquete real.
- Inglés, si se decide para la Mac también.

## 7. Prioridades recomendadas

1. **W0 completo.** Es corto y es lo único que impide todo lo demás: sin el motor no hay datos reales, ni pruebas de contrato, ni nada que comparar con la Mac.
2. **W1, puntos 1 a 4.** Navegación, modos, barra y piezas visuales. Es lo que hace que Windows «se sienta» como la Mac, y es la base sobre la que se arma cada pantalla.
3. **Lo portable que se ve en el uso diario:** Bandeja y Notas rápidas, Proyectos de código, Proyectos en lista o cuadrícula, y Actividad y Archivos. No necesitan motor nuevo y llenan tres de las seis subpestañas.
4. **W2.** Ingreso a la par, expulsar en el motor y la corrida física con una SD y un USB. Es el flujo más usado y el que más riesgo tiene.
5. **W3, primero sin las piezas sólo de macOS.** El recorrido con tarjetas, Stalker y finales; después se portan conversaciones, carpetas vivas y descargas.
6. **W4, Discos y Acumulados** (portar `storage_scan` y `storage_compare`), y **W5, Flujos.**
7. **W6**, cuando el core tenga el agente en Windows. **W7** en paralelo, de a poco: la bandeja y los avisos conviene tenerlos antes de la corrida física de W2.

Para repartir: W0.1 (Rust) y W0.3–4 (C#) no tocan los mismos archivos. Después de W0, las piezas visuales (W1.4) y las subpestañas portables (prioridad 3) se pueden trabajar por separado si cada una vive en su propio archivo de página.

## 8. Decisiones para el usuario

Una está tomada, otra quedó atrás por los hechos y cuatro siguen abiertas. Las abiertas tienen un provisional en código que no la decide: sólo evita que la ventana prometa lo que no hace.

1. **Ajustes · tomada:** ventana aparte, como en Mac y como pide el contrato §7. Está en el lote 1 (`a4d3b0f`): Ctrl+, abre la ventana, que recuerda la sección y se cierra cuando la principal se oculta en el área de notificación.
2. **Cierre de proyecto, liberación y Clipper en Windows · abierta.** `closure_*`, `apply_release` y `relink_release` dependen de la exclusión de Clipper en Unix. ¿Clipper existe o va a existir en Windows? Provisional: las acciones se muestran deshabilitadas y explicadas en Biblioteca e Inicio, y el motor no las porta.
3. **Tandas de descargas (yt-dlp) y enlaces en un perfil de Brave · abierta:** ¿se usan en el PC? Provisional: el panel de Tandas de Inicio sólo lee, y `download_batch_*` compila pero no se declara en Windows.
4. **Señal de cambios de la Bandeja en Windows · abierta.** No hay `DistributedNotificationCenter`. Las opciones son el agente (W6) o vigilar la carpeta `items/` con `FileSystemWatcher`. Provisional: la Bandeja vuelve a leer cuando la ventana se activa.
5. **Hasta qué punto igualar las fuentes de display · abierta:** Silom y Luminari no existen en Windows. ¿Se buscan OFL parecidas (como ya anota el core) o se acepta el par actual? Mientras tanto, se usa el par actual.
6. **Orden entre W2 y W3 · superada:** las dos se escribieron en el lote 2, en paralelo. Lo que sigue en pie es el riesgo: la corrida física del ingreso va antes que usar «Poner al día» con datos reales.

## 9. Para la sesión del core

- `windows-app-v1` §0 y la guía §1 todavía describen nüün en Windows como maqueta con Python.
- `trust-dev-cert.ps1` ya existe aquí (`scripts/windows`, lote 2) y `Installer.cs` lo cita con su comando. Si el core quiere uno común para la suite, éste sirve de punto de partida.
- Las piezas de `Nuun/Ui` y la regla de letras Alt (`Nuun/Ui/AccessKeys.cs`) convienen en `Nu9ve.WinUI`, para que las demás apps de Windows no las copien.
- El agente necesita un servidor en named pipe, su instalación en Windows y MIDI en Windows (§4) para que W6 sea posible.
- Las piezas visuales de W1.4 que la Mac ya tiene en el core (`Nu9veSection`, `Nu9veBanner`, `SkinCard`) convienen como par en `Nu9ve.WinUI`, no como copia en nüün.
