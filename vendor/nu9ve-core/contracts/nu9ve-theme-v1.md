# Tema visual de las apps de nu9ve v1

Estado: **vigente** desde el 2026-12-04. Cambia sólo por versión. Define cómo se ven las apps de nu9ve, lo que el usuario puede configurar y cómo cada app conserva su propia identidad dentro de un mismo lenguaje. Junto con [teclado e interacción v1](nu9ve-interaction-v1.md) (cómo se maneja) complementa a [apps de macOS v1](macos-app-v1.md), que trata el comportamiento: barra de título, menús, Acerca de, documentos y distribución. Escribir la regla no la da por adoptada.

**Debe** es obligatorio salvo que la app documente por qué no aplica. **Conviene** es lo recomendado.

Referencias leídas en el código el 2026-11-06:

| App | Dónde | Qué toma este contrato |
| --- | --- | --- |
| Fractos (Mac) | `ios-fractos/Packages/FractosKit/Sources/FractosDesign`, `NuMacShell`, `docs/DESIGN_SYSTEM.md`; canon web en `nu9ve.xyz/packages/styles` y `nu9ve.xyz/docs/themes.md` | Las tres capas, los materiales, el vocabulario de señales de interacción y la regla de ornamento «uno por contexto» |
| curado | `src/lib/theme.ts`, `src/lib/dither.ts`, `docs/THEMES.md` | La paleta como función pura, las opciones de Apariencia, la matriz de pruebas de contraste y el dither Bayer |
| SoundShop | `Sources/SoundShop/Appearance.swift` | Los roles de dominio, `readable(on:)` y la rampa que sale del acento |
| nüün | [Appearance.swift](https://github.com/nu9ve/n-creator-utils/blob/master/native/Nuun/Sources/Nuun/Appearance.swift) | El tema aplicado a la ventana, el vidrio con respaldo sólido y un único botón principal por vista |
| kyu | `apps/macos/Sources/Kyu/Theme.swift` | Los presets culturales y el entorno neutro para las fotos |

Fractos es la expresión máxima y la referencia. Es la única app que lleva el lenguaje hasta sonido y háptica por tema, y la que define los materiales con ventana cuadrada; nüün los replica como skins opcionales. Las demás toman de ella poco a poco, sin perder usabilidad.

## 1. Tres capas

| Capa | Decide | Compartida |
| --- | --- | --- |
| **Skin** (material) | Forma, radios, bordes, textura, tipografía por rol y tratamiento de la ventana | Sí: un mismo nombre se ve igual en todas las apps |
| **Color** | Color base del usuario, secundario y roles derivados con contraste garantizado | La fórmula sí; el color lo elige el usuario en cada app |
| **Identidad** | Presets con nombre, marca, un motivo ornamental, skin y color por defecto | No: cada app tiene la suya |

- **Debe:** ninguna vista pregunta qué skin está activo. Lee roles y medidas del entorno (`@Environment` en Swift, variables CSS en web/Tauri). Un `switch` sobre el skin vive en el módulo de tema, nunca en una pantalla.
- **Debe:** cualquier color funciona sobre cualquier skin. Un skin puede *sugerir* un color, pero elegir un skin nunca cambia el color del usuario.

## 2. Roles de color

Nombres comunes. Cada app puede conservar sus nombres internos mientras migra, pero documenta su equivalencia con esta tabla.

| Rol | Uso | Contraste mínimo |
| --- | --- | --- |
| `canvas` | Fondo de la ventana, la barra de título y el chrome | — |
| `surface` | Contenido elevado: hoja, panel, tarjeta | — |
| `raised` | Controles, campos y popovers sobre `surface` | — |
| `line` | Bordes y divisores | — |
| `ink` | Texto principal | 7:1 sobre `canvas`, `surface` y `raised` |
| `muted` | Texto secundario | 4.5:1 sobre las tres |
| `accent` | Relleno: selección, acción principal, insignias y marca | Sin mínimo como relleno: lo que va encima usa `onAccent` y la selección se marca además con peso o forma. Para trazos e iconos se usa `accentText` |
| `accentText` | El acento usado como texto o enlace | 4.5:1 |
| `onAccent` | Texto sobre un relleno de acento | 4.5:1; negro o blanco, el que contraste más |
| `accentSoft` | Fondo de un elemento seleccionado | `ink` sobre él a 7:1 |
| `secondary` | Segundo color derivado (deck B, comparación, segunda serie) | 3:1 sobre `surface` |
| `danger`, `warning`, `success`, `info` | Estado | 4.5:1 como texto |
| `dangerSoft`, `warningSoft`, `infoSoft`, `successSoft` | Fondo de un aviso de error, advertencia, información o de una acción que terminó bien: `surface` teñido con el tono del estado | `ink` sobre él a 7:1 y su estado a 4.5:1 |

Equivalencias actuales:

| Común | nüün | curado | SoundShop | Fractos | Web |
| --- | --- | --- | --- | --- | --- |
| canvas | `canvas` | `--chrome` / `--bg` | `background` | atmósfera | `--background` |
| surface | `card` | `--surface` (sheet) | `panel` | `card` | `--card` |
| raised | `inset` | `--surface-raised` | `raised` | — | `--popover` |
| line | `border` | `--line` | `line` | `edge` | `--border` |
| ink / muted | `ink` / `muted` | `--text` / `--text-muted` | `text` / `muted` | `ink` / `mutedInk` | `--foreground` / `--muted-foreground` |
| accent / onAccent | `accent` / `accentInk` | `--accent` / `--accent-ink` | `accent` / `onAccent` | `signal` / `onSignal` | `--primary` / `--primary-foreground` |
| secondary | — | `--deck-b` | — | `glow` | `--secondary` / `--accent` |

**Roles de dominio.** Una app añade los que necesita con prefijo y los deriva de los comunes: `wave-*` en curado; `thermal*`, `canvas` y `playhead` en SoundShop; `photoSurround` en kyu; `series-*` en nove. Si un rol de dominio tiene colores propios (bandas de waveform, rampa térmica), **debe** ajustarlos al modo claro como hace curado con las bandas.

- **Debe:** los colores salen solo de la función de paleta. No hay hex en componentes. Son excepciones intencionales los presets, las semillas de skin y las constantes de dominio documentadas.
- **Debe:** los estados mezclan su color semántico con `ink` y `surface` para conservar el contraste. No son rojo, verde o amarillo puros, ni toman el acento del usuario. El estado se dice también con texto o icono, nunca solo con color.
- **Debe:** el contenido que el usuario evalúa no se tiñe. Una foto va sobre gris neutro (kyu: 13 % en oscuro, 42 % en claro), una gráfica no hereda el dither y un video se ve sin velo.

## 3. Derivación y contraste

Una sola implementación por plataforma, pura y probada:

1. **Base:** un color que el usuario elige como preset, HSV o hex, y que se guarda como hex.
2. **Secundario:** el matiz de la base desplazado lo que diga el skin, con S y V fijos por modo (`secondary.shift` en curado).
3. **Superficies:** neutros del skin por modo, mezclados con la base según el contraste. Neutro 3 %, tonal 16 %, alto contraste 0 % y además más profundos. Son los valores de curado. En los skins del core, Tonal sólo existe en Cristal (el único cuyas superficies llevan el color) y Alto lleva tinta pura, con las superficies de Cristal más profundas; los demás skins ofrecen Neutro y Alto. En Swift lo da `ThemeContrast` con `ThemeRoles(…, contrast:)` en `Nu9veTheme`, y un skin propio usa `surfaceTint` para sus neutros.
4. **Texto:** `readable(color, on: fondos, mínimo)`. Si el color ya cumple, no cambia. Si no, se mezcla hacia la polaridad con mejor contraste, buscando el punto mínimo por bisección (SoundShop).
5. **Sobre el acento:** negro o blanco, el que dé más contraste.

- **Debe:** luminancia relativa WCAG (sRGB lineal, coeficientes 0.2126/0.7152/0.0722) y la razón `(L1 + 0.05) / (L2 + 0.05)`.
- **Debe:** probar la matriz completa: skins × al menos 10 colores × 3 modos × 3 contrastes. Los colores incluyen gris, amarillo puro, un casi negro, un casi blanco y los presets de la app (curado ya lo hace con 5×10×3×3).
- **Conviene:** compartir vectores de prueba (base y opciones de entrada, hex esperado por rol) entre Swift, C# y TypeScript, para que las implementaciones den el mismo color. Existe desde 2026-11-09: [`theme-vectors-v1.json`](../data/theme-vectors-v1.json), 110 casos (5 skins × 2 modos × 11 bases), generado y verificado por el port de C# (`native/windows`, `ThemeVectorsTests`). La época `tinted` (§5) tiene los suyos desde el 2026-11-22: [`theme-era-vectors-v1.json`](../data/theme-era-vectors-v1.json), 44 casos, generados por Swift (`ThemeEraTests`) y por comprobar en C# (`ThemeEraVectorsTests`) en Windows. Swift también los comprueba en `ThemeVectorsTests.swift`; la matriz de contraste se conserva en `ThemeRolesTests.swift`. Los estilos propios pueden usar las bases en su matriz de contraste y comparar los roles independientes del skin (`accent` y `onAccent`).

## 4. Lo que el usuario configura

**Ajustes → Apariencia**, en este orden y con estos nombres:

| Opción | Valores | Por defecto |
| --- | --- | --- |
| Skin | Los de la [§5](#5-catálogo-de-skins) que la app soporte | El de su identidad |
| Época | Original, Con tu color. Sólo con Macintosh y Windows 9x ([§5](#época-de-los-skins-de-época)) | Con tu color, desde el 2026-11-26 (§5) |
| Color | Presets de la app, selector HSV y hex | El de su identidad |
| Modo | Claro, Oscuro, Sistema | El de su identidad; Sistema si no hay razón para otro |
| Contraste | Neutro, Tonal, Alto | Neutro |
| Textura | Automática, Dither, Suave, Plana | Automática: la del skin |
| Tipografía | Automática, Display, Pixel, Mono, Sistema | Automática: la del skin |
| Ícono | Bender, Original ([nu9ve-icon-v1 §5](nu9ve-icon-v1.md#5-la-preferencia)) | Bender |
| *Opciones de dominio* | Waveform, rampa del lienzo… | Las de la app |
| Restablecer | Vuelve exactamente a los valores por defecto | — |

- **Debe:** si una app no soporta una opción, la oculta; no la renombra ni la reordena. Cada control cambia algo que se ve en ese momento, con vista previa en el propio panel.
- **Debe:** «Sistema» observa `NSApp.effectiveAppearance` (o `prefers-color-scheme`) y no tira el tema de la app al tema genérico del sistema.
- **Conviene:** cada tarjeta de skin en Ajustes se pinta con su propia paleta (curado `ThemePanel`, pestaña Componentes de Fractos).

**Formato guardado.** Se valida campo por campo: un valor desconocido toma el valor por defecto de ese campo y no reinicia todo (`validateTheme` de curado).

```json
{
  "version": 1,
  "skin": "dither",
  "base": "#d66154",
  "mode": "system",
  "contrast": "neutral",
  "texture": "auto",
  "typography": "auto",
  "era": "original",
  "icon": "bender",
  "app": { "waveform": "bands" }
}
```

- **Debe:** migrar las claves actuales de cada app (`accentHue`… en nüün, `appearance.v1` en SoundShop, `theme.*` en kyu, Theme v2 en curado) sin perder la elección del usuario.
- **Propuesta, fase 2 (no adoptada):** una opción «Seguir el skin de nu9ve» que lea un archivo común, por ejemplo `~/Library/Application Support/nu9ve/theme.json`, para aplicar el mismo skin y color en todas las apps. Es opt-in por app, cada app conserva su tema propio por defecto y ninguna escribe en las preferencias de otra. Antes de construirla hay que decidir el dueño del archivo y el comportamiento si se aplica en sandbox.

## 5. Catálogo de skins

Un skin es un conjunto de medidas, no una paleta. Medidas en pt (Swift) y px (web). Se tolera ±1 por plataforma.

| Skin | Radio control / panel / hoja | Borde | Textura | Display | UI | Carácter |
| --- | --- | --- | --- | --- | --- | --- |
| `glass` · Cristal | 7 / 10 / 14 | 0–1 línea fina | Ninguna; Liquid Glass en macOS 26 | Sistema | Sistema | Nativo, tranquilo; el acento tiñe el vidrio |
| `minimal` · Mínimo | 4 / 6 / 10 | 1 | Plana | Sistema | Sistema | Solo el color esencial, sin glow ni grano |
| `dither` · Grano | 4 / 7 / 14 | 1 | Dither Bayer, grano 0.07–0.22 | Jersey 15 | Sistema | El grano del colectivo; degradados suaves con detalles pixel |
| `pixel` · Pixel | 0 / 0 / 0 | 2 | Dither, sin antialias, sombras escalonadas | Jersey 15 | Pixelify Sans | Consola de 8 bits / Macintosh II: 1 bit hasta que el usuario elige color |
| `gothic` · Gótico | 1 / 2 / 3 | 1–2, marco doble en paneles de marca | Suave, viñeta | UnifrakturMaguntia | Sistema | Negro profundo, carmesí, noche |
| `y2k` · Cromo | 9 / 14 / 24 | 1 | Suave, brillo diagonal | Michroma / Audiowide | Sistema | Cromo líquido, botones píldora |

Solo en Fractos: `neon`, `parchment` y `ledger`; `terminal` es uno de los comunes y le falta a las demás apps. El material que Fractos llama `chrome` es el `y2k` de esta tabla, y Fractos no tiene `pixel`, `dither` ni `minimal`: su tema Pixel usa `classicMac` (leído en `ios-fractos`: `docs/DESIGN_SYSTEM.md` el 2026-11-10; unificar los nombres es un pendiente). `win9x` y `classicMac` (el Macintosh de `pixel`) también están en nüün desde 2026-11-07, copiados de `ThemeMaterial` y `ThemedWindowBar`. Otra app puede adoptar uno de estos materiales solo si sigue la especificación de Fractos.

**Skins opcionales.** Una app puede ofrecer skins de época como extra para quien quiera personalizar su espacio. El skin por defecto sigue siendo el sobrio (Cristal), y elegir otro siempre es reversible desde Apariencia. Un skin de época **puede** fijar su modo (Macintosh y Windows 9x claros en su época original, Gótico oscuro). En ese caso Apariencia lo dice y conserva la preferencia de modo del usuario para cuando vuelva a otro skin.

<a id="época-de-los-skins-de-época"></a>
**Época de los skins de época** (2026-11-22, pedido del usuario). Macintosh y Windows 9x tienen dos paletas, y la persona elige en Apariencia → Época:

| Época | Macintosh | Windows 9x |
| --- | --- | --- |
| `original` | 1 bit: papel blanco, tinta y reglas negras, el color sólo en el acento. Siempre claro | La plata clásica, con su bisel. Siempre claro |
| `tinted` · Con tu color (por omisión desde el 2026-11-26) | El papel y la tinta salen del color de la persona, como en un Macintosh II con tarjeta de color, y las rayas, las reglas y los bordes llevan ese color. Empieza en claro: papel claro y líneas oscuras, al revés que Terminal. La persona puede elegir oscuro | La cara, el brillo y la sombra del bisel salen del color de la persona, como los esquemas de apariencia de Windows 98, también en los botones × − + y los paneles. Sigue el modo de la persona |

- **Debe:** la época cambia sólo la paleta. Radios, bordes, grosores, texturas, tipografía, barra y controles de ventana son los mismos.
- **Debe** (2026-11-26, decisión del usuario): **sin `era` guardado, la app usa `tinted`**. «Original» queda como opción que la persona elige. Es una regla de la preferencia, no de la receta: el módulo de tema sigue pidiendo la época explícita (`ThemeRoles(skin:dark:base:era:)` con `.original` por omisión), así que [`theme-vectors-v1.json`](../data/theme-vectors-v1.json) no cambia. Cada app cambia su valor por omisión al volver a fijar el core. Quien ya guardó `original` lo conserva.
- **Debe:** `original` es exactamente la paleta de siempre: elegirla da los mismos colores que antes de existir la opción.
- **Debe:** sin un modo elegido para el skin, la app empieza Macintosh con `tinted` en claro: papel claro y líneas oscuras de su color, el contrario de Terminal (pantalla oscura y trazos brillantes). Windows 9x con `tinted` sigue el modo de la persona. `ThemeSkin.defaultDark(era:)` (`DefaultDark` en C#) da ese modo inicial.
- **Debe:** en Macintosh con `tinted`, las rayas, las reglas, los bordes de × − +, la caja de agarre y el marco de la ventana se dibujan con `line`, que lleva el color de la persona (65 %) con un contraste de al menos 3:1 sobre el papel (`canvas`, `surface` y `raised`), el mínimo para gráficos. La tinta (`ink`) queda para el texto. Con `original`, `line` es negro, como la tinta, y nada cambia.
- **Debe:** con `tinted` valen todos los mínimos de la §2, con cualquier color y en los dos modos; si el color no los da, `readable` ajusta el texto (§3). Windows 9x conserva el orden del bisel: el brillo (`raised`) más claro que la cara (`canvas`) y la sombra (`line`) más oscura.
- **Debe:** la receta de `tinted` es una sola y vive en el módulo de tema (`Nu9veTheme` `ThemeSurfaces`, `Nu9ve.Core` `ThemeSurfaces.Tinted`). Sus vectores están en [`theme-era-vectors-v1.json`](../data/theme-era-vectors-v1.json): Macintosh y Windows 9x × 2 modos × las 11 bases.
- **Debe:** lo que hoy dibuja blanco o negro fijo en esos skins (barra de época, cromo de controles, bisel) lo toma de los roles: `surface` por papel, `ink` por tinta, `raised` y `line` por el brillo y la sombra. Con `original` son blanco, negro, blanco y gris 128, como antes.
- Los demás skins no tienen época: Terminal y Gótico ya toman el color de la persona, y Cristal lo usa en todo. Apariencia oculta la opción con ellos (§4).

### Juego de skins por app

Decisión del usuario (2026-11-07). Cada app ofrece el mismo juego en tres partes, para que se note a la vez lo común de nu9ve/Fractos y la personalidad de cada una:

| Parte | Qué es | Regla |
| --- | --- | --- |
| **Original** | El skin de la identidad de la app (§7): el de todos los días, con sus presets y ornamentos | El por defecto. Sobrio, legible y con la personalidad más marcada de la app |
| **Contraste** | Un skin que se opone a la identidad original | Si hay un opuesto claro, ese. Si no, al implementarlo **se pregunta al usuario** cuál de los materiales de Fractos (9 o más) usar. No se elige solo |
| **Comunes** | Macintosh (`classicMac`), Windows 9x (`win9x`) y Terminal (`terminal`) | Los mismos en todas las apps y con las medidas de Fractos: son el tema central compartido, el «skin de nu9ve» que se reconoce en cualquier app |

- Los tres comunes son iguales en todas partes (barra, controles × − + a la izquierda, botones, bordes, tipografía). Lo único que varía es la paleta que les da el color base. Si cambia un común, cambia en todas las apps que lo tienen.
- El original y el contraste son los que llevan la personalidad: presets culturales, ornamentos y tipografía display de la app. Pueden ser más expresivos que los comunes, siempre con la matriz de contraste del §3.
- Extras como Grano son opcionales y no reemplazan ninguna de las tres partes.
- Al adoptar una app: implementar primero el original, luego los comunes y luego el contraste.

| App | Original | Contraste | Comunes |
| --- | --- | --- | --- |
| Fractos | Claro/Oscuro (`glass`) | Todo su catálogo | Fuente de los tres |
| nüün | Cristal suizo (`glass` + presets suizos) | Gótico (ornamento frente a retícula) | Macintosh, Windows 9x y Terminal hechos (2026-11-07). Grano se retiró: no aportaba frente a Macintosh |
| curado | `curado` (dither cálido) | Por preguntar (tiene gótico, y2k, pixel, mínimo) | Pendientes |
| kyu | Kyū·washi | Por preguntar | Pendientes |
| nove | Por definir (Atlántico / Carta náutica / Anochecer) | Por preguntar | Pendientes |
| neuf | Por definir (cine francés) | Por preguntar | Pendientes |
| SoundShop | Original (lienzo espectral) | Por preguntar | Pendientes |
| Stalker | Cristal con el rojo constructivista (Красный) | Por preguntar (tiene Gótico) | Macintosh, Windows 9x y Terminal hechos (2026-11-26) |

- **Debe:** el mismo skin tiene las mismas medidas, textura y fuentes por rol en todas las apps. Eso es lo que hace que se sienta como un skin compartido.
- **Debe:** dither con la matriz Bayer 8×8 común, umbral `(m + 0.5) / 64`:

  ```text
   0 32  8 40  2 34 10 42
  48 16 56 24 50 18 58 26
  12 44  4 36 14 46  6 38
  60 28 52 20 62 30 54 22
   3 35 11 43  1 33  9 41
  51 19 59 27 49 17 57 25
  15 47  7 39 13 45  5 37
  63 31 55 23 61 29 53 21
  ```

  Las texturas son estáticas: se generan una vez por paleta y escala, se guardan en caché y se dibujan sin interpolación (`interpolation(.none)`, `image-rendering: pixelated`). No hay shader a pantalla completa ni un tick permanente para decorar.
- **Debe:** «Reducir movimiento» detiene lo decorativo. «Reducir transparencia» cambia vidrio y cromo por superficies sólidas. «Aumentar contraste» equivale a Contraste: Alto.
- **Debe:** lo decorativo no intercepta clics ni llega a VoiceOver.
- **Debe:** el vidrio tiene un respaldo sólido con la misma forma. Las capturas de QA (`cacheDisplay`) no dibujan Liquid Glass, así que el vidrio real se verifica en la app.
- **Debe:** la forma de la ventana la decide [macos-app-v1 §2](macos-app-v1.md#2-ventana-y-tamaños). La excepción de ventanas cuadradas (`ShellWindow`) solo está documentada en Fractos y en nüün (Macintosh, Windows 9x y Gótico). En esas ventanas se reponen teclado, ⌘W, ⌘M, zoom, doble clic según `AppleActionOnDoubleClick`, bordes para redimensionar y pantalla completa, y el skin dibuja su propia barra con controles de época. En las demás apps, un skin retro cambia el contenido y deja la ventana del sistema.

## 6. Tipografía por roles

Roles: `display` (marca, títulos grandes), `heading`, `body`, `ui` (controles), `label` (etiquetas pequeñas) y `mono` (números, tiempos, tamaños).

- **Debe:** un componente elige el rol y el skin decide la familia. Los números van en `mono` o con `monospacedDigit()`.
- **Debe:** fuentes empaquetadas localmente con licencia OFL, nunca remotas, siempre con la del sistema como respaldo. Una fuente decorativa solo se usa en `display` y `heading`; el cuerpo y los formularios se mantienen legibles.
- **Conviene:** compensar la escala óptica de las fuentes decorativas, como hace la web con Nora94 y Sangre.

## 7. Identidad de cada app

Cada app se llama «nueve» en un idioma, y ese idioma da su referencia cultural. La identidad es una capa encima de lo compartido, nunca un reemplazo.

| App | «Nueve» en | Referencia | Skin / color por defecto | Presets y ornamentos (dirección) |
| --- | --- | --- | --- | --- |
| **nüün** | Suizo alemán | La navaja suiza: multiherramienta precisa, plegable, cada utilidad en su sitio | `glass` · ámbar `#FFBB5C` (actual) | Estilo tipográfico internacional: retícula, grotesca, alineación estricta. Presets posibles: ámbar (actual), rojo navaja, acero, glaciar. Las herramientas se despliegan como hojas de la navaja |
| **curado** | — (México / Sonora) | «Curar» una selección y «curado» como algo chido: latino, de barrio | `dither` · coral `#D66154` | Rotulación a mano, sonidero, cromo lowrider (`y2k`), noche (`gothic`). Mantener sus presets y explorar nombres del barrio |
| **kyu** | Japonés | Las cámaras profesionales japonesas | Kyū·washi (`dither` de baja densidad) · 朱 `#DB4D2E` | Presets con kanji (朱 藍 抹茶 桜 金 墨), Mincho y sello hanko. La foto siempre sobre gris neutro |
| **jiu** | Chino | El papel, la imprenta de bloques y los tipos móviles, el bordado de Suzhou, la porcelana 青花 y la fábrica del mundo: hacer cosas reales | `glass` · 青花 cobalto `#2F5BD3` | Presets 青花 (cobalto), 宣纸 (papel), 丝 (seda), 墨 (tinta) y 印 (bermellón de sello); nubes 云纹 y el filo de una pieza de porcelana como ornamento; Song/Kai para el display. Sin símbolos políticos. El lienzo, los mockups y lo exportado no se tiñen: son del ADN de la marca ([`nu9ve-brand-v1`](nu9ve-brand-v1.md)) |
| **nove** | Portugués | La exploración europea: navegantes portugueses, italianos, españoles | Por definir | Atlántico, Carta náutica y Anochecer ([product.md de nove]); puerto con barcos solo para ejecuciones activas, rosa de los vientos y curvas de nivel. Las gráficas no llevan textura |
| **neuf** | Francés | El cine francés | Por definir | Direcciones posibles: blanco y negro de nouvelle vague, grano de película, cartela con serif Didone. El video y el preview no se tiñen |
| **Fractos** | — | El universo de Fractos | Por tema | Todo el catálogo, sonido y háptica por tema y el lenguaje Crystal |
| **SoundShop** | — | El sonido como lienzo | Original · lima | La pincelada de espectrograma de `BrandMark` |
| **Stalker** | Ruso: «Девять» (desde el 2026-11-26; sólo la identidad visual, la app sigue llamándose Stalker) | El constructivismo y la «zona» de *Stalker*, de Tarkovski | Cristal · rojo constructivista (Красный) | Presets Красный, Зона, Сепия y Бетон: rojo, negro y crema, diagonales, grotesca condensada; sin símbolos políticos, como la cruz suiza en nüün. El ícono de la barra sigue monocromo en plantilla (rojo al grabar, naranja con problemas) y nada del tema corre mientras se graba |

[product.md de nove]: ../../nove/docs/product.md

- **Debe:** la identidad se expresa en presets con nombre, marca, una fuente display, un motivo ornamental y los valores por defecto. No cambia roles, controles ni comportamiento.
- **Debe:** el ornamento va solo en superficies de marca: barra de título (marca), Acerca de, estados vacíos e inicio. No va en listas densas, formularios ni contenido que el usuario evalúa. Uno principal por contexto, como el Crystal de Fractos.
- **Debe:** un nombre de preset en otro idioma o escritura (kanji) lleva una etiqueta accesible traducida.
- **No debe** usar marcas o símbolos protegidos como motivo: la cruz o el escudo suizo, logotipos de fabricantes de navajas o de cámaras. La referencia se evoca con forma, tipografía y color.
- Las direcciones de esta tabla son puntos de partida para diseñar, no paletas validadas.

## 8. Barras del sistema, menús y controles

- **Debe: toda ventana sigue el tema y el skin, también su barra de título.** Es decir: la principal, Ajustes, Acerca de, sheets, popovers, paneles flotantes, el panel de atajos, los diálogos propios y las ventanas auxiliares (vista mini, ventana de visuales, broker, importador rápido). Cada una aplica el tema al crearse, sin esperar a que el contenido lo pinte, y entra en la QA de skins. Con un skin de ventana cuadrada, también es cuadrada y lleva la misma barra de época con × − +.
- Los diálogos propios (sheets) siguen la misma regla. Cristal usa la hoja del sistema. Con un skin de ventana cuadrada, el diálogo se muestra dentro de la ventana, cuadrado y con la superficie de la época, porque macOS siempre redondea las esquinas de una hoja. Se cierra con la misma acción en ambos casos, y la barra de la ventana sigue usable.
- La excepción son los paneles del sistema: Abrir/Guardar, Quick Look, alertas del sistema y `NSMenu`. Esos conservan el aspecto del sistema, pero reciben el modo claro u oscuro de la app.

El comportamiento está en [macos-app-v1](macos-app-v1.md). Aquí va solo el aspecto.

- **Barra de título:** a la izquierda, la marca a 20 pt y el nombre en minúsculas a 14 pt semibold con la fuente de identidad de la app. En el centro, la navegación como cápsula sobre vidrio (`GlassSurface`), con el elemento activo en `accentSoft` y semibold. A la derecha, las acciones, con un único relleno de acento. Todo con el tema de la app, también en pantalla completa.
- **La marca en toda barra** (2026-11-30): **debe** ir antes del nombre en todos los skins, también en las barras de época, nunca sólo en el original. En Macintosh, Windows 9x y Terminal la dibuja `PeriodWindowBar` (y `PeriodCaption`) de `NuMacShell` con la marca que la app da una vez por ventana (`.windowMark { … }`): alta como el título (14 pt para 12 pt de letra), en blanco sobre el degradado de Windows 9x y en `accentText` en los demás. La app la dibuja con `.foreground` para tomar ese color. En la barra propia del original y del contraste va a 20 pt, como arriba.
- **Superficie de la navegación** (2026-11-30, desde nüün): la cápsula de la navegación y su elemento activo **deben** dibujarse con `navigationSurface()` y `navigationItem(selected:)` de `NuMacShell`, que leen `SkinSurface(skin:roles:)` puesto una vez en la raíz (`\.skinSurface`). Así los bordes cambian por skin y modo igual en todas las apps:

  | Skin | Cápsula | Radio (`pillRadius`) | `line` claro / oscuro |
  | --- | --- | --- | --- |
  | Cristal | Liquid Glass teñido de `canvas` al 35 % (macOS 26); antes, `surface` al 95 % con 1 pt de `line` a la mitad | cápsula | 0.55 / 0.65 |
  | Macintosh | `surface`, 1 pt de `ink` y sombra dura de `ink` 2 pt abajo a la derecha | 4 | 1 / 1 |
  | Windows 9x | `canvas` con el bisel en relieve de 2 px (`Win9xBevel`) | 0 | 1 / 1 |
  | Terminal | `surface` con 1 pt de `line` | 0 | 1 / 1 |
  | Gótico | `surface`, 1 pt de `line` y un filo interior de 0.5 pt de `accent` al 35 %, 2 pt adentro | 1 | 0.9 / 0.9 |

  El activo va en semibold sobre `accentSoft`, con el mismo radio; los demás, sin relleno. Un original fuera del catálogo elige el estilo más cercano con `SkinSurface(style:…)`. En capturas fuera de pantalla, `navigationSurface(glass: false)`, porque el vidrio no se compone.
- **Controles de ventana propios** (skins con ventana cuadrada): **deben** ir en el orden y lugar de macOS, es decir cerrar, minimizar y ampliar a la izquierda, con ×, − y + siempre visibles, para que quien nunca usó un Mac los entienda. La época cambia solo su dibujo (caja de 1 bit, bisel gris, losa gótica). Cada uno lleva nombre para VoiceOver y ayuda al pasar el puntero; Opción + ampliar entra a pantalla completa. Fractos conserva por ahora los glifos y lugares de cada época (Win9x a la derecha, cajas vacías en Macintosh) como excepción documentada.
- **Una fila o dos en Macintosh y Windows 9x** (2026-11-26, propuesta de nüün (documento retirado)): **debe** usarse **una sola fila** en la ventana principal o en cualquiera con navegación, para no decir el nombre dos veces. × − +, el nombre una vez y la fila de la app van sobre la barra de la época: en Macintosh sobre las rayas, con el nombre y cada grupo en un margen de papel que las rayas no tocan; en Windows 9x sobre el degradado, con el nombre en blanco y cada grupo en un panel en relieve de la cara de la época. Las ventanas sin navegación (Ajustes, Acerca de, Ayuda) **deben** conservar las **dos filas**: la barra de la época con el nombre y, si la hay, la fila de sus acciones. Con «Con tu color», la cara de Windows 9x (botones y paneles) toma el tinte, como el resto. Terminal tiene siempre una sola fila. En `NuMacShell`: `PeriodWindowBar(singleRow: true)` y los modificadores `periodClearing()` y `periodPlate()`. En la fila única de Windows 9x los paneles **deben** medir todos 28 pt, y la navegación dentro de un panel no dibuja otro contenedor: es un solo selector con un solo filo, y el elemento activo queda dentro.
- **Botones:** un solo botón principal (relleno `accent`, texto `onAccent`) por vista. Los secundarios son claros sobre `surface`, con borde `line` tenue. El destructivo usa `danger`. Los radios salen del skin.
- **Avisos** (2026-12-08, desde nüün): un error, una advertencia, una información o el aviso de una acción que terminó bien que la vista muestra arriba de su contenido **debe** dibujarse con `Nu9veBanner` (`Nu9vePeriod`) y su rol: `danger`, `warning`, `info` o `success` como icono, `dangerSoft`, `warningSoft`, `infoSoft` o `successSoft` de fondo y el texto en `ink`, seleccionable. El rol se dice también con la forma del icono (octágono, triángulo, círculo con «i», círculo con la palomita) y en voz alta («Error: …», «Hecho: …»), nunca sólo con color. Lleva a lo más una acción, como botón del skin, y cerrar es opcional. Por skin: Cristal, el fondo suave en el radio del skin con 1 pt del estado al 35 %; Macintosh, `surface` con 1 pt de `ink` y la sombra dura de 2 pt de la época; Windows 9x, la cara con el bisel en relieve; Terminal, `canvas` con 1 pt del estado; Gótico, el fondo suave con `line` y un filo interior del estado a 2 pt. La época llega por los roles: «Con tu color» tiñe la cara de Windows 9x como al resto. Lo que la vista todavía espera va en el mismo aviso con el rol `loading` ([controles §9](nu9ve-controls-v1.md#9-estados)): neutro, nunca con el aspecto de una advertencia, con el indicador del sistema como icono, el mensaje en `muted`, `raised` de fondo y `muted` donde los demás llevan su estado.
- **Secciones** (2026-12-08, desde nüün): la cabecera de una sección de contenido **debe** ser `Nu9veSectionHeader`: el título en el rol `heading` (§6) y `ink`, la cuenta en `muted` con cifras de ancho fijo (Terminal entre corchetes, Macintosh y Windows 9x en una caja de 1 pt, Gótico en una placa de `raised` con `line`, Cristal en una cápsula de `raised`), un indicador pequeño mientras carga y las acciones a la derecha en tamaño pequeño. VoiceOver la lee como encabezado con su cuenta. Puede llevar debajo un subtítulo en `muted`, con lo que la persona necesita para decidir, y junto al título una ⓘ (`Nu9veInfoButton`) que abre en un popover lo que basta leer una vez. Una lista o un panel sin nada **debe** decirlo con `Nu9veEmptyState`: icono decorativo y una línea en `muted`, con una acción opcional, o un título en `heading` e `ink` que dice qué no hay y un mensaje en `muted` que dice qué aparecerá y cómo llega; centrado en su espacio, o compacto en una línea para un panel que se pliega en su cabecera. En Terminal el texto va en monoespaciada, con `>` una vez al principio y sin icono.
- **Ajustes:** barra lateral con secciones; la sección activa en `accentSoft`. Apariencia e Idioma son secciones separadas.
- **Menús (`NSMenu`) y menús contextuales:** nativos y sin tema. Los popovers propios siguen el skin.
- **Icono en la barra de menús:** SF Symbol en plantilla monocromo, que el sistema adapta. La actividad se indica con un sufijo: `•` necesita atención, `…` trabaja (nüün). Solo los estados críticos llevan color de sistema: rojo al grabar, naranja con problemas (Stalker). Nunca se tiñe con el acento de la app.
- **Señales de interacción:** una app que añade sonido o háptica usa el vocabulario de Fractos (`hover`, `press`, `select`, `tab`, `toggleOn`/`toggleOff`, `expand`/`collapse`, `popupOpen`/`popupClose`). La háptica es solo para Force Touch y se puede apagar en Ajustes. Un gesto da una sola señal.

## 9. Idioma

- **Debe:** español como idioma base y también inglés. En Swift, `String(localized:)` con `Localizable.strings` o `.xcstrings`, y `CFBundleLocalizations` declarado ([macos-app-v1 §4](macos-app-v1.md#4-barra-de-menús)). En web y Tauri, un catálogo. El `tr(es, en)` de curado sirve mientras la app sea pequeña.
- **Debe:** los identificadores de skin, modo y contraste son estables en código (`glass`, `dither`…) y su nombre visible se traduce.
- **Debe:** probar en los dos idiomas cómo cede la barra de título al estrecharse: el inglés y el español no miden lo mismo.

## 10. Implementación compartida

Decisión (2026-11-06): **primero replicar, después extraer.** Todavía no hay un paquete ni un repo común. Cada app copia las piezas que adopta, y lo que de verdad se comparte se decide cuando la misma pieza haya quedado igual en al menos tres apps.

- **Debe:** cada copia empieza con un comentario que dice de dónde viene y qué sección cubre, para poder encontrar todas las copias y compararlas: `// nu9ve-theme-v1 §3 · origen: soundshop Appearance.swift ThemeColor.readable`.
- **Debe:** si una copia se aparta del original, el comentario lo dice y explica por qué. Una divergencia sin explicar se trata como un error de alguna de las dos.
- Origen sugerido de cada pieza:

| Pieza | Origen | Sección |
| --- | --- | --- |
| Luminancia, contraste, `readable(on:)`, HSV | SoundShop `ThemeColor` | §3 |
| Paleta pura desde las opciones y matriz de pruebas | curado `theme.ts`, `theme.test.ts` | §3, §4 |
| Validación de preferencias campo por campo | curado `validateTheme` | §4 |
| Tile Bayer en caché | kyu `Dither` (Swift), curado `dither.ts` (web) | §5 |
| Vidrio con respaldo sólido | nüün `GlassSurface` | §5 |
| Barra de título, arrastre y doble clic | nüün / SoundShop `TitleBarDragArea` | §8 |
| `AppIdentity` y Acerca de | Fractos `NuMacShell` | [macos-app-v1 §5](macos-app-v1.md#5-acerca-de) |

- **Más adelante:** cuando una pieza se repita igual, extraerla a un paquete (por ejemplo `NuTheme` / `NuMacShell`). Vive en `nu9ve/core/swift/` y cada app lo consume por su copia fijada (cómo se comparte (documento retirado)).

## 11. Validación

- **Debe:** pruebas puras de la matriz de contraste de la [§3](#3-derivación-y-contraste) y de la migración de preferencias.
- **Debe:** capturas de QA de cada skin soportado en claro y oscuro, con el color por defecto, mediante el modo de QA aislado de [macos-app-v1 §10](macos-app-v1.md#10-validación).
- **Debe:** revisión manual, registrada como tal: cambiar de modo con la app abierta (menús y sheets), Reducir movimiento y transparencia, Aumentar contraste y vidrio real en macOS 26.
- Las cuentas de contraste no sustituyen una revisión visual. Lo que no se vio se anota como no verificado.

## 12. Sonido y háptica de tema

Cada skin puede sonar a su época, como Fractos (`FractosSoundV2`, voces sintetizadas sin archivos de audio y portadas de la web). Es un extra, igual que los skins de época.

- **Debe:** encendido por defecto, con una opción clara para silenciar (decisión del usuario, 2026-11-10; antes esta regla decía «apagado por defecto»). Ajustes → Apariencia → **Sonidos de interfaz**, con volumen, y **Háptica** (solo trackpad Force Touch), más un control de **Silenciar** a un paso fuera de Ajustes. La preferencia sobrevive a reinstalar y no hay un valor por defecto distinto escondido en el build. El detalle está en [sonido de tema v1 §7](nu9ve-sound-v1.md#7-valor-por-defecto-ajustes-y-formato).
- **Debe:** usar el vocabulario de señales de [interacción](nu9ve-interaction-v1.md#7-respuesta-al-usar-una-tecla): `hover`, `press`, `select`, `tab`, `toggleOn`/`toggleOff`, `expand`/`collapse`, `popupOpen`/`popupClose`, entrar/volver, éxito, aviso y error. Un gesto da un solo sonido. Repetir rápido suaviza (fatiga). El sonido nunca es la única señal.
- **Debe:** cada skin elige su voz (Macintosh 1 bit, Windows 9x, Terminal, Gótico, la del original de cada app), con el mismo vocabulario.
- **Debe:** al reproducir, al grabar y con video a pantalla completa sigue sonando, y la persona puede callarlo en Ajustes; la opción está apagada por omisión ([sonido de tema v1 §6](nu9ve-sound-v1.md#6-cuándo-calla)). Sale por la salida predeterminada del sistema, nunca por la salida de mezcla o de cue.
- **Conviene:** respetar «Reproducir efectos de sonido de la interfaz» de macOS y el esquema de sonidos de Windows. Si el sistema los tiene apagados, Ajustes lo explica.
- Origen para replicar: Fractos `Packages/FractosKit/Sources/FractosSoundV2` (motor) y `SoundCues`/`HapticPlayer` (puente con la UI), según [§10](#10-implementación-compartida).

## Cambios

Regla nueva o más estricta: añadirla y avisar a las apps que la usan. Cambiar la medida de un skin la cambia en todas las apps que lo soportan.

- **2026-11-22:** opción **Época** (§4 y [§5](#época-de-los-skins-de-época)) para Macintosh y Windows 9x: `original`, por omisión e igual que antes, o `tinted`, con el color y el modo de la persona. Campo `era` en el formato guardado; un valor desconocido toma el de la app. No rompe nada: sin `era`, todo se ve como antes.
- **2026-11-29:** opción **Ícono** (§4), campo `icon` en el formato guardado: `bender` (por omisión) u `original`, según [nu9ve-icon-v1](nu9ve-icon-v1.md). Un valor desconocido es `bender`. No rompe nada: sin `icon`, la app muestra el Bender.
- **2026-11-26** (decisiones del usuario): `tinted` pasa a ser la época por omisión de la preferencia; Macintosh con `tinted` empieza en claro; sus líneas llevan el color (`line` al 65 % y 3:1 como mínimo, antes 22 %), lo que cambia `line` de Macintosh en [`theme-era-vectors-v1.json`](../data/theme-era-vectors-v1.json). Una sola fila en la ventana principal ([§8](#8-barras-del-sistema-menús-y-controles)). Cambia el aspecto por omisión de las apps al volver a fijar; la receta original no cambia.
- **2026-11-30:** §8: la marca va en toda barra, también en las de época (`windowMark`), y la superficie de la navegación tiene sus trazos por skin y modo (`SkinSurface`, `navigationSurface()` y `navigationItem(selected:)`), tomados de nüün. No rompe nada: una app sin marca ni superficie se ve como antes.
- **2026-12-15:** rol `successSoft` (§2), con la misma regla que `dangerSoft` e `infoSoft` sobre el verde de `success`, y rol `success` de los avisos (§8, «Avisos»), para una acción que terminó bien, que antes salía como información. Suma la clave `successSoft` a [`theme-vectors-v1.json`](../data/theme-vectors-v1.json) y [`theme-era-vectors-v1.json`](../data/theme-era-vectors-v1.json) sin cambiar las demás, y `--success-soft` al tema de la web. No rompe nada: los otros tres roles se ven igual.
- **2026-12-04:** §7: fila de **jiu** (chino, `glass` con 青花 cobalto `#2F5BD3`; decisión del usuario). Sin código: jiu no tiene shell todavía.
- **2026-12-16:** §12: el sonido y la háptica de tema siguen sonando al reproducir, al grabar y con video a pantalla completa; callarlos es una opción de Ajustes, apagada por omisión ([sonido de tema v1 §6](nu9ve-sound-v1.md#6-cuándo-calla), versión 1.1).
- **2026-12-21:** §8: rol `loading` de los avisos; subtítulo e ⓘ opcionales en la cabecera de una sección; título con mensaje en el estado vacío. No rompe nada: lo que ya se dibujaba se ve igual.
- **2026-12-26:** §8: en la fila única de Windows 9x los paneles miden 28 pt y `navigationSurface()` dentro de `periodPlate()` no dibuja un segundo contenedor. No rompe nada: cambia sólo el dibujo.
