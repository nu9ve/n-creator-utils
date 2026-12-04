# Diseño y manufactura en la suite: jiu y lo que pide al core

Estado: **propuesta** (2026-12-03), con las **decisiones del usuario del 2026-12-04** (§7). Ese día entraron al core el borrador [`nu9ve-brand-v1`](../contracts/nu9ve-brand-v1.md) y las filas de jiu en el [tema §7](../contracts/nu9ve-theme-v1.md#7-identidad-de-cada-app) y el [ícono §1](../contracts/nu9ve-icon-v1.md#1-nombres). No se movió código del core. Leído ese día sobre el core en `182781f` y, en sólo lectura, kyū, neuf, SoundBender, nove, curado, Clipper, video, Stalker e inner-core. [Mapa de la suite](suite.md) · [Qué se extrae](suite-adoption.md) · [GPU](platforms/gpu.md) · [Artefactos](../contracts/nu9ve-artifact-v1.md) · Los documentos de la app: [`jiu/docs`](../../jiu/docs/VISION.md).

## 1. Qué es jiu

九 *jiǔ*, «nueve» en chino: la app de diseño para **llevar una identidad a objetos reales**. El ADN de una marca (colores con roles, tipografías, logos con variantes, reglas) se define una vez, y de ahí salen diseños para playeras, tazas, impresos, bordados, vinil o láser, con preflight por técnica, archivos de producción y vista previa en 2D o 3D. La referencia cultural: papel, imprenta de bloques y tipos móviles, bordado de Suzhou, porcelana 青花 y la fábrica del mundo ([visión](../../jiu/docs/VISION.md)).

**Dos cosas que no se mezclan:**

- La *identidad de jiu* (su piel china, su color, su ícono) es de la app. Está en el tema y el ícono de la suite: `glass` con 青花 cobalto `#2F5BD3`, y el nombre Bender PrintBender.
- El *ADN* es de las marcas, colecciones y diseños que la persona crea ([`nu9ve-brand-v1`](../contracts/nu9ve-brand-v1.md), D1):
  - va por capas, marca → colección → diseño, con `extends`, y la marca gobierna sus reglas;
  - varias marcas colaboran con `with`;
  - vive en la biblioteca de la máquina;
  - un perfil usa ninguna, una o varias marcas.

Arquitectura como kyū y nove: motor en Rust como única fuente de verdad, shells nativos (AppKit + SwiftUI en Mac; WinUI e iPad después) por C ABI con el sobre de `nu9ve-engine-v1`, y un render propio en Rust (Vello sobre `wgpu`) para que el lienzo, Windows y el export den lo mismo ([arquitectura](../../jiu/docs/ARCHITECTURE.md)).

Estado: J0. Repo local `~/code/ai/jiu`, sin commits ni remoto, con el core fijado en `182781f`. El motor `jiu-core` tiene ADN con capas y colaboraciones, técnicas, productos físicos y digitales (mm y px) y preflight. El gate local está en verde ([STATUS](../../jiu/docs/STATUS.md)).

## 2. Frente a las apps que ya hay

| App | Se parece en | No se pisan porque |
| --- | --- | --- |
| kyū | Recetas de exportación, lienzo con zoom, motor en Rust por XCFramework | kyū trabaja una foto (raster, cribado, revelado); jiu parte de una marca y termina en objetos. Una foto de kyū puede ser material de jiu |
| Clipper, neuf, video | *Theme kits* (`clipper-theme/1`), *creative profile* con catálogos `allowed`, `clipper-motion/1`, `brandControls` de video | Son el video lineal. jiu hace movimiento de marca corto y lo entrega como artefacto; su ADN puede alimentar a los tres |
| nove | «Salidas»: lienzo de páginas fijas con marcos (`outputs-v1`) y MCP de lienzo | «Salidas» es para reportes y datos; jiu, para productos físicos. Si los modelos de lienzo convergen, el común sube con su segunda app |
| SoundBender | Pincel con presión, escena 3D en Metal, historia que agrupa gestos | Es audio; es la referencia técnica del trazo y del visor 3D |
| `brand/` del core | SVG → PNG/ICNS/ICO/favicons, texto a trazos con fuentes OFL fijadas | Es el primer «ADN → muchos formatos» de la suite; jiu podría regenerarlo (§4, D7) |

## 3. Lo que jiu usa del core hoy

Contratos de Mac, tema, interacción, ícono, comandos, motor, JSON, artefactos, extensiones, MCP y surface; `rust/nu9ve-json` y `rust/nu9ve-fs`; `rust/deny.toml`; `scripts/nu9ve_sign.py`; vectores de tema; esta guía de prácticas y la de GPU. Al llegar el shell de Mac: `swift/` y `brand/`. Su lista está en `jiu/vendor/nu9ve-core.paths`.

## 4. Candidatos para el core

D1 entró como borrador de contrato el 2026-12-04, por decisión del usuario: nace genérico. D4 y D10 nacen en el core por la misma razón: el 3D de jiu es la base de una app de 3D posterior (§6). Los demás esperan su segunda app, como pide el [AGENTS](../AGENTS.md).

| # | Pieza | Forma | Segunda app | Regla |
| --- | --- | --- | --- | --- |
| D1 | **ADN de marca** ([`nu9ve-brand-v1`](../contracts/nu9ve-brand-v1.md)): colores con roles y modos, tipografías, logos con variantes, reglas, capas, colaboraciones, biblioteca en la máquina; DTCG 2025.10 | Contrato (hecho, borrador) + ejemplos + `rust/nu9ve-brand` | Clipper (su *creative profile* elige marcas), video (`brandControls`), nove (paleta de gráficas) | **Decidido: del core.** Hecho: [`rust/nu9ve-brand`](../rust/nu9ve-brand/) con los casos de `data/brand-examples-v1.json`; jiu lo usa |
| D2 | **`rust/nu9ve-color`**: OKLab/OKLCH, contraste WCAG 2 y APCA, escalas, ICC con `moxcms`, y los roles del tema en Rust pasando `theme-vectors-v1` | Crate + vectores | kyū (ICC y prueba de impresión, que no tiene), el tema (un tercer lenguaje con los mismos vectores), nove | Genérico. jiu ya tiene sRGB, contraste y OKLCH con pruebas |
| D3 | **Texto a trazos en Rust** (`parley` + `skrifa`) | En D1 o crate propio | `brand/` (deja fontTools y `text_paths.py`), Clipper (texto de miniaturas) | Dos con `brand/` |
| D4 | **`rust/nu9ve-gpu`** y `Nu9veMetal` (G1) | Lo de la [propuesta de GPU](platforms/gpu.md) §4, opción C | kyū (etapa 3), curado (visuales en Windows), D10 | jiu usa render propio sobre `wgpu` (decidido). Nace aquí junto con D10 |
| D5 | **Evaluador de animación declarada** (G6, `motion_at(t)`) | En `rust/nu9ve-artifact` | Clipper, video | Genérico; jiu sería el primer productor de `motion: declared` |
| D6 | **Recetas de export y recibos** (`nu9ve-recipe-v1`) | Contrato | kyū (`kyu-export-recipe/1`, recibos SHA-256) | Dos cuando jiu exporte |
| D7 | **Íconos de la suite desde un ADN** | `brand/` lee el ADN de nu9ve; jiu reproduce `make-icons.py` | `brand/` | Meta de J5 de jiu, con `make-icons.py` como oráculo por bytes |
| D8 | **Entrada con lápiz** (muestras, suavizado, contorno de ancho variable) | Rust con vectores | SoundBender (`StrokePressure`, `BrushPath`) | Cuando SoundBender pase su pincel a Rust |
| D9 | **Lienzo vectorial** (viewport, snap, selección) | Por decidir (Swift o Rust) | nove «Salidas», kyū | Esperar: replicar primero |
| D10 | **Escena 3D y fotos de producto** (`rust/nu9ve-scene`): glTF 2.0 con PBR, ambientes HDRI, cámaras y luces guardadas, la textura de un diseño sobre el UV de un área, render fuera de pantalla a PNG para tiendas en línea, y la vista en vivo | Crate sobre D4 + modelos y ambientes de ejemplo con licencia abierta | La app de 3D de después; SoundBender (`SceneRenderer`), Stalker (`Nu9veScene`), los entornos 360 de video | **Decidido: desde el core** (pedido del usuario: que el 3D sea funcional para tazas y prendas casi reales y sirva a la app de 3D) |

Los catálogos de productos y técnicas y el preflight se quedan en jiu: son su dominio.

## 5. Flujos nuevos

| Flujo | Recorrido | Contrato |
| --- | --- | --- |
| Marca → video | jiu edita el ADN → Clipper/neuf/video lo leen | D1 |
| Logo animado → video | jiu exporta un artefacto (`declared` o `frames`) → Clipper lo usa de overlay | `nu9ve-artifact-v1` + D5 |
| Foto → producto | kyū entrega una foto → jiu la coloca | Artefacto o ruta de sólo lectura |
| Datos → impreso | nove exporta una gráfica → jiu la pone en un póster | `nu9ve-artifact-v1` |
| Respaldo | nüün respalda paquetes `.jiu` (carpetas con manifiesto y assets por hash) | `nu9ve-volume-v1` |

## 6. Siguientes apps

Recomendación de la sesión, sin decidir ([jiu SUITE §5](../../jiu/docs/SUITE.md#5-siguientes-apps)):

1. **Ninguna nueva hasta que jiu llegue a su J2** (app de Mac mínima). Hay varias apps con cosas sin ver a mano.
2. **3D y animación general.** Decidido el 2026-12-04:
   - va en una app propia más adelante (griego *ennea* o coreano *ahop*), no en neuf;
   - jiu tiene desde ya un 3D de verdad: vista previa y fotos de producto para tiendas en línea;
   - el 3D nace en el core (D4, D10) para que esa app lo herede.
3. **Taller / producción** (cola de máquinas, materiales, costos, pedidos). Decidido el 2026-12-04: **dentro de jiu**, como una fase posterior, no como app. Su parte privada (cuentas, pagos, proveedores bajo demanda) iría a `inner-core`.

## 7. Decisiones del usuario (2026-12-04) y lo que queda

Decidido:

- El ADN es del core: el borrador [`nu9ve-brand-v1`](../contracts/nu9ve-brand-v1.md) ya está aquí.
- La biblioteca de marcas vive en la máquina. Un perfil usa ninguna, una o varias marcas, y varias marcas colaboran en una pieza.
- La identidad de jiu es china: `glass` con 青花 cobalto, PrintBender, y las filas del tema y del ícono ya están. El glifo y el original del ícono están por dibujar en `brand/`.
- Render propio en Rust (Vello sobre `wgpu`).
- Mac primero; iPad después, en J6.
- Los posts y formatos digitales entran a jiu como productos en px.
- El 3D nace en el core (D4, D10).
- El taller va dentro de jiu.
- jiu será de pago, como SoundBender y neuf. Las piezas del core que use siguen con licencias aptas para binario cerrado (`deny.toml`).

Lo que queda para el core:

- **Perfil → marcas:** ¿un campo `brands` en [`profiles.json`](../contracts/nu9ve-profile-v1.md), o lo guarda cada app? Ver [`nu9ve-brand-v1` §11](../contracts/nu9ve-brand-v1.md#11-decisiones-abiertas).
- **Forma de D10:** el formato de escena (glTF + un manifiesto propio) y qué modelos y ambientes con licencia abierta se incluyen.
