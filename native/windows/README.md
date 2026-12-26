# nüün para Windows

Cliente WinUI 3 de nüün, que se está igualando con la app de Mac por fases ([plan de paridad](../../docs/features/windows-parity.md), con el estado por fase en su §0). Con el motor de Rust junto a la app lee los discos de este PC y hace el ingreso completo: planea (`plan_document`), respalda con verificación (`apply`), pausa en un punto recuperable y reanuda (`resume`). Sin el motor, o con `--maqueta`, muestra datos ficticios rotulados como maqueta.

**Estado, 18 dic:** los lotes 1 y 2 del plan **compilan** en el PC: el motor con `clippy -D warnings`, y el cliente, las pruebas y el Setup con 0 errores y 0 avisos. Pero **nada de esos lotes se abrió en ventana ni se probó**: no corrió ninguna prueba y nada tocó una SD, un disco USB, el área de notificación ni un aviso reales. La última evidencia ejecutada en Windows es del 16 nov: el ingreso de carpetas locales en una raíz de QA y las pruebas C# contra el binario. Reglas: [windows-app-v1](../../vendor/nu9ve-core/contracts/windows-app-v1.md) · guía y aprendizajes: [Windows en la suite](../../vendor/nu9ve-core/docs/platforms/windows.md) · estado: [STATUS](../../docs/STATUS.md).

| Proyecto | Contenido | Depende de |
| --- | --- | --- |
| `Nu9ve.Core`, `Nu9ve.WinUI` | La base de Windows de la suite, desde la copia fijada en [`vendor/nu9ve-core/windows`](../../vendor/nu9ve-core/windows). No se edita aquí: el cambio va a `nu9ve/core` y se sincroniza. Compila en `vendor/.nu9ve-core-build/` | Windows App SDK |
| `Nuun.Core` | Lo propio de nüün sin WinUI, y por eso probable: identidad de tema (`Theme/NuunTheme.cs`), transporte con `rpc-serve` y trabajadores `rpc` (`Engine/`), catálogo de atajos y modos de ventana (`Shell/`), lógica de Ingreso (`Ingest/`), de «Poner al día» (`CatchUp/`) y de Biblioteca (`Library/`), y la maqueta (`Fixtures/`) | `Nu9ve.Core` |
| `Nuun` | La ventana (`MainWindow`), sus páginas (`Pages/`: Inicio, Ingreso, el recorrido de «Poner al día» en `FlowRun/`, Flujos, Biblioteca, Acerca de), Ajustes en su propia ventana (`Settings/`), las piezas comunes (`Ui/`) y lo del sistema (`Platform/`: área de notificación, avisos, barra de tareas, sonidos, `nuun://`) | todo lo anterior |
| `Nuun.Setup` | `NuunSetup.exe`: el instalador, un solo archivo con el paquete dentro; la escena es un tablero de andén, en dos estilos | `Nu9ve.Stage`, `Nuun.Core` |
| `Nuun.Core.Tests` | La identidad de tema, atajos, ventana, transporte, maqueta y el contrato con el motor de Rust, incluido el ingreso de una carpeta temporal con pausa y reanudación. Las de contrato se omiten sin `nuun-engine.exe`. La matriz de contraste, los vectores y el instalador se prueban en `nu9ve/core` | `Nuun.Core` |
| `Package` | Plantilla del manifiesto MSIX (`app.nu9ve.media`, la misma identidad que en Mac) | — |

Mismo stack y versiones que nove (.NET 10, Windows App SDK 1.8.260921001, xUnit 2.9.3); no se añadió ningún paquete nuevo.

## Compilar, probar y abrir

```powershell
dotnet test native\windows\Nuun.Core.Tests
dotnet build native\windows\Nuun -c Debug
$env:NUUN_QA_ROOT = "$env:TEMP\nuun-qa\lib"; native\windows\Nuun\bin\Debug\net10.0-windows10.0.22000.0\win-x64\Nuun.exe
```

Con `NUUN_QA_ROOT`, las preferencias de la ventana van bajo esa raíz y cada ejecución es una instancia aparte, sin área de notificación, sonidos ni registro de `nuun://`. Sin ella, Debug guarda en `%LOCALAPPDATA%\nuun\Desarrollo`. Argumentos:
- `--page ingest|flows|library|about`, o `settings` para abrir la ventana de Ajustes;
- `--skin glass|classicMac|win9x|terminal|gothic`, sólo con raíz de QA;
- `--mode compact|full|processing` (`--compact` sigue valiendo);
- `--maqueta`: datos ficticios aunque el motor esté junto a la app. Sin ella, la ventana muestra los datos reales de este PC y no simula respaldos;
- un enlace `nuun://show?view=…` como primer argumento, que abre donde apunta.

