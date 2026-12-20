# Atajos, sonido y progreso en Windows

Cómo usa una app de Windows lo que en Swift dan `Nu9veCommands`, `Nu9veSound`, `Nu9veAction` y `Nu9veActionProgress`: las teclas del catálogo ([nu9ve-commands-v1](../contracts/nu9ve-commands-v1.md), [nu9ve-interaction-v1](../contracts/nu9ve-interaction-v1.md) §1-§3) escritas como en Windows ([windows-app-v1](../contracts/windows-app-v1.md) §4), el progreso de una acción larga ([nu9ve-action-v1](../contracts/nu9ve-action-v1.md), interacción §7) y los sonidos de la interfaz ([nu9ve-sound-v1](../contracts/nu9ve-sound-v1.md)). Estado: todo está escrito **sin compilar ni probar todavía**.

| Pieza | Dónde | Qué es |
| --- | --- | --- |
| Atajos | `windows/Nu9ve.Core.Portable/Commands` (`Nu9ve.Commands`) | El comando del catálogo, sus teclas leídas, su acorde de Windows, los choques, la búsqueda de la paleta |
| Progreso | `windows/Nu9ve.Core.Portable/ActionProgress` (`Nu9ve.ActionProgress`) | El registro, su lectura con los problemas del contrato, el reloj de la vista (fracción, tiempo restante, sin señal), las corridas de varios pasos, los textos y el lector periódico |
| Sonido | `windows/Nu9ve.Core.Portable/Sound` (`Nu9ve.Sound`) | Señales, gestos, temas y voces por skin, ajustes, cuándo calla, el ritmo del reproductor y la ruta de un paquete |
| Vistas y reproductor | `windows/Nu9ve.WinUI/Commands`, `Sound` y `Controls` | Los `KeyboardAccelerator` del catálogo, la hoja de atajos, el reproductor con AudioGraph, el estado del sistema, la barra, el anillo y la pantalla de progreso |
| Pruebas | `windows/Nu9ve.Core.Portable.Tests` | `CommandKeysTests`, `ActionProgressTests` y `SoundRulesTests`: los casos de Swift y los ejemplos de `data/` |

El espacio de nombres del progreso es `Nu9ve.ActionProgress` y no `Nu9ve.Action`: este último taparía `System.Action` en todo el código bajo `Nu9ve`.

## Atajos (`Nu9ve.Commands`)

- **`CatalogCommand`** (`record`): `Id`, `Title`, `Group`, `Kind`, `Level`, y `Short`, `Keys` (glifos de Mac, `⇧⌘Z`), `Irreversible`, `Long`, `Mcp`, `RunMethod`, `Origin`, `Fields` (el objeto entero). `Shortcut` (las teclas leídas), `IsGesture`, `Extra(nombre)`, `Make(…)` para pruebas. `CatalogCommands.TryRead(texto, out comandos, out problema)`, `Read(JsonNode)` y `Groups(comandos)` → `CommandGroup(Name, Commands)` en el orden del catálogo. Las reglas del catálogo siguen en `CommandCatalogRules`.
- **`KeyShortcut`** (`Key`, `Modifiers`) con `Read(texto)`, `Text` y `Canonical(texto)`; **`ShortcutKey`** (`Named`, `Character`, `Function`; `Of`, `F`, `Char`, `FromText`, `FromName`, `Text`, `Name`, `IsArrow`); **`KeyModifiers`** (`Control`, `Option`, `Shift`, `Command`) con `KeyModifierText`. Es el mismo modelo que `Nu9veCommands`.
- **`WindowsKeys`**: `Chords(atajo)` → `KeyChord[]`, `Chord(atajo | texto del catálogo)`, `KeyName(tecla)`, `IsTypable(tecla)`, `Text(acorde, english)` («Ctrl+Mayús+Z»; «Ctrl+Shift+Z» en inglés), `Text(texto del catálogo, english)`, `KeyText(tecla, english)`, `ParseChord(texto)`. La tabla de windows-app-v1 §4: ⌘ → Ctrl, ⌥ → Alt, ⇧ → Mayús; `⌃⌘F` → F11, `⇧⌘Z` → Ctrl+Y y Ctrl+Mayús+Z, `⌘?` → F1, `⌘Q` → ninguna (Alt+F4 es de la ventana). ⌃ también es Ctrl; ⌃ y ⌘ juntos sin caso en la tabla no tienen tecla en Windows. F1-F24; F25-F35 no.
- **`CommandKeys`**: `Bindings(comandos, cambios, alcance)` → `CommandKeyBinding[]` (con `Keys` de la persona si las cambió, `Chords`, `Scope`, `IsRemapped`, `Text(english)`), `Conflicts(bindings)` y `Check(bindings, id, teclas)` → `CommandKeyConflict(Id, OtherId, Chord)` (`OtherId` nulo: la tecla es del sistema, `SystemOwned`), `Changed(bindings)` para guardar sólo lo cambiado, `Find(bindings, acorde, activo)`. `SystemOwned` son Alt+F4, Alt+Tab, Alt+Esc, Alt+Espacio, Ctrl+Esc, Ctrl+Alt+Supr, Ctrl+Mayús+Esc, F10 y Mayús+F10; Ctrl+C/V/X/A/Z no, porque el catálogo los usa para sus comandos de edición.
- **`CommandSearch`**: `Rank(comando)` → `CommandMatchRank` (`Keys`, `Title`, `TitlePrefix`, `ShortOrId`, `Contains`, `Elsewhere`) y `Matching(comandos, consulta)`, sin acentos ni mayúsculas, y también por la tecla escrita a la Mac o a Windows.
- `KeyChord.Label` escribe ahora también `.`, `;`, `'`, `-`, `=`, `+` y `` ` ``.

## Atajos en WinUI (`Nu9ve.WinUI.Commands`)

```csharp
var bindings = CommandKeys.Bindings(catalog, settings.Keys);
var accelerators = new CommandAccelerators(rootGrid, id => commands.Run(id), id => commands.CanRun(id));
accelerators.Bind(bindings);                       // otra vez tras cambiar una tecla
UI.Shortcuts = CommandKeyText.Lookup(bindings);    // UI.Describe escribe «Título (Ctrl+K)»
CommandKeyText.Describe(menuItem, binding);        // el texto de la tecla en un MenuFlyoutItem

