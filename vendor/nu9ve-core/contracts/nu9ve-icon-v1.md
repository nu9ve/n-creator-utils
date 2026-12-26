# Ícono de las apps de nu9ve v1

Estado: **vigente** desde el 2026-12-04. Cambia sólo por versión. El generador está en el core y cada app lo corre al empaquetar.

Cada app tiene **dos íconos**: el **Bender**, por omisión, que es el de la línea futurista y lleva el nombre Bender, y el **original**, su throwback con el material de su país y su época. La persona elige cuál ve en Ajustes → Apariencia → Ícono. Los dos salen de un solo generador en [`brand/`](../brand/README.md), así que cambiar el chasis cambia todas las apps a la vez.

## 1. Nombres

| Clave | Nombre Bender (title case) | Nombre original (minúsculas) | Acento del ícono |
| --- | --- | --- | --- |
| `nuun` | MediaBender | nüün | `#FFBB5C` |
| `nove` | DataBender | nove | `#3D9BFF` |
| `stalker` | ScreenBender | devyat | `#FF4A4A` |
| `soundbender` | SoundBender | neun | `#B8F04A` |
| `fractos` | CityBender | — (un ícono por tema) | `#A47BFF` |
| `clipper` | TimeBender | clipper | `#2FE0C0` |
| `curado` | BeatBender | curado | `#FF6F9A` |
| `neuf` | FilmBender | neuf | `#E9E2D0` |
| `kyu` | LightBender | kyū | `#FF7A3D` |
| `jiu` | PrintBender | jiu | `#5A6CFF` |
| `nu9ve` | nu9ve, la casa | nu9ve | `#F4F1EA` |
| `benders` | Benders, la línea | — | `#7FD8FF` |

