# Swift

Paquete de Swift (`Package.swift`, paquete `nu9ve-swift`), para las apps de Mac. Una app lo usa por su copia fijada: declara `swift` en `vendor/nu9ve-core.paths`, sincroniza y apunta su proyecto de Xcode (o su `Package.swift`) a `vendor/nu9ve-core/swift` como paquete local.

| Pieza | Qué hace | De dónde | Estado |
| --- | --- | --- | --- |
| `NuMacShell` | `ShellWindow` y `ShellWindowHost` (ventana propia, esquinas cuadradas, bordes de arrastre, zoom que llena la pantalla), `WindowChromeBridge` (barra junto a los botones de ventana, pantalla completa), `TitleBarDragArea` y doble clic según el sistema, `PeriodWindowBar` (barra de época de los tres comunes: franja, × − +, fila, biseles y caja de agarre; desde el 2026-11-26 también en una sola fila, `singleRow`, con `periodClearing()` y `periodPlate()` para lo que la app pone encima; desde el 2026-12-07, el hueco `actions:` a la derecha, para perfil, proyecto o Ajustes, que la barra pone como placa con su margen), `AboutView`, `AppIdentity` con el sello `Nu9veBuildID`/`Nu9veBuildDate`, `HapticPlayer` y `PressureMonitor` | Fractos (`ios-fractos/Packages/FractosKit`, mudado el 2026-11-16); la barra de época, de SoundBender, Kyū y nüün (2026-11-18) | Aquí. Consumidores: Fractos, Kyū y SoundBender; la barra de época, ninguno todavía |
| `Nu9veTheme` | Color sRGB, `readable`, 15 roles, el tipo `ThemePreset` y las medidas de los skins del catálogo, con `ThemeSkin.commons` (Macintosh, Windows 9x y Terminal) y `ThemeSkinPart`. Prueba los 110 casos de `data/theme-vectors-v1.json`. Desde el 2026-11-22, `ThemeEra` (`original`, `tinted`) para Macintosh y Windows 9x: `ThemeRoles(skin:dark:base:era:)`, con los 44 casos de `data/theme-era-vectors-v1.json`, que escribe `NU9VE_WRITE_THEME_VECTORS=1 swift test`. No trae colores de ninguna app: cada una declara su color por omisión y sus presets | nüün (`ThemeColor.swift`) | Aquí. Consumidores: nüün, Kyū y SoundBender |
| `Nu9veFormat` | Lo que comparten los controles, sin interfaz ([`nu9ve-controls-v1`](../contracts/nu9ve-controls-v1.md) §3 y §4): `ParamSpec` (límites, paso, valor por omisión, `origin`, escala lineal o logarítmica, unidad, cifras), con `position`, `value(at:)`, `snapped`, `stepped` (fino, normal y grande) e `isDefault`; `NumberText` (la cifra con U+2212, su separador y su unidad, y los bytes en unidades decimales); `Timecode` (`m:ss.cc` y `h:mm:ss:ff`); `Instant` (ISO 8601 leído a mano, hora de pared por zona, texto con el formateador del sistema) e `InstantRange` (inicio incluido, fin excluido). Prueba y escribe [`data/ui-format-vectors-v1.json`](../data/ui-format-vectors-v1.json) con `NU9VE_WRITE_UI_VECTORS=1 swift test`. Sólo Foundation; compila también para iOS (comprobado con el SDK de iOS 26.5, sin declararlo todavía en `Package.swift`) | Nació genérica (C1 de controles comunes), con las reglas de la escala de SoundBender (`ParameterScale`), el código de tiempo de neuf (`NeufTimecode`, que usa `-` y aquí es U+2212) y las fechas de nüün (`Timestamps`, que descarta la fracción y aquí se conserva) | Aquí. Consumidores: ninguno todavía; los primeros, los controles de C5 y la app que adopte un control |
| `Nu9veEngine` | Cliente de [`nu9ve-engine-v1`](../contracts/nu9ve-engine-v1.md) por líneas: lanza el motor, handshake con `contract` y `protocol`, peticiones concurrentes emparejadas por `id`, plazos, lectura acotada, reinicio con espera creciente, `not_ported` como resultado y leases de sesión ([§6.4](../contracts/nu9ve-engine-v1.md#64-leases-de-sesión)). Su lector de JSON guarda los números como texto. Sólo Foundation y Synchronization | nüün (`LineServer` de `Protocol.swift`), 2026-11-22 | Aquí. Consumidores: ninguno todavía; Neuf, el primero previsto ([abajo](#nu9veengine-cliente-de-nu9ve-engine-v1)) |
| `Nu9veVision` | Apple Vision sobre una imagen (`CGImage` o `CVPixelBuffer`), con lo que pida la app: caras con confianza y giro, cuerpos (medio o completo), poses, cabezas estimadas desde la pose (de perfil, de espaldas) o desde el cuerpo (lejos), y la máscara de personas recortada a donde hay alguien, o saltada si no hay nadie. Todas las cajas van normalizadas con el origen arriba a la izquierda. La geometría (`VisionGeometry`) es pura y se prueba sin Vision | video `native/fractos-vision` (cabezas, recorte de la máscara, calidad de la segmentación) y Clipper `ClipperMacOSRender/SubjectDetection.swift` (caras y medio cuerpo con origen arriba a la izquierda), leídos el 2026-11-22. Lo de cada app se queda en ella: las vistas del panorama y su paso a la esfera en video; el muestreo por intervalos y su informe en Clipper | Aquí desde el 2026-11-22. Nadie lo usa todavía: lo adoptan video y Clipper en sus sesiones, cada uno borrando su copia de esa parte |
| `Nu9veScore` | Motor de música sin conexión: sintetizadores, baterías, percusión del mundo, efectos de cine, buses (reverb FDN, delays), carga de muestras y mastering, con stems y su informe. `ScoreManifest.load(path:schemas:defaultRevision:)`: cada app dice qué `schema` acepta y cómo suenan sus manifiestos que no traen `engine_revision`. `ScoreRevision.v1` suena como el primer motor (bombo, reverb sin corte de graves, drive sin compensación, granos de resonadores, impacto) y `.v2` como el segundo; lo que sólo tenía uno está en las dos revisiones y apagado si el manifiesto no lo pide. Desde el 2026-11-23, también apagado salvo que se pida: pads con capa, deriva y wavetable (`wave: "wt"`, carril `morph`), leads al unísono, bajos de dos bandas (`top`), la caja `jingle`, la cadena por stem (`stem_fx`) y los retornos que bajan con el bombo (`space_duck`) | Clipper `ClipperMacOSRender/Sources/ClipperScore` (`54bc81f`, con los niveles por rol) y su copia en video `native/fractos-score` (desde Clipper `6fa115b`, 2026-10-11), que sumó voces, efectos, ecualizador de inserto, LFO, tensión, cinta y clips. Leídos el 2026-11-22 | Aquí desde el 2026-11-22. **Suena igual que los dos:** en Release, `v1` da las mismas muestras que el binario de Clipper y `v2` que el de video, también con los parámetros nuevos (video `e5a4e50`; `scripts/check-score.sh`, dentro de `check-swift.sh`). Nadie lo usa todavía: Clipper pasa `["clipper-score-v1"]` y `.v1`; video, `["fractos-score-v1", "clipper-score-v1"]` y `.v2`; los dos, `reportSchema: "clipper-score-render-v1"`, como hoy |
| `Nu9veAction` | El registro de [`nu9ve-action-v1`](../contracts/nu9ve-action-v1.md) y lo que la vista muestra de sus lecturas: `ActionRecord.read(_:progressID:)` valida con los mismos motivos y en el mismo orden que la referencia de Python; `ActionWatch` aplica la §4 (fracción que no baja, ETA tras 5 s y 2 % y suavizada, «ETA pendiente» a los 15 s, «sin señal» a los 60 s, «ya no está») y da un `ActionSnapshot`; `ActionMonitor` (`@Observable`) sondea cada 0,75 s o cada 5 s según el tamaño, con un `fetch` que pone la app (por ejemplo `EngineReply.bytes` de `Nu9veEngine`). Prueba `data/action-examples-v1.json`. Sólo Foundation y Observation | Nació con el contrato, 2026-11-26 | Aquí. Consumidores: ninguno todavía |
| `Nu9veActionProgress` | La vista común de una acción larga ([interacción §7](../contracts/nu9ve-interaction-v1.md#acciones-largas)), en los cinco skins: `ActionProgressScreen` (pantalla, con el cierre al terminar y los botones que pone la app), `ActionProgressCompact` (panel con una fila por acción), `ActionProgressIndicator` (chip de la barra de título), `ActionDockBadge` (porcentaje en el Dock), `ActionClosingView` (éxito, aviso, error, cancelado), `ActionProgressBar` y `ActionTravel` (la travesía por skin a 12 cuadros, quieta con «Reducir movimiento»). Los colores llegan con `.environment(\.actionProgressStyle, ActionProgressStyle(skin:roles:))`. Los textos son claves en español que la app traduce en su catálogo | nüün `ActionProgress.swift` (`d96c6fd`), mudado el 2026-11-26 sin su paleta ni su lector de JSON | Aquí. Consumidores: ninguno todavía; nüün, app de origen, cambia su copia por ésta al adoptar el contrato |
| Motor de sonido de interfaz | | Fractos (`FractosSoundV2`) | Según el contrato de sonido |
| `Nu9veSurface` | El lado de la app de [`nu9ve-surface-v1`](../contracts/nu9ve-surface-v1.md): `SurfaceClient` habla con el agente por `runtime/surface` (comprueba el socket con `lstat`), manda `hello`, sólo los estados que cambiaron, `catalog`, `focus` y `bye`, y entrega `action`, `page` y `devices` (con `modeOK`, §4.2). Desde el 2026-11-29, `effect`, `stopEffect` y `stopAllEffects` ([§4.1](../contracts/nu9ve-surface-v1.md#41-efectos)): guarda los efectos vivos, los manda sólo a un agente que trae `effects` en su `welcome` (`effectKinds`, `fps`) y los vuelve a mandar en cada conexión nueva, salvo los `once`; `onEffectDone` y `onEffectUnknown`. Desde el 2026-11-30, `leave(after:then:)` (y su versión `async`): todas las acciones del catálogo a `off`, los efectos fuera, unos 350 ms y `bye`; la app lo llama en `applicationShouldTerminate` con `.terminateLater` ([prácticas](../docs/practices.md#7-apps-con-controlador)). Su `mode` dice quién tiene el aparato: `.agent`, `.waiting` (los 2 s de la §7) o `.direct`, y en `.direct` espera al agente vigilando la carpeta, sin temporizador. `SurfaceMaps` lee los mapas de todas las apps (`controllers/<perfil>/<app>.json` y `suite.json`) y dice sus conflictos: zonas que dos apps reclaman, el control de página con una acción, controles repetidos y mapas que no se leen | El core (C3), el 2026-11-27 | Stalker (C3d) y la segunda app (C4) |
| `Nu9veSurfaceTesting` | Sólo para los targets de pruebas de las apps con controlador: `FakeAgent`, un agente falso en `<carpeta>/runtime/surface` que guarda los marcos que recibe (`received`, `types`, `clear`) y manda los que pide la prueba (`send`). `stop()` despierta el `accept()` con una conexión propia, así el proceso de pruebas termina (`finished`); con un `.timeLimit` en la suite, una prueba colgada no deja vivo el proceso. Nunca abre CoreMIDI ([prácticas §7](../docs/practices.md#7-apps-con-controlador)) | El core, el 2026-11-30, desde la copia de nüün (con su arreglo `6ab9abf`) | nüün (al volver a fijar el core), Stalker y SoundBender |
| `Nu9veLights` | El lado de la app de [`nu9ve-lights-v1`](../contracts/nu9ve-lights-v1.md) (§8): `LightsClient` encuentra el motor `suite` del agente por el registro (`engines/suite.json`, con la vida de §4 en cada llamada) y sólo si anuncia `lights_v1`; un marco por conexión en una cola de fondo, con el socket comprobado (`lstat` y `getpeereid`). `inventory`, `looks(app:profileID:)` (la vista ordenada), `setLook`, `recall(scene:)`, `set`, `release(hold:)`, `pair(bridge:)`, `library` y `writeLibrary`, y `watch()`: un `AsyncStream` con el inventario y los eventos por `lights_events`, que espera en el agente, sin temporizador mientras nada cambia. Sin agente, `isAvailable` es falso y la app no muestra Luces. La prueba `againstTheRealAgent` corre contra un agente en QA con `NU9VE_LIGHTS_LIVE_ENGINES` | El core (L1), el 2026-11-29 | Stalker (L1-Stalker) |
| `Nu9veRecording` | La [señal de grabación](../contracts/nu9ve-recording-v1.md): el lector (`RecordingSignal`: `problem`, `status`, `derive`, `isNewer`, `sessionTime`, la carpeta de la §1), el productor (`RecordingSignalPublisher`, sólo en cada cambio de estado, con la notificación después del archivo) y un consumidor (`RecordingSignalWatcher`: lee al arrancar y con cada aviso, y comprueba la vida cada 5 s sólo mientras alguien graba). Los mismos casos que el crate `nu9ve-recording` | Stalker (`RecordingSignal.swift`), el 2026-11-27 | Stalker al volver a fijar; nove, nüün y Fractos para callar y retener avisos |
| `Nu9veProfiles` | [`nu9ve-profile-v1`](../contracts/nu9ve-profile-v1.md) nativo, la opción B de perfiles §7: `file(platform:environment:)` y `defaultFile()`, `read(at:)` (toda la §3, tope de 64 KiB, permisos), `apply` con los cinco cambios de la §5 y sus constructores, `forApp` (§6) y `change(at:_:)`, que toma el mismo `flock` de `profiles.json.lock` que el crate y la referencia de Python (5 s, `busy`), valida el resultado y lo publica con temporal `0600`, `fsync` y `rename`. Conserva los campos que no conoce. Usa el lector JSON de `Nu9veEngine` | Port del crate `nu9ve-profiles`, 2026-11-28 | **Escribe:** pasa los ejemplos del crate y la prueba de escritura simultánea con su `writer` (`check-swift.sh` lo compila y lo corre). Lo esperan neuf (cambia su `SuiteProfiles`) y SoundBender |
| `Nu9veRegistry` | Las apps instaladas que no corren ([registro §10](../contracts/nu9ve-registry-v1.md#10-apps-instaladas-versión-menor-del-2026-11-28)): `InstalledApps.publish` (la app escribe su anotación al arrancar desde `/Applications` o `~/Applications`, con su Team ID leído de su propia firma), `InstalledApps.find(app:profile:)` (comprueba la ruta, los permisos y la firma, y da un `InstalledLaunch` con la línea de comando fija, `serve [--profile <id>]`, y su `EngineConfiguration` para `Nu9veEngine`) y los motivos `not_installed` y `engine_rejected`. Los mismos ejemplos y pruebas que `nu9ve_ipc::installed`. Todavía no lee el registro de motores vivos: `Nu9veEngine` sólo habla por stdio. Foundation, Darwin y Security | Nació con la versión menor, 2026-11-28 | Lo esperan Kyū y Stalker (clientes) y nüün (la publica) |
| `Nu9veMIDI` | Controladores MIDI: el puerto línea a línea de [`nu9ve-midi`](../rust/nu9ve-midi/README.md) (mensajes, 14 bits, `normalize`, `MIDIGate`, perfiles, `MIDIDetect`, `MIDIExplorer`, `replay`), más el perfil v2 con luces (`MIDIFeedback`, `MIDILightBoard`), el mapa (`MIDIMapFile`), la lectura en vivo (`MIDIReader`) y CoreMIDI (`MIDIConnection`) ([`nu9ve-controller-map-v1`](../contracts/nu9ve-controller-map-v1.md)) `MIDIColor.nearest(_:)` (desde el 2026-11-30) da el color con nombre más cercano a un RGB, por tono, para mandar `color` junto a `rgb`. | Stalker, M0 (`524b511`), el 2026-11-27 | Lo usa Stalker; curado lo necesita para sus luces |
| `Nu9veBench` | [`nu9ve-bench-v1`](../contracts/nu9ve-bench-v1.md) en Swift, para macOS e iOS: el validador con los mismos motivos que `run_problem` (`Bench.runProblem`, `Bench.lineProblem`), los tipos de la corrida (`BenchRun`, `BenchSubject`, `BenchMachine`, `BenchInput`, `BenchDistribution`, `BenchPeakMemory`, `BenchResources`, `BenchQuality`), el registro (`Bench.append` con `flock`, `Bench.read`), la medición en proceso (`Bench.measure`, `Bench.measureSoak`), la máquina y el muestreo del proceso. Foundation, Darwin, Synchronization y CryptoKit; su propio lector de JSON, porque `Nu9veEngine` no compila para iOS | Port de `scripts/nu9ve_bench.py` y `rust/nu9ve-bench`, 2026-12-03, encargo B0 de Fractos | Aquí. Pasa `data/bench-examples-v1.json` en macOS y en el simulador de iOS. Lo espera Fractos (B2, `bench/fractos-mac.ndjson`) |

## macOS mínimo: 15

`Package.swift` pide macOS 15. Es lo más bajo que permiten las APIs del shell, comprobado compilando con un mínimo menor: con macOS 13 o 14 sólo fallan `NSCursor.frameResize(position:directions:)` y `NSCursor.FrameResizePosition`, los cursores de borde y esquina de `ShellWindowResizeOverlay`, que llegaron en macOS 15. Lo demás pide macOS 13 a lo sumo (`URL.host()`, `Task.sleep(for:)`, `NSHostingView.sizingOptions`).

- **Fractos** pide macOS 26 y lo usa sin cambios.
- **nüün, Kyū y SoundBender** subieron su mínimo de macOS 14 a 15 al adoptar `Nu9veTheme`.

## Reglas

- **La identidad es de cada app** ([tema §5 y §7](../contracts/nu9ve-theme-v1.md#juego-de-skins-por-app)). `Nu9veTheme` da lo común: roles, contraste, los tres comunes y los skins del catálogo con sus medidas. El **original** y el **contraste** de cada app, su color por omisión y sus presets los declara la app. Si su original no está en el catálogo, la app le da sus `ThemeSurfaces` y usa `ThemeRoles(dark:base:surfaces:)`, que aplica las mismas reglas de contraste. Así una app que adopta el paquete se sigue viendo igual por omisión, y suma los comunes.
- **No conoce ninguna app.** `scripts/check-boundary.sh` lo comprueba: el código de `swift/` sólo importa frameworks de Apple y sus propios targets, y ningún archivo de código nombra una app de la suite. Lo que es de una app llega como parámetro: `ShellWindowHost(frameAutosavePrefix:)` recibe el nombre con que la app guarda sus ventanas (Fractos pasa `fractos.window`, el de siempre, para no perder los marcos guardados), `AppIdentity` recibe nombre, lema y enlaces, y `AboutView` el logo y los colores.
- **Plataformas.** `Package.swift` declara macOS 15 e iOS 18 (desde el 2026-12-03, por `Nu9veBench`). Sólo `Nu9veBench` está probado en iOS; los demás targets no se han compilado allí, y algunos no compilan (`Nu9veLights` usa `homeDirectoryForCurrentUser`). Una app de iOS enlaza sólo el producto que usa. El código AppKit/SwiftUI de `NuMacShell` va dentro de `#if os(macOS)`. `Nu9veTheme` contiene datos y funciones de color, con Foundation como única dependencia. `NuMacShell` depende de `Nu9veTheme` para los comunes y sus medidas.
- **`.task` en la raíz de una ventana.** Cambiar la barra de título (`usesSquareCorners`, `WindowChromeBridge`) o entrar en pantalla completa hace que AppKit reconstruya la vista de marco: la raíz aparece otra vez y sus `.task` y `.onAppear` vuelven a correr, cancelando los que corrían. Lo que se hace una vez por arranque va fuera de la vista, con una bandera.
- **Apariencia y ancho de la barra en `WindowChromeBridge`** (2026-11-27, para neuf): `isDark: nil` deja la ventana sin apariencia propia, así hereda `NSApp.appearance` o la del sistema y la sigue cuando cambia; `true` y `false` siguen fijando Dark Aqua o Aqua. `minimumBarWidth` (por omisión 260 pt, como antes) es lo más angosta que la barra de herramientas puede dejar la barra antes de pasarla a su menú de desbordamiento; un cambio actualiza la restricción viva. Las apps que ya pasan un `Bool` no cambian nada.
- **Gate:** `scripts/check-swift.sh` corre la frontera, `swift test` y un build de Release con los avisos como errores (`NU9VE_STRICT_WARNINGS=1`). No puede ser siempre: Xcode compila los paquetes locales con `-suppress-warnings`, y el compilador rechaza las dos opciones juntas. El CI lo corre en macOS 26 (Swift 6.2).
- **Las apps no corren `swift test` dentro de `vendor/nu9ve-core/swift`:** dejaría `.build/` ahí y `sync-core.sh --check` lo rechaza por archivos fuera del manifiesto. Las pruebas del shell corren aquí; la app prueba que lo usa bien.
- El nombre `NuMacShell` viene de Fractos y se mantiene para no romper los `import`. La regla del prefijo pediría `Nu9veMacShell`; renombrarlo sería un cambio propio, con `-v2` conviviendo.

## `Nu9veActionProgress`: la vista de una acción larga

```swift
import Nu9veAction
import Nu9veActionProgress

// Quien lanza la acción le da su id (nu9ve-action-v1 §1) y la lee con action_progress.
let monitor = ActionMonitor(progressID: "respaldo-2026-11-26-1") { id in
    // EngineOutcome.value es nil si el motor responde not_ported: entonces no sirve action_progress.
    guard let reply = try await engine.call("action_progress", ["progress_id": .string(id)]).value else { throw NoProgress() }
    return reply.bytes
}
monitor.start()

// Pantalla, mientras la persona está en la vista que la lanzó:
ActionProgressScreen(monitor.snapshot, note: "Si cancelas, lo copiado queda.") {
    Button("Cancelar") { … }
}
.environment(\.actionProgressStyle, ActionProgressStyle(skin: skin, roles: roles))

// En otra vista: el panel compacto y el chip de la barra; size = .indicator si sólo se ve el chip.
ActionProgressCompact([monitor.snapshot]) { id in abrir(id) }
ActionProgressIndicator([monitor.snapshot]) { mostrarCompacta = true }
ActionDockBadge.show([monitor.snapshot])
```

- **Qué pone la app:** dónde va cada tamaño (la pantalla reemplaza la vista que lanzó la acción, la compacta flota, el chip va en su barra), los botones (Cancelar, Pausar, Reanudar, Reintentar, Ver el recibo: `snapshot.resumable` dice cuál) y la traducción de las claves.
- **Qué no hace todavía:** la señal de éxito de [sonido v1](../contracts/nu9ve-sound-v1.md) (la pone la app al ver `complete`), el aviso del sistema al terminar ([avisos v1](../contracts/nu9ve-notifications-v1.md)) y el `hover` por skin (pieza 5 de acciones). `Nu9veLoadingState`, para lo que tarda menos de un par de segundos, queda para cuando haya un segundo usuario.
- **Probado:** el modelo, contra los ejemplos del contrato; las vistas se construyen y se maquetan en los cinco skins, corriendo y en cada cierre, y se revisaron renderizadas en PNG. Sin probar a mano en una app.

## `Nu9veBench`: corridas de nu9ve-bench-v1 desde Swift

Escribe y lee el [registro de benchmarks](../contracts/nu9ve-bench-v1.md) sin Python ni Rust dentro de la app. Da las mismas respuestas que las dos referencias sobre `data/bench-examples-v1.json`: válidos, inválidos con su motivo, distribuciones, registros, comparaciones, pendientes de soak (los mismos bits) y reducciones de `resources`.

```swift
import Nu9veBench

let measured = await Bench.measure(repeats: 5, warmup: 1) {
    try await store.load(fixture)          // la operación, async, en este proceso
}
let run = BenchRun(
    suite: "miapp-mac", case: "reads/fixture-a", category: "read",
    subject: BenchSubject(app: "miapp", engine: "swift", version: "1.4.0", commit: "c856924a", dirty: false),
    inputs: [try BenchInput.file(name: "fixture/a", url: fixtureURL)],
    cache: .warm, privacy: .public, measured: measured,
    quality: [.checked("requests", .int(12), limit: .int(15), op: .le)]
)
try Bench.append(run, to: logURL)          // valida antes: una corrida inválida no llega al registro
```

- **`Bench.measure(repeats:warmup:peakMemory:_:)`:** tiempo real y de CPU del proceso (usuario + sistema) de cada repetición, con mediana y p95 exactos (§5), y `peak_memory` con `measure: "footprint"`. Si la operación lanza un error, el resultado es `failed` con `operation_failed`, el nombre del tipo del error (nunca su texto, que puede llevar una ruta) y lo medido antes.
- **`Bench.measureSoak(_:_:)`:** §5.2 con un hilo que muestrea cada `intervalMs`: `wall_ms`, `cpu_ms`, `peak_memory` (la muestra residente más alta, `rss`, como las referencias), `resources`, `throughput` en `iter/s`, la pendiente con su límite y `le`, el crecimiento y los `params`. `BenchRun` suma esa calidad y esos parámetros a los suyos.
- **Sólo calidad (§6.1):** `BenchMeasured(repeats: 0, warmup: 0, status: .ok)` con `category: "quality"` y la lista. `BenchQuality.checked` calcula `pass` con `op`; sin umbral, `BenchQuality(metric:value:pass:)`.
- **`Bench.append`:** abre en modo de agregar (lo crea si falta), toma el `flock` exclusivo del mismo archivo (espera hasta 10 s), escribe la línea con su `\n` en una sola llamada y cierra. Rechaza con `BenchWriteError.invalid(motivo)` una corrida inválida o de más de 64 KiB.
- **`Bench.read` / `Bench.readLog`:** la §1: ignora la última línea sin `\n`, salta las vacías, reporta las inválidas con su número y motivo (una que no es UTF-8, `not_json`) y se queda con la primera de cada `run_id`. Las corridas vuelven como `BenchValue`, el JSON con las claves en orden y los números como texto.
- **`Bench.compare`:** la §8, con las mismas marcas.

**Máquina (`Bench.machine()`).** Sin nombre del equipo, usuario ni número de serie.

| Dónde | `model` | `chip` | `memory_bytes` | `os` |
| --- | --- | --- | --- | --- |
| macOS | `hw.model` | `machdep.cpu.brand_string` | `hw.memsize` | `macOS 26.1` |
| iOS | `hw.machine` (`iPhone17,1`) | `machdep.cpu.brand_string`, o `null` si el sistema no lo da | `hw.memsize` | `iOS 26.1` |
| Simulador de iOS | `iPhone17,1 (Simulator)`, de `SIMULATOR_MODEL_IDENTIFIER` | el de la Mac | la de la Mac | `iOS Simulator 26.1` |

El simulador lleva **su propia clave de máquina** (decisión del 2026-12-03): corre en la CPU y la memoria de la Mac, con otro sistema, así que no se compara directo ni con la Mac (otro `model`) ni con el teléfono (otro `chip` y otra memoria). Es lo que dice la §8 sin cambiar el contrato: con otra clave, la comparación lo marca.

**Memoria.**

- `Bench.processSample(pid:)` da `rss_bytes` y `cpu_ms` acumulado. En macOS, `proc_pid_rusage` (`ri_resident_size`, los tiempos en unidades de Mach con `mach_timebase_info`) para cualquier proceso que se pueda inspeccionar. En iOS, `task_info(TASK_VM_INFO)` (`resident_size`) y el reloj de CPU del proceso, sólo para el propio (otro `pid` da `nil`).
- `Bench.peakFootprint()` es el pico de memoria física del proceso desde que arrancó: `ri_lifetime_max_phys_footprint` en macOS, `ledger_phys_footprint_peak` en iOS. Es el de toda la vida del proceso: para el pico de un solo caso, se mide en un proceso nuevo (un modo bench que arranca, mide y sale).
- La serie de `resources` sigue en `rss_bytes`. El footprint a lo largo del tiempo sería otra métrica, que se decide en la [§14.3 del contrato](../contracts/nu9ve-bench-v1.md#14-decisiones-abiertas).

**Cómo lo usa una app.** Las apps que ya fijan `swift` en `vendor/nu9ve-core.paths` no suman rutas: agregan el producto `Nu9veBench` del paquete local `vendor/nu9ve-core/swift` a su target (en iOS también). `contracts/nu9ve-bench-v1.md` se suma si quieren la regla a mano. El registro va en una carpeta que Git ignora (`bench/`). Las pruebas del paquete corren aquí; para correrlas en el simulador, un paquete aparte que dependa sólo de `Nu9veBench`, porque el esquema del paquete compila todos los targets.

## `Nu9veMIDI`

- **Perfiles embebidos**, como el `include_str!` del crate: `scripts/embed-midi-profiles.py` escribe `Sources/Nu9veMIDI/BundledProfiles.swift` desde `data/midi/`, y una prueba comprueba que son los mismos bytes (`check-swift.sh` también). No son recursos de SwiftPM porque un recurso obliga a cada app a copiar un `.bundle` dentro de su `.app`, y una app que se arma con su propio script lo olvida.
- **CoreMIDI llega en sus propios hilos.** Los bloques de `MIDIConnection` son `@Sendable` y pasan al hilo principal. Sin eso, Swift 6 aborta con el primer mensaje, como encontró la QA de Stalker. Una prueba con una fuente virtual lo cubre; reintenta crear el cliente mientras el servidor MIDI arranca (`kMIDIServerStartErr`).
- **Nada en reposo:** sin mapa encendido no se crea el cliente; sin aparato, sólo se esperan las notificaciones del sistema; los temporizadores existen sólo mientras se aprende o algo parpadea por software.
- **Pruebas:** las del crate una por una, la captura CoreMIDI del DDJ-SB y su replay (leídas de `rust/nu9ve-midi/tests/fixtures/`), el perfil del Launchpad Pro, las luces, el mapa de ejemplo del contrato, la fuente virtual y los casos comunes con el crate (`data/midi/controller-vectors-v1.json`, que esta prueba escribe con `NU9VE_WRITE_MIDI_VECTORS=1`). `MIDILight.forState` da la luz por omisión de cada `MIDIActionState`.

## `Nu9veEngine`: cliente de nu9ve-engine-v1

Habla con un motor persistente por NDJSON (stdin/stdout), como `clipper-core serve` o `nuun-engine rpc-serve`. No sabe qué motor es: la app pasa el binario, los argumentos y el `protocol` que espera. Qué cumple de cada regla está en la [§12.4 del contrato](../contracts/nu9ve-engine-v1.md#124-cliente-de-swift-nu9veengine).

**API pública.**

| Tipo | Qué es |
| --- | --- |
| `EngineConfiguration` | Binario (ruta absoluta), argumentos, entorno, carpeta, stderr (`.discard` o `.file(URL)`), `expectedProtocol`, plazos (`startupTimeout` 2 s, `requestTimeout` 30 s), topes (1 MiB por petición, 16 MiB por respuesta), espera entre reinicios (`backoff` 10 s y `maximumBackoff` 320 s), `shutdownGrace` y `checksMethods` |
| `EngineClient` | El proceso persistente. `start()` devuelve el `EngineInfo`; `call(_:_:timeout:idempotencyKey:)` devuelve `EngineOutcome<EngineReply>`; `call(_:_:as:)` decodifica `data` con `JSONDecoder`; `openLease(_:_:release:timeout:onEnd:)`; `stop()`; `info` y `processIdentifier` |
| `EngineOutcome<Value>` | `.value(Value)` o `.notPorted(EngineNotPorted)`: `not_ported` no es una excepción |
| `EngineNotPorted` | `reason`, `message` y `answeredByClient` (el método no estaba en `ported` ni `native`: `method_unavailable` sin preguntar) |
| `EngineReply` | `value` (`EngineValue`) y `bytes`, los bytes exactos de `data`; `decode(_:)` |
| `EngineError` | `code`, `message`, `origin` (`.engine`: error del método, como `project_not_found`; `.client`: transporte, §7), `dispatched` (§6.3), `reason`, `retryable`, `retryAfterSeconds` y el objeto `details`. Los códigos del cliente están en `EngineError.Code`. `isBusy` (`engine_busy` o `response_timeout` del motor: ocupado, no desconectado) y `wasNotAdmitted` (`engine_busy`: no se ejecutó, se puede volver a mandar), §6.5 |
| `EngineLease` | Una lease en su propio proceso: `acquired`, `isHeld`, `release(timeout:)` (manda el método de liberación y cierra), `close()` (EOF) |
| `EngineInfo` | `contract`, `protocol`, `engine`, `version`, `capabilities`, `ported`, `native`, `fields` y `answers(_:)` |
| `EngineValue`, `EngineObject`, `EngineNumber`, `EngineID` | JSON con números como texto (`1` no es `1.0` y un id de más de 64 bits vuelve igual) y claves en orden. `EngineValue(parsing:)` es estricto (sin `NaN`, BOM ni texto sobrante, 128 niveles); `jsonData` es compacto y sin saltos de línea crudos; `EngineValue(encoding:)` y `decode(_:)` pasan por `Codable` |
| `EngineEnvelope`, `EnvelopeProblem`, `EngineInfoProblem` | El sobre leído según la §3 y por qué no vale, con los mismos motivos que `data/engine-examples-v1.json` |

**Cómo lo usa una app (Neuf con `clipper-core`).** Neuf ya fija `swift` en `vendor/nu9ve-core.paths`; suma `contracts/nu9ve-engine-v1.md` si quiere la regla a mano, corre `vendor/nu9ve-core/scripts/sync-core.sh <commit>` y agrega el producto `Nu9veEngine` del paquete local `vendor/nu9ve-core/swift` a su target. Las vistas son las de M8 en el `APP_SERVICES_CONTRACT.md` de Clipper.

```swift
import Nu9veEngine

// Uno por app: el proceso vive mientras haga falta y se reinicia solo.
let clipper = EngineClient({
    var configuration = EngineConfiguration(
        executable: bundledEngineURL,            // ruta absoluta de clipper-core
        arguments: ["serve"],
        expectedProtocol: "clipper-engine/1")
    configuration.standardError = .file(logsURL.appendingPathComponent("clipper-core.log"))
    return configuration
}())

struct ReviewItem: Decodable, Sendable { /* los campos que usa la vista */ }

/// nil: el motor todavía no lo resuelve (p. ej. un salto manual por preset); la app avisa o usa su respaldo.
func reviewItem(project: URL, item: String) async throws(EngineError) -> ReviewItem? {
    let params: EngineObject = ["project": .string(project.path), "item": .string(item)]
    switch try await clipper.call("review_item", params, as: ReviewItem.self) {
    case .value(let view): return view
    case .notPorted(let missing): log("review_item: not_ported \(missing.reason)"); return nil
    }
}
```

- **Errores.** `origin == .engine` es la respuesta del método (`project_not_found`…), igual que la daría Python. `origin == .client` es transporte: `timeout`, `connection_lost`, `engine_unavailable` (esperando el próximo reinicio, con `retryAfterSeconds`), `incompatible_engine`, `engine_missing`, `invalid_response`.
- **Escrituras** (`item_review_toggle`, `item_transcript_edit`…). Llevan `request_id` y `expected_revision` en `params`, como pide Clipper. Si fallan con `dispatched == true`, no se reenvían: la app pregunta `write_status` con ese `request_id` (§6.3) y, al confirmar, pide un `project_summary` nuevo.
- **Leases de reproducción.** Una por reproductor u original, cada una en su proceso:

  ```swift
  switch try await clipper.openLease("project_output_lease", ["project": .string(project.path)],
                                     release: "playback_lease_release",
                                     onEnd: { lost in /* el proceso murió: los candados se soltaron */ }) {
  case .value(let lease):
      let revision = lease.acquired.value["revision"]   // phase == "ready"
      // … reproducir …
      try await lease.release()                         // phase == "released"
  case .notPorted(let missing):
      // mapa inexistente o alterado: la app avisa
  }
  ```

  Si la app sale sin liberar, el EOF del proceso también suelta los candados.

**Pruebas.** `swift test` corre los ejemplos del contrato (sobres, ids, `engine_info`), los 20 casos de motor contra `Nu9veEngineFixture` (un motor de prueba del paquete, sin producto) y el comportamiento del cliente: concurrencia, plazos, caídas y espera, respuestas de más, violaciones del protocolo, cancelación y leases. Contra el motor real de una app, de sólo lectura, con un archivo que describe la sonda:

```bash
cat > /tmp/clipper-probe.json <<'JSON'
{"command": ["/Users/<tú>/code/ai/clipper/core/target/release/clipper-core", "serve"],
 "protocol": "clipper-engine/1",
 "reads": [
  {"method": "capabilities", "expect_field": "contracts"},
  {"method": "project_summary", "params": {"project": "$FIXTURE", "allow_legacy_seed": true}, "expect_field": "project",
   "fixture": {"clipper-project.json": {"name": "Prueba", "slug": "prueba", "root": "$FIXTURE",
     "settings": {"creative_seed": 1}, "created_at": "2026-11-22T00:00:00Z", "updated_at": "2026-11-22T00:00:00Z"}}}]}
JSON
```

```bash
NU9VE_ENGINE_LIVE_PROBE=/tmp/clipper-probe.json swift test --package-path swift --filter ALiveEngine
```

La prueba escribe cada `fixture` en una carpeta temporal, cambia `$FIXTURE` por su ruta y corre los 20 casos y las lecturas. Sin la variable, se salta.