var sheet = new NuShortcutsView();                 // hoja de atajos o cuerpo de la paleta
sheet.Show(bindings);
sheet.Invokable = true;                            // paleta: una fila corre su comando
sheet.ShowUnassigned = true;
sheet.CommandInvoked += (_, id) => commands.Run(id);
sheet.FocusSearch();
```

- `CommandAccelerators(raíz, invoke, canInvoke)`: un `KeyboardAccelerator` por acorde sobre la raíz de la ventana o de una página (`Bind(bindings, where)` filtra por alcance), con las ayudas ocultas porque cada control dice su tecla con `UI.Describe`. Deja pasar las teclas del sistema, las que no tienen tecla virtual, un comando que no puede correr, y lo que un campo de texto con el foco usa para escribir o editar (`VirtualKeys.IsTextEditing`: sin Ctrl ni Alt, o Ctrl con Z, Y, C, V, X, A, flechas, Inicio, Fin, Retroceso y Supr). `Unbind()` quita sólo los suyos.
- `VirtualKeys.Of(nombre)` → `VirtualKey?` (las teclas OEM de puntuación de un teclado de EE. UU.: la misma tecla física en otra distribución), `Of(Modifiers)`, `Accelerator(acorde)`, `IsTextInput(elemento)`.
- `NuShortcutsView`: buscador arriba y los grupos del catálogo debajo; con búsqueda, en orden de relevancia. Cada fila es un botón que Narrador lee «Título, Ctrl+K» con las teclas en `UI.Keycap`; ↓ desde el buscador baja a la lista y Entrar corre la primera fila en una paleta. `Parts(acorde)` da las teclas una por una.

## Progreso (`Nu9ve.ActionProgress`)

- **`ActionRecord.Read(bytes | texto, progressId, out problema)`**: el registro de §3 comprobado en el orden de la referencia (`ActionRecordProblems`), con `ActionCounter`, `ActionCurrent`, `ActionLogEntry`, `ActionOutcome`, `ActionMessage`; `ParamsProblem` para una petición; `ActionSteps.Problem(antes, después)` para la secuencia; `ActionInstant.Parse`.
- **`ActionWatch(progressId).Read(datos, ahora)`** → `ActionSnapshot` (`Display`, `Percent` truncado, `Fraction` que nunca baja, `Eta`, `SecondsLeft` tras 5 s y 2 %, «calculando» tras 15 s, `NoSignal` tras 60 s, `CanCancel`, `OffersResume`). `ActionRun(posición, cuenta)` para una acción que es un paso de varias (§4.1).
- **`ActionMonitor(progressId, fetch, tamaño)`**: lee cada 0.75 s en pantalla o cada 5 s sólo en el indicador, con el `fetch` de la app que manda `action_progress`; `Changed` vuelve al hilo que llamó a `Start`.
- **`ActionTexts`**: el mismo español que `ActionText` de Swift (`Status`, `Summary`, `RunLine`, `Headline`, `ClosingHeadline`, `ClosingLine`, `ClosingRole`, `ResumeHint`, `TerminalMark`, `TextBar`, `IndicatorCaption`, `Line`, `Route`, `Role`…).

## Progreso en WinUI (`Nu9ve.WinUI.Controls`)

```csharp
var monitor = new ActionMonitor(progressId, (id, token) => engine.ActionProgressAsync(id, token));
var view = new NuActionProgressView { Title = "Copiando la tarjeta" };
var following = ActionProgressFollow.Follow(monitor, snapshot => view.Snapshot = snapshot);
view.CancelRequested += (_, _) => engine.Cancel(progressId);
view.Dismissed += (_, _) => { following.Dispose(); monitor.Dispose(); Close(); };
monitor.Start();
```

- `NuActionProgressBar`: `Snapshot`, `Run`, `Compact`. La barra de WinUI (indeterminada sin fracción y con animaciones, en pausa sin señal, en error si falló), una franja por fase si hay más de una, la línea de estado y las cantidades; en Terminal, `[████░░░░]` con su marca al cerrar.
- `NuActionProgressRing`: `Snapshot`, `Show(todas)`, `ShowsCaption`. El anillo y «42 %», «2 acciones» o una marca, para una barra de herramientas o el indicador.
- `NuActionProgressView`: `Snapshot`, `Title`, `Run`, `Animates`; eventos `CancelRequested`, `ResumeRequested`, `RetryRequested` y `Dismissed`. Titular, `TransferAnimation` mientras corre, la barra, los avisos y el recibo al cerrar, y en «Detalles» el archivo en mano y las últimas 50 líneas del registro. 560 de ancho como máximo, centrada y con desplazamiento.
- `ActionProgressFollow.Follow(monitor, show)` → `IDisposable`.

## Sonido (`Nu9ve.Sound`)

- **Señales**: `SoundCue(Kind, Direction, DurationMs)` con `Gesture`, `Category` y `Level`; `SoundCueKind` (las 35 señales), `SoundGesture` (26), `SoundCategory` (`interface`, `alerts`, `notifications`).
- **Voz**: `SoundVoices.ForSkin(skin, oscuro)` → `SoundTheme?` (glass → light/dark, classicMac → pixel, win9x → win99, terminal → matrix, gothic → sangre; nulo: callado).
- **Ajustes**: `SoundSettings` (`Enabled`, `Volume`, `Haptics`, `Mix`, `WhileRecording`, `QuietWhilePlaying`), `Read` que nunca falla (lo ilegible da `Default`), `ToJson` y `ToCanonicalString` para el registro de Apariencia de la app.
- **Cuándo calla**: `SoundDecision.Of(señal, ajustes, contexto)` → ganancia o `SoundQuietReason`, en el orden del contrato; `SoundContext(Active, SystemEffects, Recording, Playback, ScreenReader)`.
- **Reproductor**: `InterfaceSounds(salida, tema, ajustes, contexto)` con `Play(señal)`, `NotificationSound()` y `FirstSound` (la línea de la primera vez, §7); `ISoundSink` es la salida; `SoundThrottle` el ritmo de §5 (mínimo entre toques, voces por gesto, cansancio de una racha hasta 0.62, 20 s de reposo); `SoundRecipe.Target(gesto)` los niveles de un archivo y `PackPath(tema, gesto, dirección, variante)` dónde está (`win99/tab+1-0.wav`).

## Sonido en WinUI (`Nu9ve.WinUI.Sound`)

```csharp
var player = new NuSoundPlayer(NuSoundPlayer.Folder(Path.Combine(AppContext.BaseDirectory, "Sounds")));
var sounds = new InterfaceSounds(player, SoundVoices.ForSkin(skin.Id(), dark), appearance.Sound);
var tracker = new SoundContextTracker(window, sounds);
tracker.Recording = engineSaysQuiet;
sounds.Play(SoundCueKind.Select);
```

- `NuSoundPlayer(resolve)`: un `AudioGraph` de baja latencia (`AudioRenderCategory.SoundEffects`, `QuantumSizeSelectionMode.LowestLatency`) con un nodo de archivo por voz; lo que da el SDK de Windows, sin paquetes nuevos. Prepara los gestos de `InterfaceSounds.Ready` al cambiar de tema; uno de ellos que aún no carga se pierde en vez de sonar tarde (`Late`, 80 ms); alterna las variantes; la dirección sólo en `tab` y `nav`; detiene el grafo tras 20 s callado y lo rehace si el dispositivo cambia. `resolve` da un `Uri` `file:` o `ms-appx:` (este, sólo empaquetada); sin archivo, calla. `LastProblem` para el registro de la app.
- `SoundSystem.SystemEffects()` (el esquema de sonido no es «Sin sonidos»: `HKCU\AppEvents\Schemes` distinto de `.None`) y `SoundSystem.ScreenReader()` (`SPI_GETSCREENREADER`).
- `SoundContextTracker(ventana, sonidos)`: `Active` con la activación de la ventana, y el sistema y el lector leídos otra vez cada vez que vuelve al frente; `Recording`, `Playback` y `Refresh()` los pone la app.

## Lo que no se porta

- El sintetizador de `Nu9veSound` (camino B): en Windows suena un paquete de archivos (camino A), y el exportador del paquete no está aquí. Los nombres de `PackPath` son una propuesta mientras el contrato no los fije.
- Paneo por posición (`Placement`), intensidad y sonidos sostenidos (`DurationMs`): los archivos son fijos. La voz robada reinicia sin el fundido de 12 ms.
- Asistente de concentración (no molestar): una app sin empaquetar no puede leerlo.
- El progreso en el botón de la barra de tareas (`ITaskbarList3`): lo pone la app sobre su ventana.
- `MenuLayout` y los equivalentes de teclado de AppKit/SwiftUI: en Windows el menú lo arma la app y `CommandKeyText.Describe` le pone el texto.
- Los textos de progreso sólo están en español, como en Swift; una app en otro idioma los traduce en su capa.