- **Debe:** el nombre Bender se escribe en title case y va con el ícono Bender. El nombre original va siempre en minúsculas, también dentro de su ícono.
- **Debe:** el acento del ícono es sólo del ícono. Dentro de la app manda su color por defecto ([tema §7](nu9ve-theme-v1.md#7-identidad-de-cada-app)). Stalker, kyū y curado nacieron rojos; en el ícono se separan en carmesí, naranja 朱 y rosa para distinguirse en el Dock.
- El nombre del bundle, del ejecutable y de la tienda no cambia con este contrato: decidir si la app se llama por su nombre Bender, el original o el de hoy es aparte.

## 2. El ícono Bender

Sale del ícono de Mac de Fractos y es igual para todas:

1. **Loseta** de macOS (824 sobre 1024, radio 186) casi negra, teñida del acento: 70 % hacia el negro arriba y 90 % abajo.
2. **Brillo** radial del acento detrás del glifo, viñeta hacia los bordes y un reflejo suave arriba.
3. **Grano** Bayer 4×4 del acento sólo donde hay luz, al 22 %.
4. **Retícula de nueve:** 16 puntos tenues en la cuadrícula de 3×3 sobre la que se dibuja el glifo.
5. **Glifo de línea** que brilla como neón: tinta casi blanca (el acento con 72 % de blanco), un brillo corto y otro amplio del acento.
6. **Borde de vidrio:** un filo de luz arriba y un reflejo del acento abajo.

- **Debe:** el glifo es geométrico y de línea; el ornamento cultural (kanji de sello, rotulación, diagonales) va en el original y en las superficies de marca de la app, no en el Bender. Las excepciones son el 九 de kyū y el cristal de Fractos, que son su glifo.
- **Debe:** el cristal de Fractos se toma del sitio `nu9ve.xyz`, su dueño. `brand/sources/fracto.svg` es una copia: si la web lo cambia, se copia otra vez y se regenera.
- **No debe** usar marcas ajenas, como dice el tema: ni cruz suiza ni logos de cámaras, navajas o fabricantes.

## 3. El ícono original

El throwback de cada app, con su propio material: cartel suizo (nüün), carta náutica con carabela (nove), cartel constructivista (devyat), osciloscopio de fósforo (neun), terminal ámbar (clipper), sonidero en dither de 1 bit (curado), cartela de cine mudo (neuf), sello hanko sobre washi (kyū), el 九 de un tipo móvil en azul 青花 sobre porcelana (jiu) y el 9 del MNIST (nu9ve).

- **Debe:** comparte con el Bender la loseta, la sombra y el borde; lo demás es de cada app.
- **No debe** llevar símbolos políticos ni religiosos: sin hoz ni martillo en devyat, sin cruces en las velas de nove.
- Fractos no tiene original: ya ofrece un ícono por tema.

## 4. Archivos

El generador escribe en `<salida>/<clave>/<variante>/`, con `<variante>` `bender` u `original`:

| Archivo | Para qué | Variantes |
| --- | --- | --- |
| `icon.svg`, `icon-1024.png` | Fuente y render del ícono | Las dos |
| `AppIcon.icns` | El ícono de una app de macOS, de 16 a 1024. Sólo al generar en macOS | Las dos |
| `app.ico` | El ícono de un ejecutable o ventana de Windows, de 16 a 256, con la loseta hasta el borde | Las dos |
| `msix/Square44x44Logo.png` (y `.scale-200`, `.scale-400` y `.targetsize-N` de 16 a 256, cada uno también `_altform-unplated` y `_altform-lightunplated`), `msix/Square150x150Logo.png` (y `.scale-200`, `.scale-400`), `msix/StoreLogo.png`, `msix/Wide310x150Logo.png` (y `.scale-200`), `msix/SplashScreen.png` | Los logos del MSIX ([windows-app-v1 §9](windows-app-v1.md#9-paquete-y-distribución)), desde `icon-1024.png`; las losetas anchas llevan el ícono centrado al 60 % de su alto, sobre transparente o el `--tile-background` que pida la app | Bender |
| `favicon.svg`, `favicon-32.png`, `favicon-64.png`, `favicon-180.png` | La web: loseta completa, trazo más grueso, sin grano ni retícula; 180 para `apple-touch-icon` | Bender |
| `template.svg`, `template-18.png`, `template-36.png` | Plantilla monocroma de la barra de menús (18 pt, @1x y @2x) | Bender |
| `mark.svg`, `mark.pdf`, `mark-20.png`, `mark-20@2x.png`, `mark-20@3x.png` | La marca de la barra de título: el glifo solo, sin loseta, recortado a su borde, monocromo y con el mismo trazo del ícono, el peso de las líneas del cristal de Fractos. El PDF no lleva máscara, para que macOS lo dibuje y lo tiña como plantilla: es vectorial salvo en las marcas que recortan con negro (neuf, nove), que van como imagen de alfa de 480 px de alto. El PDF, sólo al generar en macOS | Bender |
| `mark-stitch.svg`, `mark-stitch.pdf` | La marca para bordado (la `by_technique.embroidery` de un ADN de [`nu9ve-brand-v1`](nu9ve-brand-v1.md#5-logos)): la misma marca en una sola tinta, sin máscara, recortes, líneas punteadas ni medios tonos, con cada trazo de al menos 0,4 mm a 25 mm de ancho. Una marca que recorta con negro (neuf, nove) no la tiene. El PDF, sólo al generar en macOS | Bender |

- **Debe:** los íconos de Windows (`app.ico` y `msix/`) llevan la loseta **hasta el borde**, sin el margen ni la sombra que macOS reserva: con ellos el ícono se ve más chico que los demás en la barra de tareas. Hasta 48 px el Bender usa el dibujo del favicon, de trazo más grueso.
- **Debe:** los logos del MSIX van **registrados** en `resources.pri`, no sólo copiados junto a él: Windows no busca por nombre de archivo. Sin las variantes `unplated` registradas achica el ícono y le pone detrás una placa del color de acento de la persona. Lo hace y lo comprueba `scripts/windows/index-assets.ps1`, que `package-msix.ps1` ya llama; una app con empaquetado propio lo llama antes de `makeappx`.
- **Debe:** **ningún repo guarda lo generado**, ni el core ni las apps (decisión del usuario, 2026-11-29). El core guarda el generador, la lista de fuentes y una vista previa.
- **Debe:** cada app fija el generador en su `vendor/nu9ve-core.paths` (`brand/scripts`, `brand/sources`, `brand/fonts.json` y este contrato) y lo corre **en su paso de empaquetado**, hacia una carpeta fuera de git: `python3 -I vendor/nu9ve-core/brand/scripts/make-icons.py <clave> --out <carpeta de build>`. Así, al volver a fijar el core, su siguiente build sale con los íconos al día, sin un commit de íconos.
- **Debe:** desde una copia fijada el generador no escribe nada dentro de ella: `--out` va fuera de `vendor/nu9ve-core/` (si no, se niega), no deja `__pycache__` y baja las fuentes a la caché del usuario (§7). Así `sync-core.sh --check` sigue en verde.
- **Debe:** generar es determinista: sin cambios de diseño da los mismos bytes en el mismo sistema (la fecha del PDF va fija con `SOURCE_DATE_EPOCH`). macOS y Windows rasterizan con programas distintos (`rsvg-convert` y `resvg`), así que sus PNG pueden diferir en algún píxel de borde: el dibujo es el mismo.
- **Debe:** el generador corre en macOS y en Windows (y en Linux). En macOS escribe todo lo de la tabla; fuera de macOS, todo menos `AppIcon.icns` y los PDF, que son de Xcode y del bordado, y sin las hojas de vista previa del core. Así una app de Windows genera sus íconos en el PC que empaqueta, sin una Mac.
- **Debe:** los archivos no se editan en la app. Un cambio de diseño va al generador del core, en su propio commit, y llega a cada app con su siguiente fijado.
- **Debe:** los SVG no usan `<text>`: todo texto va como trazado (§7), así que se ven igual en cualquier máquina.

## 5. La preferencia

**Ajustes → Apariencia → Ícono**, con dos opciones: **Bender** (por omisión) y **Original**. Se guarda en el formato del tema ([tema §4](nu9ve-theme-v1.md#4-lo-que-el-usuario-configura)) como `icon`:

```json
{ "version": 1, "skin": "glass", "icon": "original" }
```

- **Debe:** un valor que falta o que no se conoce es `bender`, sin reiniciar el resto del tema.
- **Debe:** cambiar el ícono no cambia el skin, el color ni nada de la ventana. Elegir un skin tampoco cambia el ícono.
- **Debe:** la opción muestra los dos íconos y se aplica en el momento.
- Una app sin original (Fractos) oculta la opción.

Implementado en `Nu9veTheme` (`AppIconStyle`) y en `Nu9ve.Core` (`AppIconStyle`, y `ThemePreferences.Icon`, que lo lee y lo guarda).

## 6. Cómo se aplica

| Plataforma | Ícono del paquete | Al elegir Original |
| --- | --- | --- |
| macOS | `AppIcon.icns` del Bender en `CFBundleIconFile` | `AppIconSwitcher.apply(_:original:)` de `NuMacShell` pone el original en el Dock y en el selector de apps mientras la app corre (`NSApplication.applicationIconImage`). Con la app cerrada, Finder y el Dock muestran el Bender |
| Windows | `app.ico` del Bender en el ejecutable y el instalador | `AppIcon.Apply` de `Nu9ve.WinUI`, en cada ventana y antes de mostrarla: pone el `app.ico` de la variante y, en una app empaquetada, le da a la ventana una identidad propia en la barra de tareas (`TaskbarIdentity`), porque ahí `AppWindow.SetIcon` solo no cambia el botón. Al volver al Bender la quita. Lo que se ancla con la app abierta conserva la variante de ese momento; Inicio y lo ya anclado siguen con el Bender |
| iOS | El Bender como ícono principal | El original como ícono alterno, con `setAlternateIconName` |
| Web | Favicon del Bender | Se cambia el `<link rel="icon">` |

- **No debe** escribir un ícono dentro del bundle de macOS (`NSWorkspace.setIcon`) ni cambiar el del ejecutable de Windows: rompe la firma.
- **Debe:** el ícono de la barra de menús es siempre la plantilla del Bender, en monocromo; la app conserva sus estados (Stalker sigue en rojo al grabar).
- **Debe:** la app aplica la preferencia al arrancar, antes de mostrar su primera ventana, para que no se vea el cambio.
- **Debe:** todas las marcas tienen el mismo peso de línea que la de Fractos: ninguna se engruesa para verse a 20 pt.
- **Debe:** en la barra de título, la marca va antes del nombre Bender, tintada con el rol `accentText` del tema y alta como la letra del nombre. Es la misma con los dos íconos: la preferencia cambia el ícono, no la marca. Como el `BrandMark` de SoundBender, que la app puede conservar mientras no adopte la suya. En las barras de época la dibuja `PeriodWindowBar` con la que la app da en `.windowMark { … }` ([tema §8](nu9ve-theme-v1.md#8-barras-del-sistema-menús-y-controles)).

## 7. Fuentes

Sólo fuentes OFL (decisión del usuario, 2026-11-29): la licencia de macOS deja usar sus fuentes para mostrar e imprimir, pero no dice si un ícono distribuido cuenta, y varias son de terceros. Como en el [tema §6](nu9ve-theme-v1.md#6-tipografía-por-roles).

| Dónde | Fuente | Antes (macOS) |
| --- | --- | --- |
| nüün original («nü», «media 9») | Instrument Sans Bold | Helvetica Neue |
| devyat original (la franja) | Oswald | Helvetica Neue Condensed |
| nove original (el título) | Libre Baskerville Italic | Baskerville |
| neuf original | Bodoni Moda Italic y Bodoni Moda | Didot |
| kyū original (九 y キュー) | Shippori Mincho Bold | Hiragino Mincho |
| kyū Bender (el 九 de neón) | Zen Kaku Gothic New Light | Hiragino Kaku Gothic |
| jiu original (el 九 del tipo móvil y «jiu») | LXGW WenKai TC | — |
| clipper y nu9ve originales (la terminal, la etiqueta) | VT323 | Menlo |

- **Debe:** las fuentes se fijan en [`brand/fonts.json`](../brand/fonts.json) a un commit de `google/fonts` y a su sha256. El generador las baja una vez a la caché del usuario (`~/Library/Caches/nu9ve/brand-fonts` en macOS, `%LOCALAPPDATA%\nu9ve\brand-fonts` en Windows, `~/.cache/nu9ve/brand-fonts` en Linux, o `NU9VE_BRAND_FONTS`), nunca dentro de un repo, las comprueba y dibuja el texto como trazados: ni el core ni las apps distribuyen el archivo de la fuente.
- **Debe:** una fuente nueva entra sólo si es OFL, con su línea en `fonts.json`.

## 8. Regenerar

```bash
python3 -I brand/scripts/make-icons.py                       # todas, en brand/icons/ (local) y la vista previa
python3 -I vendor/nu9ve-core/brand/scripts/make-icons.py kyu --out build/icons  # en kyu, al empaquetar
```

```powershell
py -3 -I vendor\nu9ve-core\brand\scripts\make-icons.py kyu --out build\icons   # en Windows, al empaquetar
powershell -NoProfile -File vendor\nu9ve-core\scripts\windows\make-icons.ps1 -App kyu -Out build\icons   # lo mismo, desde PowerShell
```

En macOS corre con `rsvg-convert` y `magick` (Homebrew), `iconutil`, Pillow y fontTools. En Windows y Linux, con Pillow, fontTools y `resvg-py` (`py -3 -m pip install Pillow fontTools resvg-py`; MIT, con ruedas para Windows), sin programas externos. Las fuentes del §7 se bajan solas la primera vez. Detalles en [`brand/`](../brand/README.md).

## Cambios

- **2026-11-29:** primera versión: dos íconos por app, nombres, archivos en `brand/icons/`, la preferencia `icon` y cómo se aplica en cada plataforma.
- **2026-11-29:** fuentes OFL fijadas por hash y texto como trazados (§7, decidido); la marca de la barra de título (§4 y §6).
- **2026-11-29:** cada app genera sus íconos al empaquetar desde su copia fijada del generador; ningún repo guarda lo generado (§4, decisión del usuario). Generar es determinista y no escribe dentro de la copia fijada; las fuentes van a la caché del usuario (§7). Los nombres Bender son del ícono y de la marca: renombrar un bundle es aparte y no frena adoptarlos.
- **2026-11-30:** la marca entra también en las barras de época por `windowMark` de `NuMacShell` (§6).
- **2026-11-30:** `mark.pdf` sin máscara (§4): antes salía vacío en macOS.
- **2026-12-04:** fila de `jiu`: PrintBender y jiu (decisión del usuario), acento `#5A6CFF`, un cobalto encendido que se aparta del azul de nove y del violeta de Fractos. Se revisa al ver los dos en el Dock. El glifo y el original de jiu están **por dibujar** en `brand/`: hasta entonces, `make-icons.py jiu` dice que no hay app.
- **2026-12-07:** el original y el Bender de jiu dibujados: el 九 de un tipo móvil en LXGW WenKai sobre porcelana con borde de 青花, y la marca de registro de la imprenta entre marcas de corte. Se revisan al verlos en el Dock.
- **2026-12-21:** el generador corre también fuera de macOS (§4, §8): `resvg-py` y Pillow en lugar de `rsvg-convert`, `magick` e `iconutil`, sin `AppIcon.icns` ni PDF; caché de fuentes por sistema (§7). Los logos del MSIX salen del generador en `<clave>/bender/msix/`, en los dos sistemas. No cambia ningún archivo que ya existía.
- **2026-12-23:** en Windows, la loseta llega al borde, los logos del MSIX cubren todos los tamaños de la barra de tareas y van registrados en `resources.pri` (§4), y el Original se aplica con `AppIcon.Apply` (§6): `SetIcon` solo no bastaba en una app empaquetada. La Mac y la web no cambian.
