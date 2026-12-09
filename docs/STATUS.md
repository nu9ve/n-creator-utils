# Estado vigente

Actualizado: 2026-12-08. **No es una release de producción.** Esta página dice qué funciona hoy, con qué evidencia y qué falta; la bitácora por entrega está en [releases/status-log-2026-10-25_2026-11-08](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-10-25_2026-11-08.md) y [releases/status-log-2026-11-09_2026-11-29](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md). Prioridades en [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md), gates de distribución en [release](release.md).

Regla para mantenerla: al cerrar una entrega se **actualiza la fila de su área** (estado, evidencia, pendiente) y se agrega, como mucho, una entrada corta en «Entregas recientes». Cuando esa sección pase de ~5 entradas, las más viejas se mueven a la bitácora de `releases/`.

## Build y pruebas

| Qué | Valor |
| --- | --- |
| App instalada en la M1 | `~/Applications/nuun.app`, **0.2.0 / `6f1340790856`** (8 dic, desde `be5446d`, [guardado de escenas](#guardado-de-escenas--2026-12-08)). Firma Apple Development verificada y app abierta. Build anterior en `app-backups/8c9f7797.app`. Anterior: **0.2.0 / `d7351d6c88f0`** (8 dic, desde `f4616db`, [favoritos y confirmación en el mismo pad](#favoritos-vista-del-launchpad-e-interruptores--2026-12-08)). Firma Apple Development verificada y app abierta. Build anterior en `app-backups/f1d6b9d1.app`. Anterior: **0.2.0 / `d6a9d82471b9`** (8 dic, desde `39431f2`, [Luces expandida y rojo confirmado](#vista-expandida-de-luces-y-color-confirmado--2026-12-08)). Firma Apple Development verificada y app abierta. Build anterior en `app-backups/fe9f7e2e.app`. Anterior: **0.2.0 / `1d96b1d9bfca`** (8 dic, desde `c50a200`, [brillo global y escenas](#brillo-global-y-escenas-en-inicio--2026-12-08)). Firma Apple Development verificada. Al abrir, el agente se actualizó a 0.6.3 y quedó corriendo. Mapa con los cuatro niveles en `8·3`–`8·6`. Build anterior en `app-backups/21d5311c.app`. Anterior: **0.2.0 / `b88fe55a4b59`** (8 dic, desde `8efeaf7`, [selector de 16 colores](#selector-de-16-colores-del-launchpad--2026-12-08)). Firma Apple Development verificada y app abierta. Build anterior en `app-backups/408d3b07.app`. Anterior: **0.2.0 / `3391f375500f`** (8 dic, desde `0db9855`, [luces por Launchpad](#luces-de-inicio-desde-el-launchpad--2026-12-08)). Firma Apple Development verificada, app abierta y ocho asignaciones de luces en la fila 7. Build anterior en `app-backups/a4ee0bab.app`. Anterior: **0.2.0 / `c4878848b6af`** (8 dic, desde `124cebf`: [core `da1c0f5` y el agente 0.6.1](#core-da1c0f5-y-el-agente-061--2026-12-08)). Firma Apple Development y `codesign --verify --deep --strict` en verde; el `nu9ve` del bundle dice 0.6.1. Se abrió nüün y el agente pasó solo de 0.6.0 a 0.6.1 (`agent.json` con `installed_by` `nuun`; `agent state`: `running`, `keep`). Build anterior en `app-backups/706c0067.app`. Anterior: **0.2.0 / `7834aa4b3e59`** (8 dic, desde `0923be3`: core `2b7f026` y las [piezas Swift del core](#las-piezas-swift-del-core-y-core-2b7f026--2026-12-08)). Firma Apple Development y `codesign --verify --deep --strict` en verde; el `nu9ve` del bundle dice 0.6.0. Instalada con la app cerrada y sin abrir; falta probar a mano Apariencia, botones y avisos. Build anterior en `app-backups/3ca9baf1.app`. Anterior: **0.2.0 / `fbe416fa6ecf`** (8 dic, desde `d62b7ce`: [un solo «Analizar» en Discos](#discos-un-solo-analizar-para-el-mapa-y-los-acumulados--2026-12-08)). Firma Apple Development y `codesign --verify --deep --strict` en verde; el binario trae «Buscando acumulados…». Instalada con la app cerrada y sin abrir; falta probar «Analizar» en la ventana. Compilada con el `python3` de Miniforge, el primero del PATH: ni el `.venv` ni `/usr/bin/python3` (el de Xcode) tienen Pillow y fontTools, que pide `make-icons.py`. Build anterior en `app-backups/27ed6edf.app`. Anterior: **0.2.0 / `cd31374e2850`** (8 dic, desde `d430d52`: core `9ea23bd`, `slug_checked`, `nu9ve-probe`, MCP sobre `nu9ve-mcp-server` y `note` en `show_in_app`). Firma Apple Development y `codesign --verify --deep --strict` en verde; el motor instalado, con un catálogo temporal y un `open` falso, responde `ping` antes de `initialize`, lista `note` en `show_in_app` y arma `nuun://show?view=home&note=…`. Instalada con la app cerrada y sin abrir; falta probar la barra de la nota y el MCP con Claude Code. Compilada con el `python3` de Miniforge. Build anterior en `app-backups/5a9bc4ee.app`. Anterior: **0.2.0 / `4928a42b11d8`** (7 dic, desde `0f07fa0`: core `0ef9e1f` y `media_library_search` por páginas). Firma Apple Development y `codesign --verify --deep --strict` en verde; el motor instalado ofrece `limit` y `cursor` en `media_library_search`. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/e57de40d.app`. Anterior: **0.2.0 / `ef74066af7a9`** (7 dic, desde `f8e86d0`: MCP con `*_untrusted` y `show_in_app`). Firma Apple Development y `codesign --verify --deep --strict` en verde; el `Info.plist` declara `nuun://` y LaunchServices sólo lo liga a esta app; el motor instalado lista `show_in_app`. Instalada con la app cerrada y sin abrir; el usuario probó `nuun://show` en vivo y funciona (7 dic). Build anterior en `app-backups/a3c5967c.app`. Anterior: **0.2.0 / `e06f6179caf9`** (7 dic, desde `72ddff9`: core `a1453d6`, MCP §1 y §4, `engine_info` de `serve` sin `project_picks` repetido). Firma Apple Development y `codesign --verify --deep --strict` en verde; el `nuun-engine serve` instalado lista `project_picks` sólo en `native`. Empaquetado con el `python3` de Miniforge (el `.venv` no tiene Pillow ni fontTools). Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/d7200cc4.app`. Anterior: **0.2.0 / `c518b76ce1e2`** (7 dic, desde `917fdb0`: una sola barra del skin en el recorrido y sin aviso falso al terminar). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/8bfeccb6.app`. Anterior: **0.2.0 / `05ea075ac8a5`** (7 dic, desde `4d48a60`: los pasos Stalker con proyecto se preparan al abrir el recorrido). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/e9de021b.app`. Anterior: **0.2.0 / `5a91bce319a0`** (7 dic, desde `aa0c139`: los pasos Stalker con proyecto van directo al plan y el verde se enciende al prepararlos). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/833d69e9.app`. Anterior: **0.2.0 / `8e6b9b6697a4`** (7 dic, desde `c15eeb0`: proyectos fijados y un solo campo de proyecto con sugerencias del motor). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/f7597bf5.app`. Anterior: **0.2.0 / `8a5423b9bbdf`** (7 dic, desde `79e5925`: sale de la ventana de progreso en cuanto el recorrido deja de aplicar). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/fe6706ed.app`. Anterior: **0.2.0 / `383cd4bf262a`** (7 dic: ningún job cuyo origen ya no coincide con su plan ofrece «Reanudar»). Firma Apple Development y `codesign --verify --deep --strict` en verde. Build anterior en `app-backups/66f3e547.app`. Anterior: **0.2.0 / `27d048e47cfe`** (7 dic: sin «Reanudar» en el job de finales que un cierre dejó viejo). Firma Apple Development y `codesign --verify --deep --strict` en verde. Build anterior en `app-backups/49706c95.app`. Anterior: **0.2.0 / `91dade2ff703`** (7 dic, desde `d2f4ec1`: deja de ofrecer cierres terminados y rehace planes de finales viejos). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada sin abrir. Build anterior en `app-backups/2f1332f9.app`. Anterior: **0.2.0 / `30a0d6226615`** (7 dic, desde `905cc44`: manda a la Papelera de un disco sin abrir su carpeta protegida). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/381e339e.app`. Anterior: **0.2.0 / `f1c408c2ae1f`** (7 dic, desde `7950c27`: «Poner al día» reanuda los cierres que quedaron a medias). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/7ed5d7c1.app`. Anterior: **0.2.0 / `a9d54e7cd6d8`** (6 dic, desde `7c75b15`: el cierre termina aunque el latido escriba a la vez, y el recorrido muestra su avance). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/6e9654a7.app`. Anterior: **0.2.0 / `62b0b6b3cc1d`** (6 dic, desde `eb83bd0`: nombra la carpeta de Clipper que ya no existe y cómo desenlazarla). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/af358db6.app`. Anterior: **0.2.0 / `6e7ac952fc76`** (6 dic, desde `b3deab0`: lo publicado se libera por omisión y el verde del controlador sigue al recorrido). Firma Apple Development y `codesign --verify --deep --strict` en verde. Build anterior en `app-backups/6b4e2667.app`. Anterior: **0.2.0 / `5bed36db4273`** (6 dic, desde `020552d`: los cierres de «Poner al día» se preparan de uno en uno y el guardado breve espera el candado de escritura). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada sin abrir; la app abierta se cerró al instalar. Build anterior en `app-backups/215acc46.app`. Anterior: **0.2.0 / `c637370d4eff`** (6 dic, desde `1c13de0`: corrige el cierre de la app al avanzar con el verde en «Poner al día», un acceso simultáneo a `flowRun`). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/8a9d55d6.app`. Anterior: **0.2.0 / `a8052249bb07`** (6 dic, desde `fafe0b7`: [preparar el cierre sin leer contenido](#preparar-el-cierre-sin-leer-contenido--2026-12-06)). Firma Apple Development y `codesign --verify --deep --strict` en verde; el motor del bundle trae el cambio y responde `engine_info`. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/5616a2e5.app`. Anterior: **0.2.0 / `197d7e372049`** (6 dic, desde `d61d3a6`: [lo elegido en «Poner al día» corre completo, paso a paso](#lo-elegido-en-poner-al-día-corre-completo-paso-a-paso--2026-12-06)). Firma Apple Development y `codesign --verify --deep --strict` en verde; el `nu9ve` del bundle dice 0.5.3 y el motor responde `engine_info`. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/031e8b62.app`. Anterior: **0.2.0 / `9a5878326fef`** (4 dic, árbol local sobre `93e0009`: [pendientes en los pads y rojo en Inicio](#pendientes-en-los-pads-y-rojo-en-inicio--2026-12-04), con la lista de Inicio en los pads, chispas en anillo y la insignia fila·columna). Firma Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/909e37c3.app`. Anterior: **0.2.0 / `cdd6044c5b63`** (4 dic, mismo árbol, sólo los pads de Revisar y el rojo en Inicio). Build anterior en `app-backups/e75e5022.app`. Anterior: **0.2.0 / `9d7ec6c3e6af`** (4 dic, desde `953dfd0`: [Luces con el agente 0.5.3](#luces-con-el-agente-053--2026-12-04), core `29daad8`). Firma Apple Development y `codesign --verify --deep --strict` en verde; el `nu9ve` del bundle dice 0.5.3 (el instalado seguía en 0.5.2 y se actualiza al abrir nüün). Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/1aaac5f1.app`. Anterior: **0.2.0 / `93b640d909c0`** (4 dic, desde `d356b4c`: [Luces en Inicio](#casa--luces-en-inicio--2026-12-03) y [plan desde un flujo](#plan-desde-un-flujo-dorados-en-verde-y-sobre-común-propuesto--2026-12-03)). Firma Apple Development y `codesign --verify --deep --strict` en verde; el motor del bundle responde `recipe` con los 10 flujos y trae `flow_plan`; la app trae la sección Luces. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/fce9304f.app`. Anterior: **0.2.0 / `e271611f0450`** (3 dic, desde `e47121a`: [Acumulados fase 2](#acumulados-fase-2-a-la-papelera-con-recibo--2026-12-03) y [modelos por metadatos y bloques desde la receta](#modelos-por-metadatos-y-bloques-desde-la-receta--2026-12-03)). Firma Apple Development y `codesign --verify --deep --strict` en verde; el motor del bundle responde `recipe` con los 10 flujos y la α6400 entre los dispositivos. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/bc8da496.app`. Anterior: **0.2.0 / `2d59ec5ffd5d`** (2 dic, árbol local sobre `7eead15`). [Instalación y verificación](#respaldo-de-mix-con-nombres-largos--2026-12-02). Anteriores: **0.2.0 / `2103cc10c5c8`** (build respaldada en `app-backups/00512cd7.app`), **0.2.0 / `6cfe24b6460c`** (1 dic: nombres con `:` respaldados con `_`, [fase 0](features/flow-runner.md#0--primero-respaldar-mix-falla-con-invalid-relative-path)). Firma verificada. Build anterior en `app-backups/8ecc2a05.app`. Anterior: **0.2.0 / `1ba069005a3e`** (1 dic, árbol local sobre `dfc9271`: [respaldo vivo de mix y Flujos con estado](#respaldo-vivo-de-mix-y-flujos-con-estado--2026-12-01)). Firma Apple Development y `codesign --verify --deep --strict` en verde. Build anterior en `app-backups/8f7b6b16.app`. La app no se abrió. Anterior: **0.2.0 / `9cc5e59597d8`** (1 dic, árbol local sobre `a37dc29`: [Papelera de las tandas, marca y selectores](#papelera-de-las-tandas-marca-en-la-barra-y-selectores-de-ajustes--2026-12-01), Core `e4feefa`, agente 0.5.2). Firma estricta verificada; trae `WindowMark.pdf` y `download_batch_released`. Build anterior en `app-backups/1a57824e.app`. Anterior: **0.2.0 / `c0ef1b262782`** ([Inicio alrededor de «Poner al día»](#inicio-alrededor-de-poner-al-día--2026-12-01)). Build anterior en `app-backups/9491b2b5.app`. Anterior: **0.2.0 / `4b77908f527b`** (1 dic, `9d55cd8`). [Instalación de Enlaces y Tandas](#enlaces-y-tandas-en-descargas--2026-12-01). Anterior: **0.2.0 / `f595f9c53b5f`** (1 dic, árbol local sobre `ffead90`, Core `e4feefa`, agente 0.5.2). [Instalación y verificación](#seguimiento-de-uso-diario--2026-12-01). Anterior: **0.2.0 / `38128a3a4d8c`** (1 dic, desde `54cea89`, Core `e4feefa`, agente incluido 0.5.2). Firma estricta y requisitos designados de app y agente verificados. Build anterior en `app-backups/e6f6b85f.app`. El agente se actualiza al abrir la app. [Resultado y evidencias](#ingresos-físicos-y-resultado-en-el-launchpad--2026-12-01). Antes, **0.2.0 / `829d4a5345fa`** (30 nov, desde `4d19a66`, core `bc11c89`). [Misiones primero en MIDI](#misiones-primero-en-el-verde-del-launchpad--2026-11-30). Firma Apple Development verificada con `codesign --verify --deep --strict`. Build anterior en `app-backups/67b7acef.app`. Antes, `353d98f8f3a3` (30 nov, desde `742119d`, core `bc11c89`). [Cambio de tarjeta y miniaturas por MIDI](#cambio-de-tarjeta-y-miniaturas-por-midi--2026-11-30). Firma Apple Development verificada con `codesign --verify --deep --strict`, con los mismos requisitos designados de app y agente. Build anterior en `app-backups/c2417340.app`. Antes, `34beb2f3e880` (30 nov, desde `4e0e549`, core `bc11c89`). [Galería y fuentes de la compacta](#galería-y-fila-de-fuentes-de-la-compacta--2026-11-30). Firma Apple Development y `codesign --verify --deep --strict` en verde; se conservan los requisitos designados de app y agente. Build anterior en `app-backups/c53958df.app`. Antes, `f910ae706d7c` (30 nov, desde `15f3c91`, core `bc11c89`, agente 0.5.1). [Cierre y fuentes de la compacta por MIDI](#cierre-y-fuentes-de-la-compacta-por-midi--2026-11-30). Firma Apple Development verificada con `codesign --verify --deep --strict`, con los mismos requisitos designados de app y agente. Build anterior en `app-backups/78442631.app`. Antes, `28475bbf68ea` (30 nov, [ingreso 360 y controlador](#ingreso-360-y-controlador--2026-11-30), cambios locales sobre `a73843f`, core `bc11c89`, agente 0.5.1). Firmada con Apple Development, verificada con `codesign --verify --deep --strict` e instalada con la app cerrada. Build anterior en `app-backups/8d15a495.app`. Antes, `d5ab25b22af0` (30 nov, desde `de6d1bb`: [el registro de acción sobre `nu9ve-progress`](#el-registro-de-acción-sobre-nu9ve-progress--2026-11-30); core `bc11c89`, agente 0.5.1). Firmada con Apple Development y `codesign --verify --deep --strict` en verde; instalada con la app cerrada y sin abrir. Build anterior en `app-backups/36296feb.app`. Antes, `13805f0310d3` (30 nov, desde `25b688d`: en «Poner al día» los finales sin carpeta publicada quedan bloqueados con «Abrir Flujos» y el verde los salta). Firmada con Apple Development y `codesign --verify --deep --strict` en verde; instalada con la app cerrada y sin abrir. Build anterior en `app-backups/02ae5b31.app`. Antes, `0bddb8724141` (30 nov, desde `1323d05`: un plan fallido de finales ya no deja otro plan bajo su clave en «Poner al día»; el duplicado del borrador de la M1 se quitó a mano). Firmada con Apple Development y verificada. Build anterior en `app-backups/170ec356.app`. Antes, `dba9ada84648` (30 nov, desde `77e5241`: core `bc11c89` y el agente 0.5.1, ya instalado y corriendo bajo launchd; [tercera vuelta de E2](#launchpad-con-el-aparato-bucle-del-verde-salida-limpia-y-agente-051-e2-tercera-vuelta--2026-11-30)). Firmada con Apple Development y verificada; instalada con la app cerrada y sin abrir. Build anterior en `app-backups/85a00322.app`. Antes, `6bbdbe658216` (29 nov, desde `ef651fb`: [segunda vuelta de E2](#launchpad-verde-y-rojo-y-transferir-en-la-compacta-e2-segunda-vuelta--2026-11-29), el botón abre «Poner al día», verde y rojo, y «Transferir» en la compacta). Firmada con Apple Development y `codesign --verify --deep --strict` en verde. Instalada con la app cerrada y sin abrir. Build anterior en `app-backups/dee3ec8f.app`. Antes, `933598081fc9` (29 nov, desde `08c21d4`: core `28c69f6`, [«Poner al día» en el Launchpad (E2)](#launchpad-poner-al-día-con-efectos-e2--2026-11-29) y el agente 0.5.0 con los efectos). Firmada con Apple Development y `codesign --verify --deep --strict` en verde; el bundle no lleva Python y su `nu9ve` dice 0.5.0. Instalada con la app cerrada y **sin abrir**: el agente de la M1 pasa al 0.5.0 al abrir nüün. Falta la prueba a mano con el Launchpad. Build anterior en `app-backups/3e4be203.app`. Antes, `ed0543e44dc3` (29 nov, desde `426bb40`: core `eb8ff84` y [el agente firmado por equipo](#nota-para-la-sesión-del-core-el-llavero-y-la-firma-del-agente--2026-11-29)). Firmada y verificada. Al abrirla, el agente pasó solo al 0.4.1, con el requisito `identifier "xyz.nu9ve.agent" and … leaf[subject.OU] = CL6T53DD56`, y quedó corriendo: publicó en `~/nu9ve` y no se detuvo en el llavero. Build anterior en `app-backups/b6428764.app`. Antes, `2c21b4425255` (29 nov, desde `c2b4c2f`: [sin Python](#f5-g-ya-no-hay-python-en-media--2026-11-29) y [los dos íconos](#los-dos-íconos-de-nu9ve-icon-v1--2026-11-29), core `5888153`). Firmada con Apple Development y `codesign --verify --deep --strict` en verde. Trae el agente 0.4.0, que al abrir nüün reemplazó solo al 0.3.2; el nuevo quedó esperando el permiso del llavero para la clave del dispositivo. Build anterior en `app-backups/2d63a727.app`. Las builds anteriores, desde `e216f96c478a` hacia atrás, en la [bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#builds-anteriores-en-la-m1). |
| App instalada en la M4 | `~/Applications/nuun.app`, **0.2.0 / `38128a3a4d8c`** (1 dic, `ffead90`, Core `e4feefa`, agente incluido 0.5.2). Firma Apple Development y `codesign --verify --deep --strict` verificados; la app conserva su requisito designado. Pasaron 65 pruebas Swift (una medición omitida), 324 pruebas Rust del workspace (26 ignoradas), 16 pruebas de superficie en Core, el control del pin y la localización inglesa. El motor firmado respondió `engine_info` desde un directorio temporal. Instalada con la app cerrada. Al abrirla se comprueba la actualización del agente. Pendiente la aceptación en ventana y con Launchpad en la M4. El respaldo de la instalación anterior está en `app-backups/090a9730.app`. Antes, **0.2.0 / `ccb5ce50d21a`** (26 nov, `738e660`). Incluye el popup al montar la tarjeta, la fila de fuentes por llegada y el registro de aterrizajes y referencias. `codesign --verify --deep --strict` pasó. La app, `nuun-engine` y `nu9ve` conservan los requisitos designados de Apple Development de la build anterior (`199f7b666f27`, respaldada en `app-backups/df3d96ea.app`). Pasaron 32 pruebas Swift con el motor recién compilado, 30 pruebas Rust enfocadas (5 diferenciales) y 9 de integración contra el motor firmado. Pendiente la aceptación de esta instalación en ventana. Las compilaciones locales usan `/Volumes/SUBSSD/001_builds/n-creator-utils/`. |
| Suites en macOS | Desde el 29 nov (F5 g) no hay motor de Python: Rust del workspace en verde y 24 ignoradas del dorado congelado; Python **71** (utilidades, CLI, fixture del motor y `test-nu9ve-sign.py`); Swift **58** (30 nov, [`nu9ve-progress`](#el-registro-de-acción-sobre-nu9ve-progress--2026-11-30)). Con `TZ=America/Phoenix` y `TMPDIR` físico. Core fijado en `2b7f026` (8 dic, [piezas Swift del core](#las-piezas-swift-del-core-y-core-2b7f026--2026-12-08): `sync-core.sh --check` al día; Rust del workspace con fmt y Clippy en verde, 379 pruebas y 26 ignoradas, y `--ignored` 26 de 26; Swift 115; Python 76; localización sin faltantes); antes `9ea23bd` (8 dic, [MCP sobre `nu9ve-mcp-server`](#mcp-sobre-nu9ve-mcp-server-y-note-en-show_in_app--2026-12-08): `sync-core.sh --check` al día; Rust del workspace con fmt y Clippy en verde, 379 pruebas y 26 ignoradas, y `--ignored` 26 de 26; Swift 111; Python 73; localización sin faltantes); antes `d137ff2` (8 dic, [entrega](#core-d137ff2-slug_checked-y-nu9ve-probe--2026-12-08): las mismas cifras con Swift 110); antes `0ef9e1f` (7 dic: `request_retrying_busy` en `nu9ve-ipc`, una medida sin total en `nu9ve-progress`, fuera los ejemplos `bulb_once`/`outlet_once`, `-Ounchecked` sólo en Nu9veScore Release y `serde_json` 1.0.157; `sync-core.sh --strict` al día; Rust del workspace con fmt y Clippy en verde; Swift 110; Python 72); antes `a1453d6` (7 dic, [puesta al día](#puesta-al-día-con-la-suite-core-a1453d6-y-gate-en-verde--2026-12-07): `sync-core.sh --check` al día; Rust del workspace con fmt y Clippy en verde y `--ignored` 19 de 19 en `nuun-media`; Swift 107; Python 71; localización sin faltantes); antes `5297277` (4 dic, la historia nueva del core: las piezas pasan a MIT o Apache-2.0 y los documentos de coordinación se van a inner-core, así que los enlaces a ellos son permalinks de `core-history@29daad8`; `sync-core.sh --check` al día, 352 pruebas Rust del workspace con 26 ignoradas, 71 Python, 88 Swift; antes `29daad8`, 4 dic, agente 0.5.3; antes `ec342ac`, 3 dic: Nu9veBench en Swift, `check-boundary` con CryptoKit y documentos de Atlas; `sync-core.sh --check` al día, `swift build`, 68 pruebas Swift, `nuun-engine` con los 20 casos de motor v1 y la frontera del core en verde; antes `e4feefa`, 1 dic; antes `bc11c89`, gate del 30 nov; antes `28c69f6`, [E2](#launchpad-poner-al-día-con-efectos-e2--2026-11-29); antes `eb8ff84`, [llavero](#nota-para-la-sesión-del-core-el-llavero-y-la-firma-del-agente--2026-11-29)). El gate incluye `sync-core.sh --check`, `check_localization.py`, `profile-examples.py --check` y `bench-examples.py --check`; la ejecución en Windows queda en CI. [Detalle](#f5-g-ya-no-hay-python-en-media--2026-11-29) |
| Tema de macOS | macOS 15+ y Swift 6.2+. La app usa [`Nu9veTheme`](../vendor/nu9ve-core/swift/README.md) y, desde el 26 nov (F3), **`NuMacShell`** del core: ventana cuadrada, barra de los tres comunes, Acerca de e identidad. Desde el 8 dic también las [piezas Swift del core](#las-piezas-swift-del-core-y-core-2b7f026--2026-12-08): `SkinCard`, `Scanlines`, `Nu9veButtonStyle`, `Nu9veTextFieldStyle`, `AppearanceRecord`, `Nu9veNotify` y `ShellSnapshot`. Época «Con tu color» en Macintosh y Windows 9x (Ajustes → Apariencia). Swift pasa los 15 roles y el modo resuelto en los **110 casos** de los [vectores fijados](../vendor/nu9ve-core/data/theme-vectors-v1.json). El paquete se llama `Nuun` (antes `MediaMenu`, F2). Capturas `--qa-skins` antes y después en el scratchpad de la sesión; sin aceptar en ventana. |
| Motor en Windows | 16 nov, Windows 11 con Rust 1.99.1: compila, **141 pruebas** (15 omitidas: diferenciales y doradas, sin Python en el PC), fmt y clippy limpios. Pruebas C# del cliente **38 de 38** contra el binario real. [Compilación](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#el-motor-vuelve-a-compilar-y-pasar-en-windows--2026-11-16) · [ingreso en la ventana](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#ingreso-desde-la-ventana-de-windows--2026-11-16) |
| Instalar | `scripts/install_media_app.py`; se niega si la app está abierta (correcto: no se cierra por el usuario) |

## Por área

| Área | Estado | Evidencia física | Pendiente |
| --- | --- | --- | --- |
| **Identidad portable F0** | Motor Rust y Ajustes → Discos: marcador, segundo factor, índice y adopción en sólo lectura. | Ambos discos registrados y leídos con un estado local vacío, también en ventana. Índice resumido por proyecto: MEDIA9, 7 666 archivos en 27 grupos (20 KB, antes 5,1 MiB) y snapshot verificado; EDICION, 1 960 en 3 (2,7 KB). [Evidencia](#identidad-portable-f0--2026-11-22) | Otra Mac y Windows ([pasos](#pendientes-físicos-de-f0)). |
| **Ingreso de cámara** (Entrada → Flujo → Resultado) | En uso. Flujo identifica fuente y alcance individual/lote, y permite escribir el proyecto donde se prepara el plan. El detalle y los controles de un único resultado quedan visibles al lado o encima de la vista previa. | Varios ingresos reales a MEDIA9 + EDICION desde la app. La conversión Handycam y la expulsión se probaron en la build instalada. | Plan, progreso, pausa y reanudación comprobados en ventana con imágenes. Latencia del popup comprobada en la otra Mac ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#p0--uso-diario-sin-sorpresas)). |
| **Sony α6400** | En uso. Retira clips verificados, conserva índices y observa el formato al reconectar. Corregida la lectura final de entradas retiradas que siguen listadas | Job físico `17e70e69`: 21 archivos en MEDIA9 y 4 en EDICION cotejados con sus recibos por SHA-256. Doce retiros journalizados y nueve archivos de cámara intactos. [Detalle](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#lectura-final-sony--2026-11-13) | La limpieza del clip real de prueba pasó con Rust. El retiro persistió tras remontar sin formatear. Falta observar el cierre por formato |
| **Stalker** | En uso: bandeja, bundles completos, liberación local con relink/ACK de Clipper. Proyecto por sesión desde Inicio con las sugerencias del motor (fijados primero); con todas etiquetadas, «Poner al día» prepara su plan solo | Ingresos reales completos. 7 dic: 9 sesiones etiquetadas desde Inicio, planeadas solas en «Poner al día» y aplicadas desde el Launchpad: respaldo verificado y original liberado ([entrega](#stalker-con-proyecto-va-directo-al-plan-en-poner-al-día--2026-12-07)) 8 dic: el usuario copió una SD con Stalker grabando y observó la captura como pendiente al terminar. [Bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/2026-12-08-recorrido-launchpad.md) | Casos de recuperación y detalle del estado `finalizing`; [pedidos](contracts/README.md#pendientes-para-n-creator-utils) |
| **Dron / Atlas** | En uso de punta a punta: dispositivo por EXIF, registro de misiones, trabajo JPG, descartes y DNG a pedido. Atlas local lee `_missions/` y `units.ndjson`. La asociación de exports tardíos está disponible en el catálogo. Desde el 26 nov, el contenido de Ingreso avisa cuántas fotos esperan el export y si ya hay uno en Descargas, con «Incorporar y volver a leer». | El usuario incorporó el export, completó el ingreso y expulsó la SD. Catálogo: job `4acb67f8`, 279 fotos DJI con proyecto de misión y 839 copias registradas. [Evidencia](#ingresos-físicos-y-resultado-en-el-launchpad--2026-12-01) | Traslado journalizado de fotos ya archivadas y actualización de mapas. Confirmar un dispositivo nuevo desde la app. UI del plan de DNG. [Contrato](contracts/atlas-drone-v1.md#estado-del-lado-nüün--2026-11-08) |
| **A77 · exports de subaereo** | `missions_ingest_v1` en el socket local de macOS. Lee el buzón de salida de nove y reaprovecha A13. [Respuesta a nove](contracts/atlas-drone-v1.md#respuesta-de-nüün-a-a77-2026-11-26) | Socket y discos de fixture. Pasaron 192 pruebas de Rust, 23 diferenciales, fmt y Clippy, y 9 pruebas enfocadas de Python. Cubren reintento sin archivo o espejo, duplicado verificado y fuente intacta. 26 nov: el registro conserva aterrizajes (antes se perdían), Home por sesión, CSV a 1 Hz y referencias de VU10, también en `units.ndjson`, con prueba sintética y una copia del export real ([dónde lee Atlas](contracts/atlas-drone-v1.md#aterrizajes-home-telemetría-y-referencias-vu9-da12-vu10--2026-11-26)). | Entrega de punta a punta cuando nove implemente su cliente. |
| **Conversaciones en Inicio** | Tarjeta por SSD portable con destino y conteos por colección. Compara metadatos con el manifiesto y pide confirmar antes de actualizar la copia, aun sin MEDIA. La repetición sin cambios conserva el manifiesto. [Flujo](features/suite-disks-flows.md#3-sugerencias-al-conectar) | Discos de fixture: detección sin MEDIA, separación por dispositivo, rechazo de otro volumen, actualización incremental y repetición sin escrituras. Rust 194 pruebas y 23 diferenciales, fmt y Clippy. Swift 32 pruebas. Python 9 pruebas enfocadas de engine y suite. | Aceptar la tarjeta en ventana con la build instalada en la M4. |
| **Cierre de proyecto** | En uso: finales, publicados, regenerables de Clipper por su `cleanup-plan`, transcripciones a MEDIA | 8 nov: cierre conjunto de Terra aplicado (`8fe6e578`) | Seis verticales de Terra por publicar; aviso opcional por verticales viejos. [Contrato](contracts/project-closeout-v1.md) |
| **Perfiles de la suite y acumulados** | Motor Rust (`suite_profiles`, `suite_profiles_register`, `storage_accumulations*`), Ajustes → Perfiles → «Perfiles en esta Mac» y Discos → «Acumulados…». Fase 1: inventario y plan en sólo lectura. Fase 2 en código (3 dic): un grupo revisado a la Papelera, con recibo ([entrega](#acumulados-fase-2-a-la-papelera-con-recibo--2026-12-03)) | Fixtures y raíces aisladas. 26 nov: un escaneo real en sólo lectura de `~/code` desde la app (`20261126t064216z…`, 332 hallazgos, 257,7 GB; Rust `target/` 95,5 GB, cachés 65 GB, `node_modules` 25,4 GB). Ninguna corrida en `profiles.json` ni en la biblioteca real. [Detalle](#perfiles-y-acumulados--2026-11-25) | Registrar los perfiles reales (pedirlo), aceptar la vista en ventana, probar en ventana la fase 2, copias en el bench, sesiones de agentes desde nove |
| **Biblioteca, Discos, cobertura** | Recuperación y entrega desde archivo. Bandeja por proyecto implementada en Swift con ubicaciones, entregas, Stalker y acceso al retiro de raws | Entrega desde MEDIA9 a EDICION (6 nov). [Diagnóstico de raws](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#diagnóstico-de-edicion-y-música--2026-11-13) (13 nov) | Aceptar la bandeja en ventana. Fuentes SD asignadas. Ampliar cobertura al resto del EDICION; restaurar sin SD; rehash periódico |
| **Carpetas vivas** (música, samples, `0000_acomodar`) | M1 y M2 implementados por CLI/RPC | [Inventario SONIDO](features/music-sonido-inventory-2026-11-09.md) y [piloto de música](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#diagnóstico-de-edicion-y-música--2026-11-13) | M1 requiere SONIDO, MEDIA7/501 y EDICION. M2: ampliar a producción de Ableton tras el piloto. [Fases](features/music-flows.md#fases) |
| **Fotos / Kyū, GoPro** | Detecta y planea con fixtures | Ninguna física | Aceptación por dispositivo |
| **Zoom H6** | Rust agrupa pistas y HPRJ, y usa la hora de inicio del WAV Broadcast. Los archivos sin clasificar quedan en la SD por defecto y se pueden seleccionar para respaldo. | 16 nov: nueva vista previa sobre `H6_SD` FAT32 con 7 sesiones, 28 miembros respaldables y 6 archivos Rekordbox retenidos. Sólo lectura de medios. | Confirmar el destino SONIDO y aceptar copia, verificación y retiro en hardware. |
| **Canon EOS Rebel SL3** | Rust lee modelo y reloj de JPG y de la miniatura EXIF interna del MP4. Conserva el índice CTG como soporte de archivo con el árbol original. [Naming](contracts/media-naming-v1.md#gramática) | 16 nov: descubrimiento y vista previa de 4 JPG, 2 MP4 y 1 CTG en la SD real `EOS_DIGITAL`, con planes en catálogo temporal | Copia y limpieza físicas, RAW+JPG y otros modelos aún pendientes. |
| **Sony Handycam DCR-SR42** | Rust convierte a MP4 con verificación y recibo de ambos hashes. El histórico conserva las fechas disponibles, omite coincidencias exactas y preserva variantes. Los dos modos entran en el lote y el HDD queda protegido contra limpieza por USB. [Contrato](contracts/ingest-flow-v1.md#hdd-de-handycam-por-usb) | 16 nov: el usuario completó y expulsó la Handycam desde la app. Job `84c0b834`, 14 miembros con recibo, SHA-256 del MP4 cotejado en MEDIA9 y SHA-256 del MPG registrado. Poner al día consolidó 1.093 MP4 (25.162.797.275 bytes), job `38289011`, y se cotejaron 673 coincidencias exactas. La versión corta de `M2U00995` permanece en edición. | Probar la conversión de cámara dentro de un lote mixto. Comprobar cobertura antes de formatear en cámara. |
| **DJI 360 / acción** | El planificador pide clasificar DJI cuando la evidencia es ambigua. En un fixture mixto, el clip asignado a 360 recibió rutas de archivo y edición de su proyecto mientras la foto del dron quedó pendiente de export | Ninguna física | Inspeccionar una tarjeta real por modelo y revisar los destinos en el plan |
| **Insta360 X3** | Rust agrupa INSV con su proxy, pares INSP/DNG y FreeFrame `PRO_VID` MP4 + `PRO_LRV`. Ingreso propone sólo respaldo y permite copia de edición por unidad. [Rutas](contracts/media-naming-v1.md#originales-insta360-en-rust) | El usuario completó el ingreso real. Job `7d2f54a7`: 77 unidades Insta360 y 233 copias registradas. [Evidencia](#ingresos-físicos-y-resultado-en-el-launchpad--2026-12-01) | Comprobar miniaturas y apertura de una muestra archivada. |
| **Recetas y Flujos** | La receta `nu9ve-default` describe familias de tarjeta (Stalker, Sony, H6, GoPro, Insta360, DJI, Canon) con su recomendación, tags de modelo, dispositivos por EXIF, categorías y flujos de misión. RPC/CLI `recipe` de sólo lectura; Flujos muestra «Lo que reconoce» desde ahí | Lectura del catálogo real con el motor instalado. Desde el 3 dic, Sony se nombra por su XML (modelo y serie) y los bloques de Flujos salen de `flows` de la receta ([entrega](#modelos-por-metadatos-y-bloques-desde-la-receta--2026-12-03)) | Probar otra cámara Sony real y un cuerpo confirmado por serie; ver Flujos en ventana; editar la receta desde la app |
| **Launchpad** | «Poner al día» desde Inicio y acciones de Ingreso por pantalla. En Resultado hay expulsión, Biblioteca, Actividad, Inicio, Nueva ingesta, Cerrar y Terminar. Scroll sostenido con el agente 0.5.2. [Mapa y reglas](features/save-all.md#resultado-en-el-launchpad--2026-12-01) | El usuario completó los finales e64 desde MIDI y luego completó el ingreso de misiones DJI, incluida la expulsión. 7 dic: «Poner al día» con Stalker y conversaciones desde MIDI. 8 dic: el usuario confirmó el recorrido con una SD y Stalker grabando. [Bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/2026-12-08-recorrido-launchpad.md) | Detalles de Resultado, scroll, barrido, reconexión y cambios de modo. Aceptación física de [luces de Inicio desde el Launchpad](features/home-lights.md#control-de-luces-desde-el-launchpad). |
| **Luces en Inicio** | Hue y Kasa por el agente. El Launchpad muestra focos y sus opciones en Inicio libre, con escenas de habitación en su propia entrada. | El usuario confirmó focos, colores y escenas en ventana con aparatos reales el 4 dic. Agentes falsos cubren los pads, la cesión al recorrido y el alcance de los comandos de luz. | Editor y vista expandida en ventana, diagnóstico de KL125 y aceptación física del [control de focos por Launchpad](features/home-lights.md#control-de-luces-desde-el-launchpad). |
| **Distribución** | Sólo instalación local de desarrollo | — | Runtime empaquetado, Developer ID, notarización. [Gates](release.md) |
| **Motor en Rust** | El único motor desde el 29 nov (F5 g). En macOS, la app usa Rust para todas las lecturas y escrituras. En el sandbox, Rust declara **93 de 93 nombres de métodos** contando el índice de discos y `storage_collections`. Incluye las lecturas persistentes, el ingreso de tarjetas, las escrituras de configuración, planes y ejecución de liberación, Stalker y finales, entrega de trabajo, recuperación, restauración, respaldo de transcripciones y `coverage`. Windows tiene el ingreso de tarjetas por RPC. [Métodos y variantes](../engine/README.md#métodos) | Imágenes montadas FAT32, ExFAT y HFS+: siete escenarios de tarjetas comparados con Python. Sony conserva el índice y espera acción de cámara. GoPro, H6, Canon y DJI con misión terminaron la limpieza. DJI sin misión conservó la fuente. Prueba de cierre con un final en HFS+, y respaldo de catálogo comprobado por hash e integridad SQLite. | Aceptación en ventana con imágenes completada para Sony, Stalker, finales publicados y Discos. Copia y limpieza Sony aceptadas por RPC con MEDIA9 y la SD físicos. Extracción y reanudación física aceptadas el 13 nov. Pendiente semana de uso diario. [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#motor-en-rust--ruta) |
| **Windows (cliente)** | Cliente WinUI 3 en [`native/windows`](../native/windows/README.md): shell con `TitleBar`, cinco skins, Inicio, Ingreso (Entrada → Flujo → Resultado), Flujos, Biblioteca, Ajustes, Acerca de, compacto/completo. Base reutilizable `Nu9ve.Core` + `Nu9ve.WinUI`, desde el 2026-11-16 en `nu9ve/core` y aquí como copia fijada; la identidad de tema de nüün vive en `Nuun.Core/Theme/NuunTheme.cs`. Setup con forma de SD. Con el motor de Rust muestra los datos reales del PC (`snapshot`, destinos, tarjetas montadas, contenido con dispositivo por EXIF), registra destinos y **hace el ingreso**: tarjeta u «Otra carpeta…», destinos reales, sólo respaldo confirmado por operación, `plan_document` → revisión → `apply` con progreso del motor → pausa cooperativa → `resume` (en Resultado y en Biblioteca → Actividad). `--maqueta` para demos y QA | 16 nov, Windows 11: 38 pruebas C# (dos de ingreso con el binario real). Recorrido por UI Automation en raíz de QA con carpetas locales: pausa y reanudación, y corte del trabajador con reanudación desde Actividad tras reabrir la app; 6 de 6 copias con el mismo SHA-256. [Detalle](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#ingreso-desde-la-ventana-de-windows--2026-11-16). 9–10 nov: capturas de los cinco skins y registro de destino. MSIX **sin firmar**; Setup probado en demostración | Paso 4: SD y disco USB reales (exFAT, lector). Paso 5: expulsar, limpieza de cámara, progreso en la barra de tareas y aviso al terminar. Firma e instalación; alto contraste, escala y Narrador a mano. [Guía](../vendor/nu9ve-core/docs/platforms/windows.md) (su §1 todavía dice que nüün no lee discos) |

El motor usa `nu9ve-fs` desde su copia fijada para sincronizar, publicar y releer archivos. En macOS pasaron 161 pruebas de Rust y 23 diferenciales contra Python. [Contrato de archivos](../vendor/nu9ve-core/contracts/nu9ve-fs-v1.md).

## Identidad portable F0 · 2026-11-22

- Core fijado en `2d453339c711`. Se creó la identidad compartida de esta Mac
  con el nombre provisional del contrato y permisos `0600`. MEDIA9 quedó
  registrado como `archive` y EDICION como `work`; cada uno lleva
  `.nu9ve/volume.json` y `.nu9ve/apps/nuun/index.json`.
- Disk Arbitration y `diskutil info -plist` dieron en MEDIA9 el mismo
  `VolumeUUID` exFAT, `26B381C0-74B3-3F56-B1A3-35533249F725`. En una imagen
  exFAT desechable el UUID se mantuvo en dos montajes y cambió al modificar
  sólo el serial y sus checksums de arranque. Queda pendiente cotejar
  MEDIA9 en Windows, cuyo segundo factor usa el formato `XXXX-XXXX`.
- La adopción de los discos fue una operación física explícita con un estado
  local inexistente. Ambos índices pasaron los validadores de core y se
  resolvieron por `volume_id`. Se conservaron SHA-256 y fecha de modificación
  de marcadores, índices y del snapshot de MEDIA9 con su recibo. El snapshot
  es del 17 nov. MEDIA9 y EDICION reportaron 50 y 29 recibos, respectivamente.
  [Contrato](contracts/suite-volume-f0.md).
- Validación local con `unittest discover -s tests` (415 casos, 4 omitidos),
  `cargo test --workspace -- --include-ignored` (191), `cargo fmt --check`,
  Clippy con `-D warnings`, `swift test` (29), validadores de core y
  `sync-core.sh --check`. El primer intento de Python usó un temporal
  que rechazó el Stalker instalado. La corrida con el `TMPDIR` habitual
  resuelto pasó. El pin apunta al commit upstream de F0. El gate avisa
  de un commit local posterior de MIDI que todavía no está en el remoto.
- **Nombre del dispositivo** (2026-11-22): esta Mac es la **M1**. `device.json`
  pasó de «Mac 5577» a «M1» con el mismo `device_id` (`5577236d…`),
  `created_at` y `host_check`, permisos `0600`. Ajustes → Discos muestra y
  cambia el nombre. Lo lee con `suite_device` `peek`, que no crea el archivo:
  sin dispositivo dice que se crea al registrar el primer disco.
- **Aceptación en ventana** (2026-11-22, build de esta rama, entorno de
  `scripts/sandbox.py` con catálogo nuevo y `physical-volumes.json` que sólo
  admite MEDIA9 y EDICION por su `VolumeUUID`). Ajustes → Discos → «Adoptar
  este disco…», raíz elegida en el panel Abrir:
  - MEDIA9: «Disco adoptado en sólo lectura · 7 666 entradas · 23
    proyectos · Índice del 2026-11-23T00:56:50Z · Snapshot del catálogo
    verificado».
  - EDICION: «1 960 entradas · 3 proyectos · Índice del 2026-11-23T00:57:02Z ·
    Sin snapshot del catálogo».
  - SHA-256 y fechas de `.nu9ve/` de los dos discos y del snapshot de
    MEDIA9 con su recibo, iguales antes y después; ningún archivo nuevo en
    los discos ni `suite-volumes/` en el estado de prueba.
  - Por pulir: la fecha sale en ISO UTC y no en hora local; el panel no
    explica qué hacer después (importar al catálogo llega con F1).
- **Gate al cerrar** (2026-11-22, `c85b881`): `cargo fmt --check`, Clippy
  `-D warnings`, `cargo test` y `-- --ignored` con 1.99.1, `check-boundary.sh`,
  `swift test` (29), `engine_golden.py --check`, `sync-core.sh --check` y
  `--strict`. Python: 413 de 415; fallan los dos de `test_media_closure`
  porque el `clipper-core` local ya no porta `catalog_delivery`. No depende
  de F0 y en un checkout sin las CLIs de Clipper se omiten.
- **Tope del índice** (decisión del usuario, 2026-11-22): el índice de
  MEDIA9 pesa 5,1 MiB de 8 MiB (7 666 entradas de ~698 B, disco al 57 %).
  Se pasa a un dataset por proyecto, no por archivo; el detalle por archivo
  sigue en el snapshot. No cambia el contrato.
- **Índice resumido** (2026-11-22, versión 2 de `nuun_index`): un dataset por
  proyectos × carpeta de primer nivel, con la carpeta común de sus archivos,
  `size.items` y `size.bytes`, el peor estado y un `hash` `of: "manifest"`
  (SHA-256 de «ruta TAB sha256» ordenado) cuando todos están verificados. Un
  archivo en la raíz del disco sigue con su propio dataset. Publicado en los
  dos discos con copia previa de los índices viejos:
  - MEDIA9: 5 349 748 B → 20 408 B; 7 666 archivos en 27 grupos (23 `ok`,
    4 `changed`), 23 proyectos, snapshot verificado.
  - EDICION: 1 402 703 B → 2 675 B; 1 960 archivos en 3 grupos.
  - Los dos pasan `index_problem` de la referencia del core. Adoptados con
    estado aparte: `ok`, raíz `ok`, mismos conteos de archivos y proyectos.
  - La ventana de adopción muestra «N archivos en M grupos» y la fecha en hora
    local. Sin repetir la aceptación en ventana tras este cambio de texto.

- **`nu9ve-volumes` en el core** (2026-11-22, U2): el crate vive en
  [nu9ve/core `rust/nu9ve-volumes`](../vendor/nu9ve-core/rust/nu9ve-volumes),
  con el módulo `marker` (§1, §2, §3, §5 y §8 de `nu9ve-volume-v1`, probado
  contra los ejemplos del contrato con 1.99.1 y 1.89). nüün lo fija en
  `9711564`, borró `engine/crates/nu9ve-volumes` y `suite_volume.rs` usa esas
  reglas: el marcador rechaza ahora también un `previous_volume_id` igual al
  propio, como la referencia. `nu9ve-time` se queda aquí hasta que otra app lo
  necesite.

## Suite F1 con el agente · 2026-11-23

Seis pasos, un commit cada uno, todos con pruebas en carpetas de QA (`NU9VE_AGENT_DIR`, `NU9VE_DEVICE_FILE`,
`NU9VE_ENGINES_DIR`, `NU9VE_VOLUMES_DIR`, `HOME` temporal). No se tocó el agente instalado en la M1 (0.2.2,
`installed_by: installer`), su `device.json`, el llavero ni los LaunchAgents. Aceptado en ventana en el sandbox e
instalado (abajo).

1. **Core en `1d11d30`** (`ce7e781`): la copia suma `rust/nu9ve-mcp`, `nu9ve-ipc`, `nu9ve-device` y
   `nu9ve-exchange`. Gate: `sync-core.sh --check`, `check-boundary.sh`, cargo 161, Swift 29, Python 415, dorado.
2. **Agente en Ajustes** (`9930fd5`): el bundle lleva `Resources/backend/nu9ve` (compilado con
   `engine/Cargo.lock`, `cargo build -p nu9ve-mcp --bin nu9ve`). Al arrancar y al abrir Ajustes, `nu9ve agent
   state`; Ajustes → Suite muestra `absent`, `installed`, `running` u `outdated` y ofrece «Instalar el agente»,
   «Actualizar» (`agent install --by nuun`, sólo al pulsarlo) o «Arrancar» (`launchctl kickstart` del arranque
   instalado). Nunca `serve`. Prueba Swift con el binario real en QA: `absent` → instalar → `installed`, `keep`.
3. **`device.json` del agente** (`680554f`): con un `agent.json` válido (reglas de `nu9ve_mcp::agent`), nüün lee y
   renombra el mismo archivo pero no lo crea (`agent_device`) ni reemplaza uno copiado (`copied_device`). Sin agente
   lo sigue creando. Unitarias y `tests/suite_agent.rs` por `rpc`.
4. **Transporte registrable** (`0c21510`): mientras corre `rpc-serve`, un socket Unix en marcos con las reglas de
   motor §9 sirve `data_catalog` y `data_export`, registrado como `nuun` (`nuun-suite/1`). Bajo QA sólo con
   `NU9VE_ENGINES_DIR`. El catálogo sale del catálogo local y del último índice publicado de cada disco (ahora
   también en `suite-volumes/<volume_id>-index.json`), con raíces por `volume_id`, y de las colecciones vivas.
   `data_export` responde `too_large` con disco y ruta, o `not_found`: nunca bytes. Validadores del core:
   `data-examples.py --server` 11/11 y `export-examples.py --server` 8/8 (con `suite-frames`). A mano en QA,
   `nu9ve agent publish` escribió `catalog/nuun.json` leyendo este registro, y el registro se borró al cerrar.
5. **Colecciones por dispositivo** (`8ae733a`): una colección viva nueva va a `<carpeta>/<device_id>/…`; una que ya
   está en el catálogo conserva su carpeta. Sin identidad, no hay colección nueva. Python y el dorado sin cambios.
6. **«Trabajar aquí»** (`918a53f`): `suite_lease` llama `lease_take`, `lease_release` y `leases` del motor `suite`.
   En Proyectos, con el agente corriendo, el menú ofrece «Trabajar aquí» o «Dejar de trabajar aquí» y el resumen
   dice quién trabaja el proyecto. `tests/suite_lease.rs` con `nu9ve agent serve` real en QA.

**Aceptación en ventana** (2026-11-23, sandbox con el agente de QA dentro de su `HOME`; `45b47fd`):
- Ajustes → Suite: «The agent is not installed» → «Install the agent» → «installed but not running · 0.2.2»
  (`agent.json` de QA con `installed_by: nuun`; `~/Library/LaunchAgents` con el mismo hash antes y después; el
  agente de la M1 igual) → con `nu9ve agent serve` de QA, «The agent is running · 0.2.2».
- Discos: el nombre sale del `device.json` que creó el agente («Mac 54dc»); «Guardar nombre» lo pasó a «M-QA» con el
  mismo `device_id`, y `nu9ve agent status` lo vio.
- Proyectos → «prueba» → «Work here»: el resumen dice «You work here» y `leases` del agente tiene `here: true`;
  «Stop working here» lo quitó.
- `nu9ve agent publish` escribió `catalog/nuun.json` de la nüün abierta (1 proyecto; 0 datasets porque los discos
  de prueba no han publicado su índice).
- Corregido en la misma entrega: el sandbox no fijaba las variables de QA del agente (instalar habría registrado
  un LaunchAgent real), «Arrancar» aparecía con un agente de QA, y la app mandaba SIGTERM sin dar tiempo a
  `rpc-serve` de borrar su registro (ahora cierra stdin y espera hasta 0,5 s; comprobado: el registro se va).
- Observado: la clave de un proyecto es su id local en minúsculas, que en el catálogo es un UUID
  (`43788647-…`), no una clave legible como `baches`. Elegir claves de suite legibles queda para F1 (data §2).

Pendiente: Windows (sin named pipe, no se registra), la colección Agentes (`storage_collections`) en
`data_catalog`, el rechazo de un cliente de otro usuario (sin probar: hace falta otro usuario), aceptación en
ventana, y [notas para el core](#notas-para-la-sesión-del-core-f1).

## Sin datos personales en el repo · 2026-11-26

El código ya no trae perfil, país ni ciudad por omisión. `plan`, `save`, `save_capture_tag(s)` y la CLI toman lo que diga la petición y, si no, los `defaults` de la biblioteca. Si ninguno lo dice, el plan falla con `defaults_required`, igual en Python y en Rust (caso `no_defaults` del dorado). La lectura `defaults` responde `{}` en una biblioteca nueva, y la app arranca con perfil, país y ciudad vacíos hasta leer los guardados. El cierre ya no trata distinto a un perfil por su nombre: lo propio de cada perfil vive en `closure-profile:<id>`.

La configuración del importador antiguo tiene valores neutros, como [config.example.json](../config.example.json). Los discos, carpetas y nombres de tarjeta de cada persona van en `config.local.json`, ignorado por git, o en variables `NU9VE_*`. En la M1 se escribió ese archivo con los valores que antes estaban en el código, así que nada cambia ahí. La biblioteca real ya guardaba sus propios `defaults` y no tiene proyectos del perfil que tenía la regla especial; se leyó en sólo lectura y no se tocó.

Pruebas, fixtures y documentos usan nombres neutros: `canal-a`, `canal-b`, `blog`, `estudio-a`, «Ana», `oaxaca` y `TZ=America/Phoenix` (mismo desfase, sin horario de verano). Las rutas personales de los documentos pasaron a `~/`. El dorado se regeneró con Python 3.12. Cambiaron los parámetros de los planes y, por eso, sus `digest` e `id`; los planes son iguales.

**Evidencia.** Python 421 (una prueba nueva de los valores por omisión), Rust 217 con los diferenciales, Swift 32, `engine_golden.py --check`, `sync-core.sh --check`, `check-boundary.sh`, fmt, Clippy y `git diff --check`.

Los nombres de disco también son neutros en código, pruebas, maquetas de QA y documentos: `EDICION` (trabajo), `VIAJE` (segundo SSD de trabajo), `SONIDO` (audio) y `MEDIA7`, `MEDIA8` y `MEDIA9` (respaldos). Conservan el orden alfabético de los anteriores, y el dorado regenerado es idéntico salvo los nombres. Ninguna lógica dependía de ellos. La app ya no nombra un disco concreto: el flujo de audio dice «Disco de audio» y Ajustes, «el respaldo y el disco de trabajo».

**Queda.** La bitácora histórica nombra proyectos reales. El historial de git conserva lo anterior. Instalado como `3becf7b297ae`.

## Perfiles y acumulados · 2026-11-25

[Informe para el core y nove](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/suite-reports/suite-report-2026-11-25-profiles-accumulations.md). Core vuelto a fijar de `1d11d30` a `f267022` en un cambio propio ([`vendor/nu9ve-core.paths`](../vendor/nu9ve-core.paths)): suma `rust/nu9ve-profiles`, `rust/nu9ve-bench` y sus ayudantes y ejemplos de Python. Las versiones menores de `nu9ve-artifact-v1` (PDF y documentos) no tocan a nüün. La de `nu9ve-registry-v1` (`profile_id`) sí: el registro del motor `nuun` lleva ahora `library` (su catálogo) y `profile_id` (el perfil de omisión, sólo si ya tiene su entrada `nuun` en `profiles.json`).

1. **Perfiles en esta Mac** ([nu9ve-profile-v1](../vendor/nu9ve-core/contracts/nu9ve-profile-v1.md)). [`suite_profiles.rs`](../engine/crates/nuun-media/src/suite_profiles.rs) usa el crate del core. `suite_profiles` (lectura) lista perfiles, tipos, apps y bibliotecas, y qué perfiles creativos de nüün faltan. `suite_profiles_register` (escritura, pide `confirm: true`) agrega la entrada `nuun` con `upsert_app_entry`. Si el perfil ya existe (lo creó nove), sólo agrega su entrada y el nombre de nüün como alias (`estudio-a`). Crea los que faltan: `canal-a` como `person` y los demás como `team`. Nunca reescribe la entrada de otra app. La biblioteca de nüün es su catálogo, igual para todos sus perfiles. Bajo QA sólo se usa `NU9VE_PROFILES_FILE`. Pruebas: archivo inexistente, archivo de nove con `canal-a`, Rust y Python escribiendo a la vez, y un archivo inválido que no se toca ([test_suite_storage.py](../tests/test_suite_storage.py) y unitarias de Rust).
2. **Acumulados en disco**, fase 1 en sólo lectura ([diseño](features/storage-map.md#acumulados)). Las reglas son datos ([`rules.json`](../engine/crates/nuun-media/src/accumulations/rules.json)): Rust `target/`, `.next`/`.turbo`, `node_modules`, entornos y `__pycache__` de Python, SwiftPM y DerivedData, empaquetado, git, modelos, `~/Library/Caches`, Docker y respaldos de apps (`nove-update-backups/<fecha>`, `nu9ve/app-backups`). Cada hallazgo trae tamaño en disco, último uso, repo y su actividad, sesiones de agentes del proyecto, app y perfil dueños, si se regenera y su costo. El plan agrupa por tipo y pide dos confirmaciones para lo que no se regenera. Los discos se agrupan por volumen, con un aviso de casi lleno y un umbral del interno configurable. Las bibliotecas de `profiles.json` nunca son un hallazgo. CLI: [`scripts/suite_storage.py`](../scripts/suite_storage.py).
3. **Datos de la suite.** El escaneo más nuevo es el dataset `storage-accumulations` en `data_catalog`: `table`, `personal`, `copied`, con `revision` = escaneo y hash. `data_export` entrega su NDJSON (`ready`), una fila por hallazgo con `scanned_at`. Se guardan los últimos 26 escaneos en `<catálogo>/accumulations/`.
4. **Benchmarks** ([nu9ve-bench-v1](../vendor/nu9ve-core/contracts/nu9ve-bench-v1.md)). [`scripts/engine_bench.py`](../scripts/engine_bench.py) escribe en `bench/nuun.ndjson`, ignorado por git, con el ayudante del core. Mide seis lecturas del dorado en Python y en Rust, con `response_equal`, y el recorrido de un árbol de fixture: `storage_scan` en Python, unos 8 400 archivos/s, y acumulados en Rust, unos 146 000. El soak hace 2 000 lecturas del catálogo en un `rpc-serve` vivo: 0 B/iter con un límite de 4 096. Desde F6 corre en el gate ([`tests/test_engine_bench.py`](../tests/test_engine_bench.py)), y `engine_bench.py copy` mide la copia y su revisión. No usa `snapshot` porque pregunta por los discos montados.

5. **Exportar conversaciones a pedido de nove** (U1 de `nuun-conversations-compat.md` en nove). El socket de la suite anuncia `conversations_export_working_v1`. `conversations_export_working` arranca en segundo plano la copia de trabajo que la persona ya decidió en Ajustes → Conversaciones (el mismo disco y colecciones con `decided_at`; cualquier otra cosa es `confirmation_required`) y responde `run_id`. `conversations_export_status` dice cómo terminó. Sólo mientras la app tiene abierto su `rpc-serve`, como antes. El formato de la copia (`working.json`) no cambió: el contrato de compatibilidad sigue vigente tal como lo lee nove. La separación del sello de origen y de destino que propone sigue pendiente.

**No hecho:** copias en GiB/s en el bench (falta un caso de copia sobre fixture), la fase 2 (Papelera, recibo y medir lo liberado), leer las sesiones de agentes de nove (`agents:summary:sessions` por `suite_data_catalog`; hoy se usa el mtime de `~/.claude/projects/<ruta>`), U1 probado contra un nove real y aceptar la ventana. `check_localization.py` falla con 111 claves sin inglés. Ya fallaba antes; esta entrega suma las suyas. En la raíz de QA (`NU9VE_SANDBOX`) `HOME` es el de esa raíz; la app instalada usa el real.

## Discos de trabajo y conversaciones · 2026-11-23

[Diseño](features/suite-disks-flows.md) de los cuatro flujos pedidos (copiar entre discos de trabajo, respaldo de
conversaciones por dispositivo, sugerencias al conectar, otras Macs por el agente) y sus decisiones abiertas.

1. **Copias entre discos de trabajo** ([contrato](contracts/suite-work-copy-v1.md)): `volume_apps`, `work_copy_plan`,
   `work_copy_apply` y `work_copies` en el motor Rust, por `rpc`. Lee los índices de las demás apps del origen y
   guarda copias exactas de sus archivos en `.nu9ve/apps/nuun/copies/<id>/` del destino; recibo `nuun-work-copy/1` en
   los dos discos. Pruebas con discos de mentira (marcadores y seriales de fixture, `HOME` y catálogo temporales):
   copia con fechas conservadas, interrupción y reanudación, adopción de lo idéntico, conflicto, rol `archive`,
   rutas reservadas y disco cambiado entre revisión y copia. Sin ventana todavía; sin prueba física.
2. **Conversaciones por dispositivo** ([contrato](contracts/suite-conversations-v1.md)): `conversations_settings`
   (decisión explícita por colección y, aparte, para la copia de trabajo, con fecha), `conversations_status`,
   `conversations_backup_plan`/`_apply` y `conversations_run` (`now`, o `due` sólo en modo automático). Respaldo como
   colección viva con `include` (sólo historial; enlaces saltados y contados) en
   `004_datos/conversaciones/<colección>/<device_id>/`, recibo `nuun-conversations-backup/1` y copia de trabajo
   verificada `nuun-conversations-working/1`. Pruebas: 2 unitarias con un `HOME` de mentira (credenciales, ajustes,
   cachés y SQLite de Codex no salen; versión al crecer una sesión; nada a un `archive` como copia de trabajo).
3. **QA de punta a punta** (2026-11-23, raíz de QA propia con `NU9VE_*`, `HOME` y catálogo aislados; imágenes
   dispersas QA-MEDIA exFAT, QA-EDICION HFS+ y QA-VIAJE exFAT montadas): `suite_register_volume` en las dos de trabajo;
   `volume_apps` leyó el índice de nove; `work_copy_plan`/`_apply` copiaron 2 archivos con SHA-256 y fecha iguales,
   el recibo es el mismo en los dos discos y la copia exacta de `inplace-v1.json` coincide; EDICION sin
   `.nu9ve/apps/nove`. Respaldo de `claude-code` y `codex` a QA-MEDIA con su copia de trabajo en QA-EDICION; sin
   credenciales ni cachés; `due` pasó a falso. El sandbox de otra sesión (5 imágenes montadas) no se tocó.
4. **Sugerencias al conectar** (diseño §3): `suite_suggestions` (lectura) propone `work_copy` cuando una raíz de
   otra app en un disco de trabajo falta en el otro y ningún recibo la trajo, `conversations_backup` cuando una
   colección decidida está vencida y su MEDIA está conectado, y `conversations_working` cuando la copia de trabajo
   quedó atrás del último respaldo. Nunca en modo manual. `suggestions_dismiss` guarda «no volver a preguntar» por
   disco y flujo. 2 unitarias. Sin ventana todavía.
5. **Decisiones** (el usuario, 2026-11-23): las seis del diseño, como se propusieron.
6. **Ventana** (Swift): Inicio → «Discos conectados» muestra las sugerencias con «Ahora no» (hasta el siguiente disco
   que llegue) y «No volver a preguntar»; Discos → «Copiar al otro disco…» abre la hoja de copia (raíces de otras
   apps del origen, «Otra carpeta…», plan revisado, «Copiar y verificar», recibo); Ajustes → Conversaciones (disco de
   respaldo, colecciones con confirmación explícita, cuándo, copia de trabajo, «Respaldar ahora»). En modo automático
   la app respalda lo vencido al llegar un disco, con la app abierta (sin LaunchAgent). Swift 32/32; 62 cadenas
   nuevas en inglés (siguen faltando 56 de antes, de F0 y otras).
   **Aceptación en ventana** (2026-11-23, app de desarrollo en el sandbox con discos de mentira QA-MEDIA, QA-EDICION y
   QA-VIAJE y `HOME` de prueba): Inicio mostró las dos sugerencias; «Revisar copia…» → plan de 2 archivos (42 KB,
   proyecto subaereo, índices de nove) → «Copiar y verificar» → recibo en los dos discos, y la sugerencia
   desapareció. Ajustes → Conversaciones: activar Codex pidió confirmación; «Respaldar ahora» escribió
   `004_datos/conversaciones/{claude-code,codex}/<device_id>/` y quitó «Toca respaldar»; Inicio quedó «Todo al
   día». Corregido en la misma entrega: «Cerrar» de la hoja cerraba la ventana entera (usaba `dismiss` dentro de un
   `skinSheet`), y faltaba un indicador mientras se leen los índices. EDICION y MEDIA9 reales estaban conectados: el
   motor del sandbox los rechaza (`outside_sandbox`) antes de leer su marcador. No se instaló la app.
7. **Copiar proyecto y volver con lo procesado** (2026-11-23, para el [recorrido M1 → M4 →
   M1](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#recorrido-de-misiones-entre-la-m1-y-la-m4-pedido-del-usuario-2026-11-23)): la hoja lista los
   proyectos de nüün del índice publicado en el disco de origen; `work_copy_plan` acepta `update` (lo distinto se
   reemplaza tras verificar y la versión anterior queda en `.nu9ve/apps/nuun/copies/<id>/previous/`); la sugerencia
   `work_copy_changed` se calcula con los recibos. Prueba unitaria de ida y vuelta, con corte justo después de apartar
   la versión anterior. QA por `rpc` con QA-EDICION en HFS+ y QA-VIAJE en exFAT: proyecto «Baches» (2 carpetas, 3
   archivos) EDICION → VIAJE con fechas conservadas y sin el otro proyecto; tras «procesar» en el VIAJE (1 cambiado, 1
   nuevo) se sugirió la vuelta; sin `update` dio `destination_conflict`; con `update` reemplazó 1, copió 1 y adoptó 1;
   la versión anterior quedó apartada y no quedó sugerencia. En ventana: la tarjeta de vuelta → plan con «1 cambió y
   se actualiza» → copia verificada → Inicio «Todo al día». No se vio la lista de proyectos en ventana: el selector de
   disco es de otro proceso y no se puede manejar en segundo plano. Gate: Rust (152 en `nuun-media` y el resto),
   fmt, clippy, frontera, dorado y Swift 32/32. Sin prueba física.

### Notas para la sesión del core (F1)

- El motor `suite` de `nu9ve agent serve` no comprueba el uid del par en cada conexión (`agent/suite.rs`,
  `start`), como pide motor §9; el socket es `0600` en una carpeta `0700`, así que hoy no se nota.
- `ask_to_stop` busca el socket del agente dentro de su carpeta (`path.starts_with(dir)`), pero cuando la ruta es
  larga el socket va en `$TMPDIR/nu9ve-<hash>/suite.sock`: ahí `install` no le pediría parar por el motor.
- Intermitente previo, no de F1: `nuun-media integrations::tests::failures_stay_local_and_carry_pythons_messages`
  falló 1 de 8 corridas bajo carga (el Clipper falso agota sus 3 s).

### Pendientes físicos de F0

Los corre el usuario. Ninguno escribe en el disco salvo donde se dice.

**MEDIA9 en Windows** (cotejo del segundo factor, `nu9ve-volume-v1` §3 y §13.1):

1. En el PC, con el repo al día y el motor compilado (`cd engine && cargo build -p nuun-engine`, en Git Bash).
2. Conectar MEDIA9 y anotar la letra (p. ej. `E:`).
3. En PowerShell: `vol E:`. Anotar el número de serie, `XXXX-XXXX`.
4. En Git Bash, con un estado aparte para no tocar el catálogo del PC:
   `NU9VE_MEDIA_HOME="$TEMP/nuun-f0" NU9VE_DEVICE_FILE="$TEMP/nuun-f0/device.json" engine/target/debug/nuun-engine rpc <<< '{"id":1,"method":"suite_adopt_volume","params":{"root":"E:\"}}'`
5. Esperado: `state` `ok`, `dataset_count` 7 666, 23 proyectos, el snapshot `verified` y la raíz `disk` en `ok`. Como `fs.os` del marcador es `macos`, el serial de Windows no se compara con el de la Mac (§5.6).
6. Mismo comando con `"method":"suite_observe_volume"`: `current_fs.serial` debe ser lo que dio `vol`. Recuerda ese serial en `$TEMP/nuun-f0/suite-volumes/`, lo único que escribe y fuera del disco. Repetirlo debe dar `ok` otra vez.
7. Anotar aquí el serial, el estado y si el disco se montó con otro nombre.

**Otra Mac (M4)** (adopción en una máquina sin el catálogo de la M1). Nada escribe en los discos:

1. En la M4, `git pull` de `n-creator-utils` y build con `scripts/install_media_app.py` (o
   `scripts/sandbox.py open --app` para no tocar la nüün de la M4). El bundle trae `backend/nu9ve`.
2. Ajustes → Suite: anotar el estado del agente. Si dice «no está instalado», decidir:
   - **Sin agente** (F0 tal cual): Ajustes → Discos, escribir «M4» y «Guardar nombre». nüün crea
     `~/Library/Application Support/nu9ve/device.json` con un `device_id` distinto de `5577236d…`.
   - **Con agente**: «Instalar el agente» (instala `nu9ve` con su LaunchAgent `xyz.nu9ve.agent`). El agente crea
     `device.json`; nüün sólo lo nombra («M4» en Ajustes → Discos). Si el agente no corre, «Arrancar».
3. `cat ~/Library/Application\ Support/nu9ve/device.json`: `device_id` nuevo, `name` «M4», permisos `0600`.
4. Antes de adoptar: `shasum -a 256 /Volumes/MEDIA9/.nu9ve/volume.json /Volumes/MEDIA9/.nu9ve/apps/nuun/index.json`
   (y lo mismo en EDICION).
5. Conectar MEDIA9 y luego EDICION. Ajustes → Discos → «Adoptar este disco…» con cada raíz. Esperado:
   - MEDIA9: 7 666 archivos en 27 grupos, 23 proyectos, snapshot del catálogo verificado, estado `ok`;
   - EDICION: 1 960 archivos en 3 grupos, 3 proyectos, sin snapshot;
   - mismo sistema que el que registró y mismo serial, así que `ok` y no `suspect`.
6. Repetir el `shasum` del paso 4: debe ser igual.
7. Con el agente corriendo, opcional: `~/Library/Application\ Support/nu9ve/agent/nu9ve agent status` muestra la
   huella de la M4, que se compara con la de la M1 para emparejarlas (lo decide la persona).
8. Anotar aquí la versión de macOS, el estado del agente, el nombre con que montó cada disco y cualquier aviso.

**M4, paso 1 hecho (2026-11-24):** Mac mini M4, macOS 26.5.2. Build `85846cc19649` (la misma fuente que la M1) en
`~/Applications/nuun.app`, firmada con el certificado Apple Development del equipo y hardened runtime;
`codesign --verify --deep --strict` pasa, Gatekeeper la rechaza (esperado: no es Developer ID ni está notarizada).
Python externo de miniforge; Rust 1.99.1. Por falta de espacio en el disco interno, `engine/target/release` y
`.build/arm64-apple-macosx` apuntan a `/Volumes/SUBSSD/.dev-build/`. El VIAJE se reformateó como **SUBSSD en APFS**
(antes exFAT): sustituye al VIAJE en el [recorrido M1 ↔ M4](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#recorrido-de-misiones-entre-la-m1-y-la-m4-pedido-del-usuario-2026-11-23).

**Discos en la M4:** SUBSSD es el único destino en el catálogo local de la M4 (`work`, prefijo `001_proyectos`). EDICION y SUBSSD están montados con marcador `work`. El EDICION publica un índice de nüün con tres proyectos y se puede elegir en la hoja de copia. MEDIA sigue ausente. [Registro, copia y sugerencias](features/suite-disks-flows.md#permiso-registro-local-y-marcador-portable).

**Primera copia física Subaéreo:** el usuario completó en ventana EDICION → SUBSSD (`029dc7b0-57a3-4e2f-ab3a-30914a4f9069`). Recibos idénticos en ambos discos. Una lectura independiente de SUBSSD verificó los 2.702 archivos (2.616 JPG, 86 DNG) y el hash del manifiesto. Se copiaron 672 y se adoptaron 2.030. Alcance `001_proyectos/atlas-subaereo/misiones/2026/11`. Atlas apunta a SUBSSD. La primera selección incluía la carpeta mensual del índice. El mapa y el historial quedaron fuera de ese plan. La copia complementaria `4776d90d-da50-466a-b55b-ed1dd6366945` trasladó `units.ndjson`, `history.json` y `changes.ndjson`. Se verificaron los tres hashes y las tres versiones conservadas, y el lector de Atlas confirmó que los 2.616 JPG tienen mapa y captura en el historial del SUBSSD. El código actualizado añade los tres archivos al elegir la carpeta de proyecto en la hoja de copia. De 21 exports candidatos en Descargas, 4 hashes ya están en el registro de EDICION y 17 requieren cotejo al incorporar con MEDIA.

**Export físico de conversaciones sin MEDIA:** el motor nuevo exportó en la M4 a SUBSSD y copió a EDICION (`48c95987-2081-4e15-bb8a-525a1bb0377c`). Verificados en EDICION con lectura SHA-256 independiente contra los manifiestos: 1.941 archivos Claude Code, 573 Claude Desktop y 373 Codex, más tres manifiestos. Cero archivos cambiaron durante la lectura. Recibo idéntico en los dos discos. [Uso desde nüün y nove](features/suite-disks-flows.md#reunir-los-historiales-de-m4-y-m1-en-edicion).

**Build de desarrollo `a8b77aa47ce9`:** compilada y firmada con Apple Development en `dist/Nuun-m4-conversations-20261124-035131.app`, con el export a pedido y el progreso compartido en la hoja de copia. Verificación estricta de firma, compilación Swift release y seis pruebas enfocadas de Rust pasaron. El aviso de `rust-objcopy` por `libLLVM.dylib` ya aparece al compilar y no impidió producir los binarios. La app anterior sigue abierta. Pendiente instalar y validar las dos pantallas con datos de QA.


## Límites conocidos (vigentes)

1. El digest del plan no está autenticado. Desde el 6 dic, `apply` del cierre ya no confía en el hash del plan para el respaldo: lo hashea antes de retirar ([detalle](contracts/project-closeout-v1.md#planear-con-recibos-verificar-al-procesar--2026-12-06)); el retiro simple sigue comprobándolo por archivo. Los jobs no tienen owner/lease, así que uno matado parece activo.
2. Los snapshots SQLite guardan decisiones humanas, pero no hay retención automática ni restauración completa desde la app. La recuperación por recibos no es un respaldo completo del catálogo.
3. Clipper: relink/ACK adoptados por CLI/TUI; faltan leases de consumidor y aceptación cruzada amplia. Final Cut queda fuera.
4. Sin firma Developer ID ni runtime portable en Mac. En Windows la ventana planea, respalda, pausa y reanuda con el motor de Rust, pero sólo se probó con carpetas locales en NTFS: nada con una tarjeta ni un disco USB reales, y nunca se liberó una tarjeta desde Windows. La relectura de verificación evita la caché (11 nov), probado sólo en NTFS. Linux no validado.
5. La CI de GitHub ([`checks.yml`](../.github/workflows/checks.yml)) comprueba la copia fijada, Python, el dorado, el motor en Mac y Windows y Swift, pero **sólo corre a mano** (`workflow_dispatch`, decisión del usuario del 2026-11-16): un push no la dispara. La evidencia de la tabla es local a macOS; falta confirmar el resultado de Windows en una corrida manual. Hay un `.gitlab-ci.yml` viejo (25 oct) sin Rust; no se usa ([B2](https://github.com/nu9ve/core-history/blob/29daad8/docs/audits/fable-audit-2026-11-10.md#b2--no-hay-ci-y-el-diferencial-nunca-ha-corrido)).
6. La paridad Rust ↔ Python se mide desde el 11 nov (dorado y sombra), sólo para lo portado y sólo en lecturas sobre el catálogo real; las escrituras sólo en fixtures. Lo nuevo entra en Rust por decisión del usuario ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#motor-en-rust--ruta)).
7. ~~En un checkout limpio, `sync-core.sh --check` fallaba por tres fixtures del manifiesto que Git excluía con `bench/` en `.gitignore`~~ **Corregido el 2026-11-26:** la regla es ahora `/bench/` (sólo el registro local de `scripts/engine_bench.py` en la raíz) y `chart.csv`, `chart.png` y `atlas.ndjson` de la copia fijada quedan en git.

Esta página no autoriza operaciones sobre media real. Las pruebas automáticas usan fixtures temporales; cada corrida física es un plan revisado que el usuario pide.

## Entregas recientes

### Guardado de escenas · 2026-12-08

`be5446d` corrige el cierre de SwiftUI al retirar el editor tras escribir. Reproducido con la build anterior y agente simulado. Con la corrección, Guardar devuelve al catálogo con los estados escritos y Cancelar también devuelve al catálogo. Swift 124 en verde. Build firmada `6f1340790856` instalada en la M1. En el catálogo real se confirmó que el preset anterior se conservó. Queda probar un nuevo guardado con la biblioteca real. [Editor de presets](features/home-lights.md)

### Favoritos, vista del Launchpad e interruptores · 2026-12-08

Inicio muestra una sola sección Luces con insignias de pad y el nombre de la selección MIDI. La réplica 8 × 8 permanece centrada en Luces expandida. «Configurar escenas» gestiona favoritos de nüün, permite fijar una escena de Hue y abre el editor de presets de la suite. Los interruptores se confirman en el mismo pad que los selecciona; rojo en la esquina cancela. Swift 124 en verde, incluidos los favoritos de la app y los dos estados de confirmación. En la M1 se comprobó en ventana la sección única de Inicio, Luces expandida y el catálogo con controles para fijar escenas. Pendiente la confirmación con el Launchpad y los focos reales. [Diseño](features/home-lights.md#control-de-luces-desde-el-launchpad)

### Vista expandida de Luces y color confirmado · 2026-12-08

Luces expandida ocupa el contenido de la ventana. «Poner al día» y su pie salen de esa pantalla y ceden el Launchpad. Rojo vuelve de un foco a Luces y después a Inicio. Los controles visibles muestran porcentaje de brillo, temperatura en kelvin, color y encendido. La franja inferior se identifica como Launchpad. Al confirmar CIE xy la app usa la misma conversión a sRGB que el agente, incluido el rojo de Hue que se veía naranja tras el evento. Pasaron 123 pruebas Swift, incluidos la confirmación de Hue y el mapa expandido. Instalada `d6a9d82471b9`. [Diseño](features/home-lights.md#control-de-luces-desde-el-launchpad)

### Brillo global y escenas en Inicio · 2026-12-08

Los pads `8·3` a `8·6` apagan o ajustan todos los focos alcanzables al 50, 75 o 100 %. `7·8` abre Escenas, con Cálida, Neutra, Fría y presets propios. El selector individual conserva el encendido y el brillo al cambiar color o temperatura. Core `539a48d` incorpora el agente 0.6.3, que conserva el brillo cuando una escena enciende un Hue o Kasa con color. Si sólo conoce el mínimo de reposo, usa 50 %. Swift 121 pruebas, incluidos los controles en las dos marcas y el color sin encendido. Core 82 pruebas, Clippy y ejemplos del contrato en verde. Instalada `1d96b1d9bfca`; falta probar los gestos con luces reales. [Diseño y aceptación](features/home-lights.md#control-de-luces-desde-el-launchpad)

### Selector de 16 colores del Launchpad · 2026-12-08

Al elegir un foco desde Inicio, la selección de luces toma temporalmente las filas 3 a 6. Un foco a color muestra 16 muestras en las dos primeras filas del selector, con los demás ajustes admitidos debajo. Durante la selección se suspenden los comandos de Inicio, incluidos «Poner al día» y los pendientes. Un toque aplica y restaura el mapa de Inicio; rojo vuelve sin aplicar. Instalado en la M1 como `b88fe55a4b59`. Swift 120 en verde, incluida la prueba del agente falso que coteja las 16 muestras, las dos pulsaciones y el retorno de los pendientes. [Diseño y aceptación](features/home-lights.md#control-de-luces-desde-el-launchpad)

### Luces de Inicio desde el Launchpad · 2026-12-08

Inicio muestra al pie las asignaciones de luces de la fila 7 cuando el Launchpad tiene la página de nüün y el recorrido está cerrado. Cada foco expone sus capacidades declaradas y los presets aplicables. Las escenas nativas se ofrecen en la entrada de su habitación. Seleccionar un foco sólo abre sus opciones, el rojo vuelve y aplicar devuelve el foco al listado. La fila se apaga al pasar a otra vista o proceso. [Diseño y aceptación física](features/home-lights.md#control-de-luces-desde-el-launchpad)

Los agentes de prueba cubren la selección, la pérdida de página, la cesión al recorrido y el destino de los cambios por foco. Rust del workspace: 379 en verde y 24 casos funcionales de `--ignored`. Swift: 119 en verde. Localización inglesa completa. Instalado en la M1 como `3391f375500f`. La firma pasó `codesign --verify --deep --strict` y la app escribió las ocho asignaciones al abrir. Falta probar la fila 7 con las luces y el Launchpad reales. Python: 72 de 76 en verde. Las cuatro integraciones con Clipper reproducen el mismo fallo de digest del perfil en `8737ea1` con el checkout de Clipper de esta máquina.

### Core `da1c0f5` y el agente 0.6.1 · 2026-12-08

Core fijado en `da1c0f5` (`124cebf`). El agente pasa a 0.6.1: `nu9ve-surface-v1` §7.1 (la vida del aparato con y sin agente) y argumentos objeto para la app que pida `object_arguments`. nüün no pide esa capacidad, así que su catálogo y sus estados no cambian. `vendor/nu9ve-core.paths` suma `rust/nu9ve-surface`, el cliente en Rust que `nu9ve-mcp` nombra en sus pruebas. No toca Swift ni el motor.

Evidencia: Rust con fmt y Clippy en verde, 379 pruebas y 26 ignoradas, y `--ignored` 26 de 26; Swift 116; Python 76; `check_localization.py` sin faltantes; `sync-core.sh --check` al día. Las pruebas propias de `nu9ve-mcp` no corren aquí: no es miembro del workspace (las corre el core). Instalada en la M1 (`c4878848b6af`) y abierta: el agente se actualizó solo a 0.6.1 y corre. El 8 dic el usuario confirmó el recorrido con Launchpad, una SD y Stalker grabando. [Bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/2026-12-08-recorrido-launchpad.md)

### Captura del README y Apariencia por línea de comandos · 2026-12-08

`docs/images/nuun-compacto.png` vuelve a salir de la ventana real con `--qa-simple` y el motor de fixture (MEDIA y EDICION en una carpeta temporal; nada de discos personales). Muestra Flujo como es hoy, con los destinos abiertos sobre el plan; el texto alternativo del README dice eso. Pasos en [desarrollo](development.md#capturas-del-producto).

Con `AppearanceRecord`, los argumentos de QA `-skin`, `-appearance` y los demás nombres viejos sólo contaban en el primer arranque. Ahora ganan sobre el registro durante esa ejecución y nunca se guardan (`NuunAppearance.withArguments`, con su prueba). Swift 116.

### Las piezas Swift del core y core `2b7f026` · 2026-12-08

nüün tenía copias propias de piezas que el core ya ofrece. Ahora usa las del core, todas ya en la copia fijada:

- **Core `2b7f026`.** `nu9ve-usage-v1` y el agente 0.6.0 con `models_v1`; `vendor/nu9ve-core.paths` suma `rust/nu9ve-models`, que el agente pide. No toca Swift.
- **`Scanlines` y `SkinCard` con `\.skinSurface`** (NuMacShell). Las líneas de Terminal y las tarjetas de Ajustes → Apariencia son las del core; el marco de la tarjeta sale de la ventana. La tarjeta de Gótico pierde la viñeta de vela que le ponía nüün: el core no la dibuja.
- **`Nu9veButtonStyle` y `Nu9veTextFieldStyle`** (Nu9vePeriod) en lugar de `CreatorButtonStyle` y `CreatorTextFieldStyle`, con `\.skinControls` en la raíz. Son el mismo dibujo; el bisel de Windows 9x ahora toma los colores de los roles («Con tu color») en lugar de los grises fijos.
- **`AppearanceRecord`** (Nu9veTheme). Apariencia se guarda en una sola clave, `appearance.v1`, en JSON canónico ([`AppearanceStore.swift`](../native/Nuun/Sources/NuunCore/AppearanceStore.swift)). Al primer arranque se arma desde las claves viejas (`appearance`, `skin`, `accentHue`, `accentSaturation`, `accentBrightness`, `era` e `icon`): un valor que falte o no se entienda toma el de nüün sólo en su campo. Las claves viejas quedan intactas, así que una build anterior abre con el mismo aspecto. El color se guarda como `#RRGGBB`; los deslizadores conservan su posición exacta mientras se mueven. Lo leen la ventana, Ajustes, el ícono, el color del Launchpad y QA.
- **`Nu9veNotify`.** «Tarjeta detectada» y el fin de una acción pasan por la cola del core ([`Notices.swift`](../native/Nuun/Sources/Nuun/Notices.swift)): 30 por hora, nada de más de 12 h, reintentos, texto limpio de rutas completas y caracteres de control, y el permiso pedido al salir la primera copia. Con nüün al frente no se manda nada (§2); antes la tarjeta avisaba igual. Un clic en una tarjeta abre Ingreso, y en una acción, Actividad.
- **`ShellSnapshot`** en `QASnapshots.swift`: las capturas de QA escriben el PNG con el core. La espera para que las vistas carguen sigue siendo de nüün.

Evidencia: Rust con fmt y Clippy en verde, 379 pruebas y 26 ignoradas, y `--ignored` 26 de 26; Swift 115 (4 nuevas de la migración de Apariencia); Python 76; `check_localization.py` sin faltantes; `sync-core.sh --check` al día; `swift build -c release` en verde. No se abrieron ventanas de QA. Falta a mano: que tu skin y color sigan iguales al abrir la build nueva, las tarjetas de skin, los botones en cada skin, y que lleguen los avisos de tarjeta y de fin de acción con nüün en segundo plano. Las capturas del producto pueden haber quedado viejas.

### El empaquetado revisa Pillow y fontTools antes de compilar · 2026-12-08

Instalar la app falló varias veces al final de la build porque el `python3` usado (el `.venv` o el de Xcode) no tenía Pillow ni fontTools, que pide el `make-icons.py` del core. Ahora `build_media_app.py` e `install_media_app.py` lo revisan antes de compilar, junto con `rsvg-convert` y `magick`, y si falta algo se detienen en menos de un segundo diciendo qué falta y qué `python3` del PATH sí lo tiene. Nota en [operaciones](operations.md#app-de-desarrollo-y-launcher).

Evidencia: con `/usr/bin/python3` el instalador se detiene en 0.4 s y propone el de Miniforge; con el `.venv`, lo mismo; con el de Miniforge no reporta nada. `test_media_install` 8 en verde (3 nuevas) y Python 76 con `TMPDIR` físico.

### Discos: un solo «Analizar» para el mapa y los acumulados · 2026-12-08

En Discos había cuatro botones para dos pasadas de sólo metadatos: «Actualizar» medía el disco, y «Escanear» en la hoja de Acumulados y «Volver a medir» en el detalle buscaban acumulados. Era fácil tener el mapa de un día y los acumulados de otro. Ahora «Analizar» (`Model.analyze()`, [`DisksView.swift`](../native/Nuun/Sources/Nuun/DisksView.swift)) mide el disco en pantalla y después busca acumulados. Con el disco desconectado o un escaneo ya en curso sólo busca acumulados, y si el escaneo se cancela o falla no sigue. «Volver a medir» se quitó; «Comprobar» queda aparte, con una ayuda que dice que lee contenido y puede tardar horas. Diseño en [storage-map](features/storage-map.md#cuándo-se-escanea).

Evidencia: `swift test --package-path native/Nuun` 111 en verde y `check_localization.py` sin faltantes. Instalado en la M1 (`fbe416fa6ecf`); falta probarlo en la ventana con un disco real.

### MCP sobre `nu9ve-mcp-server` y `note` en `show_in_app` · 2026-12-08

- Core fijado en `9ea23bd` (`WindowChromeBridge` vuelve a escuchar la ventana tras rehacerse el frame view).
- [`mcp.rs`](../engine/nuun-engine/src/mcp.rs) ya no tiene bucle propio: registra sus ocho lecturas (nivel Leer) y `show_in_app` (Mostrar) en `nu9ve-mcp-server`. Quedan en nüün las herramientas, las páginas de la biblioteca, los `*_untrusted` y la URL de Mostrar. Lo que ve un cliente distinto, según el contrato: `ping` responde antes de `initialize`; los mensajes de `-32602` dicen el motivo («Invalid arguments: missing asset_id»); una petición inválida devuelve su `id`; las anotaciones son `readOnlyHint: true` y `openWorldHint: false`, sin `destructiveHint`; hay lotes; una línea de más de 1 MiB es `-32600` y la sesión sigue (antes la cortaba a los 16 MiB); una respuesta de más de 200 KiB es `output_too_large`. Las respuestas de las herramientas no cambian. El golden del MCP (`media-answers.json`) se puso al día con esas diferencias, revisadas una por una.
- `show_in_app` acepta `note` (MCP §2.1) en cualquier vista, de 300 caracteres como mucho y visible. La app la valida en `ShowRequest` y la muestra tal cual en una barra «Nota del agente» arriba de la vista, con ×; una petición sin `note` la quita. Pruebas en Rust, Python (con un `open` falso) y `ShowRequestTests`.
- Prueba de humo en sólo lectura con el catálogo de la M1: la página de 50 assets pesa 63 KB; una de 200 (244 KB) da `output_too_large`, y la descripción de `media_library_search` lo dice ([mcp.md](mcp.md#el-bucle)).
- Instalado en la M1 (`cd31374e2850`). Sin probar a mano: la barra de la nota en ventana y el MCP con Claude Code.

### Core `d137ff2`, `slug_checked` y `nu9ve-probe` · 2026-12-08

- Core fijado en `d137ff2` (44 commits después de `0ef9e1f`). `nu9ve-mcp` ya monta su servidor sobre `nu9ve-mcp-server`, así que esa ruta entra en `vendor/nu9ve-core.paths`; también `nu9ve-probe`.
- `rules::slug` es ahora `nu9ve_fs::slug_checked` (la misma regla: 160 caracteres, NFC y los mismos cortes); los errores conservan `invalid_tag` y sus mensajes. `unicode-normalization` deja de ser dependencia directa del motor (llega por `nu9ve-fs`).
- `layout::probe` corre ffprobe con `nu9ve_probe::probe` (entrada `file:`, plazo de 30 s, se mata al vencer). La lectura del JSON sigue siendo `probe_facts` de nüün a propósito: `MediaFacts` del core toma la fecha y la duración de los streams cuando el formato no las trae, y aparta las carátulas del ancho, y esos datos dan el nombre del archivo en el digest del plan. Diferencia menor: un ffprobe que sale con error ya no se lee aunque deje JSON.
- `storage/write.rs`: un `Ok(())` dentro de `try_for_each` necesitó su tipo de error explícito al llegar `unicode-normalization` por `nu9ve-fs`; sin cambio de comportamiento.
- Sin probar a mano: nada de esto cambia la ventana. Sin reinstalar en la M1.

### Puesta al día con la suite: core `a1453d6` y gate en verde · 2026-12-07

- Core fijado en `a1453d6` (`ed5d851`): §6.5 del motor (ocupado y vencido), versión menor de `nu9ve-commands-v1`, la ranura `actions` de `PeriodWindowBar` (nüün no la usa) y `make-icons`. Los documentos de licencias pasaron a inner-core; el enlace de [Abrir nüün](open-source.md) se corrigió.
- El gate estaba rojo antes de fijar, por cambios del 6 y 7 dic: `cargo fmt --check` (`closeout.rs`, `save_all.rs`), dos dorados `--ignored` (los renders que el cierre ya no hashea, `fafe0b7`, y `pinned`, `c15eeb0`) y 21 textos sin inglés (`check_localization.py`). Arreglado en `7933f7d` y `e74ec47`.
- MCP (`fbe9bc7`): `serverInfo` es `nuun` con la versión de la app, las `instructions` dicen que los nombres son datos y una ausencia no es cero, y un error de herramienta empieza con su código. Los nombres y rutas de discos y personas llegan bajo `*_untrusted`, limpios y acotados (300 caracteres un nombre, 1024 una ruta), con una prueba unitaria y el golden del MCP al día. `show_in_app` (nivel Mostrar) lleva la app a una vista con `nuun://show?view=…`: lista cerrada de destinos, validada en el MCP y en la app (`ShowRequest`), probada con un `open` falso y, en vivo, por el usuario con la app instalada (7 dic). `media_library_search` responde por páginas (`limit`, 50 por omisión y 500 como máximo; `cursor`; `total`): con el catálogo de la M1 la primera página pesa 130 KB en vez de 16 MB, con prueba unitaria, prueba de punta a punta y el golden al día. El lector persistente queda aplazado hasta medir con la máquina tranquila ([mcp.md](mcp.md)).
- `engine_info` de `serve` (`dc3632e`, encargo de Stalker): `project_picks` estaba en `ported` y `native` y `Nu9veEngine` rechazaba el handshake; ahora sólo en `native`, con prueba. Reinstalado en la M1 (`e06f6179caf9`).
- Sin probar a mano: nada de esto cambia la ventana.

### Stalker con proyecto va directo al plan en «Poner al día» · 2026-12-07

- El usuario asignó proyecto a las 9 sesiones Stalker desde Inicio. Aun así, «Poner al día» lo llevaba a Entrada: un paso sin plan siempre abría Ingreso y pedía «Continuar al flujo» y luego «Agregar al recorrido». Ahora, si todas las sesiones de esa carpeta tienen proyecto, Avanzar (o el verde) lee la carpeta, prepara el plan y lo agrega al recorrido. Revisar vuelve a la lista con el plan, listo para Aplicar con el resto. El botón del paso dice «Preparar plan». Si algo bloquea, la persona se queda en Ingreso donde se habría detenido a mano: una sesión sin proyecto tras leer, el SSD desconectado o un error del plan.
- El verde se apagaba al preparar un paso en Ingreso: su luz salía del recorrido (`preparing` → `off`), aunque la pulsación sí llegaba a Ingreso. Ahora se enciende como en Ingreso.
- Swift 107 en verde. Instalado en la M1 como `5a91bce319a0`. **Falta verlo con el Launchpad y con sesiones reales.**
- **Aceptado por el usuario el 7 dic** con la build `05ea075ac8a5`: las 9 sesiones se respaldaron y verificaron, el original se liberó, la copia de conversaciones a ESSD terminó, y el MIDI y el recorrido se entendieron. Quedaron dos detalles, corregidos después: al terminar, la fila de Stalker mostraba «Nombra el proyecto del lote o de cada sesión». Era el recorrido intentando prepararla otra vez con las sesiones ya liberadas; ahora sólo se prepara en Revisar y, sin sesiones, no avisa nada. El otro: la ventana de proceso tenía dos barras, la del paso con el skin y la del recorrido del sistema, que ignoraba el tema. Ahora hay una sola barra, la del skin: con varios pasos muestra el total, y el paso en curso va como texto («Paso 56 % · 7 de 64 archivos · ~3 min», «Total 78 %»). En la vista grande, la barra del paso es la de `ActionProgressScreen` del core y el recorrido queda como una línea sin barra.
- Segunda vuelta, el mismo día. El usuario lo probó: el paso seguía pidiendo una visita («Preparar "Stalker"»), luego mostraba la misma página ya lista y después volvía a la lista, sin haber decidido nada. Ahora el plan de un Stalker con todas sus sesiones etiquetadas se prepara al abrir el recorrido, igual que finales y cierres (`autoPrepared`). Revisar no cambia de pantalla y el paso aparece «Preparando» y después listo, sin visita. Si algo bloquea, el paso queda sin plan con su motivo, y visitarlo abre Ingreso como antes.

### Proyectos fijados y un solo campo de proyecto · 2026-12-07

- Cada campo donde se escribe un proyecto usa ahora el mismo componente (`ProjectPicker`): Ingreso, «Proyecto de la selección», la bandeja de Stalker en Inicio y «Proyecto que vas a liberar» en Discos. Con el campo vacío ofrece botones o un menú. Al escribir muestra coincidencias por nombre o alias, sin importar mayúsculas, acentos ni separadores; ↑/↓ y Return eligen, Esc oculta la lista. Avisa cuando el nombre es nuevo.
- Un proyecto se puede **fijar** desde Proyectos (menú «Fijar arriba»), desde el clic derecho en un botón o desde el alfiler de una coincidencia. Un fijado sale primero en todos los campos y en Proyectos, por viejo que sea su último toque; es el caso de un proyecto largo como `soundshop-tests`. Un terminado nunca se ofrece primero. Un proyecto con tres respaldos o más en tres semanas muestra su alfiler resaltado.
- El orden lo decide el motor (`project_picks`, `pin_project`; [contrato](contracts/media-library-v1.md)), no Swift. El lector persistente lo responde sin abrir un proceso por tecla (`engine_info.kept`). `serve` también lo responde, así que Stalker puede adoptarlo sin cambios aquí. Si el motor no lo tiene, la ventana filtra localmente el índice.
- Pruebas: 12 de Rust en `project_picks.rs` y la del modo en `main.rs`; workspace, fmt y Clippy en verde; Swift 107, incluido el enrutado de `kept` con el motor falso y el real. Instalado en la M1 como `8e6b9b6697a4`. **Falta verlo en la ventana**: no se abrió la app.

### La ventana de progreso no sobrevive a su recorrido · 2026-12-07

- Tras «Actualizar copia» de conversaciones, la ventana quedó en la vista de progreso con «Preparando · Cerrando» y la barra quieta. El motor había terminado en un segundo (`action-progress:31653610…`, `complete`, 4 archivos a ESSD, 09:45:13 UTC). La vista sólo dice «Preparando» sin paso actual, que es como queda el recorrido al terminar: el recorrido acabó, pero la ventana no salió de `processing`. `leaveFlowRunProcessing` sólo volvía si tenía guardado el modo anterior (`returnMode`). Ahora, sin ese modo, va a la ventana completa, y `WindowRoot` sale de `processing` en cuanto no hay un recorrido aplicando, sea cual sea la causa. No se pudo ver la ventana en vivo (se negó el acceso a la app), así que no está confirmado qué dejó `returnMode` vacío; lo nuevo cubre cualquier camino. `swift test` 107 en verde.
- La fila «Conversaciones por copiar» vuelve tras cada copia porque una de las conversaciones copiadas es la sesión de Claude Code en curso (`1c6cf7e8….jsonl`), que sigue cambiando.

### «Poner al día» sin cierres repetidos ni planes de finales viejos · 2026-12-07

- Tras completar «Poner al día», volvían a salir los cierres de `es-tiempo-de-reescribir-todo-el-software`, `buscando-baches-en-hermosillo-con-el-dron` y `la-fabula-del-dron`. Cada uno tenía dos cierres `completed` de sólo respaldo, porque sus verticales siguen sin publicar. La sugerencia de cierre (`finals_status.closure_suggestions`) sólo se callaba con `project-released`. Ahora tampoco ofrece un proyecto que ya tiene un cierre `completed` (como proyecto principal o del grupo) mientras ninguna de sus verticales esté publicada. Cuando se publica una, vuelve a salir. Prueba `a_finished_closeout_is_not_offered_again_until_something_is_published`. Con el motor de desarrollo sobre el catálogo real (sólo lectura): `closure_suggestions` queda vacío.
- El job de `03_subidos` falló con «Source membership changed» porque su plan guardado era anterior a los cierres que liberaron esos finales. Ahora `save_all_review` marca como `stale` un plan de finales cuando falta alguno de sus archivos o cambió su tamaño. El recorrido lo saca del lote y, si la carpeta aún tiene pendientes, lo prepara de nuevo antes de Aplicar. Si se vuelve viejo durante el mismo Aplicar (porque lo liberó un cierre de ese recorrido), `save_all_apply` lo salta como «Sin aplicar: la carpeta cambió desde su plan» en lugar de fallar, sigue con los demás y lo quita del borrador. El job que ya falló dice que se descarte y ya no ofrece «Reanudar»: reanudarlo repetía el mismo plan y volvía a fallar antes de copiar nada (comprobado en la M1 a las 09:37, sin cambios en disco). La regla vale para todo job (`JobResume`): `transfer::resume` repite el plan y el digest del job, así que un fallo `source_changed`, `source_replaced` o `plan_changed` no ofrece «Reanudar» en Inicio ni en Actividad, y la fila dice que se descarte y se prepare un plan nuevo. Las interrupciones (disco desconectado, pausa, app cerrada) lo conservan. Prueba `JobResumeTests`; `swift test` 107 en verde. Prueba `a_saved_finals_plan_whose_files_left_is_skipped_as_stale`.
- La barra se quedaba cerca del 99 % después de liberar porque el paso de la Papelera volvía a hashear las 32 entregas sin reportar avance. Ahora `verify_finals_by_stamp` no relee un respaldo que conserva el stamp exacto de su revisión o de su recibo de copia con el mismo hash. Cualquier otro se hashea como antes. Siguen las comprobaciones del original conservado y el hash del snapshot editorial antes de mover la carpeta.
- Rust 327 y `swift test` 105 en verde, clippy limpio, `check_localization` sin claves faltantes.

### Mandar a la Papelera de un disco sin «Acceso total al disco» · 2026-12-07

- Al reanudar, `el-repositorio-de-nu9ve` y `buscando-baches-con-el-dron` quedaron `completed`, pero el paso de la Papelera falló con «[PermissionError] /Volumes/ESSD/.Trashes/501: Operation not permitted». macOS deja a una app sin «Acceso total al disco» mover cosas a `.Trashes/<uid>` y consultar su información, pero no abrir esa carpeta. El motor movía la carpeta editorial (comprobado: `nuun-732097f3…-0` y `nuun-bed221e4…-0` están en la Papelera del ESSD con el inode revisado) y luego fallaba al sincronizar `.Trashes/501`, sin guardar el recibo (`closure-folder-trash:*` quedó en `intent`).
- Ahora `Root::rename_into_trash` sincroniza sólo la carpeta de origen y `sync_trash_dir` no falla si macOS niega abrir la Papelera. Lo mismo en la liberación de colecciones, en la de DNG y al crear `.Trashes/<uid>`. La reanudación de un `intent` sólo consulta información (inode), así que termina sin abrir la Papelera.
- Prueba nueva `moving_into_a_trash_that_cannot_be_opened_still_succeeds`: una Papelera sin permiso de lectura rechaza `open` como lo hace macOS. Con `rename_new` falla y con `rename_into_trash` pasa. Rust 325 en verde, clippy limpio.
- **Terminados en la M1, 7 dic:** reanudé los dos cierres con el motor corregido (`closure_apply` del mismo plan revisado). Verificaron de nuevo las 32 entregas de cada uno en MEDIA502 y encontraron cada carpeta en la Papelera con su inode. Ahora `closure-folder-trash:*` está en `trashed` y los dos planes en `completed`. No se movió nada más.

### «Poner al día» reanuda los cierres que quedaron a medias · 2026-12-07

- Al abrir «Poner al día» tras el fallo del 6 dic, el recorrido intentó planear de nuevo `el-repositorio-de-nu9ve` y `buscando-baches-con-el-dron`. Falló con `[FileNotFoundError]` porque buscaba los finales que el cierre anterior ya había liberado, y nunca habría registrado lo que ese cierre hizo. Ahora, si el proyecto tiene un cierre en `applying` que libera archivos o retira una edición de Clipper, el paso es ese mismo plan revisado (`ClosureDefaults.interrupted`, leído de `release_plans`), sin guardar elecciones ni planear de nuevo. «Aplicar» lo reanuda y no repite lo hecho. Uno que sólo respalda no movió nada y se planea de nuevo; el motor no deja reanudarlo una vez guardadas otra vez las elecciones (`plan_changed`).
- `closure_save` con una entrega que ya no está: `final_missing`, con el disco y la ruta en palabras, en lugar de `[FileNotFoundError]`.
- Prueba nueva del motor `a_closeout_that_failed_after_releasing_everything_resumes_to_completed`: corta justo antes de registrar el cierre, con todo ya liberado, y la reanudación termina en `completed`. Prueba nueva de la app `aCloseoutLeftHalfwayIsTheOneTheRunResumes`. Rust 324 y `swift test` 105 en verde; clippy limpio.
- **Comprobado sobre una copia del catálogo de la M1:** los dos cierres que liberaron pasan `check_decisions` y `validate_consent`; los tres de respaldo dan `plan_changed` (por eso se planean de nuevo). El recorrido reanuda `732097f3` y `bed221e4`, y planea de nuevo los otros tres.
- **Comprobación previa de sólo lectura en los discos (ESSD, MEDIA502), 7 dic:** para los dos cierres a reanudar, `verify_finals` en verde (32 entregas cada uno, hasheadas en el respaldo); el snapshot editorial en MEDIA coincide; el recibo del retiro de Clipper existe; la carpeta editorial conserva su inode, su marca de retiro coincide y no tiene archivos nuevos ni cambiados; Clipper no dejó errores de limpieza. Es lo que el cierre revisa antes de mandar la carpeta a la Papelera. No se movió nada.

### Cierres que fallaban al final con «database is locked» y avance del recorrido · 2026-12-06

- En la M1 (06:13–06:27 UTC) los cinco cierres de «Poner al día» fallaron en `metadata_backup_after` con «database is locked». Causa: `finish_release` abría una transacción diferida, leía todos los assets del catálogo (unos 6 000, cada uno con su consulta de copias) y luego escribía; si entretanto el latido del progreso escribía en su propia conexión, SQLite no puede pasar esa lectura a escritura y falla de inmediato, sin esperar los 15 s. Ahora la transacción toma la escritura desde el inicio (`BEGIN IMMEDIATE`) y sólo lee los assets de los jobs con una copia que salió del disco de trabajo. Prueba nueva `a_release_finishes_while_another_connection_keeps_writing`, con 6 000 assets y otra conexión escribiendo cada milisegundo: con el código anterior falla con el mismo error (3 de 3), con el nuevo pasa (3 de 3). Rust en verde (323), clippy limpio.
- **Quedaron a medias:** `el-repositorio-de-nu9ve` (10 archivos, 4,2 GB) y `buscando-baches-con-el-dron` (13 archivos, 5,6 GB) ya borraron sus archivos del disco de edición, con el respaldo verificado, pero el plan sigue en `applying` y el catálogo no registró el cierre. Los tres de respaldo no movieron nada. Retomar el mismo plan revisado lo completa (`published_closeout_recovers_interruption_after_unlink`).
- **Avance del recorrido:** al procesar, la ventana chica y la grande muestran «Recorrido: paso N de M» con su porcentaje. Los pasos ya hechos cuentan completos y el actual por su propia fracción. Cuando un paso todavía no tiene porcentaje (un cierre copia y verifica antes de saber su total), se ve la etapa en lugar de una línea vacía. `swift test` 104 en verde; sin probar en ventana.

### Clipper: plazos por método y carpetas enlazadas borradas · 2026-12-06

- El cierre de `el-repositorio-de-nu9ve` no armaba el plan que libera: `clipper library retire-plan` fallaba con «clipper-core did not answer in time». Clipper daba 2 s a su inventario de disco (unas 34 700 entradas, 1,5–1,8 s con el disco ya leído). Lo corrigió una sesión de Clipper, sin commit todavía en `~/code/ai/clipper`: `storage_inventory` 600 s, `library_deps` 120 s, `retirement_plan` 90 s. Comprobado en la M1: `retire-plan` del proyecto respondió en 3,3 s con `retire_editor_only`, más de lo que antes se aceptaba; `deps` sin proyectos desconectados.
- **En nüün:** cada fila de `offline_projects` trae ahora `reason`. Con `missing` (la carpeta ya no existe en un disco montado) se sigue bloqueando, porque Clipper no distingue una carpeta borrada de una movida, pero el mensaje nombra la carpeta y `clipper library unlink <raíz>`. Un disco sin montar, o un Clipper sin `reason`, se muestra como antes. Prueba nueva `a_missing_clipper_folder_blocks_and_says_how_to_unlink_it`; Rust en verde (322) y clippy limpio. [Contrato](contracts/README.md)

### Preparar el cierre sin leer contenido · 2026-12-06

- Preparar cada cierre de «Poner al día» tardaba unos 2 minutos por proyecto (6–8 minutos con varios) porque el plan hasheaba finales, raws en los dos discos y renders. Ahora el plan confía en los recibos verificados mientras el stamp del archivo no cambie, y deja el hash de un final sin recibo para cuando se copia. Aplicar hashea el respaldo una vez antes del primer retiro y ya no relee la fuente que retira. [Reglas](contracts/project-closeout-v1.md#planear-con-recibos-verificar-al-procesar--2026-12-06)
- Evidencia: 4 pruebas nuevas del cierre (un raw y un render ilegibles se planean y se retiran; un recibo cuyo archivo se tocó se rehashea y bloquea; un final cambiado tras planear no se retira), 20 de 20 en `closeout::` y toda la suite de Rust en verde con `TMPDIR` físico; clippy limpio. Instalado en la M1 como `a8052249bb07`. Medido en la app el 6 dic: cinco cierres se prepararon en 8–15 s cada uno (unos 70 s en total), antes unos 2 min cada uno. El verde para avanzar cerraba la app por un acceso simultáneo a `flowRun`; corregido en `c637370d4eff`.
- **Cierres que chocaban entre sí.** En la M1 (6 dic, 02:23 UTC) cuatro cierres fallaron con «Another media operation is running»: dos revisiones del recorrido (la de entrar y la que repite `.task(id:)` cuando cambia un plan) preparaban cierres a la vez, y el candado de escritura, que no espera, rechazaba el guardado breve del segundo. Ahora el recorrido revisa de uno en uno (una llamada durante una revisión pide otra pasada) y guardar un plan o las elecciones de un cierre espera hasta 20 s ese candado (`writer_lock_waiting`). Una operación larga sigue fallando como antes. Prueba nueva `a_review_waits_for_another_short_write_to_finish`; Rust y `swift test` (103) en verde.
- **Lo publicado se libera y el verde sigue al recorrido.** Con los cierres listos, `el-repositorio-de-nu9ve` y `buscando-baches-con-el-dron` (todo subido: verticales, horizontal y miniaturas) salían como «sólo respaldar» porque nadie había marcado «Ya son todas», y el recorrido guardaba ese `no_more: false`. Ahora, si todo lo elegido está publicado y cubre cada tipo requerido, el paso empieza terminado: completa y libera, retira de Clipper y manda la carpeta editorial a la Papelera, y se detiene en su página antes de Aplicar. Con verticales en espera sigue siendo respaldo. En el controlador, el verde no se encendía dentro del recorrido porque se calculaba con el pie del ingreso manual (`ingestStep == .run` de una copia anterior). Ahora sigue la acción principal del recorrido: visitar el siguiente paso, avanzar desde su página, aplicar (atenuado si no cabe) o cerrar el resultado. `swift test` 104 en verde (prueba nueva `everythingPublishedAndCoveredIsFinishedWithoutDeclaringIt`); sin probar con el Launchpad.

### Lo elegido en «Poner al día» corre completo, paso a paso · 2026-12-06

- El recorrido ya no aplica parte de lo elegido. Prepara solo los finales y los cierres, con valores por omisión según si el proyecto está publicado o terminado (Clipper y Papelera incluidos). Lo que necesita a la persona se recorre en páginas «Paso 3 de 7» con Avanzar, Volver, Saltar y sus opciones, iguales con mouse, teclado o cualquier controlador mapeado. «Aplicar» llega con todo listo. Resultado dice qué pasó con cada fila y nombra cada plan del lote. [Reglas](features/flow-runner.md#lo-elegido-corre-completo--2026-12-06) · [cierre](contracts/project-closeout-v1.md#el-cierre-como-paso-de-poner-al-día--2026-12-06)
- Motivo: en el lote del 6 dic sólo corrieron la Handycam (job `5e643b39`: 68 archivos, 2,11 GB a MEDIA502, `source_retained`, sin copia de edición) y las conversaciones. Los finales de e64 y los cuatro cierres no tenían plan y quedaron en blanco.
- Verificación: `swift test` 103 en verde (8 de `FlowRunGateTests`, 7 de `ClosureDefaultsTests`); `swift build`; `check_localization.py` sin faltantes. Sin build instalada; sin probar en ventana, con proyectos reales ni con el Launchpad.

### Plan desde un flujo, dorados en verde y sobre común propuesto · 2026-12-03

- **Editor de Flujos, paso 1 cerrado en el motor.** `plan` (y `plan_document`) acepta `{"flow": id, …}`. [`flow_plan`](../engine/crates/nuun-media/src/flow_plan.rs) traduce los bloques del flujo y lo que elige la persona a los parámetros del recorrido manual, y rechaza lo que el flujo no ofrece (trabajo, limpieza, flujos que todavía no salen de tarjeta o Stalker). El plan es el mismo, digest incluido, para archivo con trabajo, sólo archivo confirmado y limpieza. La excepción sin confirmar falla con el mismo código. La revisión guardada anota el flujo y la receta. La app todavía no lo llama.
- **Dorados `--ignored` en verde.** `deliveries_and_overview_match_python` ignora `unpublished_verticals` (nativo desde `2e2958e`). `cancel_file_child` y `real_export_copy_ingests_once` se saltan sin su variable de entorno, en lugar de fallar. `golden_discover`, que antes no llegaba a correr, ahora lleva el dispositivo Sony.
- **Clippy limpio sin excepciones:** `working_copy` recibe `WorkingSet` en lugar de ocho argumentos.
- **Recetas, paso 4:** [propuesta del sobre común](contracts/exchange-envelope-v1.md) con el inventario de handoff, `units.ndjson`, `cleanup-plan`, transcripciones y reenlace. No cambia ningún documento; espera al core.
- Verificación: 4 pruebas nuevas de `flow_plan`; workspace en verde salvo `producer_keeps_both_locks_after_the_coordinator_is_killed`, que falla con carga en paralelo y pasa 3 de 3 sola; todos los dorados `--ignored` en verde; fmt; Clippy `-D warnings` limpio. Sin instalar.

### Pendientes en los pads y rojo en Inicio · 2026-12-04

- En el Revisar de «Poner al día», cada pendiente es un pad de las filas 3 a 6 del Launchpad, con su color por tipo; pulsarlo marca o desmarca la fila, y un bloqueado parpadea en ámbar. Más de 32, con páginas en `pad-2-7`/`pad-2-8`. En Inicio, el rojo atenuado cierra la compacta u oculta nüün. [Mapa y colores](features/save-all.md#pendientes-en-los-pads-y-rojo-en-inicio--2026-12-04)
- La lista de Inicio también va a los pads (chispas en anillo alrededor de `pad-1-8`), y cada fila lleva un cuadrito con la posición y el color de su pad cuando hay Launchpad.
- Verificación: `swift test` 88 en verde (4 pruebas nuevas en `CatchupSurfaceTests` y una ajustada: el rojo en Inicio ya no está apagado); `check_localization.py` sin faltantes. Sin probar con el Launchpad.
- Primera prueba con aparatos del agente 0.5.3: tras reiniciar el agente para que tomara el permiso de Red local, encontró el puente Hue (emparejado a mano desde nüün), 3 luces Hue (`cocina0` sin contestar), 2 habitaciones, 40 escenas y las 3 salidas de la regleta. Los KL125 no aparecieron.

### Las bitácoras se mudan a nu9ve/bitacora · 2026-12-04

- Decisión del usuario: la bitácora de operación de nüün va al repo privado `nu9ve/bitacora` (`apps/nuun/`), que admite entradas fechadas y datos de la persona; el inner-core no, por sus reglas. Se mudaron `PLAN.md`, `docs/releases/`, los dos `suite-report-*` y `next-sessions.md`, con sus enlaces reescritos (a la app por su URL de GitHub, al core por la suya, a otros checkouts con ruta relativa). Los enlaces de este repo a ellos apuntan ahora a `bitacora`. `AGENTS.md` dice dónde leer y escribir el PLAN.
- Falta este archivo: su estado por área se queda, sin datos personales, y su bitácora pasa a `bitacora` cuando la sesión con cambios abiertos aquí haga commit. [Abrir nüün](open-source.md#lo-personal-y-lo-privado)
- Verificación: enlaces locales sin rotos en los dos repos; los destinos de las URLs a este repo y al core existen, salvo diez a `media/`, que ya estaban rotos desde el 29 nov.

### Preparar el repo para abrirse · 2026-12-04

- `LICENSE-MIT` y `LICENSE-APACHE` (los del core), `CONTRIBUTING.md` con DCO, `MIT OR Apache-2.0` en `engine/Cargo.toml` y `pyproject.toml`, y la licencia en el README. `engine/deny.toml` con las reglas del core.
- El CI ya no corre `check-boundary.sh engine/crates/nu9ve-*`: esas carpetas no existen desde que los `nu9ve-*` se mudaron al core (el paso fallaba).
- Lo que falta, con el recuento de lo personal y lo privado y las decisiones abiertas: [Abrir nüün](open-source.md).
- Verificación: `cargo deny … check licenses bans sources` en verde; la rueda de `pyproject` lleva `License: MIT OR Apache-2.0` y los dos archivos; YAML del CI válido; enlaces locales sin rotos; `sync-core.sh --check` al día. El código no cambió: las suites del re-pin del mismo día siguen valiendo.

### Luces con el agente 0.5.3 · 2026-12-04

- Core fijado en `29daad8` (agente 0.5.3, con `sync-core.sh 29daad8`; `--check` en verde). `engine/Cargo.lock` pasa `nu9ve-mcp` a 0.5.3; `build_media_app.py` ya compila ese `nu9ve` y lo mete en el bundle, y la app lo instala sola al abrir (`agent install --by nuun --auto`).
- La sección pinta `shown` (lo confirmado más lo que va en camino); un evento `state` con `expected: true` sólo toca `expected`, una lectura lo borra y gana, y un `failed` lo borra y avisa (`rejected`: «dijo que no al cambio»). Un aparato con `writable: false` sale atenuado, sin controles y con `read_only.message`. Los `skipped` de `lights_set` y `lights_look_set` se muestran uno por uno con su mensaje, nunca como cambiados. «Emparejar» dice que pulses el botón del puente y reintenta cada 2 s mientras vuelva `link_button` (hasta 40 s), sin bloquear las demás luces. [Diseño](features/home-lights.md)
- `tests/suite_lease.rs` detiene su `nu9ve agent serve` también cuando una aserción falla (guarda con `Drop`: SIGTERM, 5 s y luego SIGKILL). Comprobado con un `panic!` forzado y revertido: después sólo seguía el agente instalado.
- Verificación: `swift test` 84 en verde (16 de luces, 3 nuevas); `cargo test -p nuun-engine` en verde, `suite_lease` incluida; Clippy limpio en `nuun-engine`; `check_localization.py` sin faltantes. Sólo agente falso; ningún aparato real. Sin build ni instalación.

### Casa / luces en Inicio · 2026-12-03

- En Inicio, bajo Enlaces, la sección «Luces» cuando el agente sirve `lights_v1` y hay aparatos: galería horizontal de presets (*looks* de la vista de nüün y escenas `hue:scene:*` del puente) que se ponen con un toque, y tarjetas por habitación o foco con su `preview`, estado y si contesta. Expandida: cada foco con interruptor, brillo, temperatura y color según sus capacidades, emparejar puentes, aviso de Red local y un editor de presets que guarda en la capa suite por `lights_library_write` sin perder lo que nüün no conoce. Sin agente, sin red o sin aparatos, no aparece. Cliente `Nu9veLights` del core fijado. [Diseño y por qué no es una extensión](features/home-lights.md)
- Verificación: 13 pruebas nuevas con un agente falso (copiado de `Nu9veLightsTests` del core) y las 68 de antes, 81 en verde; `swift build`; inglés sin faltantes. Sin aparatos reales, sin QA en ventana, sin instalar.

### Modelos por metadatos y bloques desde la receta · 2026-12-03

- **Recetas, paso 3.** Un clip Sony lleva en el plan la marca, el modelo y la serie de su `M01.XML`, y su unidad pasa por el mismo `devices::resolve` que DJI: primero el registro confirmado por serie, luego las reglas de la receta. `FUENTE` sale de `models` y, si no está, de `model_rules` (`ILCE-7M4` → `SONYA7M4`); ya no de un `SONYA6400` fijo por familia. La α6400 sigue llamándose `SONYA6400`, también en su carpeta de soporte. [Nombres](contracts/media-naming-v1.md)
- **Bloques de Flujos desde la receta.** La plantilla declara `flows`: etapas de bloques con tipo (fuente, filtro, copia, acción, salida), paso y disco. `nuun_recipe::flows` los valida y completa con lo que reconoce la receta (tarjetas, dispositivos por categoría, misiones), y `recipe` los devuelve. Reglas: las fuentes abren el flujo, una salida va después de una copia requerida y ninguna copia requerida queda después de ella, y copiar siempre verifica. La app sólo agrega discos, cuentas y ajustes en vivo; un flujo que agrega la receta aparece como «Por construir».
- **Dorado congelado, editado a mano:** el digest de la plantilla, el dispositivo Sony en `recipe` y `devices`, y el plan `sony_clip` (dispositivo, unidad y digest). Los demás nombres no cambiaron. La comparación de `recipe` ignora `flows`, que Python nunca respondió.
- Verificación: pruebas Rust nuevas (modelos por regla, cuerpo por serie, otra Sony, flujos válidos, salida antes de copia, piezas desconocidas); workspace en verde; dorados `--ignored` en verde salvo las 3 que ya fallaban (`real_export_copy_ingests_once`, `deliveries_and_overview_match_python`, `cancel_file_child`); fmt; Clippy limpio salvo `working_copy`; `swift build`; inglés sin faltantes (`check_localization.py` ahora cuenta el texto de la receta). Sin QA en ventana. Sin instalar.

### Acumulados, fase 2: a la Papelera con recibo · 2026-12-03

- En Discos → «Acumulados…», «Revisar para la Papelera…» bajo el grupo elegido. El motor vuelve a medir cada carpeta y guarda el plan revisado. Antes de mover vuelve a medir y pide las confirmaciones: dos si algo no se regenera, la segunda en un diálogo. La app mueve con `trashItem` y el motor guarda el recibo con lo movido, lo que se quedó y el espacio libre antes y después. [Diseño](features/storage-map.md#acumulados)
- Nunca entra un hallazgo `manual`, un enlace, el home, una raíz de código ni una biblioteca de perfil. No hay borrado definitivo, y la vista dice que la Papelera no libera espacio hasta vaciarla.
- Verificación: 6 pruebas Rust nuevas con fixtures (recibo completo, cambio después de revisar, dos confirmaciones, recibo parcial, rutas inseguras, sin escaneo) y las 7 de antes; `nuun-engine` en verde; fmt; Clippy `-D warnings` limpio salvo `working_copy` de Conversaciones, que ya fallaba en `HEAD`; `swift build`; inglés sin faltantes. Sin QA en ventana. Sin instalar.

### Verticales de e64 en ESSD · 2026-12-02

- Consulta de sólo lectura con ESSD y MEDIA502 conectados. En `e64/02_shorts`, nueve verticales de «Buscando baches con el dron» y siete de «Es tiempo de reescribir todo el software» son candidatos sin publicar y aún sin selección definitiva guardada. En `e64/03_subidos/shorts`, ocho archivos de «El repositorio de nu9ve» están pendientes de respaldo. Inicio sugiere revisar su cierre y cuenta siete verticales. La revisión de candidatos lista ocho, incluida la variante `7a`, que debe revisarse antes de cerrar. Los tres proyectos conservan carpetas `clipper/` y `renders/`.
- [Propuesta de retiro editorial opcional](features/product-flows.md#finales-y-retiro-editorial-opcional--propuesta-del-2026-12-02). El respaldo de nuevos finales y los retiros quedan pendientes de revisión y aplicación desde la app.
- Implementado localmente y sin instalar: respaldo sin publicar, selección inicial de variantes exactas, cierre por proyecto en «Poner al día», y retiro opcional de Clipper con snapshot verificado y carpeta editorial a la Papelera. El motor nuevo detectó en sólo lectura los 9, 7 y 8 verticales previstos. Los 47 miembros de fuentes catalogadas entre los tres proyectos tienen copia registrada y presente en MEDIA502. Esta consulta comprobó presencia; el cierre relee y verifica el contenido. [Contrato vigente](contracts/project-closeout-v1.md#respaldo-antes-de-publicar-y-retiro-de-clipper--2026-12-02).
- ESSD ya no tiene copias de trabajo catalogadas de esos raws. En sólo lectura, `clipper library deps --json` anunció `clipper-project-retirement/1`. Pasaron 25 pruebas enfocadas de Rust y 68 Swift. Las pruebas con fixtures cubren conservar el final sin publicar, el snapshot previo al retiro, reintentar y rechazar una biblioteca protegida antes de mandar una carpeta a la Papelera. Falta aceptación en la ventana instalada con los proyectos reales.


### Respaldo de mix con nombres largos · 2026-12-02

- «Respaldar mix» falló en MEDIA502 con `File name too long` al añadir `.ncpartial` al nombre de una pista. La transferencia usa ahora un temporal corto cuando el nombre se acerca al límite y verifica el contenido antes de publicar la misma ruta final. Un fixture de respaldo con nombre largo comprobó la reanudación tras una interrupción, con el original en su sitio y una sola copia verificada.
- Resultado sólo muestra el resumen del lote producido por ese recorrido. Los pasos rápidos ya no muestran el conteo guardado de un lote anterior.
- Pasaron 43 pruebas enfocadas de Rust y 68 pruebas Swift. Clippy estricto señaló los ocho parámetros de `working_copy` en Conversaciones, presentes ya en `HEAD`. Pasó con ese lint excluido para la comprobación local.
- Instalada en la M1 como `2d59ec5ffd5d`, con Apple Development. Pasó `codesign --verify --deep --strict` y se conservaron los requisitos designados de la app, el motor y el agente. El motor instalado anunció el respaldo por RPC y leyó un catálogo temporal vacío. App cerrada al instalar. Después, el usuario completó «Respaldar mix». La consulta en sólo lectura del 2 dic confirmó 32 766 entradas en el catálogo y en `MEDIA502/003_curado/mix/_nuun/manifest.json`. Queda revisar una segunda pasada sin novedades.


Las anteriores, desde el 9 nov, están en la [bitácora del 9 al 29 nov](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md).

### Recorrido de flujos, fase 4b: Ajustes sólo configura · 2026-12-01

- «Respaldar ahora» y «Exportar historial…» de Ajustes → Conversaciones abren un recorrido de un paso en la ventana principal. Las filas de Inicio, también.
- `conversations_export_working` escribe su registro de progreso; un fallo de conversaciones queda «Falló» en su paso.
- La copia entre discos y el cierre abiertos desde el recorrido son páginas suyas, no hojas. [Detalle](features/flow-runner.md#fase-4--los-pasos-que-faltaban-2026-12-01)
- Verificación: `swift build`, 68 pruebas Swift, `cargo test`, inglés sin faltantes y `flow-run-workcopy.png`. Sin QA en ventana. Sin instalar.
- La copia entre discos y «Completar y liberar» del cierre también encogen la ventana a «procesando» mientras copian, dentro o fuera del recorrido (`flow-run-processing-workcopy.png`).
- **Instalado el 2026-12-01** con `scripts/install_media_app.py`, desde `f71e580` con el árbol limpio: `~/Applications/nuun.app`, build `2103cc10c5c8`, firma Apple Development (sin notarizar). La build anterior quedó en `app-backups/9a2ea7d1.app`.
- Falta: probar todo en ventana con el Launchpad y discos reales.

### Recorrido de flujos, fase 4a: las opciones de la hoja como pasos · 2026-12-01

- `SaveAllSheet` («Más opciones…») se retiró. Ahora son pasos del recorrido:
  - copias para editar, con su plan leído en la fila;
  - «Incorporar exports» de misiones;
  - «Recalcular DJI»;
  - «Respaldar carpeta…»;
  - los planes del lote guardado sin fila propia (`SaveAllItem.Action.plan`).
- Resultado detalla los planes que necesitan atención. [Detalle](features/flow-runner.md#fase-4--los-pasos-que-faltaban-2026-12-01)
- Verificación: `swift build`, 68 pruebas Swift, inglés sin faltantes y `flow-run-review.png` con `--qa-snapshots`. No se corrió QA en ventana. Sin instalar.
- Falta la 4b: conversaciones desde Ajustes, copia entre discos y cierres sin hoja.

### Recorrido de flujos, fase 3: Elegir e ingreso como recorrido · 2026-12-01

- Un paso sin plan se elige dentro del recorrido: la barra «Elegir → Revisar → …», «Volver al recorrido» y «Agregar al recorrido».
- En la ventana completa, un ingreso de tarjeta o Stalker hecho por tu cuenta se aplica como recorrido de un paso.
  - Usa la vista común, Detener y el modo «procesando», con la misma llamada `apply`.
  - Resultado tiene las acciones de siempre.
  - La compacta no cambia.
  - [Detalle](features/flow-runner.md#fase-3--elegir-e-ingreso-como-recorrido-2026-12-01)
- Verificación: `swift build`, 68 pruebas Swift, inglés sin faltantes y la captura `flow-run-choose.png`. Por pedido del usuario no se corrió QA en ventana. Falta un ingreso real en ventana, que es puerta de [release](release.md). Sin instalar.

### Recorrido de flujos, fase 2c: modo de ventana «procesando» · 2026-12-01

- Al aplicar un recorrido con la ventana completa como ventana, sea con clic o con el verde, la ventana se anima a `processing`.
  - Es 4:3, de 480×360: la animación arriba, y debajo el paso, la barra, el conteo, «Detalles», «Vista grande» y Detener.
  - «Detalles» hace crecer la ventana hacia abajo (640) con los pasos y el log, sin cambiar de modo.
  - Al terminar vuelve al tamaño anterior, en Resultado.
  - En pantalla completa, con zoom o con una ventana que llena la pantalla, se queda la vista grande.
  - [Detalle](features/flow-runner.md#fase-2--progreso-y-modo-procesando)
- Verificación: `swift build`, **68 pruebas Swift** (la regla de entrar a `processing` y el crecimiento hacia abajo), inglés sin faltantes y capturas sin ventana.
  - **`--qa-skins` en ventana real, en los cinco skins:** 1180×900 → 480×360 → 640 con detalles, con el mismo borde de arriba → 480×360 → 1180×900, `OK=true` en todos. Hojas de contacto revisadas.
  - **Arreglado en la misma corrida:** a veces el contenido no tomaba el modo nuevo mientras cambiaba el marco. Pasó en Windows 9x y Gótico, y en Macintosh cuando no iba después de Cristal: se quedaba la vista grande recortada. Ahora `present()` cambia el modo sin transición de SwiftUI y vuelve a asignar `rootView` al entrar o salir de `processing`.
  - `--qa-skins` escribe `qa-skins.log` (stdout se pierde al cerrarse la app bajo un pipe) y acepta `--qa-skins-only win9x,gothic`.
  - Faltan una tanda real y el Launchpad. Sin instalar.

### Recorrido de flujos, fase 2b: Aplicar con la vista de progreso · 2026-12-01

- En el recorrido, «Aplicar» reemplaza la revisión con `ActionProgressScreen` (§7 de interacción).
  - Muestra el paso en curso, «Paso N de M», Detener y una fila de pasos (hecho, falló, en curso o en espera).
  - La app ya manda `progress_id` a la tanda y al respaldo de mix.
  - Detener y el rojo cancelan el paso si se puede, y no empiezan el siguiente.
  - [Detalle](features/flow-runner.md#fase-2--progreso-y-modo-procesando)
- Verificación: `swift build`, 66 pruebas Swift, inglés sin faltantes y la captura nueva `flow-run-applying.png` con `--qa-snapshots`, con progreso inventado. Falta probarlo en ventana con una tanda real. Sin instalar.

### Recorrido de flujos, fase 2a: progreso de los pasos de música · 2026-12-01

- `download_batch_apply` (tanda a SSD) abre un registro `nu9ve-action-v1` cuando recibe `progress_id`. Ese registro tiene el verbo `copy`, el total en `copy_bytes`, una fila por pista (`copied` o `adopted`) y la etapa `verifying` antes de soltar las pistas. La Papelera queda como paso de la app, después de la respuesta.
- `download_batch_archive_apply` (respaldo de mix) pasa `progress_id` a `living::apply`. Antes, el registro quedaba con el id del plan y la app no lo leía.
- Sin `progress_id`, todo sigue igual. Esto es la base de la vista «Aplicar» y del modo «procesando» ([fase 2](features/flow-runner.md#fase-2--progreso-y-modo-procesando)).
- Verificación: la prueba de fixture de tandas comprueba los dos registros (`complete`, conteos y tipos del log) y que el plan ya no deja registro propio. El motor entero pasa: `nuun-media` 300, `nuun-engine` y clippy con `-D warnings`. Las pruebas del agente (`suite_lease`, `suite_transport`) piden un `TMPDIR` corto, porque las rutas de socket tienen límite de largo. Sin instalar.

### Recorrido de flujos, fase 1 · 2026-12-01

- Todos los accesos a «Poner al día» (pie, barra, proyecto, Launchpad, «Agregar al lote») y las filas de música abren Ingreso en **Revisar → Aplicar → Resultado** (`FlowRun`, [FlowRun.swift](../native/Nuun/Sources/Nuun/FlowRun.swift)), no la hoja.
  - Un paso sin plan lleva al ingreso de siempre y vuelve al recorrido al agregarse al lote.
  - Dentro se agregan o quitan pendientes.
  - Verde y rojo funcionan en el recorrido.
  - La hoja queda como «Más opciones…».

  [Detalle](features/flow-runner.md#fase-1--primer-corte-2026-12-01)
- Verificación: `swift build`, 66 pruebas Swift, inglés sin faltantes y la captura `flow-run-review.png`. No se instala hasta completar las cuatro fases, por decisión del usuario.

### Respaldo vivo de mix y Flujos con estado · 2026-12-01

- **Respaldo de la carpeta de trabajo de música.** Reemplaza el respaldo por tanda: `download_batch_archive_plan` recibe `work`, `work_folder`, `archive` y `folder` y planea `SSD/mix → respaldo/003_curado/mix` como una sola carpeta viva. Es incremental y va en un solo sentido, sin propagar borrados, con versiones en `_nuun/versions`. Sin cambios devuelve un plan sin `digest` y no lo guarda. Un respaldo interrumpido se retoma. `download_batch_archive_apply` aplica y marca `archived` cada tanda cuyas pistas están en el respaldo, comprobadas por hash. El historial trae `tracks`. Ninguna tanda real se había respaldado todavía, así que no hay nada que migrar. [Diseño](features/product-flows.md#enlaces-y-tandas-en-descargas)
- En «Poner al día» aparece una fila «Respaldar mix» si hay algo nuevo con los dos discos conectados, o bloqueada («Conecta … para respaldar») mientras queden pistas de tandas sólo en el SSD. Al aplicar en el lote una tanda con el respaldo conectado, el respaldo corre en la misma pasada.
- **Flujos** muestra por flujo «Ahora» (las filas de «Poner al día» que le tocan, con su acción), sus discos conectados o no, y «Falta» (lo que no está construido o aceptado). Hay flujos nuevos para Música, Conversaciones y Copias entre discos, y una entrada «Discos y flujos» con qué flujo usa cada disco. [Diseño](features/product-flows.md#flujos-con-estado-real-y-mapa-de-discos--2026-12-01)
- Verificación: prueba Rust de tandas ampliada (respaldo de toda la carpeta con una edición ajena a la tanda, marca `archived`, segunda pasada sin plan, un borrado en el SSD que no llega al respaldo). Suite `nuun-media` y `nuun-engine` en verde. Clippy y fmt limpios. Inglés sin faltantes. Capturas `--qa-snapshots` aisladas de Flujos → Música y Discos y flujos. Instalada en la M1 (`1ba069005a3e`). En la ventana, «Respaldar mix» falló con `Invalid relative path` por los nombres con `:` de `SSD1/mix/lucho`. Corregido en código: esos nombres se respaldan con `_` y el SSD no cambia. Ver la [fase 0](features/flow-runner.md#0--primero-respaldar-mix-falla-con-invalid-relative-path). Pendiente la primera pasada real a MEDIA502.

### Papelera de las tandas, marca en la barra y selectores de Ajustes · 2026-12-01

- `vergalia` reconoció en SSD1 las 45 pistas («45 ya presentes · 0 por copiar»), pero falló al liberar Descargas con `PermissionError` en `~/.Trash`. macOS no deja al motor escribir ahí sin acceso total al disco. Ahora `download_batch_apply` verifica la copia y queda en `releasing` con la lista de pistas comprobadas. La app las mueve con `FileManager.trashItem` y `download_batch_released` confirma que salieron. Una tanda que ya estaba verificada se retoma al aplicarla de nuevo. Las pistas ya liberadas cuentan por su copia verificada en el SSD. Hay pruebas Rust de la liberación por la app, del reintento parcial y de la reanudación sin aviso. La carpeta de respaldo por omisión pasa a `003_curado/mix`. La preferencia del usuario ya decía eso.
- La marca de nu9ve-icon-v1 §6 (`mark.pdf` del generador del core, empaquetado como `WindowMark.pdf`) va en la barra de título de todos los skins. Macintosh y Windows 9x la reciben con `windowMark` del core. Cristal, Gótico y Terminal la llevan delante del nombre en la barra de nüün. También aparece en Ajustes y en Acerca de.
- Ajustes en Macintosh: los selectores emergentes del sistema no tomaban la fuente ni los colores del skin y su texto no se leía. `SkinSelect` los reemplaza en Perfiles, Conversaciones y Destinos de música. Es un botón del skin que abre una lista. Los títulos de Ajustes usan la fuente del skin (`palette.heading`).
- Verificación: Clippy con `-D warnings` y la suite Rust en verde. Las dos pruebas de sockets necesitan un `TMPDIR` corto, por el límite de longitud de ruta de los sockets Unix. 66 pruebas Swift. Captura aislada de Ajustes en Macintosh. Las capturas offscreen no dibujan los selectores de AppKit, así que no sirven para revisarlos.

### Inicio alrededor de «Poner al día» · 2026-12-01

- Inicio ya no tiene scroll de página. «Poner al día» queda arriba y reúne en filas con casilla y acción propia todo lo que se puede poner al día. Se suman tandas de música, el respaldo de tandas y las sugerencias de la suite. Debajo están Stalker compacto, con las últimas tres sesiones, y una columna con Enlaces, Tandas y Conversaciones. El pie muestra los discos y «Poner al día · N». Las tandas y las conversaciones son pasos rápidos del lote: la tanda muestra su plan antes de aplicarse y «Aplicar lote» los ejecuta antes de los planes de ingreso. [Diseño](features/product-flows.md#inicio-alrededor-de-poner-al-día--2026-12-01).
- Se retiraron las secciones sueltas de Inicio: tarjetas, misiones, requiere atención, finales, cierres, sugerencias de discos y el panel de espacio. Sus acciones viven en las filas. En inglés no falta nada y se quitaron las 50 cadenas que quedaron sin uso.
- Verificación local: `swift build` sin advertencias nuevas y 66 pruebas Swift. Capturas `--qa-snapshots` aisladas (Macintosh, claro y oscuro) de Inicio con ocho sesiones, una tanda y dos sugerencias de suite a 1180 y 820 puntos, de la hoja «Poner al día» y de Inicio vacío. No se instaló ni se abrió la app.
- Instalada en la M1 con la app cerrada: build `c0ef1b262782`, firmada con Apple Development. `codesign --verify --deep --strict` en verde y los requisitos designados de la app y del agente (`xyz.nu9ve.agent`, equipo `CL6T53DD56`) se conservan. Build anterior en `app-backups/9491b2b5.app`. La app no se abrió.
- Pendiente: aceptación en ventana con la data real, el paso rápido de una tanda dentro del lote con SSD1 y el verde del controlador sobre una fila de tanda.

### Enlaces y tandas en Descargas · 2026-12-01

- Inicio guarda y amplía Enlaces, con revisión por URL y descargadores configurables. Tandas en Descargas descubre carpetas de audio, compara por SHA-256 con el SSD de trabajo, mueve las pistas revisadas a la Papelera tras verificar la tanda y ofrece respaldarla desde el SSD. La prueba de transferencia temporal adopta un archivo renombrado, copia el nuevo, comprueba la Papelera, repite el plan y luego verifica el respaldo. Un conflicto conserva los originales. Otro fixture ejecuta un descargador simulado y registra la procedencia.
- Verificación local: suite Rust con `TMPDIR` físico y `TZ=America/Phoenix`, Clippy con `-D warnings`, prueba enfocada de reanudación tras un retiro parcial y 66 pruebas Swift. Se revisó el render de Inicio en QA aislada. Inglés sin faltantes.
- Instalada en la M1 con la app cerrada, build `4b77908f527b` desde `9d55cd8`, firmada con Apple Development. Pasó `codesign --verify --deep --strict` y se conservaron los requisitos designados de la app y el agente. El motor instalado guardó y leyó un enlace y detectó una tanda sintética con catálogo y Descargas temporales. Build anterior en `app-backups/0839a3fd.app`. La app quedó cerrada.
- Pendientes una corrida con los descargadores reales, la apertura en dos perfiles de Brave y la aceptación en ventana con SSD1. [Flujo](features/product-flows.md#enlaces-y-tandas-en-descargas).

### Ingresos físicos y Resultado en el Launchpad · 2026-12-01

- El usuario completó el ingreso de la Insta360 X3. El catálogo local, consultado en sólo lectura, registra el job `7d2f54a7` como `completed`, con 77 unidades Insta360 y 233 copias.
- El usuario incorporó el export de misiones, releyó la MAVIC200, completó la ingesta y expulsó la SD. Consulta de catálogo: job `4acb67f8` en `completed`, 279 fotos DJI con proyecto asignado y 839 copias, más la unidad de soporte incluida en el plan.
- Fuentes horizontales en ambos tamaños, pie adaptable y acciones de Resultado compartidas por UI y MIDI. La animación MIDI de una SD empieza en la parte inferior. Los pads de fuentes y miniaturas repiten mientras se mantienen apretados. [Mapa y buenas prácticas](features/save-all.md#resultado-en-el-launchpad--2026-12-01)
- Core `e4feefa` aporta pulsación y liberación de los controles momentáneos. Pasaron 16 pruebas Rust de superficie en Core, 66 pruebas Swift (una medición opcional omitida), la extracción de localización inglesa y el control del pin. Se corrigió el solapamiento del selector al plegarse y se cotejaron Entrada y Flujo a 440 px con fixtures. La corrida visual completa `--qa-ingest-choices` agotó su plazo, como el 30 nov.
- Build local `38128a3a4d8c` instalada con la app cerrada y firmada. La compilación emitió avisos de aislamiento en el bisel Win9x y de recorte de símbolos de Rust (`libLLVM.dylib`). La firma estricta pasó y ambos binarios del bundle reportaron sus versiones. Queda comprobar físicamente el mapa nuevo de Resultado, el sentido del barrido y el scroll sostenido.

### Seguimiento de uso diario · 2026-12-01

- El usuario vio encendidos en Inicio los cuatro pads de Resultado de la fila 3. Nüün enviaba estado `off` con color explícito y el agente dibujaba el color pedido. La corrección omite el color cuando la acción está apagada. Se cubrió Resultado → Inicio, con «Poner al día» y el pad de tamaño disponibles. Queda el recorrido en el Launchpad físico.
- Conversaciones ofrece elegir un SSD con vista previa del árbol por dispositivo, reconoce la carpeta ya creada y conserva versiones divergentes sin evidencia de una copia previa. Inicio ofrece respaldo y actualización a pedido, y comprueba cuándo toca el aviso al volver a la ventana. El resultado muestra el respaldo y la copia de trabajo por separado. Pendiente comprobar la selección de ESSD y el intervalo de tres días en uso real. [Flujo](features/suite-disks-flows.md#2-respaldo-de-conversaciones-por-dispositivo)
- Copias entre discos: el usuario reportó unas 300 fotos nuevas en 5–6 mil y una cola larga de verificación. La nueva ejecución reutiliza un recibo cuando ambos archivos conservan tamaño, mtime, ctime e inode, y deja fuera del progreso de copia lo que cubre ese recibo. Con un recibo antiguo, la primera relectura registra los sellos completos. Una prueba con dos archivos cubiertos y uno nuevo verificó la reutilización y el bloqueo si se cambió un archivo conservando tamaño y mtime después de revisar. Queda medir una copia grande real.
- Verificación local: `swift test --package-path native/Nuun` pasó 66 pruebas y omitió una medición. La biblioteca Rust pasó 294 pruebas, con 19 omitidas, y se repitieron los grupos de `work_copy` y `suggestions` tras extender sus pruebas. Inglés sin faltantes y pin `e4feefa` al día.
- Instalación M1: build firmada `f595f9c53b5f` con el agente 0.5.2. Pasaron la firma estricta de la app instalada, la comparación de los requisitos designados de app y agente, y una consulta RPC de vista previa en una carpeta temporal desde el motor firmado. La app quedó cerrada y la anterior se conserva en `app-backups/42baaef3.app`. El primer intento se detuvo por falta de `fontTools` en `.venv`; el empaquetado pasó con el Miniforge existente. Siguen los avisos conocidos del bisel Win9x y `rust-objcopy`.

### Ingreso 360 y controlador · 2026-11-30

- La tarjeta ExFAT real permitió reproducir que FreeFrame quedaba como un MP4 suelto y el proxy como soporte. Rust agrupa el par `PRO_VID` y `PRO_LRV` por carpeta, fecha, hora y secuencia. La vista previa en catálogo temporal propuso 218 archivos en `360/videos`, ocho en `360/images` y siete de soporte. FreeFrame conserva los dos nombres juntos; el plan tenía limpieza desactivada y no se aplicó.
- En macOS, el pie, el atajo y el verde inferior comparten la decisión de avanzar. Antes de abrir Flujo se requiere una fuente inspeccionada, proyecto aplicable y clasificación cuando corresponda. Para preparar un plan con limpieza, un export de misión requerido sigue bloqueando. Conservar la tarjeta permite preparar el plan sin ese export. El pad superior abre «Poner al día» desde Inicio y muestra progreso de copia en la compacta. [Controles](features/save-all.md#desde-el-controlador--2026-11-29)
- Miniaturas: la vista prefiere el proxy del grupo 360 o la imagen compañera de un RAW. Se generaron cuadros de LRV normal y FreeFrame desde los originales con AVFoundation y miniaturas INSP/DNG con ImageIO. Los archivos como `.list` muestran un icono centrado. Queda verificar una copia de muestra. La miniatura se genera en nüün con APIs de macOS; abrir Studio evalúa sólo la importación del conjunto archivado. Pasaron 24 pruebas del planificador Rust, 58 pruebas Swift, Clippy enfocado y localización. El render aislado `--qa-ingest-choices` agotó su plazo; queda pendiente la comprobación visual en la ventana y con el aparato.
- **Instalación M1:** build `28475bbf68ea` a partir del árbol local sobre `a73843f`, con el agente 0.5.1. El entorno `.venv` carecía de `fontTools`; el empaquetado terminó con el Miniforge existente. Firma estricta y requisitos designados de app y agente cotejados con la build anterior. Se dejó la app cerrada.

### Cierre y fuentes de la compacta por MIDI · 2026-11-30

- «Cerrar» y el rojo, desde Entrada, descartan la ventana compacta y conservan el borrador. Las tarjetas reconocidas se muestran antes de las genéricas cuando ya estaban montadas. Al seleccionar una se inspecciona y se enfoca el proyecto si falta.
- Launchpad Pro: en Entrada, segunda fila con seis tarjetas y paginación en los extremos. La esquina superior izquierda cambia el tamaño. La superior derecha se apaga en el diálogo de «Poner al día»; confirmación, progreso, error y cierre se indican abajo. Se preservan los controles ocupados en el mapa del usuario. [Mapa y reglas](features/save-all.md#desde-el-controlador--2026-11-29)
- Gate: 59 pruebas Swift, incluidas la paginación y el apagado con un agente simulado; 24 pruebas regulares de `nuun-engine`, 24 del planificador y `cargo fmt`. Build firmada e instalada `f910ae706d7c`, con la app cerrada. Pendiente el recorrido visual y con el Launchpad físico.

### Galería y fila de fuentes de la compacta · 2026-11-30

- Al elegir una fuente, Entrada recoge el selector y conserva arriba su nombre. El proyecto general queda bajo la galería. «Editar asignación» abre el inspector del conjunto seleccionado o visible, con los controles de cada unidad. Las miniaturas mantienen su propio scroll.
- MIDI incluye Stalker en el orden de las fuentes, ilumina en la segunda fila desde la primera columna, usa 7 y 8 para desplazar y atenúa esas luces en el límite. El pad de tamaño usa el color del tema atenuado. Se migra el mapa de fábrica previo y se conserva una fila personalizada. [Mapa](features/save-all.md#desde-el-controlador--2026-11-29)
- Gate: 61 casos Swift, con pruebas nuevas para la selección de Stalker, las luces de desplazamiento y la migración de un mapa de fábrica. Localización inglesa sin faltantes. La fila en disco coincide con el mapa antiguo de fábrica. Build instalada con la app cerrada; pendiente comprobar la galería y el Launchpad físico al abrir.

### Cambio de tarjeta y miniaturas por MIDI · 2026-11-30

- El usuario completó el ingreso 360 y exportó. El catálogo registra `7d2f54a7` como `completed`, con 77 unidades Insta360, 233 copias registradas y limpieza incluida en el plan.
- La compacta elige la tarjeta recién montada, conserva el ingreso en curso cuando corresponde y descarta del pie el mensaje y el progreso del resultado anterior. Con el importador rápido activo y destino en línea, una tarjeta reconocida como DJI inicia inspección. El aviso de export pendiente queda fijo sobre la galería. La MAVIC200 ya no estaba montada durante la lectura de esta sesión; sin cotejo de sus fotos. `missions_review` en MEDIA502 devolvió cero exports en Descargas.
- Scroll vertical de miniaturas por MIDI en `pad-6-1` y `pad-7-1`; luces atenuadas al llegar a cada extremo. Pasaron 63 casos Swift, incluidos la política de inspección y los límites de scroll. Queda la aceptación en ventana y con el Launchpad físico. [Controles](features/save-all.md#desde-el-controlador--2026-11-29)

### Misiones primero en el verde del Launchpad · 2026-11-30

- En lectura aislada de MAVIC200 con MEDIA502 hubo 280 unidades, 279 fotos en `pending_export` y un export nuevo en Descargas. El export quedó pendiente para la prueba física del usuario.
- La acción principal incorpora y espera la relectura antes de habilitar el avance. Se queda en Entrada para que la siguiente pulsación abra Flujo o enfoque el campo de proyecto. El aviso sólo muestra el conteo y la situación del export. [Contrato](contracts/ingest-flow-v1.md#barra-y-montaje)
- El scroll vertical queda debajo de los pads de fuentes en la columna derecha (`pad-3-8` y `pad-4-8`). Se migra el par anterior de fábrica si ambos pads nuevos están libres. [Controles](features/save-all.md#desde-el-controlador--2026-11-29)
- Pasaron 64 pruebas Swift y `plutil -lint` de la tabla inglesa. Build instalada con la app cerrada. [Aceptación física posterior](#ingresos-físicos-y-resultado-en-el-launchpad--2026-12-01).

### El registro de acción sobre `nu9ve-progress` · 2026-11-30

Encargo del core ([el núcleo del registro de acción](https://github.com/nu9ve/core-history/blob/29daad8/docs/suite-adoption.md#el-núcleo-del-registro-de-acción)), en dos commits:

- `8dd83cc`: `rust/nu9ve-progress` fijado (core `bc11c89`, mismo commit que antes) y en el workspace del motor.
- `de6d1bb`: [`action.rs`](../engine/crates/nuun-media/src/action.rs) usa `open`, `apply`, `finish`, `may_start`, `close_abandoned`, `expired`, `Throttle` y `Heartbeat` del crate. `CatalogStore` es su `Store` sobre `metadata` (`action-progress:<id>` y `closure-progress:<id>`), con `touch` como el `UPDATE` condicional de antes; el `Meter` llena un `Measure`. Se quedan en nüün `within`, el alias `closure-progress`, `common_stage` y los textos.
- **Cambia una regla** (decisión del usuario, 27 nov): un registro `running` sin latido por más de 60 s ya no se reemplaza en silencio. `action_progress` lo devuelve como `failed` (`internal_error`, «The action stopped: its process is gone.», no reanudable) y la poda de la acción siguiente lo guarda así; se retira un día después, como los demás cerrados.
- **Los tres desvíos, arreglados:** `complete` mueve `progressed_at`; `open` no escribe `files_done`/`files_total` en 0 si no los sabe (el fixture de la app perdió esos ceros); un archivo terminado pasa el throttle (`Throttle::force`).
- **Gate** (`TZ=America/Phoenix`, `TMPDIR` físico): Rust del workspace en verde (292 en `nuun-media`, 3 pruebas nuevas en `action`), fmt y Clippy `-D warnings`; Swift **58** (incluye `engineRecordsPassTheCoreReader` con el fixture nuevo); Python 71 con una falla, `test_delivery_partial_hash_offline_and_retry`: `clipper-core did not answer in time` con la suite completa; sola, `test_engine_closure` pasa 5 de 5. `check_localization.py` sin faltantes, `compileall`, `sync-core.sh --check` y `git diff --check`. El `--check` avisa que el core siguió después de `bc11c89` sólo en `docs/suite-adoption.md` (`35882ab`); no se volvió a fijar.
- **Instalado en la M1:** `d5ab25b22af0`, firmada con Apple Development y verificada; agente 0.5.1 en el bundle. Sin abrir: falta verla en uso (una acción larga que avance y cierre; la vista no cambia).
- **Para el core:** en [Cada app](https://github.com/nu9ve/core-history/blob/29daad8/docs/suite-adoption.md#cada-app) y en la tabla de piezas, `nu9ve-progress` ya lo adoptó nüün (`8dd83cc`, `de6d1bb`); queda nove.

### Launchpad con el aparato: bucle del verde, salida limpia y agente 0.5.1 (E2, tercera vuelta) · 2026-11-30

El usuario probó la segunda vuelta con el Launchpad en la M1. Lo que salió, y lo que se arregló aquí o en el core ([informe del core](https://github.com/nu9ve/core-history/blob/29daad8/docs/adoption.md#nu9ve-surface-v1), core `bc11c89`):

- **El agente 0.5.0 se trababa** (bloqueo mutuo en `nu9ve-midi`: `CoreMidi::open` llamaba a `MIDIPortConnectSource` con su candado tomado mientras CoreMIDI entregaba paquetes). Síntomas: `pad-1-8` no hacía nada, quedaba un cuadro fijo de 4 pads y no se apagaba al cerrar nüün. Se encontró con el registro nuevo de nüün (`210767e`) y `sample` del agente. **Arreglado en el core** (agente 0.5.1).
- **`MIDIClientCreate: -2`** al volver nüün: el agente desechaba su cliente CoreMIDI al irse la última app y no podía crear otro en el mismo proceso. **Arreglado en el core** (un cliente por proceso, y un vigilante que reinicia el agente). Hasta hoy se destrababa con `launchctl kickstart`.
- **El Live Port:** el agente abría también «Launchpad Pro Live Port». **Arreglado en el core** (sólo los puertos del perfil).
- **En nüün:**
  - `210767e`: registro `controller` (`log show --predicate 'subsystem == "app.nu9ve.media" AND category == "controller"'`).
  - `afba853`: apaga luces y efectos antes del `bye`; la ventana cerrada, minimizada u oculta cuenta como fuera.
  - `abad36b`: el verde ya no replanea en bucle. Un plan agregado con otra clave, o un pendiente que no se puede planear (finales sin su carpeta publicada), se abría una y otra vez; ahora cada pendiente se abre una vez por visita. Además, partículas medianas en verde y rojo y un `burst` al pulsarlos (pedido del usuario).
  - `5c88d3c`: el instalador sólo cuenta como abierta la app, no un proceso de pruebas.
  - `6ab9abf`: el agente falso de las pruebas ya no deja procesos colgados en estado U.
  - `16647e4`: core fijado en `bc11c89`.
  - `77e5241`: `SurfaceClient.leave`, `MIDIColor.nearest` y `FakeAgent` de `Nu9veSurfaceTesting` en lugar de las copias de nüün; «Transferir» copia con `sweep` (barras verdes por las filas) si el agente lo dibuja.
- **Probado por el usuario en el aparato** (con el agente 0.5.0 destrabado a mano): el botón abre «Poner al día» y al cerrar nüün el Launchpad deja de mostrar su página (`afba853`). El recorrido completo con verde hasta aplicar no se llegó a ver: el bucle se arregló después (`abad36b`).
- **Gate** (`TZ=America/Phoenix`, `TMPDIR` físico): Rust del workspace en verde (289 en `nuun-media`), fmt y Clippy con y sin `fixture`; Python 71; Swift **58** (12 en `CatchupSurfaceTests`, 5 corridas seguidas sin procesos vivos después); `check_localization.py`, `profile-examples.py` y `bench-examples.py --check`, `sync-core.sh --check` (`bc11c89`) y `git diff --check`.
- **Instalado en la M1:** nüün `dba9ada84648` (desde `77e5241`), firmada con Apple Development (equipo `CL6T53DD56`). Una instalación intermedia salió firmada ad hoc por error (faltó `--identity` en `build_media_app.py`) y macOS volvió a pedir permisos; se reinstaló firmada. **Agente 0.5.1** instalado con `nu9ve agent install --by nuun --auto`: `serving … (pid 17165, started by launchd)`.
- **Después** (`1323d05`, build `0bddb8724141`): el usuario vio «Two plans use the same or overlapping sources». El mismo plan de finales (e64, `03_subidos`) estaba en el lote también bajo la clave de `nu9vexyz`: su plan había fallado (sin carpeta publicada) y «Agregar al lote» guardó el plan de e64 que seguía en pantalla. `planFinals` ahora apunta el grupo sólo cuando su plan existe, y `addToSaveAll` deja una clave por plan. El duplicado se quitó con `save_all_save_draft`.
- **Después, otra vez:** al confirmar el plan salía «Choose this profile's published folder in Flows first». Causa: `finals_status` cuenta como pendiente todo lo de un perfil sin carpeta publicada, así que `nu9vexyz` (un master suelto, `dontstopjennysgraduaciones.mov`, y **ninguna subcarpeta** en `ESSD/002_finales/nu9vexyz`) entraba en «Poner al día» marcado por defecto y el verde intentaba planearlo. Ahora un grupo de finales sin carpeta publicada se muestra bloqueado, con el motivo y «Abrir Flujos»: no se marca, no cuenta para el Launchpad y el verde lo salta. Si un pendiente falla al planearse, el verde vuelve a la hoja y sigue con el siguiente en vez de quedarse en el error. Inbox y Flujos ya ocultaban «Mover al respaldo…» en ese caso. Lote real leído con el motor instalado: un solo plan, los finales de `e64`. Swift 58 y `check_localization.py` en verde (`25b688d`, build `13805f0310d3`). Para respaldar los finales de `nu9vexyz` hay que crear su carpeta de publicados (p. ej. `03_subidos`), mover ahí lo publicado y elegirla en Flujos.
- **Queda en la M1** un proceso de pruebas viejo en estado U (pid 88125, de antes de `6ab9abf`) que no se deja matar; se va al reiniciar la Mac.
- **Aceptación reportada por el usuario, 30 nov:** usó MIDI para «Poner al día», copió todos los finales de e64 y quedó al día con lo que podía procesar. El catálogo registra el job `37451e7c` como completado el 30 nov, con 23 copias en MEDIA502 y 23 retiros en `ESSD/002_finales/e64/03_subidos`. El reporte de uso por MIDI no identifica build.
- **Falta, a mano:** rojo para volver y pausar, salida limpia y reapertura, «Transferir» en compacta con `sweep`, desconectar durante una acción y reconectar, Note ↔ Programmer y uso mientras Stalker graba.

### Launchpad: verde y rojo, y «Transferir» en la compacta (E2, segunda vuelta) · 2026-11-29

El usuario probó `933598081fc9`: al pulsar se ponía naranja, pero no abría «Poner al día». Pidió que el aparato maneje la pantalla. Decidido por él el mismo día, con las recomendaciones de esta sesión (detalle en [Poner al día · desde el controlador](features/save-all.md#desde-el-controlador--2026-11-29)):

- **Commits:** `cf3667b` (el botón abre la hoja; verde y rojo; selección por omisión) y `2b4e18b` (la compacta). Sin subir.
- **El botón** (`pad-1-8`) abre «Poner al día» al frente a la primera pulsación, como el de la app. Ya no hay doble pulsación ni espera de 4 s.
- **Verde** (`pad-8-8`, `nuun.confirm`): el botón principal de lo que se ve, un paso por pulsación (Revisar selección → ingreso de cada pendiente sin plan con su flujo por omisión → Calcular impacto → Aplicar lote). **Rojo** (`pad-8-1`, `nuun.cancel`): vuelve un paso; desde el primero cierra y deja nüün en la vista y el fondo de antes; mientras aplica, pausa. Se encienden sólo con la hoja o el ingreso abiertos. «Sólo lo revisado» sigue valiendo: se aplica lo que la pantalla mostró.
- **Selección por omisión:** sólo los flujos claros (finales, tarjetas con recomendación de la receta, Stalker con proyecto); lo demás, desmarcado la primera vez.
- **Compacta:** al abrirse, `focus` da la página a nüün (no la mueve si está fijada). `pad-1-8` es «Transferir», en verde, el mismo paso que el verde; `converge` verde mientras el plan espera y `glow` verde con el avance de la copia. El efecto de líneas que pidió el usuario no existe en el core: queda pedido en el informe.
- **El mapa** de la primera build gana verde y rojo sólo si esos pads están libres.
- **Gate:** el mismo de arriba en verde; Swift **56** (10 en `CatchupSurfaceTests`).
- **Falta, a mano** (lo hace el usuario):
  1. Instalar una build con `2b4e18b`.
  2. En Inicio, pulsar el botón: se abre «Poner al día» al frente, también con nüün al fondo.
  3. Recorrer la hoja con verde hasta aplicar, y volver con rojo desde cada paso.
  4. Insertar una tarjeta: la compacta toma la página; «Transferir» y verde avanzan hasta copiar, y rojo vuelve.
  5. Repetir con el Launchpad desconectado a mitad, en Note y de vuelta en Programmer, y con Stalker grabando.

### Launchpad: «Poner al día» con efectos (E2) · 2026-11-29

Fase E2 de la [propuesta de efectos](https://github.com/nu9ve/core-history/blob/29daad8/docs/surface-effects-next.md) (§5). Detalle de uso en [Poner al día · desde el controlador](features/save-all.md#desde-el-controlador--2026-11-29).

- **Commits:** `ae22da7` (core fijado en `28c69f6`: `Nu9veSurface` con efectos, `Nu9veMIDI`, contratos de surface y de controller-map, agente 0.5.0; ya subido), `7aba511` (`save_all_apply` con `progress_id`), `617a669` (`CatchupSurface` en NuunCore y sus pruebas), `e166605` (la app: Inicio, pendientes, avance, `focus`, color del tema, interruptor en Controladores).
- **Decisión del usuario (2026-11-29), «sólo lo revisado»:** la segunda pulsación aplica sólo los planes ya revisados y agregados al lote, con `save_all_review` y `save_all_apply` y su digest, y sólo si todo cabe. Sin lote revisado no ejecuta nada: trae nüün al frente con «Poner al día» abierto. Las partículas cuentan las unidades de los planes revisados más uno por pendiente sin plan.
- **Robustez:** sin agente, modo directo con sólo el botón; agente sin `effects` (antes de 0.5.0), sólo la luz; si el agente se reinicia, `SurfaceClient` manda otra vez estado y efectos (no los `once`). El aparato que se va, se apaga o sale de Programmer, la página de otra app y la atenuación con Stalker grabando son del agente 0.5.0 (surface §4.1 y §4.2): nüün no hace nada propio y sigue mandando su estado.
- **Gate** (`TZ=America/Phoenix`, `TMPDIR` físico): Rust del workspace en verde (289 en `nuun-media`, con `batch_reports_into_its_action_record`), fmt y Clippy con y sin `fixture`; Python en verde; Swift **54** (8 nuevas en `CatchupSurfaceTests` con un agente falso: ciclo, plazo de 4 s, fallo, agente 0.4.1, reinicio del agente, modo directo y mapa; no abren CoreMIDI); `check_localization.py` sin faltantes, `profile-examples.py` y `bench-examples.py --check`, `sync-core.sh --check` (`28c69f6` al día) y `git diff --check`. En la primera corrida fallaron `cargo fmt --check` (la prueba nueva) y cuatro cadenas sin inglés; ambos arreglados antes del commit.
- **Reemplazado** el mismo día por la [segunda vuelta](#launchpad-verde-y-rojo-y-transferir-en-la-compacta-e2-segunda-vuelta--2026-11-29): la doble pulsación desaparece y la prueba a mano pasa allá.

### Nota para la sesión del core: la fila de nüün está atrasada · 2026-11-29

Repaso de los documentos de nüün contra el core en `eb8ff84` (el fijado, sin commits detrás). Sólo documentos: ningún cambio de código ni de comportamiento.

- **[Cada app](https://github.com/nu9ve/core-history/blob/29daad8/docs/suite-adoption.md#cada-app):** la fila de nüün dice que **sigue** volver a fijar el core y firmar el agente con `--team-requirement`. Ya está: `b203ce3` (core `eb8ff84`) y `426bb40`. Build `ed0543e44dc3` en la M1 con el agente 0.4.1, que arrancó sin pedir el llavero ([abajo](#nota-para-la-sesión-del-core-el-llavero-y-la-firma-del-agente--2026-11-29)).
- **[Copias fijadas al 2026-11-29](https://github.com/nu9ve/core-history/blob/29daad8/docs/suite-adoption.md#copias-fijadas-al-2026-11-29):** nüün está en `eb8ff84` (`b203ce3`), no en `5888153`, y la build instalada es `ed0543e44dc3`.
- **[`actions-next.md` §2](https://github.com/nu9ve/core-history/blob/29daad8/docs/actions-next.md):** dice que nüün no adopta la época `tinted`; la adoptó el 26 nov (F3) y «Con tu color» es la opción por omisión.
- ~~**Sigue en nüün** el encargo de [`nu9ve-progress`](https://github.com/nu9ve/core-history/blob/29daad8/docs/suite-adoption.md#el-núcleo-del-registro-de-acción), sin empezar~~ ([hecho el 30 nov](#el-registro-de-acción-sobre-nu9ve-progress--2026-11-30)): es el punto 2 de [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#siguiente-en-orden-2026-11-29). L2-nüün (*looks* de luces) queda como decisión del usuario.
- **De paso, en nüün:** las entregas del 9 al 29 nov y las builds anteriores de la M1 pasaron a la [bitácora](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md); CONTEXT y la lista «Siguiente» de PLAN, al día.

### Nota para la sesión del core: el llavero y la firma del agente · 2026-11-29

**Resuelto el mismo día:** el core sumó `nu9ve_sign.py --team-requirement` (`23ad5f5`), y nüün lo fijó en `eb8ff84` (`b203ce3`) y firma así el agente (`426bb40`). En la M1, el 0.4.1 firmado por equipo reemplazó al 0.4.0 y arrancó sin quedarse en `SecItemCopyMatching`. Gate: Python 71, Swift 46, `test-nu9ve-sign.py`, Rust del workspace, fmt, Clippy y `sync-core.sh --check` en verde. De aquí en adelante, ni una versión nueva, ni un certificado renovado, ni otra Mac del equipo deberían volver a pedir el llavero; la M4 lo confirmará en su próxima instalación.

Al pasar del 0.3.2 al 0.4.0, el agente se detuvo en `SecItemCopyMatching` hasta que el usuario aprobó el llavero. Los dos están firmados con la misma Apple Development (equipo `CL6T53DD56`), pero cambió el **identificador** de la firma: `build.rs` de `nu9ve-mcp` 0.4.0 incrusta un Info.plist con `CFBundleIdentifier` `xyz.nu9ve.agent`, y `codesign` lo toma como identificador. El requisito designado pasó de `identifier nu9ve and …` a `identifier "xyz.nu9ve.agent" and …`, y el llavero (el de archivo, el de inicio de sesión) lo trata como otra app.

- **Una sola vez:** con el mismo identificador y el mismo certificado, las siguientes versiones no deberían preguntar, siempre que se haya elegido «Permitir siempre».
- **Lo que sigue frágil:** `nu9ve_sign.py` deja el requisito por omisión, que fija el **CN del certificado** (`certificate leaf[subject.CN] = "Apple Development: …"`). Vuelve a preguntar al renovar el certificado o al firmar en otra Mac con otro Apple Development (la M4).
- **Propuesta:** firmar el agente con un requisito explícito por equipo, como el que ya usa §3.1 para comprobar: `-r='designated => identifier "xyz.nu9ve.agent" and anchor apple generic and certificate leaf[subject.OU] = "CL6T53DD56"'`. Haría falta una última aprobación al cambiar el requisito, y después ninguna por versión, renovación ni Mac. Es del core (`nu9ve_sign.py`, prácticas §2.1); nüün no lo cambia en su copia.

### Los dos íconos de nu9ve-icon-v1 · 2026-11-29

Encargo del core ([adopción](https://github.com/nu9ve/core-history/blob/29daad8/docs/adoption.md#nu9ve-icon-v1)), pedido por el usuario.

- **Core fijado en `5888153`** (`21e00b6`). Se suman a los paths `brand/scripts`, `brand/sources` y `brand/fonts.json`, más `nu9ve-lights`, `nu9ve-hue` y `nu9ve-kasa`, que necesita el agente 0.4.0 (luces en lectura).
- **Empaquetado** (`c2b4c2f`): `build_media_app.py` corre `make-icons.py nuun` desde la copia fijada hacia una carpeta temporal, en unos 5 s. `AppIcon.icns` (MediaBender) es el ícono del paquete. `AppIconOriginal.icns` (nüün, cartel suizo) y la plantilla de la barra de menús van como recursos. Nada generado entra al git, y sale `scripts/media_icon.swift`.
- **App:**
  - Ajustes → Apariencia → **Ícono** muestra los dos y se aplica en el momento (`AppIconSwitcher`, clave `icon`, MediaBender por omisión).
  - Se aplica en `applicationWillFinishLaunching`, antes de la primera ventana.
  - La barra de menús usa la plantilla monocroma del Bender, con los mismos estados (`…` y `•`).
- **Pruebas:**
  - Python 70, con una nueva: el ícono sale del generador y no hay `.icns` en git.
  - Swift 46 y Rust del workspace en verde, con fmt y Clippy.
  - `sync-core.sh --check` al día y sin `__pycache__` en la copia.
- **Falta:**
  - Mirarlo en ventana: la opción, el Dock con «Original» y la barra de menús.
  - La marca de la barra de título (`mark.*`), que es opcional.
  - Windows (`app.ico` y `AppWindow.SetIcon`), en el PC.
  - Que la sesión del core marque la fila de nüün en su adopción.

### F5 (g): ya no hay Python en `media/` · 2026-11-29

Pedido del usuario: terminar de retirar Python. La condición previa la cumplió Clipper el mismo día (`9b2774ca`): sus cuatro pruebas del guardián corren contra el motor real y ninguna prueba suya usa el Python de nüün.

- **`reclaim`** (`2fde8a4`): leía una sola fila de `PRAGMA incremental_vacuum`, así que el índice de discos no devolvía espacio. Ahora lee todas. `replaced_rows_give_their_space_back` deja de estar ignorada: fallaba antes del cambio y pasa con él.
- **`nu9ve save` en Rust** (`bdb9dbd`, decisión del usuario: portarlo, no retirarlo): `nuun-engine save` repite `media/save.py` sobre `defaults`, `volumes`, `plan` y `apply`. Mismos argumentos y confirmaciones (`SOLO MEDIA`, `GUARDAR`). **Diferencia:** `save all` toma las tarjetas de `source_cards`, no los nombres de `config.local.json`. `nu9ve.py media` y `save` ceden el proceso al motor (la build más reciente del checkout, luego la app instalada); sin motor, un mensaje y salida 1.
- **Borrado** (`e9ec688`): los 37 módulos de `media/`, 25 archivos de prueba de Python (unas 380 pruebas, todas del motor de Python; su cobertura en Rust, en la [auditoría](platforms/python-retirement-audit.md)), `engine_golden.py` y `engine_shadow.py`. El dorado y las respuestas de la CLI y el MCP quedan congelados en git. `sandbox.py compare` pasa a `ingest`, sólo con Rust, con el historial de misión congelado. `engine_bench.py` mide sólo Rust.
- **Bundle sin Python:** `Resources/backend` lleva sólo `nuun-engine` y `nu9ve`, sin `source/` ni `backend-config.json`. La app ya no lee la configuración de Python. Build de prueba en `dist/Nuun-nopython-202045.app`, firmada con Apple Development y con `codesign --verify --deep --strict` en verde.
- **Gate** (`TZ=America/Phoenix`, `TMPDIR` físico):
  - Rust: workspace en verde (288 en `nuun-media`, 18 en el motor con 4 nuevas de `save`). Las ignoradas del dorado congelado pasan 24 de 24. Quedan aparte, como siempre, `cancel_file_child` (un proceso hijo) y `real_export_copy_ingests_once` (un export real). fmt y Clippy con y sin `fixture`, limpios.
  - Python 69 de 69, con `test_save_rust.py` (5, de punta a punta con `EngineFixture`). Swift 46.
  - `check_localization.py` sin faltantes, `profile-examples.py` y `bench-examples.py --check` en verde, `git diff --check` limpio.
- **Instalado** después en la M1 (`f7687224ed9d` y luego `2c21b4425255`): el bundle no tiene ningún `.py`, la firma pasa y el agente corre.
- **`sync-core.sh --check`:** avisa que el core avanzó después de `81abd2b` (`15ef301`, `8cf7608`: íconos, ayudantes y docs). No se volvió a fijar.
- **Lo que rompió fuera, y la auditoría no tenía:** dos scripts de prueba de **Stalker** importan el `media/` de Python de nüün: `scripts/test-retitle-bridge.py` (`Catalog`, `retitle`, `producer`, `MediaError`) y `scripts/test-contract-closure.py` (`resolve`). Contra nüün en `7a5a4d4`, antes del borrado, el puente pasaba 22 de 22; ahora no carga. En Clipper, `tests/test_media_handoff.py` pasa 22 y fallan las dos variantes de `test_real_stalker_coordinator_with_real_clipper_dependencies`, que cargan ese script de Stalker. La app y el uso real no cambian: Stalker habla con `nuun-engine serve`. El arreglo es de Stalker, con `EngineFixture` (aviso en [quién llama](platforms/media-cli-callers.md#paso-g-hecho-el-2026-11-29)).
- **Falta:**
  - Que Stalker pase esos dos scripts a `EngineFixture`.
  - Una corrida de `nu9ve save` con una SD real, cuando la pidas.
- **Exclusión local de Clipper:** en uso normal ambas apps comparten `~/.cache/clipper/.media-access.lock`. El contrato de Clipper reserva `CLIPPER_MEDIA_LOCK` para corridas aisladas. Se mantiene la ruta fija en Rust y se aísla `HOME` en QA. [Contrato](contracts/media-library-v1.md#exclusión-local-de-liberación--28-octubre-2026)

### Seguimiento local de F5 · 2026-11-30

- `sandbox.py ingest` seguía importando los generadores JPG/DNG de una prueba eliminada en F5. Al recuperarlos, el plan aún fallaba con `defaults_required` por falta de valores sintéticos de perfil y lugar. Corregidos ambos en el sandbox. Con imágenes FAT32, ExFAT y HFS+ montadas en un entorno temporal pasaron siete escenarios: Sony quedó `camera_action_required`; GoPro, H6 y Canon terminaron; DJI conservó la fuente cuando faltaba el export o se eligió conservarla y terminó al incorporar una misión. Se desmontaron y retiraron las imágenes.
- `serve` anuncia en `engine_info.ported` las lecturas que ya atiende por el registro, incluidas `captures` y `retitle_operations`, y `retitle_capture` en plataformas que permiten esa escritura. `rpc-serve` conserva su anuncio y enrutamiento. El cambio responde a la [integración con Stalker](#captures-y-el-retitulado-por-serve-para-stalker--2026-11-29).
- Verificación: `cargo test --locked --offline -p nuun-engine` (24 pruebas, más tres del dorado con `--ignored`), 20 de 20 ejemplos compartidos de `nu9ve-engine-v1` por NDJSON y una consulta de capacidades al binario en ambos modos. El build release para el sandbox produjo el aviso conocido de `rust-objcopy` y terminó. El cambio de capacidades queda en código local, sin instalación.

### El agente se actualiza solo al abrir nüün (agente §3.1) · 2026-11-29

Respuesta a la [nota de abajo](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#nota-para-la-sesión-del-core-el-agente-se-queda-atrás--2026-11-29). El core escribió [§3.1](../vendor/nu9ve-core/contracts/nu9ve-agent-v1.md#31-actualizar-solo-versión-menor-del-2026-11-29) (decisión del usuario): una app oficial de la suite, firmada por su Team ID y en Aplicaciones, actualiza sin preguntar un agente más viejo.

- **Core** fijado en `81abd2b` (`3e7f903`): `nu9ve-mcp` 0.3.2 e `nu9ve-ipc` 0.1.1; `nuun-engine` pide `=0.1.1`. Llegan también `nu9ve-icon-v1`, `AppIconSwitcher` y la propuesta de luces, sin usarlos.
- **App** (`a73570a`): al arrancar, `SuiteAgent.autoUpdate` corre `nu9ve agent install --by nuun --auto` fuera del hilo principal y antes de `state`; nunca con `NU9VE_AGENT_DIR`. Con `auto: update`, Ajustes → Suite dice una vez «Se actualizó el agente a <versión>». El binario decide las siete condiciones; nüün no las repite.
- **Pruebas:** Swift 46 (nueva `autoAtLaunchNeverUpdatesInQA`: en QA no se lanza y el binario responde `qa` sin escribir `agent.json`); Rust del workspace en verde con `TZ=America/Phoenix` y `TMPDIR` físico (sin ellos fallan las de `action`, `missions` y `project_keys`, como antes); fmt, Clippy y `sync-core.sh --strict`.
- **En la M1:** instalada `e216f96c478a` y abierta una vez. `agent.json` pasó del 0.2.2 (`installed_by: installer`) al 0.3.2 con `installed_by: nuun`; el binario instalado lleva el Team ID `CL6T53DD56` y launchd lo dejó `running`. Durante unos segundos `state` dio `installed` mientras arrancaba.
- **Falta:** ver en ventana el aviso de Ajustes; comprobar que Stalker deja el modo directo con el 0.3.2; Windows sigue con «Actualizar» (`unsupported`).

### `captures` y el retitulado por `serve`, para Stalker · 2026-11-29

Stalker encuentra a nüün por el registro (`9fe348a`) y le pide `captures`, `retitle_operations` y la escritura `retitle_capture` por el hijo `serve`. Hasta hoy, `serve` daba `read_only` a las tres y Stalker volvía al `rpc` de una vez.

- **Las lecturas:** `captures` y `retitle_operations` entran en `SERVE_ONCE_READS`, como `sources`, `resolve` y `handoff` para Clipper.
- **La escritura:** el motor distingue ahora el lector de la propia app (`rpc-serve`, `Mode::Serve`) del hijo que lanza otra app (`serve`, `Mode::Suite`). Sólo `Mode::Suite` acepta escrituras, y sólo las de `SUITE_WRITES`: hoy, `retitle_capture`. Corre con el mismo candado de escritura y las mismas comprobaciones que por `rpc`. El lector de la app sigue rechazando toda escritura (`ProtocolTests.swift`).
- **Pruebas:** `only_another_apps_serve_child_takes_the_retitle_write` comprueba que `retitle_capture` es `read_only` en `rpc-serve`, que por `serve` responde igual que `rpc` y que `apply`, `register_volume` y `apply_release` siguen siendo `read_only` en `serve`. `serve_answers_the_reads_other_apps_ask` cubre las cinco lecturas en los dos modos. `test_nuun_fixture` las corre por el `serve` real del motor de prueba.
- **Gate:** Rust del motor 14 pruebas y clippy con y sin `fixture`; Python 449 de 449; Swift 45; dorado y respuestas al día.
- **Instalado** en la M1 en `0faabe8cbf00`; con la anterior, `c54d8b1fd1aa`, daba `read_only`.