**Motor de Rust.** Si `engine\target\debug\nuun-engine.exe` existe al compilar, se copia junto a la app (`engine\nuun-engine.exe`). La ventana lee por un `rpc-serve` persistente y cada escritura corre en su propio proceso `rpc`, como en la Mac. Las páginas piden al motor por nombre con `state.Calls` (`IEngineCalls`):
- las lecturas van al `rpc-serve`;
- las que éste no contesta (`ONCE_READS`) van a un `rpc` de una vez;
- cada escritura va a su propio `rpc` con el `OneShotWorker` del core.

Ajustes → Diagnóstico dice qué método contestó cuál. No hay rama de Python. Ver [engine](../../engine/README.md#desde-la-ventana-de-windows).

## La ventana

- **Modos**, como en la Mac:
  - completo;
  - compacto: el importador rápido, sólo Ingreso y encima de las demás;
  - `processing`: 480×360, crece a 640 de alto con «Detalles», mientras «Poner al día» aplica.

  Cada modo recuerda su marco, también al salir desde el área de notificación, y lo restaura sólo dentro de un monitor presente.
- **Barra:**
  - marca y pestañas Inicio, Ingreso, Flujos y Biblioteca, con el badge de pendientes en Inicio y sólo íconos bajo 900 px;
  - un chip por disco registrado, que cede antes que las pestañas;
  - la acción larga en curso con su Cancelar;
  - «Poner al día…» fuera del modo completo;
  - Atajos, Ajustes y el cambio de modo.

  Macintosh y Windows 9x van en dos filas, bajo su caption.
- **Inicio:** mosaico de dos columnas con divisor recordado.
  - A la izquierda, los paneles con algo que hacer: Stalker, Finales, Tandas (sólo lectura), Conversaciones y Código.
  - A la derecha, «Poner al día» y Notas rápidas.
  - El recorrido Elegir · Revisar · Aplicar · Resultado se abre en Ingreso.
- **Ingreso:** los cinco pasos de la Mac (Fuente y proyecto → Contenido → Destinos → Revisar → Copiar), agrupados como Entrada → Flujo → Resultado:
  - miniaturas, selección múltiple y asignación por unidad (proyecto, perfil, cámara, descartar, «+ Edición»);
  - `ProjectPicker` con fijados y la tabla del plan con los destinos reales;
  - expulsar la SD.

  Al conectar una tarjeta se abre el importador rápido.
- **Flujos:** barra de 210 con los diez flujos. Por flujo: la tubería de la receta, lo pendiente, discos y qué sigue. Finales con sus carpetas, y «Lo que falta» detrás del interruptor de Diagnóstico.
- **Biblioteca, seis subpestañas en el orden de la Mac:**
  - **Proyectos:** Medios y Código, en lista o cuadrícula;
  - **Archivos:** respaldos, copiar al SSD, restaurar y exportar;
  - **Bandeja:** filtros, detalle con audio, etiquetas y borrado confirmado;
  - **Discos:** el mapa del motor por disco y carpeta;
  - **Controladores:** espera al agente de la suite;
  - **Actividad:** jobs, reanudar y descartar avisos.
- **Ajustes:** ventana propia (Ctrl+,) que recuerda la sección y sigue el tema de la principal. Tiene las once secciones de la Mac, en su orden: Perfiles, Discos, Suite, Cuenta, Conversaciones, Ingreso, Capturas, Respaldos del catálogo, Apariencia, Idioma y Diagnóstico. Suite y Cuenta dicen que el agente de la suite todavía no corre en Windows. Se cierra cuando la ventana principal se oculta en el área de notificación.
- **Atajos** (los de la Mac, con Ctrl):
  - 1 Inicio, 2 Ingreso, 3 Archivos, 4 Actividad, 5 Discos, 6 Flujos;
  - `\` cambia de modo, F11 pantalla completa;
  - N nueva ingesta, O elegir fuente, E expulsar;
  - [ y ] cambian de paso, R revisa el plan, Enter lo aplica, «.» cancela;
  - «,» abre Ajustes, / muestra todos los atajos y F1 la ayuda;
  - Ctrl+Alt+S silencia los sonidos.

  Todos salen de `Nuun.Core/Shell/ShortcutCatalog.cs`.

## Sistema

- **Área de notificación:** el ícono de nüün con el menú de la Mac. Abrir nüün…, Importador rápido…, Cancelar operación, Ajustes…, Silenciar sonidos y Salir. Marca «…» mientras algo corre y «•» cuando algo espera a la persona.
- **Cerrar, pausar y salir son cosas distintas:**
  - la X oculta la ventana si hay trabajo en curso o si Ajustes → «Seguir en el área de notificación» está encendido; el trabajo sigue y su final llega como aviso;
  - «Salir» pausa una copia en un punto recuperable y después cierra.
- **Avisos** (`AppNotificationManager`), hasta 30 por hora. Un clic lleva al lugar exacto, aunque nüün esté cerrada: activación COM en el MSIX.
- **Barra de tareas:** el progreso de la copia y de «Poner al día» en el botón de la app (`ITaskbarList3`).
- **Sonidos por gesto y por skin**, con volumen y mezcla en Ajustes → Apariencia. **El paquete de sonidos no está:** sin `Assets\sounds\<voz>\*.wav` no suena nada.
- **`nuun://show?view=…`** (nu9ve-mcp-v1 §2, como `ShowInApp.swift`):
  - vistas `home`, `ingest`, `flows`, `projects`, `files`, `disks`, `controllers`, `activity` y `settings`;
  - `query` en proyectos y archivos, `target` y `path` en discos, y `note` (la frase del agente, que se muestra tal cual y nunca se sigue).

  Mientras «Poner al día» aplica, la ventana sólo pasa al frente. Con paquete, el protocolo lo declara el MSIX. Sin paquete, la app lo registra al abrir para este usuario en `HKCU\Software\Classes\nuun`, apuntando a su propio `Nuun.exe`; no pisa un `nuun` que abra otro programa. Para quitarlo, se borra esa clave.
- **Accesibilidad** (windows-app-v1 §3, §4 y §10):
  - cada botón de sólo ícono tiene nombre para Narrador y tooltip;
  - con Alt, la barra muestra sus letras fijas: I Inicio, N Ingreso, F Flujos, B Biblioteca, P Poner al día, T Atajos, A Ajustes, M modo y X Cancelar. Los botones del pie de cada página toman la primera letra libre de su nombre (`Ui/AccessKeys.cs`);
  - las pestañas son un solo tab stop y se recorren con las flechas;
  - en alto contraste todo usa los colores del sistema;
  - con «Efectos de animación» apagado, la animación de copia no corre, y el cambio de modo es instantáneo.

  **Nada de esto se revisó a mano** con Narrador, alto contraste ni escalas de 125/150/200 %.

## QA visual

```powershell
powershell -File scripts\windows\qa-skins.ps1 -Out "$env:TEMP\nuun-qa\shots"
powershell -File scripts\windows\qa-skins.ps1 -Skins win9x -Pages ingest -Compact
```

Cada skin × página se captura en una raíz temporal que se borra al terminar. `scripts\windows\ui-invoke.ps1 -ProcessId <pid> -List` recorre el árbol de UI Automation (el de Narrador), y `-Name "Revisar plan"` invoca un control. Las capturas sirven para revisar a mano: no reemplazan las del README ([capturas del producto](../../docs/development.md#capturas-del-producto)).

CI: el job manual `windows-client` de [checks](../../.github/workflows/checks.yml) (sólo `workflow_dispatch`) compila el motor y luego prueba y compila este cliente en `windows-2025`.

## Paquete y Setup

**Release para probar como quien lo baja:**

```powershell
powershell -File scripts\windows\release.ps1
```

Corre `package-msix.ps1` y deja en `dist\windows\release` lo que alguien bajaría: `NuunSetup-<versión>-windows-x64.exe`, un solo archivo con el paquete dentro, su `.sha256` y el manifiesto `nuun-<versión>-windows.json`. No publica nada: subirlo es otro paso, a mano. Con `-SkipPackage` toma el último paquete.

Por partes:

```powershell
powershell -File scripts\windows\package-msix.ps1 -NoSign
powershell -File scripts\windows\package-msix.ps1
```

`package-msix.ps1` genera los íconos, compila el motor (`cargo --release`) y le pasa el resto al [script común de la suite](../../vendor/nu9ve-core/scripts/windows/package-msix.ps1): publica el cliente en `dist\windows\stage`, llena el manifiesto, registra los logos, arma el MSIX, lo firma y pega el paquete al final de `dist\windows\setup\NuunSetup.exe`.
- **Versión:** `<Version de Directory.Build.props>.<revisión>`. La revisión sólo sube, también sobre la que esté instalada: Windows no instala encima la misma versión ni una menor.
- **Firma:** con el certificado de desarrollo de la suite, `CN=nu9ve dev (local)`, que crea en `CurrentUser\My` si falta. `-NoSign` sólo valida el manifiesto, en `dist\windows\unsigned`, y no hace Setup.
- **Para repetir más rápido:** `-SkipEngine` usa el motor ya compilado y `-SkipBuild`, todo `dist\windows\stage`.

**El Setup.** La ventana, las páginas, el sonido y la instalación son de la suite (`vendor/nu9ve-core/windows/Nu9ve.Stage`); aquí están la escena, los textos y el arte:
- **El tablero** (`BoardScene.cs`): Ingreso, Flujos y Biblioteca pasan de «En andén» a «Listo» con el porcentaje real. Son las partes de nüün, no pasos de Windows.
- **Dos estilos:** Moderno y Cartel. El que se elige queda como ícono de la app (Bender u Original) en `theme.json`; lo demás del tema no se toca.
- **Si nüün está abierto**, espera a que se cierre y nunca lo cierra: puede estar copiando (`RunningNuun.cs`).
- **Si Windows no conoce el certificado**, ofrece confiar en él con un solo permiso de administrador. A mano, como administrador: `scripts\windows\trust-dev-cert.ps1`; `-Remove` lo quita.
- **Sin paquete dentro**, o con `--demo`, es una demostración rotulada que no escribe nada. Con `--quiet` instala sin ventana y devuelve un código de salida.
- **Sus textos están sólo en español.** El anterior seguía el idioma de Windows; `Nu9ve.Stage` todavía no.

El arte y la música salen de `Nuun.Setup/Arte`, que no se empaqueta (hacen falta bun, ffmpeg y Edge):

```sh
bun native/windows/Nuun.Setup/Arte/exporta.js
bun native/windows/Nuun.Setup/Arte/musica.js
```

`exporta.js` guarda por capas el dibujo de `tablero.html`. `musica.js` sintetiza la música y los efectos, sin muestras; si cambia el tempo, cámbialo también en `NuunSetup.cs`.

Instala tú, desde el Explorador o tu terminal: una app agente empaquetada como MSIX virtualiza lo que sus procesos hijos escriben en `AppData` (lección de curado).

**Íconos por variante** (nu9ve-icon-v1 §6). La ventana, Ajustes y el área de notificación usan `Assets\icons\bender\app.ico` y `Assets\icons\original\app.ico`. La barra de título lleva la marca de nüün, `Assets\icons\bender\mark.png`. Los genera `package-msix.ps1` en este PC con el core, y necesita Python 3 con `py -3 -m pip install Pillow fontTools resvg-py`. Para verlos también en Debug, este comando y compilar otra vez:

```sh
py -3 -I vendor/nu9ve-core/brand/scripts/make-icons.py nuun --out build/icons
```

Los mosaicos de Inicio y la barra de tareas del paquete salen del mismo generador (`build\icons\nuun\bender\msix`). Los de `Assets` y `nuun.ico`, de `scripts\windows\make-icons.ps1`, quedan para compilar sin Python.

## Límites

- **Casi nada de los lotes 1 a 5 se ha visto en ventana.** El 23 dic se abrió la app en QA: la barra con la marca se ve bien en Original, Macintosh, Windows 9x y Terminal, y en maqueta también **Inicio** (Original y Windows 9x, a 1280 y 760 de ancho, ocultar un panel y restablecer) y el primer paso de Ingreso. Inicio no se ha visto con el motor ni con pendientes en sus paneles. Las demás pantallas siguen sin verse, y nada se ha probado con equipo real.
- El ingreso sólo se probó, el 16 nov, con carpetas locales en NTFS. Faltan la SD y el disco USB reales, y nunca se liberó una tarjeta desde Windows.
- No hay firma ni instalación probadas en una máquina limpia.
- Falta el paquete de sonidos.
- El agente de la suite no corre en Windows, así que no hay Suite, Cuenta, Luces, Controladores ni Launchpad.
- Faltan las fuentes OFL de los skins (decisión abierta del plan de paridad §8.5).
- Lo que el motor no porta a Windows está en el [plan de paridad](../../docs/features/windows-parity.md#0-estado-por-fase-lotes-1-a-3).
