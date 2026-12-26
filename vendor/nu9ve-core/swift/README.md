# Swift

Paquete de Swift (`Package.swift`, paquete `nu9ve-swift`), para las apps de Mac. Una app lo usa por su copia fijada: declara `swift` en `vendor/nu9ve-core.paths`, sincroniza y apunta su proyecto de Xcode (o su `Package.swift`) a `vendor/nu9ve-core/swift` como paquete local.

| Pieza | Qué hace | De dónde | Estado |
| --- | --- | --- | --- |
| `NuMacShell` | `ShellWindow` y `ShellWindowHost` (ventana propia, esquinas cuadradas, bordes de arrastre, zoom que llena la pantalla), `WindowChromeBridge` (barra junto a los botones de ventana, pantalla completa, el documento con `document` e `isEdited`, y `closingQuitsApp` para la app de una ventana), `TitleBarDragArea` y doble clic según el sistema, `PeriodWindowBar` (barra de época de los tres comunes: franja, × − +, fila, biseles y caja de agarre; desde el 2026-11-26 también en una sola fila, `singleRow`, con `periodClearing()` y `periodPlate()` para lo que la app pone encima; desde el 2026-12-07, el hueco `actions:` a la derecha, para perfil, proyecto o Ajustes, que la barra pone como placa con su margen), `AboutView`, `AppIdentity` con el sello `Nu9veBuildID`/`Nu9veBuildDate`, `HapticPlayer` (callado al reproducir o grabar sólo si la persona lo eligió), `PressureMonitor`, `PlaybackRegistry` (lo que suena en la app, [abajo](#numacshell-lo-que-suena-en-la-app)), `ShellSnapshot` (capturas de ventanas y del menú para QA, [abajo](#numacshell-capturas-para-qa)), `SkinCard` (la tarjeta de skin de Apariencia, [abajo](#numacshell-la-tarjeta-de-skin)), `NeonWindowBar` (la barra de un skin de neón propio de la app, [abajo](#numacshell-la-barra-de-neón)) y `ModifierLayer` (los modificadores sostenidos, [abajo](#numacshell-los-modificadores-sostenidos)) | Fractos (`ios-fractos/Packages/FractosKit`, mudado el 2026-11-16); la barra de época, de SoundBender, Kyū y nüün (2026-11-18); las capturas, de los `QASnapshot` propios de las apps (2026-12-07); la tarjeta de skin, de las cuatro copias de las apps (2026-12-07); el registro de reproducción, de neuf (`NeufPlaybackRegistry`, 2026-12-07); la barra de neón, de Fractos (`ThemedWindowBar`, `.neon`) y Kyū (`SkinWindowBar`, Neón) (2026-12-07) | Aquí. Consumidores: Fractos, Kyū y SoundBender; la barra de época, las capturas, la tarjeta de skin, el registro de reproducción y la barra de neón, ninguno todavía |
| `Nu9veTheme` | Color sRGB, `readable`, 18 roles (con los fondos de aviso `dangerSoft`, `warningSoft`, `infoSoft` y `successSoft`), el tipo `ThemePreset` y las medidas de los skins del catálogo, con `ThemeSkin.commons` (Macintosh, Windows 9x y Terminal) y `ThemeSkinPart`. Prueba los 110 casos de `data/theme-vectors-v1.json`. Desde el 2026-11-22, `ThemeEra` (`original`, `tinted`) para Macintosh y Windows 9x: `ThemeRoles(skin:dark:base:era:)`, con los 44 casos de `data/theme-era-vectors-v1.json`, que escribe `NU9VE_WRITE_THEME_VECTORS=1 swift test`. Los niveles de contraste del tema §3 (Neutro, Tonal, Alto, y «Aumentar contraste» como Alto) con `ThemeContrast` y `ThemeRoles(skin:dark:base:era:contrast:)`; Neutro da los mismos roles de siempre. El registro de Apariencia del tema §4 con `AppearanceRecord` (`AppearanceMode`, `AppearanceTexture`, `AppearanceTypography`): `init(data:reading:)` lee campo por campo y guarda en `unknown` las claves que no conoce, y `data` escribe la versión 1 en JSON canónico con esas claves; `isDark(systemDark:)`, `effectiveContrast(increaseContrast:)` y `roles(systemDark:increaseContrast:)` dan los roles de un skin del catálogo. La app pasa sus valores por omisión y sus skins en `AppearanceRecord.Reading`, y decide dónde guarda los bytes. Prueba los casos de `data/theme-appearance-examples-v1.json`. No trae colores de ninguna app: cada una declara su color por omisión y sus presets | nüün (`ThemeColor.swift`) | Aquí. Consumidores: nüün, Kyū y SoundBender |
| `Nu9vePeriod` | Los dibujos de los skins de época en SwiftUI para macOS e iOS: `Win9xBevel` (con `Win9xBevel.Palette` y `\.win9xBevel` en el entorno), `ClassicPinstripes` y `Scanlines`, las líneas de barrido de Terminal sobre toda la ventana (1 pt cada 3 pt, negro al 22 %, con `spacing`, `thickness` y `color`; quietas, sin animación ni clics, y su geometría en `Scanlines.lines(in:)`), y `ChamferedRectangle`, el rectángulo con las esquinas de arriba a la izquierda y de abajo a la derecha cortadas a 45° de las superficies y controles de neón (`InsettableShape`, con `cut`; el corte no pasa de la mitad del lado menor, y sus seis vértices en `ChamferedRectangle.points(in:cut:)`). Y los controles por skin: `Nu9veButtonStyle`, `Nu9veTextFieldStyle`, el aviso `Nu9veBanner`, la cabecera `Nu9veSectionHeader`, la ⓘ `Nu9veInfoButton`, el estado vacío `Nu9veEmptyState`, el medidor `Nu9veLevelMeter` y la tecla `Nu9veKeycap`, con sus colores en `SkinControlColors` ([abajo](#nu9veperiod-botones-y-campos-por-skin)). `NuMacShell` lo reexporta, así que quien importa `NuMacShell` no cambia nada | `NuMacShell` (los skins de época); `Scanlines`, de las copias iguales de tres apps (2026-12-07); `ChamferedRectangle`, de las copias iguales de Fractos (`FractosDesign/ThemeChrome.swift`) y Kyū (`Theme.swift`) (2026-12-07); los botones y campos, de `CreatorButtonStyle` y `CreatorTextFieldStyle` de nüün (`Appearance.swift`) y su copia en Kyū (`KyuButtonStyle`, `KyuTextFieldStyle`) (2026-12-07); `Nu9veBanner`, de `ErrorBanner` de nüün (`Presentation.swift`), y la cabecera y el estado vacío, de `SectionTitle` de nüün y sus `ContentUnavailableView` (2026-12-08) | Aquí. `Scanlines`, `ChamferedRectangle` y los botones y campos: ninguno todavía; las apps borran su copia al volver a fijar |
| `Nu9veFormat` | Lo que comparten los controles, sin interfaz ([`nu9ve-controls-v1`](../contracts/nu9ve-controls-v1.md) §3 y §4): `ParamSpec` (límites, paso, valor por omisión, `origin`, escala lineal o logarítmica, unidad, cifras), con `position`, `value(at:)`, `snapped`, `stepped` (fino, normal y grande) e `isDefault`; `NumberText` (la cifra con U+2212, su separador y su unidad, y los bytes en unidades decimales); `Timecode` (`m:ss.cc` y `h:mm:ss:ff`); `Instant` (ISO 8601 leído a mano, hora de pared por zona, `label`, el texto con el formateador del sistema, igual para un texto ISO que para un `Date` ya leído, por el mismo camino) e `InstantRange` (inicio incluido, fin excluido). Prueba y escribe [`data/ui-format-vectors-v1.json`](../data/ui-format-vectors-v1.json) con `NU9VE_WRITE_UI_VECTORS=1 swift test`. Sólo Foundation; compila también para iOS (comprobado con el SDK de iOS 26.5, sin declararlo todavía en `Package.swift`) | Nació genérica (C1 de controles comunes), con las reglas de la escala de SoundBender (`ParameterScale`), el código de tiempo de neuf (`NeufTimecode`, que usa `-` y aquí es U+2212) y las fechas de nüün (`Timestamps`, que descarta la fracción y aquí se conserva) | Aquí. Consumidores: ninguno todavía; los primeros, los controles de C5 y la app que adopte un control |
| `Nu9veJSON` | [`nu9ve-json-v1`](../contracts/nu9ve-json-v1.md) en Swift, los mismos bytes que el crate [`nu9ve-json`](../rust/nu9ve-json) y que Python: `JSONValue` (con `JSONNumber`, que guarda el texto canónico, y `JSONObject`, con claves únicas por sus bytes UTF-8 y no por equivalencia canónica de `String`), `JSONValue(parsing:)` estricto (rechaza `NaN`, `Infinity`, `1e400`, surrogates sueltos, BOM, texto sobrante y más de 128 niveles), `canonicalData`, `canonicalText`, `digest`, `pythonFloatRepr`, `sha256Hex`, `uuid5(namespace:name:)`, `UUID.namespaceURL`, `contentID`, `uid()`, `CodedError`, `require`, `okEnvelope` y `errorEnvelope`. En los límites de la §8 coincide con Python: enteros exactos de cualquier tamaño (hasta los 4300 dígitos de CPython), `-0` como `0` y empates al par. Sólo Foundation (SHA-256 y SHA-1 propios, comparados con CryptoKit en las pruebas); macOS e iOS | Port del crate `nu9ve-json`, 2026-12-07 | Aquí. Pasa los 48 `accepted`, los 6 `rejected`, los 5 `limits`, los ids de `data/json-vectors-v1.json` y los `repr` de `data/py-vectors-v1.json`; compila para el simulador de iOS |
| `Nu9veEngine` | Cliente de [`nu9ve-engine-v1`](../contracts/nu9ve-engine-v1.md) por líneas: lanza el motor, handshake con `contract` y `protocol`, peticiones concurrentes emparejadas por `id`, plazos, lectura acotada, reinicio con espera creciente, `not_ported` como resultado y leases de sesión ([§6.4](../contracts/nu9ve-engine-v1.md#64-leases-de-sesión)). Su lector de JSON guarda los números como texto. Trae también el servidor, `EngineServer`: líneas y marcos por stdin/stdout y un marco por conexión en un socket Unix ([abajo](#el-servidor-engineserver)). Sólo Foundation y Synchronization | nüün (`LineServer` de `Protocol.swift`), 2026-11-22 | Aquí. Consumidores: ninguno todavía; Neuf, el primero previsto ([abajo](#nu9veengine-cliente-de-nu9ve-engine-v1)) |
| `Nu9veVision` | Apple Vision sobre una imagen (`CGImage` o `CVPixelBuffer`), con lo que pida la app: caras con confianza y giro, cuerpos (medio o completo), poses, cabezas estimadas desde la pose (de perfil, de espaldas) o desde el cuerpo (lejos), y la máscara de personas recortada a donde hay alguien, o saltada si no hay nadie. Todas las cajas van normalizadas con el origen arriba a la izquierda. La geometría (`VisionGeometry`) es pura y se prueba sin Vision | video `native/fractos-vision` (cabezas, recorte de la máscara, calidad de la segmentación) y Clipper `ClipperMacOSRender/SubjectDetection.swift` (caras y medio cuerpo con origen arriba a la izquierda), leídos el 2026-11-22. Lo de cada app se queda en ella: las vistas del panorama y su paso a la esfera en video; el muestreo por intervalos y su informe en Clipper | Aquí desde el 2026-11-22. Nadie lo usa todavía: lo adoptan video y Clipper en sus sesiones, cada uno borrando su copia de esa parte |
| `Nu9veScore` | Motor de música sin conexión: sintetizadores, baterías, percusión del mundo, efectos de cine, buses (reverb FDN, delays), carga de muestras y mastering, con stems y su informe. `ScoreManifest.load(path:schemas:defaultRevision:)`: cada app dice qué `schema` acepta y cómo suenan sus manifiestos que no traen `engine_revision`. `ScoreRevision.v1` suena como el primer motor (bombo, reverb sin corte de graves, drive sin compensación, granos de resonadores, impacto) y `.v2` como el segundo; lo que sólo tenía uno está en las dos revisiones y apagado si el manifiesto no lo pide. Desde el 2026-11-23, también apagado salvo que se pida: pads con capa, deriva y wavetable (`wave: "wt"`, carril `morph`), leads al unísono, bajos de dos bandas (`top`), la caja `jingle`, la cadena por stem (`stem_fx`) y los retornos que bajan con el bombo (`space_duck`). Desde el 2026-12-07, igual de apagado: el modelo acústico de metales, `model: "horn"` en un `brass` (de uno a cuatro intérpretes con labios, aliento, dos resonancias de cuerpo, crecida y vibrato tardío; sin él, `brass` suena como antes) | Clipper `ClipperMacOSRender/Sources/ClipperScore` (`54bc81f`, con los niveles por rol) y su copia en video `native/fractos-score` (desde Clipper `6fa115b`, 2026-10-11), que sumó voces, efectos, ecualizador de inserto, LFO, tensión, cinta y clips. Leídos el 2026-11-22 | Aquí desde el 2026-11-22. **Suena igual que los dos:** en Release, `v1` da las mismas muestras que el binario de Clipper y `v2` que el de video, también con los parámetros nuevos (video `e5a4e50`) y con el modelo `horn` y los manifiestos que el escritor del motor de origen manda en sus revisiones 3 y 4 (`3b03213`, 2026-11-28: capas, cadenas por stem y carriles de sección; metales `horn`, la paleta de leads, notas de adorno y carriles de interpretación). Esas dos revisiones están en el escritor, no en el motor: suenan con `.v2`, y por eso no hay `ScoreRevision.v3` ni `.v4` (`scripts/check-score.sh`, dentro de `check-swift.sh`). Nadie lo usa todavía: Clipper pasa `["clipper-score-v1"]` y `.v1`; video, `["fractos-score-v1", "clipper-score-v1"]` y `.v2`; los dos, `reportSchema: "clipper-score-render-v1"`, como hoy |
| `Nu9veAction` | El registro de [`nu9ve-action-v1`](../contracts/nu9ve-action-v1.md) y lo que la vista muestra de sus lecturas: `ActionRecord.read(_:progressID:)` valida con los mismos motivos y en el mismo orden que la referencia de Python; `ActionWatch` aplica la §4 (fracción que no baja, ETA tras 5 s y 2 % y suavizada, «ETA pendiente» a los 15 s, «sin señal» a los 60 s, «ya no está») y da un `ActionSnapshot`; `ActionMonitor` (`@Observable`) sondea cada 0,75 s o cada 5 s según el tamaño, con un `fetch` que pone la app (por ejemplo `EngineReply.bytes` de `Nu9veEngine`); `ActionRun`, el total de una ejecución de varios pasos (§4.1). Prueba `data/action-examples-v1.json`. Sólo Foundation y Observation | Nació con el contrato, 2026-11-26 | Aquí. Consumidores: ninguno todavía |
| `Nu9veActionProgress` | La vista común de una acción larga ([interacción §7](../contracts/nu9ve-interaction-v1.md#acciones-largas)), en los cinco skins: `ActionProgressScreen` (pantalla, con el cierre al terminar y los botones que pone la app), `ActionProgressCompact` (panel con una fila por acción), `ActionProgressIndicator` (chip de la barra de título), `ActionDockBadge` (porcentaje en el Dock), `ActionClosingView` (éxito, aviso, error, cancelado), `ActionProgressBar` y `ActionTravel` (la travesía por skin a 12 cuadros, quieta con «Reducir movimiento»). Los colores llegan con `.environment(\.actionProgressStyle, ActionProgressStyle(skin:roles:))`. Los textos son claves en español que la app traduce en su catálogo | nüün `ActionProgress.swift` (`d96c6fd`), mudado el 2026-11-26 sin su paleta ni su lector de JSON | Aquí. Consumidores: ninguno todavía; nüün, app de origen, cambia su copia por ésta al adoptar el contrato |
| Motor de sonido de interfaz | | Fractos (`FractosSoundV2`) | Según el contrato de sonido |
| `Nu9veSurface` | El lado de la app de [`nu9ve-surface-v1`](../contracts/nu9ve-surface-v1.md): `SurfaceClient` habla con el agente por `runtime/surface` (comprueba el socket con `lstat`), manda `hello`, sólo los estados que cambiaron, `catalog`, `focus` y `bye`, y entrega `action`, `page` y `devices` (con `modeOK`, §4.2). Desde el 2026-11-29, `effect`, `stopEffect` y `stopAllEffects` ([§4.1](../contracts/nu9ve-surface-v1.md#41-efectos)): guarda los efectos vivos, los manda sólo a un agente que trae `effects` en su `welcome` (`effectKinds`, `fps`) y los vuelve a mandar en cada conexión nueva, salvo los `once`; `onEffectDone` y `onEffectUnknown`. Desde el 2026-11-30, `leave(after:then:)` (y su versión `async`): todas las acciones del catálogo a `off`, los efectos fuera, unos 350 ms y `bye`; la app lo llama en `applicationShouldTerminate` con `.terminateLater` ([prácticas](../docs/practices.md#7-apps-con-controlador)). Su `mode` dice quién tiene el aparato: `.agent`, `.waiting` (los 2 s de la §7) o `.direct`, y en `.direct` espera al agente vigilando la carpeta, sin temporizador. `SurfaceMaps` lee los mapas de todas las apps (`controllers/<perfil>/<app>.json` y `suite.json`) y dice sus conflictos: zonas que dos apps reclaman, el control de página con una acción, controles repetidos y mapas que no se leen. Desde el 2026-12-14, `setHidden` ([§7.1](../contracts/nu9ve-surface-v1.md#71-la-vida-del-aparato)): la app que cierra su última ventana suelta la página, y lo repite en `hello` si arranca oculta; `focus()` lo termina. `SuitePageLink` dice si la página de la suite le manda acciones a la app (§8), para conectarse aunque no tenga mapa | El core (C3), el 2026-11-27 | Stalker (C3d) y la segunda app (C4) |
| `Nu9veSurfaceTesting` | Sólo para los targets de pruebas de las apps con controlador: `FakeAgent`, un agente falso en `<carpeta>/runtime/surface` que guarda los marcos que recibe (`received`, `types`, `clear`) y manda los que pide la prueba (`send`). `stop()` despierta el `accept()` con una conexión propia, así el proceso de pruebas termina (`finished`); con un `.timeLimit` en la suite, una prueba colgada no deja vivo el proceso. Nunca abre CoreMIDI ([prácticas §7](../docs/practices.md#7-apps-con-controlador)) | El core, el 2026-11-30, desde la copia de nüün (con su arreglo `6ab9abf`) | nüün (al volver a fijar el core), Stalker y SoundBender |
| `Nu9veLights` | El lado de la app de [`nu9ve-lights-v1`](../contracts/nu9ve-lights-v1.md) (§8): `LightsClient` encuentra el motor `suite` del agente por el registro (`engines/suite.json`, con la vida de §4 en cada llamada) y sólo si anuncia `lights_v1`; un marco por conexión en una cola de fondo, con el socket comprobado (`lstat` y `getpeereid`). `inventory`, `looks(app:profileID:)` (la vista ordenada; cada `LightsLook` con su `scene` o sus `states`), `setLook`, `recall(scene:)`, `set`, `release(hold:)`, `pair(bridge:)`, `library` y `writeLibrary`; los grupos de la suite con `setGroup`, `deleteGroup` y `orderGroups` (§5.1, agente 0.6.6) y `recordingHold`, la retención del disparador de grabación (§6.1); y `watch()`: un `AsyncStream` con el inventario y los eventos por `lights_events`, que espera en el agente, sin temporizador mientras nada cambia; cada evento `state` trae su `preview` desde el agente 0.6.4 (`previewSent` dice si vino). Sin agente, `isAvailable` es falso y la app no muestra Luces. La prueba `againstTheRealAgent` corre contra un agente en QA con `NU9VE_LIGHTS_LIVE_ENGINES` | El core (L1), el 2026-11-29 | Stalker (L1-Stalker) |
| `Nu9veLightsTesting` | Sólo para los targets de pruebas de las apps que muestran luces: `FakeLightsAgent`, un agente falso con el socket del motor `suite` y su registro en `<carpeta>/engines/suite.json`, que contesta un marco por conexión con lo que diga `answer` para cada método y guarda las peticiones (`received`, `params(of:)`). Se prueba `LightsClient(engines: agent.engines)`; `capabilities`, `startUS` y `socketMode` dan un agente sin `lights_v1`, uno que ya no vive o un socket que el cliente debe rechazar. `stop()` despierta el `accept()` con una conexión propia y borra la carpeta. Se llama distinto que el `FakeAgent` de `Nu9veSurfaceTesting` para importar los dos. Nunca habla con un puente | El core, el 2026-12-08, desde el agente falso de sus pruebas de `Nu9veLights` (que una app había copiado) | Ninguna todavía; las pruebas de `Nu9veLights` |
| `Nu9veAgentLink` | El enlace de la app con el motor `suite` del agente ([agente §5](../contracts/nu9ve-agent-v1.md)): `AgentLink(engines:)` lee el registro (`engines/suite.json`, con la vida de §4 en cada llamada; `record()` da socket, capacidades y versión), `serves(_:)` dice si anuncia una capacidad, y `call(_:params:capability:timeout:)` manda un marco por conexión en una cola de fondo, con el socket comprobado (`lstat` y `getpeereid`), y devuelve el `data` de la respuesta o `AgentLinkError` con el código del agente o del enlace. Sobre él se hace el cliente de una capacidad (`Nu9veAccount`); `Nu9veLights` todavía lleva su propia copia | core | Probado por `Nu9veAccount` y con el agente real |
| `Nu9veAgentLinkTesting` | Sólo para los targets de pruebas: `FakeSuiteAgent`, el agente falso del motor `suite` (socket y registro en `<carpeta>/engines/suite.json`) que contesta con lo que diga `answer` y guarda las peticiones (`received`, `params(of:)`), con `capabilities` y `version` a elegir | core | Probado |
| `Nu9veAccount` | La cuenta de la suite desde la app ([agente §5.2, `cloud_v1`](../contracts/nu9ve-agent-v1.md#52-la-cuenta-cloud_v1)): `AccountClient` con `isAvailable` (sólo si el agente anuncia `cloud_v1`), `state()` (quién, esta máquina, `revoked` y el login en curso o el último que falló), `login(deviceName:openBrowser:restart:)`, que responde la URL sin esperar a la persona, `waitForLogin(every:)`, que pregunta hasta que vuelve o falla, `cancelLogin()`, `logout()`, `devices()`, `rename(_:thumbprint:)` y `revoke(_:)`. Con el agente 0.12.0 ([§5.3](../contracts/nu9ve-agent-v1.md#53-el-espacio-y-las-fuentes-cloud_v1-012)): `spaceState()`, `createSpace()` y `confirmSpace(token:)`, `recoverSpace(words:)`, `approve(_:words:)` con las seis palabras que mostró la app, `reject(_:)`, `syncState()`, `setSync(enabled:)`, `syncNow()`, `forget(deviceID:app:)` y el aviso `AccountClient.itemsChanged`; `syncState()` trae, con el agente 0.14.0, lo que publicó la última pasada (`published`, `publishError`). Con el agente 0.14.0 ([§5.4](../contracts/nu9ve-agent-v1.md#54-lo-que-publica-esta-máquina-cloud_v1-013)): `publishState()`, `setPublishing(app:enabled:withHistory:)`, `setDocPublishing(_:enabled:)`, `publishDoc(_:json:)` (sale ahora o espera su turno: `waiting`, `dueAt`), `readDocs(_:)` con `documentUntrusted` en bytes, `isDoc(_:)` y `AccountClient.projectsSnapshot`. Encima, `SuiteAccountStore`: lo que muestra una pantalla «Cuenta», observable ([abajo](#nu9veaccount-la-pantalla-cuenta)). La app nunca ve un token ni una llave. `AccountError` trae `needsLogin` e `isTransient`; el mensaje de `cloud_error` es texto de la nube, sólo para mostrarlo. Rechaza una huella que no sea de 43 caracteres base64url antes de llamar | core | Probado con `FakeAccount` y, sólo leyendo, con el agente 0.10.0 real y una cuenta real; los métodos 0.12 y 0.13, sólo con `FakeAccount` (`NU9VE_ACCOUNT_LIVE_ENGINES`) |
| `Nu9veAgentOffer` | Ofrecer el agente al primer uso ([agente §3.2](../contracts/nu9ve-agent-v1.md#32-ofrecerlo-al-primer-uso-versión-menor-del-2026-12-14)) ([abajo](#nu9veagentoffer-ofrecer-el-agente)): `AgentOffer` corre `--auto` con el binario del bundle, decide si toca la hoja, instala con «Activar» y recuerda la respuesta; `agentOfferSheet(_:)` presenta la hoja «Funciones de la suite», `AgentOfferInline` la ofrece donde hace falta y `AgentOfferText` lleva el texto en español e inglés. Sólo macOS | core, 2026-12-21 | Aquí, con un ejecutor falso y capturas en los cinco skins. Su par en WinUI está pendiente |
| `Nu9veAccountTesting` | Sólo para los targets de pruebas de la pantalla «Cuenta» de una app: `FakeAccount`, un agente con `cloud_v1` y una cuenta en memoria. `cloud_login` deja un login esperando y la prueba lo termina (`finishLogin()`) o lo hace fallar (`failLogin`); `revokeThisMachineElsewhere()`, y `fail(_:code:message:)` para que un método falle. Desde 0.12, un espacio listo con un iPhone esperando (`phoneWords`), `setSpace(here:)`, `addPending`, `addFeed` y `syncNowCalls`. Desde 0.13, lo que publica: `publishing`, `publishedDocs(_:)`, `holdDocTurns(_:)` y `addForeignDoc` | core | Probado |
| `Nu9veSound` | Los sonidos de interfaz de [`nu9ve-sound-v1`](../contracts/nu9ve-sound-v1.md), macOS (e iOS sin probar). El motor v2 de la web sintetizado aquí, sin archivos de audio: `SoundEngine.render` (26 gestos de `SoundGesture`, 10 temas de `SoundTheme`, `SoundHint` con dirección, paneo y duración, variantes sin fin) con la tabla de niveles nativa, `SoundMetrics` y `SoundPlayer` (mezclador de 24 voces sobre `AVAudioEngine`, toma siguiente ya renderizada, redisparo, voces por gesto, fatiga, limitador, duerme a los 20 s; `Expression.level` lleva el volumen). Encima, lo que comparten las apps: `SoundCue` (las señales del §2 con su gesto, canal y nivel), `SoundTheme.forSkin`, `SoundSettings` (encendido, volumen general, mezcla por `SoundCategory` —`interface`, `alerts`, `notifications` y las que la app sume—, háptica y `SoundRecordingPolicy` mientras se graba: `keepPlaying`, `quietInterface` o `quietAll`, por omisión), `SoundContext`, `SoundDecision` y `InterfaceSounds`, que decide y toca, con el aviso del primer sonido. Prueba `data/sound-examples-v1.json` y una muestra de `data/sound/web-reference-v3.json`, sin abrir el audio ([abajo](#nu9vesound-sonidos-de-interfaz)) | El motor, de `FractosSoundV2` de Fractos (`ios-fractos` `b704bf9`, receta 3), con otros nombres; las reglas, nuevas (2026-12-08) | Aquí. Consumidores: ninguno todavía; nüün y Fractos adoptan en su sesión |
| `Nu9veSoundUI` | La unión de una app de Mac con `Nu9veSound` ([sonido §6 y §7](../contracts/nu9ve-sound-v1.md#6-cuándo-calla)): `AppSounds` (arranque, momento, señal de grabación, `PlaybackRegistry`, silenciar, primer aviso y `shift` al cambiar de skin), `SoundSource` (dónde guarda la app sus ajustes y qué skin muestra), `AppearanceRecord.sound` y `voice(systemDark:)`, y las vistas `SoundNoticeLine`, `SoundSettingsRows` y `SoundRecordingPicker`. Depende de `Nu9veSound`, `Nu9veRecording`, `Nu9veTheme`, `Nu9veJSON`, `Nu9vePeriod` y `NuMacShell`; por eso va aparte. Sólo macOS ([abajo](#nu9vesoundui-los-sonidos-unidos-a-la-app)) | Copias iguales en varias apps (2026-12-21) | Aquí. Probado sin abrir el audio |
| `Nu9veRecording` | La [señal de grabación](../contracts/nu9ve-recording-v1.md): el lector (`RecordingSignal`: `problem`, `status`, `derive`, `isNewer`, `sessionTime`, la carpeta de la §1), el productor (`RecordingSignalPublisher`, sólo en cada cambio de estado, con la notificación después del archivo) y un consumidor (`RecordingSignalWatcher`: lee al arrancar y con cada aviso, y comprueba la vida cada 5 s sólo mientras alguien graba). Los mismos casos que el crate `nu9ve-recording` | Stalker (`RecordingSignal.swift`), el 2026-11-27 | Stalker al volver a fijar; nove, nüün y Fractos para callar y retener avisos |
| `Nu9veItems` | Los [elementos](../contracts/nu9ve-items-v1.md) de la suite (nota, enlace, sonido, idea): `Items.problem(of:)` con los códigos de la §2.5, `nextProblem` (§3), `readFolder`, `readApp` y `readRoot` (§4, sin seguir enlaces y con tope por archivo), `resolve` con las anotaciones aplicadas (§5) y la carpeta de la §1. Desde 1.1, `readRoot` junta cada app con sus réplicas de `_remote/` por `(app, id)` (§5.1), sin cambiar lo que devuelve; `readSources` da cada carpeta aparte con su `replica.json`, `join` es la regla y `Items.changedNotice` el aviso del agente. Las réplicas las escribe sólo el `ReplicaWriter` de Rust. `ItemsWriter` escribe la carpeta de una app: `create`, `update` y `delete` toman el mismo `flock` de `writer.lock` que el crate, releen, validan, agregan la línea al mes, reescriben el índice y purgan al borrar. Las mismas reglas que `nu9ve-items` en Rust, probadas con `data/items-examples-v1.json` |
| `Nu9veSealed` | El [objeto sellado](../contracts/nu9ve-sealed-v1.md) con CryptoKit, macOS e iOS: `Nu9veSealed.seal(_:key:keyring:epoch:chunk:salt:)` (sal nueva por omisión), `open(_:keys:)` con el primer problema de la §5 (`Problem.code`), `header(of:)`, `objectKey` y `objectID`. En memoria: para objetos pequeños. Pasa `data/sealed-examples-v1.json` byte por byte, también al volver a sellar | core, par del crate `nu9ve-sealed` | Probado con los ejemplos, macOS e iOS |
| `Nu9veWords` | Las [palabras](../contracts/nu9ve-words-v1.md), macOS e iOS: `Nu9veWords.words(for:)` (una llave en 12 a 24 palabras), `key(from:)` con lo que escribió una persona (sin acentos, mayúsculas, cuatro letras, comas) y su `Problem`, y `fingerprint(of:)`, las seis palabras de una huella. La lista va dentro (`List.swift`, escrita por `scripts/words-examples.py`, que comprueba que sea la del contrato). Pasa `data/words-examples-v1.json` | core, par del crate `nu9ve-words` | Probado con los ejemplos, macOS e iOS |
| `Nu9veDrawList` | La [lista de dibujo](../contracts/nu9ve-draw-list-v1.md), macOS e iOS: `DrawList(_:)` y `DrawList(copying:)` la comprueban entera y dicen su `Problem`; `draw(in:)` e `image(width:height:)` la pintan con CoreGraphics, y `DrawListMetalPlayer` con la GPU | Nacida en el core | Los dos pintan los 12 ejemplos de `data/draw-list-examples-v1.json` dentro de la tolerancia ([cómo se usa](#nu9vedrawlist)) |
| `Nu9veProjects` | La [foto de los proyectos](../contracts/nu9ve-projects-v1.md) de una máquina, macOS e iOS: `Nu9veProjects.remoteKey(_:)` (la clave y el servicio de un remoto), `problem(_:)` y `validate(_:)` (el primer problema y dónde) y `parse(_:)` a `Snapshot`, `CodeRepo` y `MediaProject`. No lee git ni publica. Pasa `data/projects-examples-v1.json` | core, par del crate `nu9ve-projects` | Probado con los ejemplos en macOS; compila para el simulador de iOS |
| `Nu9veSettings` | Los [ajustes en cascada](../contracts/nu9ve-settings-v1.md): `Settings.splitKey`, el catálogo, `readLayer` y `readLayers` (las capas de una app y un perfil, con los problemas de cada una), `resolve` (valor, capa de origen y clave que ganó, con calificadores) y `keys(under:in:)`; `Settings.write` cambia entradas de una capa con el mismo `flock` de `settings.lock` que el crate y conserva lo que no toca. Las mismas reglas que `nu9ve-settings` en Rust, probadas con `data/settings-examples-v1.json` |
| `Nu9veTranscript` | La [transcripción](../contracts/nu9ve-transcript-v1.md): `Transcript.problem(of:)` con los códigos de §2.4, `normalize` (la forma normal de §3, con números comparados por valor en `sameValue`), `clean`, `captionProblem` y `CaptionsView`, lo que muestra un visor de `captions.ndjson` (§4). Probado con `data/transcript-examples-v1.json` |
| `Nu9veSpeech` | Voz a texto en vivo. `SpeechEngine` es el protocolo de un motor (`prepare(language:)` instala lo que haga falta y da la etiqueta BCP 47; `transcribe` da eventos `partial` y `final` con palabras y tiempos, desde un archivo o desde buffers en vivo). `AppleSpeechEngine` es el primero: `SpeechAnalyzer` con `SpeechTranscriber` en el proceso de la app, macOS 26 (en macOS 15, `isAvailable` es falso). `SpeechSession` convierte los eventos en líneas de `captions.ndjson` y, al final, en una transcripción en forma normal; `CaptionsWriter` las agrega al archivo; `SpeechLanguage.candidates` traduce el ajuste `speech.language` (`es`, `auto`) a las etiquetas que se prueban. La prueba con voz real (`say` en español, por archivo y por buffers) corre con `NU9VE_SPEECH_LIVE=1` |
| `Nu9veProfiles` | [`nu9ve-profile-v1`](../contracts/nu9ve-profile-v1.md) nativo, la opción B de perfiles §7: `file(platform:environment:)` y `defaultFile()`, `read(at:)` (toda la §3, tope de 64 KiB, permisos), `apply` con los cinco cambios de la §5 y sus constructores, `forApp` (§6) y `change(at:_:)`, que toma el mismo `flock` de `profiles.json.lock` que el crate y la referencia de Python (5 s, `busy`), valida el resultado y lo publica con temporal `0600`, `fsync` y `rename`. Conserva los campos que no conoce. Usa el lector JSON de `Nu9veEngine` | Port del crate `nu9ve-profiles`, 2026-11-28 | **Escribe:** pasa los ejemplos del crate y la prueba de escritura simultánea con su `writer` (`check-swift.sh` lo compila y lo corre). Lo esperan neuf (cambia su `SuiteProfiles`) y SoundBender |
| `Nu9veProfilesUI` | El selector de perfil en SwiftUI sobre `Nu9veProfiles` ([abajo](#nu9veprofilesui-el-selector-de-perfil)): `ProfileMenuState` (lo que se muestra, sin vistas: los perfiles de la app en el orden de la §6, cuál está abierto, los otros de la máquina, el problema y lo que impide cambiar), `ProfileMenu` (el `Menu` de la barra de título), `ProfileMenuItems` (los mismos ítems para el menú propio de la app) y `ProfileMenuLabel`. La app hace todo lo que cambia algo; el core sólo llama sus cierres. Sólo macOS, como `Nu9veProfiles` | Lo común de las copias de tres apps (sus menús de perfil en la barra de título), 2026-12-07 | Aquí. Consumidores: ninguno todavía |
| `Nu9veRegistry` | Las carpetas de la suite para QA con `SuiteFolder` ([abajo](#nu9veregistry-las-carpetas-de-la-suite-en-qa)). Las apps instaladas que no corren ([registro §10](../contracts/nu9ve-registry-v1.md#10-apps-instaladas-versión-menor-del-2026-11-28)): `InstalledApps.publish` (la app escribe su anotación al arrancar desde `/Applications` o `~/Applications`, con su Team ID leído de su propia firma y, desde el 2026-12-14, su `color` propio, uno de los nueve), `InstalledApps.find(app:profile:)` (comprueba la ruta, los permisos y la firma, y da un `InstalledLaunch` con la línea de comando fija, `serve [--profile <id>]`, y su `EngineConfiguration` para `Nu9veEngine`) y los motivos `not_installed` y `engine_rejected`. Los mismos ejemplos y pruebas que `nu9ve_ipc::installed`. Desde el 2026-12-15, el motor vivo ([registro §2–§5](../contracts/nu9ve-registry-v1.md#5-escribir-reemplazar-borrar), [abajo](#nu9veregistry-el-registro-del-motor-vivo)): `EngineRegistration` escribe `engines/<app>.json` y `EngineHost` sirve un `EngineServer` por su socket y lo registra. Todavía no lee el registro de motores vivos. Foundation, Darwin y Security | Nació con la versión menor, 2026-11-28 | Lo esperan Kyū y Stalker (clientes) y nüün (la publica) |
| `Nu9veMIDI` | Controladores MIDI: el puerto línea a línea de [`nu9ve-midi`](../rust/nu9ve-midi/README.md) (mensajes, 14 bits, `normalize`, `MIDIGate`, perfiles, `MIDIDetect`, `MIDIExplorer`, `replay`), más el perfil v2 con luces (`MIDIFeedback`, `MIDILightBoard`), el mapa (`MIDIMapFile`), la lectura en vivo (`MIDIReader`) y CoreMIDI (`MIDIConnection`) ([`nu9ve-controller-map-v1`](../contracts/nu9ve-controller-map-v1.md)) `MIDIColor.nearest(_:)` (desde el 2026-11-30) da el color con nombre más cercano a un RGB, por tono, para mandar `color` junto a `rgb`. | Stalker, M0 (`524b511`), el 2026-11-27 | Lo usa Stalker; curado lo necesita para sus luces |
| `Nu9veBench` | [`nu9ve-bench-v1`](../contracts/nu9ve-bench-v1.md) en Swift, para macOS e iOS: el validador con los mismos motivos que `run_problem` (`Bench.runProblem`, `Bench.lineProblem`), los tipos de la corrida (`BenchRun`, `BenchSubject`, `BenchMachine`, `BenchInput`, `BenchDistribution`, `BenchPeakMemory`, `BenchResources`, `BenchQuality`), el registro (`Bench.append` con `flock`, `Bench.read`), la medición en proceso (`Bench.measure`, `Bench.measureSoak`), la máquina y el muestreo del proceso. Foundation, Darwin, Synchronization y CryptoKit; su propio lector de JSON, porque `Nu9veEngine` no compila para iOS | Port de `scripts/nu9ve_bench.py` y `rust/nu9ve-bench`, 2026-12-03, encargo B0 de Fractos | Aquí. Pasa `data/bench-examples-v1.json` en macOS y en el simulador de iOS. Lo espera Fractos (B2, `bench/fractos-mac.ndjson`) |
| `Nu9veCommands` | El [catálogo de comandos](../contracts/nu9ve-commands-v1.md) como datos, para macOS e iOS: `Command` (los campos de la §1, los opcionales como `nil` si faltan y los que el contrato no nombra en `extra`, que vuelven a salir), `CommandKind` y `CommandLevel`, `CommandCatalog` (`encoded()` con claves ordenadas, `revision(of:)`, `init(validating:)`), el validador `CommandCatalog.problem(_:)` con los mismos códigos y el mismo orden que `catalog_problem`, las caras de la §4 (`mcpTools`, `surfaceCatalog`, `flowNodes`) y el lado del que lee ([abajo](#nu9vecommands-el-lado-del-que-lee)): `KeyShortcut` (las teclas de `keys` como tecla y modificadores, de ida y vuelta, con SwiftUI y AppKit), `CommandSearch` (buscar en una paleta o en el panel de atajos) y `MenuLayout` (la barra de menús como ids del catálogo, con su prueba). Foundation y CryptoKit; SwiftUI y AppKit sólo para las conversiones | Port de `scripts/commands-examples.py`, 2026-12-07; el lado del que lee, de los `Shortcut`, `MenuLayout` y `matching` de jiu y del `KeyCatalog` de Kyū (2026-12-07) | Aquí. Pasa `data/commands-examples-v1.json` y compila para el simulador de iOS. Consumidores: ninguno todavía |
| `Nu9veNotify` | [Avisos del sistema](../contracts/nu9ve-notifications-v1.md) con límites, las mismas reglas que el crate [`nu9ve-notify`](../rust/nu9ve-notify): `NotificationQueue` (la puerta de `NotificationGate`, 30 copias por hora que retiene y cuenta, el reemplazo de la que espera con el mismo identificador, reintentos, caducidad de 12 h e historial), `NotificationPlan` acotado, `NotificationText.clean` y `.activation`, el actor `Notifier`, que envía solo cuando toca con permiso y plazo de 15 s, y `UserNotificationAdapter`, el adaptador de `UNUserNotificationCenter` con el clic. Foundation, Synchronization y UserNotifications ([abajo](#nu9venotify-avisos-del-sistema-con-límites)) | Port de la cola de curado (`notify.rs`, `notify_macos.rs`), 2026-12-07, para nüün y Stalker, que publican sin límites | Aquí. Pasa `data/notify-vectors-v1.json`, igual que el crate. Consumidores: ninguno todavía; nüün y Stalker borran su publicación propia al adoptarlo |
| `Nu9veWorkspace`, `Nu9veWorkspaceUI` | [Paneles configurables](../contracts/nu9ve-workspace-v1.md) ([abajo](#nu9veworkspace-paneles-configurables)): el árbol del mosaico con operaciones puras (`MosaicNode`, `MosaicEdge`), el protocolo `MosaicLayout` para la disposición de cualquier app, el registro `PanelLayout` en JSON canónico con campos desconocidos, el foco por dirección, los mínimos por tipo, los paneles ocultos y el plegado, los comandos `workspace.*` y la persistencia tras `WorkspacePersistence` (`DefaultsWorkspaces` para `UserDefaults`); y en SwiftUI, `MosaicTreeView`, `MosaicWorkspaceView` con `PanelRegistry`, `WorkspaceModel`, `SidePane` y `MosaicStyle`. Sólo macOS para las vistas | Mudado del mosaico de Datos de nove (`Workspace/Mosaic.swift`, `MosaicView.swift`, `SidePane`), 2026-12-08 | Aquí. Consumidores: nove (la capa sin vistas, `MosaicTreeView` y `SidePane`) |

## macOS mínimo: 15

`Package.swift` pide macOS 15. Es lo más bajo que permiten las APIs del shell, comprobado compilando con un mínimo menor: con macOS 13 o 14 sólo fallan `NSCursor.frameResize(position:directions:)` y `NSCursor.FrameResizePosition`, los cursores de borde y esquina de `ShellWindowResizeOverlay`, que llegaron en macOS 15. Lo demás pide macOS 13 a lo sumo (`URL.host()`, `Task.sleep(for:)`, `NSHostingView.sizingOptions`).

- **Fractos** pide macOS 26 y lo usa sin cambios.
- **nüün, Kyū y SoundBender** subieron su mínimo de macOS 14 a 15 al adoptar `Nu9veTheme`.

## Reglas

- **La identidad es de cada app** ([tema §5 y §7](../contracts/nu9ve-theme-v1.md#juego-de-skins-por-app)). `Nu9veTheme` da lo común: roles, contraste, los tres comunes y los skins del catálogo con sus medidas. El **original** y el **contraste** de cada app, su color por omisión y sus presets los declara la app. Si su original no está en el catálogo, la app le da sus `ThemeSurfaces` y usa `ThemeRoles(dark:base:surfaces:)`, que aplica las mismas reglas de contraste. Así una app que adopta el paquete se sigue viendo igual por omisión, y suma los comunes.
- **No conoce ninguna app.** `scripts/check-boundary.sh` lo comprueba: el código de `swift/` sólo importa frameworks de Apple y sus propios targets, y ningún archivo de código nombra una app de la suite. Lo que es de una app llega como parámetro: `ShellWindowHost(frameAutosavePrefix:)` recibe el nombre con que la app guarda sus ventanas (Fractos pasa `fractos.window`, el de siempre, para no perder los marcos guardados), `AppIdentity` recibe nombre, lema y enlaces, y `AboutView` el logo y los colores.
- **Plataformas.** `Package.swift` declara macOS 15 e iOS 18 (desde el 2026-12-03, por `Nu9veBench`). Sólo `Nu9veBench` está probado en iOS, y `Nu9veCommands` y `Nu9vePeriod` compilan para el simulador; los demás targets no se han compilado allí, y algunos no compilan (`Nu9veLights` usa `homeDirectoryForCurrentUser`). Una app de iOS enlaza sólo el producto que usa. El código AppKit/SwiftUI de `NuMacShell` va dentro de `#if os(macOS)`. `Nu9veTheme` contiene datos y funciones de color, con Foundation y `Nu9veJSON` (para el registro de Apariencia) como únicas dependencias. `NuMacShell` depende de `Nu9veTheme` para los comunes y sus medidas, y de `Nu9veCommands` para escribir los atajos del menú como el catálogo.
- **`.task` en la raíz de una ventana.** Cambiar la barra de título (`usesSquareCorners`, `WindowChromeBridge`) o entrar en pantalla completa hace que AppKit reconstruya la vista de marco: la raíz aparece otra vez y sus `.task` y `.onAppear` vuelven a correr, cancelando los que corrían. Lo que se hace una vez por arranque va fuera de la vista, con una bandera.
- **Apariencia y ancho de la barra en `WindowChromeBridge`** (2026-11-27, para neuf): `isDark: nil` deja la ventana sin apariencia propia, así hereda `NSApp.appearance` o la del sistema y la sigue cuando cambia; `true` y `false` siguen fijando Dark Aqua o Aqua. `minimumBarWidth` (por omisión 260 pt, como antes) es lo más angosta que la barra de herramientas puede dejar la barra antes de pasarla a su menú de desbordamiento; un cambio actualiza la restricción viva. Las apps que ya pasan un `Bool` no cambian nada.
- **Documento y cerrar = salir en `WindowChromeBridge`** (2026-12-07): `document` es el `representedURL` de la ventana (`nil` sin guardar) e `isEdited` su `isDocumentEdited` (el punto en el botón de cerrar y la confirmación al cerrar o salir). El título va oculto, así que no hay ícono proxy: renombrar, guardar y mostrar en Finder los ofrece la barra de la app. `closingQuitsApp` termina la app al cerrar su ventana, para una app de una ventana y una sesión. La ventana, para lo que la app haga con ella, es `WindowShellState.window`. Por omisión no cambia nada.
- **Gate:** `scripts/check-swift.sh` corre la frontera, `swift test` y un build de Release con los avisos como errores (`NU9VE_STRICT_WARNINGS=1`). No puede ser siempre: Xcode compila los paquetes locales con `-suppress-warnings`, y el compilador rechaza las dos opciones juntas. El CI lo corre en macOS 26 (Swift 6.2).
- **Las apps no corren `swift test` dentro de `vendor/nu9ve-core/swift`:** dejaría `.build/` ahí y `sync-core.sh --check` lo rechaza por archivos fuera del manifiesto. Las pruebas del shell corren aquí; la app prueba que lo usa bien.
- El nombre `NuMacShell` viene de Fractos y se mantiene para no romper los `import`. La regla del prefijo pediría `Nu9veMacShell`; renombrarlo sería un cambio propio, con `-v2` conviviendo.

## `NuMacShell`: capturas para QA

`ShellSnapshot` es lo que varias apps copiaban en su propio `QASnapshot`; lo reemplaza. Sólo macOS.

- **`capture(_:to:compositeOnBackground:)`:** la vista de marco de la ventana (`contentView?.superview`, o el `contentView`) con `cacheDisplay`, a PNG y a la escala de la pantalla. Con `compositeOnBackground`, la pinta antes sobre `backgroundColor`, porque las vistas vibrantes se guardan con transparencia. `bitmap(of:)` da la imagen sin escribirla.
- **`render(_:size:appearance:to:)`:** una vista de SwiftUI o de AppKit en una ventana sin borde fuera de pantalla, con esa apariencia, tras unas vueltas de layout.
- **`reportLine(_:_:)`:** una línea con el `windowNumber`, el marco, la escala y si está visible. **El límite:** Liquid Glass, la vibración (`NSVisualEffectView`) y Metal no se dibujan fuera de pantalla y salen vacíos o planos; para esos, la QA captura la ventana en pantalla con `screencapture -l <windowNumber> -o archivo.png`.
- **`menuText(_:)`:** el menú (normalmente `NSApp.mainMenu`) como texto, un ítem por línea con dos espacios por nivel, su atajo escrito como `KeyShortcut` escribe las teclas del catálogo (`⇧⌘Z`, `⌘↩`, `⌃F5`, `⌘Espacio`; fn no se escribe) y `---` por separador; deja fuera los ocultos. Sirve para revisar atajos sin abrir la app.
- **`runVariants(_:name:apply:settle:shots:to:)`:** por cada variante, `apply`, espera `settle` y captura cada `Shot` como `<variante>-<shot>.png`. Devuelve lo escrito y los shots sin ventana. Las variantes las da la app; `skinVariants(_:)` cruza los `ThemeSkin` con claro y oscuro (`classicMac-light`, `classicMac-dark`…). **El shell no guarda nada y `apply` tampoco debe:** cambia el skin y el modo en memoria, sin escribir las preferencias de la persona.
- **`liveBitmap(of:)` y `recordLive(_:seconds:to:)`:** la ventana como la compone el sistema, con vidrio, vibrancia y Metal, y un clip en `.mp4`. Con ScreenCaptureKit sobre las ventanas del propio proceso: sin permiso de grabación y también detrás de otras ventanas.

## `NuMacShell`: el catálogo de pantallas

`ScreenRun` es el lado de la app de [pantallas v1](../contracts/nu9ve-screens-v1.md). La app dice cómo llegar a cada pantalla y cómo mostrar un tema en memoria; los argumentos, tamaños, esperas, nombres, capturas, clips y el cierre son suyos.

```swift
// Antes de la primera ventana. Sin --qa-screens no hace nada.
ScreenRun.prepare()

// Al terminar de abrir, con los datos de demostración cargados.
ScreenRun.start([
    .init("library", show: { model.page = .library; return mainWindow }),
    .init("player", show: { model.page = .player; return mainWindow }, play: { model.play() }),
    .init("settings", show: { showSettings(); return settingsWindow })
], apply: { look in theme.preview(skin: look.theme, dark: look.dark) })
```

- **`prepare()`** deja la app sin Dock y sin poder activarse, y pone cada ventana detrás de todas antes de que aparezca. Bajarla después parpadearía. Para eso intercambia los métodos con que `NSWindow` se ordena, sólo en un proceso con `--qa-screens`.
- **El modo claro u oscuro** lo pone `ScreenRun` en `NSApp.appearance`, y una política de activación que pida la app durante la corrida no hace nada.
- **Una captura encogida o de un solo color** se repite una vez, llamando otra vez a `show`, y si sigue mal es un error. `allowsBlank` es para la pantalla que de verdad es de un color.
- **`show`** devuelve la ventana que se captura; `nil` o un error es una pantalla fallida. `settle` alarga la espera de una que carga despacio. **`play`** es lo que se ve en el clip.
- La app de muestra es `NuMacShellFixture`. `python3 -I scripts/test-nu9ve-screens.py --app swift/.build/debug/NuMacShellFixture` la recorre de verdad.

## `NuMacShell`: la tarjeta de skin

`SkinCard` es la tarjeta de cada skin en Ajustes → Apariencia ([tema §4](../contracts/nu9ve-theme-v1.md), «cada tarjeta de skin en Ajustes se pinta con su propia paleta»). Sólo macOS, porque su franja es `PeriodBarBackground`.

```swift
LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], alignment: .leading, spacing: 10) {
    ForEach(ThemeSkin.allCases) { skin in
        SkinCard(LocalizedStringKey(nombre(skin)), skin: skin, roles: roles(si: skin), selected: skin == elegido,
                 summary: LocalizedStringKey(resumen(skin))) { elegir(skin) }
    }
}
```

- **Qué dibuja:** una franja de 14 pt (`SkinCardStrip`: la barra de época en los tres comunes, el dintel en Gótico, el lienzo en Cristal), el nombre en la letra del skin (Silom, Tahoma Bold, Menlo Bold, Luminari; la del sistema en Cristal) y tres muestras «Aa»: el acento, el acento suave y el texto apagado, con la forma de control del skin. En Terminal lleva `Scanlines` encima. Todo con los roles que tendría ese skin.
- **El marco es de la ventana:** `accent` de 2,5 pt si está elegida y `line` de 1 pt si no, del `skinSurface` del entorno; sin él, el tinte y el separador del sistema.
- **Es el botón:** `action` al hacer clic; `summary` es la ayuda y la pista de VoiceOver, y la tarjeta dice que está elegida. `title` y `summary` son claves que la app traduce.
- **Qué pone la app:** el nombre y el resumen de cada skin, los roles de la vista previa (su color, su modo y su época), `titleFont` si su original tiene letra propia, y un `accessory` opcional tras las muestras. Un skin propio, fuera del catálogo, da su `SkinCardLook(canvas:…)` (colores, formas, letra y si lleva líneas de barrido) y su franja con `SkinCard(_:look:selected:action:strip:)`.

## `NuMacShell`: lo que suena en la app

`PlaybackRegistry` dice si algo suena o graba en la app y si la persona eligió callar la interfaz encima ([sonido §6](../contracts/nu9ve-sound-v1.md#6-cuándo-calla)). Por omisión no calla: la interfaz y la háptica suenan al reproducir y al grabar. Como sonido y tacto son un solo evento ([sonido §8](../contracts/nu9ve-sound-v1.md#8-háptica)), `HapticPlayer()` pregunta a `PlaybackRegistry.shared.keepsInterfaceQuiet` en cada toque y, si la opción está encendida y algo suena, no toca nada, tampoco los toques que faltan de una frase empezada antes.

```swift
// Un AVPlayer: el registro lo sigue mientras viva y tiene una ficha sólo mientras reproduce.
let player = PlaybackRegistry.shared.tracked(AVPlayer())

// Cualquier otra cosa que suene o grabe: una ficha al empezar, end() al parar.
let token = PlaybackRegistry.shared.begin()
token.end()

// La opción de la persona, «Al reproducir o grabar: Callar», apagada por omisión; la app la pone desde sus ajustes.
PlaybackRegistry.shared.quietWhilePlaying = sounds.settings.quietWhilePlaying
```

- **Fichas:** cada reproductor o grabación abre la suya; la app suena mientras quede una abierta (`isPlaying`, `activeCount`). `end()` suelta una sola vez, y una ficha que se suelta sin `end()` termina sola, así que un reproductor que desaparece nunca deja la app callada.
- **Hilos:** las fichas se abren y cierran desde cualquier hilo y `isPlaying` responde al momento. Es `Observable`: quien lo observa se entera en el hilo principal cuando la app empieza o deja de sonar, no con cada ficha.
- **La opción:** `quietWhilePlaying` es la de `SoundSettings` (apagada por omisión) y `keepsInterfaceQuiet` es `quietWhilePlaying` con algo sonando; las dos son `Observable`. La app guarda la opción en sus ajustes y la copia aquí al leerla o cambiarla.
- **Sin registro:** `HapticPlayer(playback: nil)` nunca calla; `HapticPlayer(playback: otro)` pregunta a otro registro.
- **Lo que no hace:** no sabe si **otra** app graba (para eso, la [señal de grabación](../contracts/nu9ve-recording-v1.md)) ni calla el reproductor de sonidos de interfaz: la app pone `isPlaying` en `SoundContext.playback`, y `SoundDecision` calla sólo con `quietWhilePlaying`.

## `NuMacShell`: la barra de neón

Neón no está en el catálogo (`ThemeSkin`): es un skin propio de la app, Tokio de noche. Estas piezas dibujan su ventana cuadrada igual en todas las que lo tienen. Sólo macOS, como `PeriodWindowBar`.

```swift
let colores = NeonBarColors(roles, glow: segundoNeon)
NeonWindowBar(colors: colores, window: { shell.window }) {
    marcaYNombre
    Spacer(minLength: 0)
    acciones
}
```

- **`NeonBarColors`:** los dos extremos del degradado (`surface` arriba, `canvas` abajo), los dos neones de la regla de abajo (`signal` en las puntas, `glow` en medio y en el brillo) y una `Tile` por control (`fill` y `sign`). `init(_:glow:)` los saca de los roles y del segundo neón de la app, normalmente el complementario del acento: regla de `accentText` y `glow`; cerrar en `accent`, minimizar en `glow` y ampliar en la tinta un 30 % hacia el lienzo, cada signo en negro o blanco, el que se lea mejor (`onColor`).
- **`NeonWindowControls`:** × − + a la izquierda, en losetas de 14 pt con dos esquinas cortadas a 3 pt (`ChamferedRectangle`) y un brillo de `glow`, con los signos siempre visibles ([tema §8](../contracts/nu9ve-theme-v1.md#8-barras-del-sistema-menús-y-controles)). Actúan como `PeriodWindowControls`: `PeriodWindowControl.perform`, Opción + ampliar entra a pantalla completa, con su nombre para VoiceOver y su ayuda; sin `window`, sobre la ventana en que están, y con `zoomEnabled` false el + queda atenuado. `NeonControlTile` es una loseta sin acción, para vistas previas.
- **`NeonWindowBar`:** una fila de `NeonBar.height` (34 pt, o la que pase la app) con × − + y el contenido de la app tras `spacing`, el margen `PeriodEra.inset` en los dos extremos, sobre `NeonBarBackground` y con `TitleBarDragArea` detrás. La marca, el nombre (en mayúsculas, si la app lo quiere), la navegación y las acciones los pone la app.
- **`NeonBarBackground`:** el fondo solo, también para la franja de la tarjeta de skin (`SkinCard(look:…) { NeonBarBackground(colors:) }`).

## `NuMacShell`: los modificadores sostenidos

`ModifierLayer` ([interacción §3](../contracts/nu9ve-interaction-v1.md#3-badges-de-teclas)) dice qué modificadores lleva sostenidos la persona, tras unos 300 ms: `held`, vacío en la capa base. Teclear con ellos abajo es usar un atajo, y la capa no sale; soltarlos o pasar a otra app la quita al momento. Una por app, y sólo la leen los badges y la línea de ayuda. Qué badge se enciende en cada capa depende del catálogo de la app.

```swift
let capa = ModifierLayer()
capa.start()                          // o capa.changed(_:) y capa.typed() desde un monitor propio
capa.onChange = { _ in ayuda.refresh() }   // para lo que no es SwiftUI
```

## `Nu9vePeriod`: botones y campos por skin

[Tema §8](../contracts/nu9ve-theme-v1.md#8-barras-del-sistema-menús-y-controles), «Botones»: un solo principal relleno por vista, los secundarios claros con un `line` tenue, el destructivo en `danger` y los radios del skin. macOS e iOS.

```swift
ContentView()
    .environment(\.skinControls, SkinControlColors(skin: skin, roles: roles))
// …
Button("Exportar") { … }.buttonStyle(Nu9veButtonStyle(prominent: true))
TextField("Buscar", text: $texto).textFieldStyle(Nu9veTextFieldStyle())
```

- **`SkinControlColors`:** el skin (uno de los cinco del catálogo), `canvas`, `surface`, `raised`, `line` con la opacidad del skin para su modo, `ink`, `accent`, `onAccent`, `accentText`, `danger`, `muted`, `warning`, `info`, `success`, los fondos `dangerSoft`, `warningSoft`, `infoSoft` y `successSoft`, `controlRadius` y el bisel de Windows 9x (`Win9xBevel.Palette` de los roles, así sigue «Con tu color»). `init(skin:roles:)` los saca de los roles; un skin propio de la app, fuera del catálogo, usa el inicializador con todos los campos, el skin del catálogo más parecido y su propio radio. Sin ponerlo, `.fallback` (Cristal con un azul neutro).
- **`Nu9veButtonStyle(prominent:)`:** relleno de 11 × 5 pt, o 8 × 3 pt en `.small` y `.mini` (`SkinControlColors.buttonPadding(small:)`); el principal en semibold; desactivado, al 40 %. Cristal: `surface` al 75 % con `line` a la mitad, y el principal relleno de `accent`. Macintosh: `surface` con borde de 1 pt de `ink`, invertido al pulsar, y el principal en `accentText` con el anillo grueso de la época. Windows 9x: la cara con bisel en relieve, hundido y 1 pt más abajo al pulsar, y el principal con marco negro. Terminal: video inverso, el principal y el pulsado encendidos con `accent`. Gótico: `surface` con `line` y un filo interior a 2 pt; el principal relleno de `accent`.
- **`Nu9veBanner(_:message:action:onClose:)`** ([tema §8](../contracts/nu9ve-theme-v1.md#8-barras-del-sistema-menús-y-controles), «Avisos»): `Nu9veBannerRole` (`.danger`, `.warning`, `.info`, `.success`, para una acción que terminó bien, con `checkmark.circle.fill`, y `.loading`, para lo que la vista todavía espera, con el indicador del sistema y el mensaje en `muted`) con su icono (`symbol`, una forma por rol), su nombre para VoiceOver (`spokenName`) y sus colores (`colors(in:)`, el estado y su fondo suave); `Nu9veInlineAction("Reintentar") { … }` es su único botón, y `onClose` pone la ×.

  ```swift
  if let error = model.error {
      Nu9veBanner(.danger, message: error, action: Nu9veInlineAction("Reintentar") { model.retry() },
                  onClose: { model.error = nil })
  }
  ```

- **`Nu9veSectionHeader(_:count:loading:subtitle:info:actions:)`** (y `verbatim:` para un título que viene de los datos; tema §8, «Secciones»): título, cuenta, indicador de carga y acciones a la derecha. El título toma `\.skinHeadingFont` (por omisión `.headline`): la app pone una vez la fuente `heading` de su skin. `subtitle` va debajo, en `muted` y en las líneas que necesite; `info` pone junto al título una ⓘ que abre su texto en un popover (`Nu9veInfoButton`, que también sirve sola, por ejemplo en la fila de un formulario).
- **`Nu9veEmptyState(_:systemImage:action:compact:)`:** icono, una línea y una `Nu9veInlineAction` opcional, o `title:message:` (`verbatimTitle:message:` con datos) para decir qué no hay y cómo llega; centrado, o `compact: true` en una línea para un panel plegado en su cabecera.

  ```swift
  Nu9veSectionHeader("Discos", count: discos.count, loading: cargando) {
      Button("Añadir") { … }.buttonStyle(Nu9veButtonStyle())
  }
  if discos.isEmpty {
      Nu9veEmptyState("Sin discos", systemImage: "externaldrive", action: Nu9veInlineAction("Registrar") { … }, compact: true)
  }
  ```

  ```swift
  Nu9veSectionHeader("Salida", subtitle: "Lo que sale de este proyecto.", info: "El máster se escribe primero; las copias salen de él.")
  Nu9veEmptyState(title: "Sin biblioteca", message: "Abre la carpeta donde viven tus proyectos.", systemImage: "folder")
  ```

- **`Nu9veTextFieldStyle()`:** en Windows 9x sobre `surface` (blanco en la época original) con bisel hundido; en los demás sobre `raised` (`surface` en Cristal) con 1 pt de `line`, en el radio del skin.
- **`Nu9veLevelMeter(_:level:peak:scale:axis:thickness:)`** ([controles §2 y §4](../contracts/nu9ve-controls-v1.md)): el nivel en dBFS, horizontal o vertical, en `accent`, `warning` y `danger` sobre una pista en `line`. Cada skin lo dibuja: barra redonda en Cristal, bloques en caja de 1 pt en Macintosh, bloques hundidos en Windows 9x, celdas en Terminal y barra con filo en Gótico. El último bloque se corta en el nivel, así que ningún skin lo redondea. `level: nil` es un canal apagado. `LevelScale` lleva los extremos y dónde empiezan el aviso y el peligro (por omisión, de −60 a 0, −6 y −1), y `LevelScale.decibels(_:)` pasa un pico lineal a dBFS; con el techo sobre 0 marca el 0. `peak:` es `.none`, `.held` (el más alto de 1,5 s, que lo guarda el medidor) o `.at(dB)` si la app ya lo calcula. Sin animación, y VoiceOver lee el valor. Va en una vista chica que observe sólo los niveles.

  ```swift
  Nu9veLevelMeter("Micrófono", level: pico.map { LevelScale.decibels(Double($0)) }, peak: .held)
  VStack(spacing: 1) {   // estéreo
      Nu9veLevelMeter("Izquierdo", level: l, scale: LevelScale(floor: -48, ceiling: 3))
      Nu9veLevelMeter("Derecho", level: r, scale: LevelScale(floor: -48, ceiling: 3))
  }
  ```

- **`Nu9veKeycap(_:dimmed:size:)`** ([interacción §3](../contracts/nu9ve-interaction-v1.md#3-badges-de-teclas)): las teclas de un comando, `.badge` sobre un control o `.row` en una lista. Caja de 1 bit en Macintosh, bisel en Windows 9x, `[K]` en Terminal, y `raised` con `line` en los demás. `dimmed` atenúa tinta y borde sin cambiar el tamaño ni volver transparente la cara. Cuándo sale y con qué teclas lo decide la app; los modificadores sostenidos los da `ModifierLayer` de `NuMacShell` ([abajo](#numacshell-los-modificadores-sostenidos)).

  ```swift
  boton.overlay(alignment: .topTrailing) {
      Nu9veKeycap("⇧⌘E", dimmed: !activa).offset(x: 6, y: -7).allowsHitTesting(false).accessibilityHidden(true)
  }
  ```

Las dos se ven en cada skin con `NU9VE_CONTROL_SHOTS=<carpeta> swift test --package-path swift --filter LevelMeterTests`.

## `Nu9veAgentOffer`: ofrecer el agente

[Agente §3.2](../contracts/nu9ve-agent-v1.md#32-ofrecerlo-al-primer-uso-versión-menor-del-2026-12-14). La app trae `nu9ve` en su bundle, firmado con su mismo Team ID, y pasa su nombre y lo que habilita en ella. Sólo macOS.

```swift
// Una vez, fuera de las vistas.
let offer = AgentOffer(
    app: "notes", binary: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nu9ve"),
    text: AgentOfferText(appName: "Notas", enables: String(localized: "Ajustes › Cuenta y Otras máquinas.")))
Task { await offer.start() }

// En la raíz de la ventana principal, dentro del entorno del skin.
ContentView()
    .agentOfferSheet(offer, when: !grabando)
    .environment(\.skinControls, SkinControlColors(skin: skin, roles: roles))

// Donde algo necesita el agente: una sección de Ajustes…
AgentOfferInline(offer: offer)
// … o una acción.
guard await offer.requireAgent() else { return }
```

- **`start()`** corre `nu9ve agent install --by <app> --auto` una vez por arranque: pone al día un agente viejo y, si no hay, muestra la hoja si la persona no ha respondido en esta app. Si falla, calla. `updatedVersion` queda puesto tras una actualización: Ajustes lo dice una vez con `text.updated(to:)` y lo pone en `nil`.
- **`phase`:** `offered`, `unavailable` (esta copia no puede instalarlo, con el motivo de §3.1), `installing`, `activated`, `failed` y `present`. `present` es que hay agente, no que corra: eso lo dice `nu9ve agent state` (§5).
- **La respuesta** (`answer`) va en `nu9ve.agentOffer.answer` de las preferencias de la app: `declined` con «Ahora no» o Escape, `accepted` al terminar de instalar. Sin respuesta, la hoja vuelve en el siguiente arranque. La oferta en contexto no la mira.
- **`agentOfferSheet(_:when:)`:** mientras `when` es falso (al grabar, con la ventana cerrada), la hoja espera. Si estaba abierta se quita sin contar como respuesta, y vuelve cuando se cumple. Justo antes de abrirse pregunta `agent state`, por si otra app ya instaló el agente, y no se abre durante una instalación. Sin `when`, siempre puede salir.
- **`requireAgent()`** da `true` si hay agente; si no, abre la hoja. `AgentOfferInline` no dibuja nada cuando hay agente, y sirve también para «Instalar el agente» en Ajustes. Los dos sólo miran (`look()`, con `agent state`): no actualizan un agente viejo, que es cosa de `start()`. El «Listo» de «Activar» se queda aunque la vista desaparezca y vuelva.
- **QA:** con `NU9VE_AGENT_DIR`, la hoja no sale sola, y lo que se activa en contexto va a esa carpeta. Una app que aísla su QA con otras variables **debe** dar el entorno entero en `environment:` (de `AgentOffer` o de `AgentRunner.process`); si no, llega al agente de la persona. Con `NU9VE_AGENT_DIR` y sin `NU9VE_ENGINES_DIR` no hay registro ([registro §1](../contracts/nu9ve-registry-v1.md#1-dónde)): `AgentLink`, `LightsClient`, `SuiteAccountStore` y `EngineRegistration` no dan carpeta, y el estado nunca es `running`:

  ```swift
  import Nu9veRegistry
  // Las cuatro carpetas del agente, juntas; una dada desde fuera se queda.
  let entorno = SuiteFolder.environment(under: raiz.appendingPathComponent("nu9ve"))
  AgentOffer(app: "notes", binary: binario, text: texto, environment: esQA ? entorno : nil)
  ```
- **Un agente anterior a 0.15.0** no comprueba la app ni las firmas antes de `ask_install`: `AgentEligibility` lo hace aquí, con las mismas reglas.
- **Idioma:** español, o inglés si la app se muestra en inglés (`AgentOfferText.Language.of(.main)`). Una build sin empaquetar no declara idiomas y sale en español, como sus claves; `enables` llega ya traducida.
- **Teclado y VoiceOver:** Return es «Activar» y Escape «Ahora no»; los títulos son encabezados, y el resultado o el fallo se anuncia.

**Pruebas.** `Nu9veAgentOfferTests`: la decisión con un `AgentRunner` falso, `AgentEligibility` contra `data/agent-examples-v1.json`, Return y Escape sobre la hoja en una ventana y su dibujo en cada skin (`NU9VE_OFFER_SHOTS=<carpeta>` guarda las capturas). Con el binario real, sólo en una carpeta de QA vacía:

```bash
NU9VE_AGENT_DIR="$(mktemp -d)/agent" NU9VE_OFFER_BINARY="$PWD/rust/target/debug/nu9ve" swift test --package-path swift --filter theRealBinary
```

## `Nu9veSound`: sonidos de interfaz

[Sonido v1](../contracts/nu9ve-sound-v1.md). Los componentes avisan qué pasó; la app decide con los ajustes y el momento; el reproductor toca. Nada suena si la app no lo pide, y en reposo no hay audio abierto.

```swift
import Nu9veSound

let sounds = InterfaceSounds(settings: SoundSettings(data: registro.sound), theme: .forSkin(skin.rawValue, dark: oscuro))
sounds.onFirstSound = { mostrarAviso("Los sonidos de la interfaz están encendidos · Silenciar · Ajustes") }
// Al cambiar el momento: al frente, efectos del sistema, `quiet` de la señal de grabación, reproducción propia, VoiceOver.
watcher.onChange = { sounds.context.recording = $0.quiet }
// En los controles:
sounds.play(SoundCue(.tab, direction: 1), placement: 0.4)
sounds.play(SoundCue(.jobSucceeded))
// Un aviso del sistema lleva sonido sólo si:
if let gain = sounds.notificationSound().gain { … }
```

- **Ajustes** (§7): `enabled` (encendido por omisión), `volume` (0,6), `mix` por canal bajo el general, `haptics`, `whileRecording` y `quietWhilePlaying`. `SoundSettings(data:)` lee el objeto `sound` campo por campo y `data` lo escribe ordenado; la app lo guarda en su registro de Apariencia.
- **Al reproducir o grabar** (§6): por omisión todo sigue sonando. `quietWhilePlaying` calla la interfaz y los resultados mientras `context.playback` (lo propio: en Mac, `PlaybackRegistry.isPlaying`); el sonido de un aviso sigue.
- **Mientras se graba** (§6, la señal de grabación de cualquier app): `keepPlaying` sigue sonando (por omisión); `quietInterface` calla la interfaz y deja los resultados y los avisos; `quietAll` calla todo, avisos incluidos.
- **Sin audio en las pruebas:** `InterfaceSounds(output:)` toma cualquier `SoundSink`; las pruebas usan uno que sólo anota. `NU9VE_SOUND_LIVE=1` prueba el reproductor real a volumen 0, `NU9VE_SOUND_PARITY=all` (en release) todas las celdas de la referencia, y `NU9VE_SOUND_CALIBRATE=<archivo>` escribe de nuevo la tabla de niveles.

## `Nu9veSoundUI`: los sonidos unidos a la app

`InterfaceSounds` decide y toca; `AppSounds` le da lo que toda app de Mac tiene que darle. La app pasa dónde guarda su registro y qué suena; el resto es igual en todas.

```swift
import Nu9veSoundUI

@MainActor let sounds = AppSounds(source: .appearance(load: { Apariencia.load() }, save: { Apariencia.save($0) }))

// Al arrancar, salvo en pruebas, vistas previas y QA:
sounds.attach()
// Lo que pasó:
sounds.play(SoundCue(.windowOpen))
sounds.play(.tab(from: anterior, to: nueva), placement: 0.4)
sounds.jobsEnded(failed: huboFallos)
// Arriba de la página, y en Ajustes › Apariencia:
SoundNoticeLine(sounds: sounds) { abrirAjustes() }
SoundSettingsRows(sounds: sounds, appName: "Mi app")
```

- **`SoundSource`:** `.appearance(load:save:voice:)` para quien guarda un `AppearanceRecord` en `UserDefaults` (con `voice`, la de un skin propio de la app); `.stored(key:in:look:)` para quien guarda sólo el objeto `sound`; y el inicializador con `settings`, `save` y `look` para un almacén en memoria. Con `followsDefaults`, un cambio en cualquier preferencia vuelve a leer los ajustes y el skin; una app que los guarda en otro sitio llama `changed()` **después** de poner el valor (con `@Published`, tras `receive(on:)`).
- **El momento** se lee en cada sonido: la app al frente, los efectos de interfaz del sistema, VoiceOver, `PlaybackRegistry` y la señal de grabación. `recording = true` dice que graba la propia app, sin esperar al archivo de la señal. `play(_:adjusting:)` cambia el momento de un solo sonido, para un panel flotante que está al frente aunque la app no.
- **Ajustes:** `settings` es observable y `change { $0.volume = 0.4 }` guarda al momento sobre lo que haya guardado ahora. `toggleMuted()` es el del menú y `mute()` el del aviso. `quietWhilePlaying` pasa solo a `PlaybackRegistry`, así que la háptica lo sigue aunque nadie llame a `attach()`.
- **Primer aviso:** `showNotice` pasa a `true` una vez por instalación (`noticeKey`, en `defaults`); `onFirstSound` es para la app que lo muestra a su manera.
- **`SoundSettingsRows`** son filas sin título ni contenedor: van en un `VStack` o en la `Section` de un formulario. Las etiquetas miden lo que la más larga, así que los controles se alinean también fuera de un `Form`. `channels:` elige los canales y suma los de la app; `rows:` quita «Mientras se graba» si la app lo pone en otra página con `SoundRecordingPicker`, o suma la háptica. Los textos son claves en español que una app en otro idioma traduce en su catálogo, y los colores salen de `\.skinControls`.
- **En las pruebas de una app:** `attach(output:context:)` toma un `SoundSink` que no toca y un momento fijo, sin leer nada del sistema. `onDecision` da cada señal con su decisión, para el informe de QA.

## `Nu9veAccount`: la pantalla «Cuenta»

`SuiteAccountStore` es el modelo de esa pantalla sobre `AccountClient`; la vista es de cada app. **Al fijar esta versión, una app con su propio `SuiteAccountStore` no compila** donde importa `Nu9veAccount` («ambiguous for type lookup»): reemplázalo por éste en el mismo commit que sube el core o, mientras tanto, califica el tipo con el módulo de la app. Sin un agente que anuncie `cloud_v1`, `isAvailable` es falso y la app no muestra la página.

```swift
@State var cuenta = SuiteAccountStore(client: SuiteAccountStore.defaultClient(isQA: esQA))
// En la página: .task { await cuenta.refresh() }
switch cuenta.phase {
case .unknown: ProgressView()
case .signedOut: Button("Entrar") { Task { await cuenta.login() } }
case .waiting(let login): Text(verbatim: login.url.absoluteString)
case .signedIn: ForEach(cuenta.devices) { … }
}
```

- **Sesión y dispositivos,** lo que lee por omisión: `state`, `devices`, `thisMachine`, `login(deviceName:openBrowser:)` (abre el navegador y espera sola a que la persona vuelva; en las pruebas, `openBrowser: false` y `loginFinished()`), `cancelLogin()`, `logout()`, `rename(_:to:)` y `revoke(_:)`.
- **`includesSpace: true`** suma el espacio ([agente §5.3](../contracts/nu9ve-agent-v1.md#53-el-espacio-y-las-fuentes-cloud_v1-012)) en cada lectura y al entrar: `space`, `sync`, `createSpace()` y `confirmCreation()` con las 24 palabras en `creation`, `recover(words:)`, `approve(_:)`, `reject(_:)`, `syncNow()`, `setSync(enabled:)` y `forget(_:)`. Con un agente anterior al 0.12, `spaceSupported` es falso y no hay aviso.
- **`notice`** es la única línea sobre la página: `.revoked`, `.loginFailed`, `.offline` (se puede reintentar) o `.message`, que se muestra tal cual.
- **`defaultClient(isQA:)`** no da cliente en una corrida de QA sin su propio `NU9VE_ENGINES_DIR`.
- **Salir** borra de memoria los dispositivos, el espacio y las 24 palabras.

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

- **La pantalla** ([acción §4.1](../contracts/nu9ve-action-v1.md#41-la-pantalla-y-una-ejecución-de-varios-pasos)): `ActionProgressScreen` se centra en las dos direcciones en el área que llena, con el contenido a lo más de `ActionProgressScreen.maxContentWidth` (560 pt), y se desplaza si el detalle no cabe. Con `run: ActionRun(position:count:)`, cuando la acción es un paso de varios, la barra es la de toda la ejecución y la línea de abajo dice «Paso 2 de 6 · este paso 25 % · total 20 %» (`runLine`, pública para decirlo en otro lugar). `ActionRun` (en `Nu9veAction`) calcula `steps`, `isShown`, `fraction(step:)` y `percent(step:)` como `run_total` de los ejemplos (`runs`).

  ```swift
  ActionProgressScreen(monitor.snapshot, title: "Copiando y verificando", run: ActionRun(position: 2, count: 6)) {
      Button("Cancelar") { … }.buttonStyle(Nu9veButtonStyle())
  }
  ```

## `Nu9veProfilesUI`: el selector de perfil

```swift
import Nu9veProfiles
import Nu9veProfilesUI

// La app ya leyó el archivo (Nu9veProfiles.read) y sabe cuál tiene abierto.
let state = ProfileMenuState(document: document, app: "mi-app", currentID: abierto?.profileID,
                             problem: problema, blocker: porQueNoSePuedeCambiar)

ProfileMenu(state, showsName: anchoSuficiente,
            switchTo: { id in cambiarDePerfil(id) },          // nunca se llama con el abierto
            adopt: { id in usarAquí(id) },                   // nil: sin «Otros perfiles en esta Mac»
            create: { mostrarHojaNueva = true },             // «Nuevo perfil…»
            manage: { mostrarPerfiles = true }) {            // «Gestionar perfiles…»
    Button("Ajustes del perfil…") { … }                       // lo propio de la app, después
}
.menuStyle(.borderlessButton).fixedSize()
.help("Perfil: su biblioteca y sus recientes")
```

- **Qué muestra:** un problema primero (el archivo inválido, la QA sin archivo propio), los perfiles de la app con el abierto marcado (un `Toggle`, que el menú del sistema pinta con su marca) y el símbolo de su tipo (`person.crop.circle`, `person.2.circle`, `eye.circle`), el submenú «Otros perfiles en esta Mac» con los que tienen otras apps, «Nuevo perfil…», «Gestionar perfiles…», los ítems de la app y, al final, por qué no se puede cambiar ahora. Con `blocker` o `problem`, cambiar, adoptar y crear quedan apagados. `hidingSingle: true` quita la lista cuando no hay qué elegir (un perfil y abierto); la app decide además si muestra el menú.
- **La etiqueta:** el símbolo del perfil abierto y, con `showsName`, su nombre; sin perfil, «Sin perfil» con un signo de pregunta. Una etiqueta propia (la inicial en un círculo, `ProfileChoice.initial`) va en el cierre `label:`.
- **`ProfileMenuState`:** `init(document:app:currentID:)` usa `forApp` (§6) y deja los otros en el orden del archivo; `init(profiles:currentID:others:)` sirve a una app que lee el archivo por su cuenta (`ProfileChoice(id:displayName:kind:)`, o `ProfileChoice(appProfile)`). `rows`, `current`, `canSwitch`, `labelSymbol` y `listsProfiles(hidingSingle:)` son lógica pura.
- **Qué queda en la app:** leer y escribir el archivo, cambiar de perfil (recargar la biblioteca, reabrir la app), la hoja de perfil nuevo y la de edición (cada app pide campos distintos: sólo el nombre; nombre, id, tipo y vista; o nombre, id, carpeta de la biblioteca y otros ajustes propios), la lista de perfiles de la máquina con sus conteos, el texto de ayuda y los títulos de ventana. Los menús no llevan atajos de teclado: ninguna copia los tenía.
- **Textos:** claves en español que la app traduce en su catálogo («Nuevo perfil…», «Gestionar perfiles…», «Otros perfiles en esta Mac», «Sin perfil», «Perfil: %@», «Elegir un perfil»). Los nombres de los perfiles, `problem` y `blocker` van tal cual: la app los da ya traducidos.
- **Probado:** el orden de las filas, la marca del abierto, los otros sin los propios, cuándo se oculta la lista, los símbolos y las iniciales; el menú se maqueta fuera de pantalla con y sin nombre, con perfil, bloqueado y sin archivo. Sin probar a mano en una app.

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

## `Nu9veCommands`: el catálogo de nu9ve-commands-v1

```swift
import Nu9veCommands

// La app declara sus comandos; la revisión sale de ellos y cambia cuando cambia cualquiera.
let catalog = CommandCatalog(commands: [
    Command(id: "track.split", title: "Dividir la pista", group: "Pistas", kind: .trigger, level: .edit,
            keys: "⌘K", run: CommandRun(method: "track_split"), mcp: true),
])
precondition(catalog.problem == nil)       // el mismo validador que lee un cliente
let data = try catalog.encoded()           // el data de la respuesta de commands (§2)

// Quien lo lee:
let leido = try CommandCatalog(validating: data)   // CommandCatalogError con el código si no vale
leido.mcpTools                                       // §4: name, title, level, input_schema, method, confirm_in_app
```

- **Valores que no conoce.** Un campo que el contrato no nombra se ignora en el catálogo y se guarda en `Command.extra` en cada comando, así una app pasa los suyos (`scope`) y vuelven a salir. Un `kind` o un `level` que no está en la §1 hace inválido el catálogo (`bad_kind`, `bad_level`), así que decodificarlo lanza un error, no adivina.
- **`revision(of:)`** son los primeros 16 caracteres hexadecimales (`CommandCatalog.revisionLength`) del SHA-256 de los comandos escritos como `encoded()`: JSON compacto, claves ordenadas y `/` sin escapar. Cualquier cambio, el orden incluido, da otra revisión. Una app puede usar su propio contador: el contrato sólo pide que cambie.
- **`problem(_:)`** recibe el texto o los bytes de `data` y devuelve un `CommandProblem` con el código de la referencia, incluidos `too_large` y `not_json`, que van antes de la lista de la §2.
- Sin `Nu9veEngine` ni `Nu9veBench`: sus propios tipos de JSON (`CommandValue`), por `Codable`, para compilar también en iOS.

## `Nu9veCommands`: el lado del que lee

Lo que hace con el catálogo quien lo muestra: leer las teclas, buscar comandos y armar los menús.

```swift
let redo = KeyShortcut("⇧⌘Z")!                // o command.shortcut, de su keys
redo.text                                      // "⇧⌘Z", siempre en la forma canónica
Button("Rehacer", action: rehacer).keyboardShortcut(redo.keyboardShortcut)
item.keyEquivalent = redo.menuKeyEquivalent    // AppKit: "z"
item.keyEquivalentModifierMask = redo.modifierFlags
KeyShortcut(event: evento)                     // la tecla pulsada, para buscarla en el catálogo

catalog.matching("edicion")                    // mejor primero; also: el texto de ayuda de cada comando
let barra = MenuLayout([.init("Edición", ["edit.undo", "edit.redo", .separator, "edit.copy"])])
barra.problems(in: catalog)                    // [] si cada ítem tiene su comando y cada comando su ítem
```

**Cómo se escriben las teclas.** Ni el contrato de comandos ni el de interacción dicen la sintaxis de `keys`; las dos apps que la leían la escriben igual, y es esta:

- Los modificadores, cada uno una vez, en el orden del Mac: `⌃⌥⇧⌘`. Después, **una** tecla. Sin `+`, sin espacios, sin acordes ni listas: un texto, un atajo.
- La tecla es un carácter que se escribe (una letra va en mayúscula: `⌘Q`, `⇧⌘Z`; `⌘,`, `⌘[`, `⌘?`, `⌘1`) o una tecla con nombre, por su glifo: `↑ ↓ ← →`, `↩` (Return), `⎋` (Escape), `⇥` (Tab), `Espacio`, `⌫` (borrar), `⌦` (borrar hacia delante), `↖` (Inicio), `↘` (Fin), `⇞`, `⇟` y `F1`…`F35`.
- Al leer, `KeyShortcut` acepta los modificadores en cualquier orden y otras grafías de las teclas con nombre, sin importar mayúsculas: `Space` y `␣` por `Espacio`, `Esc` y `Escape` por `⎋`, `Tab`, `Return`, `Intro` y `⏎` por `↩`, `Backspace` por `⌫`, `Inicio`, `Fin`, `page up`. `text` escribe siempre la forma canónica: `KeyShortcut.canonical("⌘⇧z") == "⇧⌘Z"`.
- Un texto que no es un atajo (`Pellizcar`, en el `keys` de un `gesture`) da `nil`: el comando muestra el texto tal cual.
- `Key.name` da un nombre llano por tecla (`left`, `space`, `page_up`, `f5`, o el carácter), para un catálogo que guarde las teclas por nombre; `Key(name:)` lo lee.

**Conversiones.**

- `KeyShortcut.keyboardShortcut` y `init?(_: KeyboardShortcut)`, `Key.keyEquivalent`, `KeyModifiers(_: EventModifiers)` y `eventModifiers`, en SwiftUI (`#if canImport(SwiftUI)`, macOS e iOS).
- En macOS: `menuKeyEquivalent` y `modifierFlags` para un `NSMenuItem`, `init?(menuKeyEquivalent:modifierMask:)` para leerlo (una letra en mayúscula implica ⇧, como en AppKit) e `init?(event:)` para una tecla pulsada: las teclas con nombre por su código, las demás por el carácter que escriben sin modificadores (⇧3 es ⇧ y `3`). `KeyShortcut.menuText(keyEquivalent:modifiers:)` es lo que escribe `ShellSnapshot.menuText`: el menú y el catálogo se leen igual.
- Caps Lock, fn y el teclado numérico no son parte de un atajo: se descartan.

**Buscar** (`CommandSearch`, interacción §5: por nombre o por tecla). El texto se compara sin mayúsculas, acentos ni ancho, en español (`edicion` encuentra «Edición»; `ano`, «Año»). Cada palabra debe estar en el título, `short`, el id, el grupo, las teclas o los textos que pase la app en `also` (una línea de ayuda guardada en `extra`). El orden: las teclas exactas, el título igual, el título o una palabra suya que empieza así, `short` o una parte del id que empieza así, el título o `short` que lo contienen, y lo demás; dentro de un mismo rango, el orden del catálogo. Una búsqueda que es un atajo con modificadores (`⌘Q`) encuentra sólo ese atajo; una tecla sola (`P`, `Espacio`) pone primero el comando con esa tecla y sigue buscando las palabras. Vacía, todo, en orden.

**Menús** (`MenuLayout`). La barra es una lista de menús con ids del catálogo: `"edit.undo"` es un comando, `.separator`, `.submenu("Calificación", […])` un submenú con título propio, `.commandMenu("file.open_recent", ["file.clear_recent"])` un comando cuyo ítem abre un submenú, y `.system("services")` lo que llena el sistema. `problems(in:everyCommand:sameGroup:)` da, en orden, los ids que el catálogo no tiene y los repetidos; con `everyCommand` (por omisión), los comandos que la barra no muestra; con `sameGroup`, los que están en un menú que no se llama como su grupo. `MenuLayout(groupsOf:)` arma una barra con un menú por grupo, en el orden del catálogo, y un separador donde cambia la primera parte del id. `CommandCatalog.groups` da los grupos así, para la vista «por tarea» del panel, y `command(_:)` busca un id.

Lo que sigue en cada app: el alcance de las teclas (`scope`), las capas de un modificador y los keycaps son de su UX y de campos que el contrato no nombra; los lee de `Command.extra`.

## `Nu9veWorkspace`: paneles configurables

```swift
import Nu9veWorkspace
import Nu9veWorkspaceUI

// Los tipos de panel son de la app: un renderer por kind.
let registry = PanelRegistry([
    PanelRenderer(kind: "viewer", title: "Visor", symbol: "play.rectangle", closable: false,
                  minimumWidth: 520) { context in
        Visor(panel: context.panel)
    },
    // Se pliega primero si la ventana no da para todos; vuelve solo cuando hay sitio.
    PanelRenderer(kind: "inspector", title: "Inspector", symbol: "slider.horizontal.3",
                  minimumWidth: 320, foldOrder: 0) { _ in Inspector() },
    PanelRenderer(kind: "transcript", title: "Transcripción", symbol: "text.alignleft") { _ in Transcripcion() },
])

// Guardado en las preferencias de la app, una clave por espacio de trabajo.
let model = WorkspaceModel(persistence: DefaultsWorkspaces<PanelLayout>(prefix: "mi-app.workspace.v1"))
await model.open(scope: "stage", name: "design", preset: presetDeDiseno)

MosaicWorkspaceView(model: model, registry: registry)
    .environment(\.mosaicStyle, MosaicStyle(skin: skin, roles: roles))   // o el \.skinSurface de la barra

// En el menú de la app, desde su catálogo (nu9ve-commands-v1): WorkspaceCommand.catalog()
Button("Panel siguiente") { model.apply(.focusNext) }
// Mostrar u ocultar sin perder su lugar; el comando es de la app (kind trigger, level show).
Toggle("Inspector", isOn: Binding(get: { model.isShown("p3") }, set: { model.setHidden("p3", !$0) }))
```

- **Dos capas.** `Nu9veWorkspace` no tiene vistas: el árbol, la reparación de §3, el registro de §2 y §4, la geometría (`frames(in:)`, `neighbor(of:_:)`, `panel(after:)`) y `apply(_:maximized:newPanel:)` para los comandos. Una app con sus propios paneles conforma su disposición a `MosaicLayout` (sus `panels` a `MosaicPanel`) y usa sólo esta capa y `MosaicTreeView`, que dibuja el árbol con la vista que la app dé para cada id. Una app que se conforma con `kind`, `title` y `options` usa `PanelLayout`, `WorkspaceModel` y `MosaicWorkspaceView`, que ponen el marco y la cabecera comunes.
- **Ocultos, mínimos y plegado (§3).** `hidden` deja el panel en el árbol con su fracción: `setHidden`, `toggleHidden` e `isShown` en `MosaicLayout` y en `WorkspaceModel`. Los mínimos van en el renderer (`minimumWidth`, `minimumHeight`) o en `MosaicTreeView(minimum:)`; `minimumLength(horizontal:gap:hiding:minimum:)` y `frames(in:…hiding:minimum:)` los usan. `folding(order:size:gap:hiding:minimum:)` dice qué plegar para un tamaño; `MosaicTreeView(foldOrder:onFold:)` lo aplica al dibujar y `WorkspaceModel.folded` lo publica, sin guardarlo. Una disposición propia que no guarda ocultos hereda un `hidden` vacío y no cambia. El foco por teclado salta ocultos y plegados (`apply(_:maximized:folded:newPanel:)`).
- **Persistencia:** `WorkspacePersistence<Layout>` (listar por ámbito, leer, guardar con la revisión leída, borrar) para el motor de la app; `DefaultsWorkspaces` guarda `{"layout": …, "revision": n}` canónico bajo `<prefijo>.<ámbito>.<nombre>`, con `suiteName` para la QA. `WorkspaceModel` guarda 600 ms después del último cambio, en un conflicto vuelve a guardar sobre la revisión nueva, `flush()` antes de cerrar y `reset()` borra sólo el espacio abierto.
- **Estilo:** `MosaicStyle` del entorno; si falta, el de `\.skinSurface`; si tampoco, el del sistema. Una app que ya resuelve sus colores pasa los suyos.
- **Textos:** claves en español que la app traduce en su catálogo («Divisor», «Arrastra para cambiar el tamaño · doble clic iguala», «Maximizar el panel», «Restaurar el mosaico», «Cerrar el panel», «Sin paneles», los títulos de `WorkspaceCommand`).
- **Probado:** las operaciones del árbol, la reparación y los bytes contra `data/workspace-examples-v1.json`, los vecinos por dirección, ocultos, mínimos y plegado, el catálogo de comandos con el validador de `Nu9veCommands`, `DefaultsWorkspaces` con una suite propia, `WorkspaceModel` contra un almacén en memoria (demora, conflicto, restablecer por espacio) y la maqueta fuera de pantalla de las vistas, plegado al estrechar incluido. Sin probar a mano: arrastrar divisores y paneles, VoiceOver y el teclado en una app.

## `Nu9veNotify`: avisos del sistema con límites

```swift
import Nu9veNotify

// Al arrancar, antes de terminar de lanzar: el delegado del clic.
let adapter = UserNotificationAdapter.install { id in
    guard let sesion = NotificationText.activation(id, prefix: "session:", valid: { !$0.isEmpty }) else { return }
    Task { @MainActor in abrir(sesion) }
}
let notifier = Notifier(adapter: adapter)

// Al activar el canal en Ajustes (§3): el diálogo del sistema, una vez.
let permiso = await notifier.request()

// Algo terminó y la persona no lo está viendo.
let plan = NotificationPlan(id: "session:" + ruta, title: titulo,
                            body: NotificationText.clean(nombre, limit: 120) + "\n" + detalle, sound: false)
await notifier.offer(plan, kind: "session_saved",
                     gate: NotificationGate(enabled: ajustes.enabled, wanted: ajustes.wants(.sessionSaved), frontmost: NSApp.isActive))
```

- **Las reglas** son las del crate, punto por punto ([Rust](../rust/README.md#avisos-del-sistema)): la puerta en orden (`channelOff`, `unwanted`, `frontmost`), el límite por ventana con el motivo `limit` y `withheldInWindow` para Ajustes, `replaced` para la copia que espera, los reintentos y la caducidad de `NotificationLimits`, el historial, y un plan de hasta 512, 80 y 240 escalares con un solo `\n` en el cuerpo. `data/notify-vectors-v1.json` las prueba en los dos lados; una regla nueva cambia los dos y trae su caso.
- **`Notifier`** guarda la cola y la envía sola: tras `offer` o `enqueue` corre hasta que no toca nada y duerme hasta `nextDue()`; una copia nueva lo despierta. Cada envío pide el permiso si nunca se pidió, retiene con `withholdReason` (`notifications_disabled`, `permission_pending`, `unavailable`), comprueba el plan y entrega con `Notifier.deliver(_:with:within:)`: pasado el plazo es `adapter_timeout`, reintentable, y la respuesta tardía se ignora. `queue` es la foto para Ajustes (`recent`, `withheldInWindow`); `withholdWaiting(reason:)`, al apagar el canal. `clock` cambia el reloj en pruebas.
- **`UserNotificationAdapter.install`** da `UnavailableNotificationAdapter` si el proceso no corre desde un `.app` con identificador (`swift run`, las pruebas), porque el framework lanzaría una excepción. `opened` recibe el identificador tal cual, en cualquier hilo; `presenting` (banner, lista y sonido) es cómo se muestra una copia que llega con la app al frente, y `authorizing` (alerta y sonido), lo que se pide.
- **Lo que queda en la app:** sus tipos y textos, los ajustes y dónde se guardan, cuándo algo terminó, el prefijo de sus identificadores y qué abre el clic.

## `Nu9veDrawList`

```swift
let list = try DrawList(copying: numbers) // un UnsafeBufferPointer<Float>, por ejemplo de JavaScriptCore
let image = list.image(width: 192, height: 192)

let player = try DrawListMetalPlayer(device: device) // compila sus sombreadores: uno por vista, y se guarda
try player.encode(list, to: drawable.texture, in: commands)
```

- **Cuál usar:** Metal para lo grande que se mueve; CoreGraphics para miniaturas, widgets e imágenes fijas. Metal suaviza con cuatro muestras por píxel, y en tamaños chicos se nota.
- **`draw(in:)` pide el espacio de la lista:** origen arriba a la izquierda, `y` hacia abajo y una unidad por píxel de salida. En una vista de iOS se divide antes entre la escala de la pantalla.
- **Metal limpia el destino** y deja el color premultiplicado, en valores de sRGB. La textura va en 8 bits sin `_srgb` (`bgra8Unorm` por omisión) y el `CAMetalLayer`, con `colorspace` sRGB e `isOpaque = false`.
- **Los trazos los calcula CoreGraphics también en Metal,** en la CPU, a la escala del lienzo: en un espacio de fracciones muy ampliado mide mal los guiones.
- **`encode` no espera a la GPU.** Toma otro juego de búferes si el anterior sigue en uso; cuántos cuadros hay en camino lo decide la app.
- `NU9VE_DRAW_LIST_REPORT=1 swift test --filter Nu9veDrawListTests` imprime cuánto se aparta cada ejemplo.

## `Nu9veMIDI`

- **Perfiles embebidos**, como el `include_str!` del crate: `scripts/embed-midi-profiles.py` escribe `Sources/Nu9veMIDI/BundledProfiles.swift` desde `data/midi/`, y una prueba comprueba que son los mismos bytes (`check-swift.sh` también). No son recursos de SwiftPM porque un recurso obliga a cada app a copiar un `.bundle` dentro de su `.app`, y una app que se arma con su propio script lo olvida.
- **CoreMIDI llega en sus propios hilos.** Los bloques de `MIDIConnection` son `@Sendable` y pasan al hilo principal. Sin eso, Swift 6 aborta con el primer mensaje, como encontró la QA de Stalker. Una prueba con una fuente virtual lo cubre; reintenta crear el cliente mientras el servidor MIDI arranca (`kMIDIServerStartErr`).
- **Clases y mapeo por omisión** ([mapa §7](../contracts/nu9ve-controller-map-v1.md#7-clases-papeles-y-mapeo-por-omisión)): `MIDIProfile.deviceClass` (la del perfil o la deducida), `control(role:)`, `MIDIDiscovery` (un perfil armado con lo que manda un aparato sin perfil), `MIDIMapFile.classes` y `MIDIResolution.resolve(_:port:profiles:discovered:catalog:)`, que da cada control con su acción y su capa (`device`, `class`, `auto`) y `deviceMap(port:)`, el mapa plano para el lector. Pasa `data/midi/class-vectors-v1.json`, que escribe el crate.
- **Nada en reposo:** sin mapa encendido no se crea el cliente; sin aparato, sólo se esperan las notificaciones del sistema; los temporizadores existen sólo mientras se aprende o algo parpadea por software.
- **Pruebas:** las del crate una por una, la captura CoreMIDI del DDJ-SB y su replay (leídas de `rust/nu9ve-midi/tests/fixtures/`), el perfil del Launchpad Pro, las luces, el mapa de ejemplo del contrato, la fuente virtual y los casos comunes con el crate (`data/midi/controller-vectors-v1.json`, que esta prueba escribe con `NU9VE_WRITE_MIDI_VECTORS=1`). `MIDILight.forState` da la luz por omisión de cada `MIDIActionState`.

## `Nu9veEngine`: cliente de nu9ve-engine-v1

Habla con un motor persistente por NDJSON (stdin/stdout), como `clipper-core serve` o `nuun-engine rpc-serve`. El mismo target trae el servidor, para un motor escrito en Swift ([abajo](#el-servidor-engineserver)). No sabe qué motor es: la app pasa el binario, los argumentos y el `protocol` que espera. Qué cumple de cada regla está en la [§12.4 del contrato](../contracts/nu9ve-engine-v1.md#124-cliente-de-swift-nu9veengine).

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

### El servidor: `EngineServer`

El lado del motor, para una app que lo escribe en Swift y no tiene un motor de Rust: responde `engine_info` y sus métodos por stdin/stdout cuando se lanza con `serve` (registro §10.3) y, viva, por un socket Unix de un marco por conexión (registro §3). Las mismas reglas que el crate `nu9ve-engine` (`serve_lines`, `serve_frames`, `respond`); qué cumple de cada una está en la [§12.5 del contrato](../contracts/nu9ve-engine-v1.md#125-servidor-de-swift-engineserver).

| Tipo | Qué es |
| --- | --- |
| `EngineServer` | `init(info:handler:)`, con un `Handler` `(EngineRequest) async throws -> EngineServer.Reply`. `serveLines(input:output:)` y `serveFrames(input:output:)` sobre dos `FileHandle`, `serve(_:)` sobre stdin y stdout en el `Mode` (`.lines`, `.frames`) que publica la app, `respond(_:)` para una petición en proceso y `listen(socket:maxConnections:ioTimeout:)`. `maxMessageBytes` es 1 MiB |
| `EngineServer.Info` | `protocol`, `version`, `capabilities`, `ported`, `native` y `extra`. `contract` y `engine: "swift"` los pone el servidor y ganan sobre `extra`; `engine_info` se suma a `native` si no está en ninguna lista. `ported` y `native` no comparten métodos |
| `EngineServer.Reply` | `.value(EngineValue)` o `.encoded(Data)`, `data` ya serializado (§6.1), que el servidor comprueba; `.encoding(_:)` pasa por `JSONEncoder` |
| `EngineRequest` | `method`, `params` (`EngineObject`) e `idempotencyKey`, que la app exige y comprueba en sus escrituras (§6.3) |
| `EngineRPCError` | El error de un método: `code`, `message` y `details` (`reason`, `retryable`, los campos de la app). `notPorted(reason:message:)` para la §5 |
| `EngineSocketListener`, `EngineSocketError` | El socket servido (`path`, `stop()`, que borra el archivo si sigue siendo el suyo) y por qué no se pudo: `badPath`, `unsafeFolder`, `pathInUse`, `system` |

```swift
import Nu9veEngine

let server = EngineServer(info: .init(protocol: "notes/1", version: appVersion, native: ["note_list"])) { request in
    guard request.method == "note_list" else { throw EngineRPCError(code: "unknown_method", message: "No such method.") }
    return try .encoding(NoteStore.shared.list())
}
if CommandLine.arguments.dropFirst().first == "serve" {  // en el `main` propio, antes de arrancar la interfaz
    Task { try? await server.serve(.lines); exit(0) }
    dispatchMain()
}
```

- **Qué responde solo.** `engine_info` (con `params` vacíos), `unknown_method` para un método que no está en `ported` ni `native`, `invalid_request` e `invalid_params` (§2, con el `id` tal cual o `null`), `request_too_large` y, en marcos, `response_too_large`. Lo que el handler lanza y no es `EngineRPCError` sale como `internal_error`, sin el texto del error; un `EngineRPCError` con un código fuera de `^[a-z_]{1,64}$`, o `not_ported` sin `reason`, también.
- **Líneas y marcos.** Una petición a la vez, en orden. Una línea vacía no tiene respuesta; una línea de más se descarta hasta su `\n` con memoria acotada; un marco de más se drena. `data` ya serializado con un salto de línea crudo sale, en líneas, como `internal_error`. Termina sin error en EOF (el cliente cerró stdin) y cuando se cierra la salida (`EPIPE`, sin `SIGPIPE`). Las lecturas y escrituras bloqueantes van en una cola propia, no en los hilos de la concurrencia de Swift.
- **Socket.** Crea la carpeta `0700` si falta y rechaza una que no sea del usuario o tenga permisos de grupo u otros; el socket queda `0600`. Comprueba `getpeereid` en cada conexión y cierra la de otro usuario, con un plazo de 2 s por lectura y escritura. Las peticiones de conexiones distintas corren a la vez, hasta `maxConnections` (16); la siguiente recibe `engine_busy` con `retryable: true` sin ejecutarse (§6.5). Un socket viejo del usuario en esa ruta se reemplaza; uno vivo, o un archivo que no es socket, es `pathInUse`.
- **Registrarse vivo.** Servir por el socket y escribir `engines/<app>.json` lo hace `EngineHost` de `Nu9veRegistry` ([abajo](#nu9veregistry-el-registro-del-motor-vivo)); la app no lo escribe a mano.

**Pruebas.** `swift test` corre los ejemplos del contrato (sobres, ids, `engine_info`), los 20 casos de motor contra `Nu9veEngineFixture` (un motor de prueba del paquete, sin producto) y el comportamiento del cliente: concurrencia, plazos, caídas y espera, respuestas de más, violaciones del protocolo, cancelación y leases. Del servidor: los 20 casos en líneas, en marcos y en proceso, el marco de ejemplo, los 20 casos por el transporte del cliente contra `EngineServer` en otro proceso (el modo `server` del fixture), los errores, los topes, EOF y `EPIPE`, y el socket (permisos, un marco por conexión, socket viejo, `engine_busy`). Contra el motor real de una app, de sólo lectura, con un archivo que describe la sonda:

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

## `Nu9veRegistry`: las carpetas de la suite en QA

`SuiteFolder.environment(under:folders:base:)` da el entorno entero de un proceso con las carpetas de la suite bajo una raíz de QA: `agent`, `engines`, `installed` y `device.json`, que van siempre juntas ([agente §1](../contracts/nu9ve-agent-v1.md#1-dónde)). `folders:` suma `volumes`, `controllers` y `recording` si la app las usa. No crea nada, y una variable que ya venga en `base` se queda. `SuiteFolder.suite(in:)` es la carpeta de la suite a la que ya apunta un entorno con `NU9VE_AGENT_DIR`, o `nil`.

## `Nu9veRegistry`: el registro del motor vivo

Una app de Swift que sirve su motor mientras está abierta lo anuncia en `engines/<app>.json` ([registro §2–§5](../contracts/nu9ve-registry-v1.md#2-archivo)), para que un cliente de la suite la encuentre abierta y le hable por su socket. Es el par de `Record::for_current_process` y `Registration` de `nu9ve_ipc::registry`, regla por regla. Sólo el lado del motor: no hay lector de Swift.

| Tipo | Qué hace |
| --- | --- |
| `EngineHost(app:server:socket:enginesDirectory:appVersion:)` | Sirve `server` en el socket (`EngineServer.listen`) y, ya aceptando conexiones, lo registra como `app` en `enginesDirectory`. Si el registro falla, para el listener y lanza el error. Con `enginesDirectory: nil` sirve sin registrarse. `stop()` borra el registro si sigue siendo suyo y para el listener, que borra su socket. `listener` y `registration` quedan a la vista |
| `EngineRegistration(directory:app:appVersion:socket:info:)` | Escribe el registro de este proceso: `app` con la forma de §2, el `engine` y las `capabilities` del `EngineServer.Info`, `process_start_us` de `EngineProcess.info(getpid())`. Crea la carpeta `0700` (estrecha a `0700` una existente, que debe ser del usuario) y escribe un temporal hermano `0600` con `fsync` y `rename`. Un registro viejo o inválido se reemplaza; uno vivo de otro proceso, no (`alreadyLive(pid:)`). `unregister()`, y también soltarlo, lo borra sólo si sigue nombrando este pid y esta hora de inicio |
| `EngineRegistration.directory(environment:home:isQA:)` | La carpeta de §1: `NU9VE_ENGINES_DIR` si es absoluta (una relativa da `nil`), si no `<home>/Library/Application Support/nu9ve/engines`. En QA sin la variable, o con `NU9VE_AGENT_DIR` y sin ella, da `nil`: una corrida de QA nunca se registra en la carpeta de la persona. La app dice si corre en QA |
| `EngineRegistration.Failure` | `alreadyLive(pid:)`, `badApp`, `noStartTime`, `unsafeFolder`, `write(errno:)` |
| `EngineProcess.info(_:)` | Dueño y hora de inicio de un proceso (§4): `proc_pidinfo(PROC_PIDTBSDINFO)`, en microsegundos |

```swift
import Nu9veEngine
import Nu9veRegistry

let socket = support.appendingPathComponent("engine/ipc")   // menos de 104 bytes
let host = try EngineHost(
    app: "notes", server: server, socket: socket,
    enginesDirectory: EngineRegistration.directory(isQA: isQA), appVersion: appVersion)
// al salir:
host.stop()
```

**Pruebas.** `Nu9veRegistryTests/EngineRegistrationTests`: el registro de este proceso con sus campos y permisos, vivo por pid y hora de inicio, un marco por el socket real y la limpieza al parar; uno vivo de otro proceso (el padre) impide registrarse, uno con el pid reutilizado o inválido se reemplaza, `unregister` deja el de otro; permisos de grupo en el archivo y la carpeta; nombres de app malos; el anfitrión que no puede registrarse deja de escuchar; y la carpeta según la variable y QA.
