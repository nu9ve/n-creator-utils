# ADN de marca v1 (`nu9ve-brand/1`)

Estado: **borrador** (2026-12-04). Decisión del usuario: el ADN de marca es de la suite, no de una app. Nace del borrador `jiu-dna/1` de jiu ([diseño y manufactura](https://github.com/nu9ve/inner-core/blob/main/docs/design-next.md)). Implementación: el crate [`rust/nu9ve-brand`](../rust/nu9ve-brand/), que es la referencia. Casos que toda implementación pasa: [`data/brand-examples-v1.json`](../data/brand-examples-v1.json).

**Debe** es obligatorio. **Conviene** es lo recomendado. «ADN» es un archivo de este formato. «Biblioteca» es el conjunto de ADN contra el que se resuelve uno.

## 0. Para qué y para qué no

- **Para** definir una vez la identidad de una marca, una campaña o una pieza: colores con roles y modos, tipografías, logos con variantes y reglas. Todo diseño, colocación o salida guarda referencias (`"ink"`, `"mark"`), nunca valores copiados. Cambiar la marca cambia lo que depende de ella.
- **No** es la identidad de una app de la suite. La piel china de jiu o la japonesa de kyū son del [tema §7](nu9ve-theme-v1.md#7-identidad-de-cada-app) y del [ícono](nu9ve-icon-v1.md). Nunca tiñen un ADN, un lienzo ni una exportación.
- **No** es un perfil. Un [perfil](nu9ve-profile-v1.md) es *quién* trabaja (`e64`). Una marca es *para quién* o *con qué identidad* se diseña. Un perfil usa ninguna, una o varias marcas, y una marca la pueden usar varios perfiles. Varias marcas colaboran en una pieza (§1.2).
- **No** trae lo que tiene dueño: ninguna biblioteca de tintas planas ni de hilos con licencia. La persona escribe su referencia (`spot`).
- **Se intercambia** con tokens DTCG 2025.10 (§8). Lo que DTCG no tiene (logos, reglas) viaja en sus `$extensions`.

Quién lo lee: jiu (diseño y manufactura, la primera). Después Clipper (su *creative profile* y sus *theme kits*), video (`brandControls`) y nove (paleta de gráficas).

## 1. Archivo

JSON en UTF-8. Suelto con la extensión `.brand.json`, o `brand.json` dentro de su carpeta en la biblioteca (§1.3) o de un paquete de app.

| Campo | Debe | Qué es |
| --- | --- | --- |
| `format` | Sí | `"nu9ve-brand/1"`. Otro valor es `format_unknown` |
| `id` | Sí | Identificador estable, no vacío. No lleva `/` |
| `name` | Sí | Nombre para personas |
| `scope` | No | `brand` (por omisión), `collection` o `design` (§1.1) |
| `extends` | No | Id del ADN del que hereda (§1.1) |
| `with` | No | Ids de las marcas con las que colabora (§1.2) |
| `colors` | No | Id → color (§2) |
| `modes` | No | Modo → (id de color → id de color) (§3) |
| `typography` | No | Id → tipografía (§4) |
| `logos` | No | Id → logo (§5) |
| `rules` | No | Lista de reglas (§6) |

- **Debe:** un lector conserva las claves que no conoce cuando vuelve a escribir el archivo.
- **Debe:** los ids de colores, tipografías, logos y reglas no van vacíos y no llevan `/`, que es de las colaboraciones (`token_id_invalid`).

### 1.1 Capas

- **Alcances:** `brand` (una marca o sub-marca), `collection` (campaña, temporada, drop) y `design` (un post, una playera, una pieza).
- **Debe:** un ADN extiende otro de su mismo alcance o de uno más alto:
  - diseño → colección o marca;
  - colección → marca;
  - marca → marca (sub-marca).

  Al revés es `scope_order`.
- **Resolver** es recorrer `extends` hasta la raíz y mezclar de la raíz hacia abajo. El resultado lleva el `id`, `name` y `scope` de la hoja y no lleva `extends`.
- **Mezcla:**
  - `colors`, `typography` y `logos` se mezclan por id, y gana la capa de abajo. Reemplazar uno que viene de un alcance más alto vale y da el aviso `token_overridden`. Entre marcas no hay aviso.
  - `modes` se mezcla por modo y por color.
  - `rules` se mezcla por id. Una capa de abajo agrega reglas, pero **no reemplaza** una de un alcance más alto: es el error `rule_override_denied` y se queda la de arriba. **La marca gobierna.** Dentro del mismo alcance sí se reemplaza.
- **Debe:** la cadena cumple todo esto:
  - tiene hasta 8 capas (`extends_too_deep`);
  - no tiene ciclos (`extends_cycle`);
  - sus padres existen (`extends_unknown`);
  - la biblioteca no tiene dos ADN con el mismo id (`dna_duplicate`).

  Pedir un ADN que no está es `dna_unknown`.
- **Se valida resuelto:** una regla de la colección que nombra un color de la marca se comprueba sobre el ADN resuelto.

### 1.2 Colaboraciones

Una colección o un diseño de dos marcas (una colab, un drop co-firmado) lleva `with: ["zeta"]`. Cada socia se resuelve en su propia línea y entra con su nombre:

- sus colores, tipografías y logos quedan como `zeta/ink` y `zeta/mark`, con sus referencias internas también renombradas;
- sus modos se agregan a los mismos modos, renombrados;
- sus reglas aplican como `zeta/regla`: **una marca no relaja las reglas de otra**;
- las colaboraciones de la socia no vienen con ella.

`with` se hereda: un diseño debajo de la colab tiene a las dos marcas. Debe:

- la socia existe (`partner_unknown`);
- no está ya en la cadena: a esa se le extiende, no se colabora con ella (`partner_in_chain`);
- es una marca o una colección, nunca un diseño (`partner_scope`).

### 1.3 Biblioteca y proyectos

Decisión del usuario (2026-12-04): la biblioteca vive **en la máquina** y es de la suite. Cualquier app y cualquier perfil la leen.

| Sistema | Carpeta |
| --- | --- |
| macOS | `~/Library/Application Support/nu9ve/brands/` |
| Windows | `%LOCALAPPDATA%\nu9ve\brands\` |
| Linux | `$XDG_DATA_HOME/nu9ve/brands/` (sólo pruebas) |

- Una carpeta por ADN: `<id>/brand.json` y `<id>/assets/` (logos, fuentes OFL), con los assets nombrados por su hash.
- **Debe:** `NU9VE_BRANDS_DIR`, una ruta absoluta, reemplaza la carpeta. Las pruebas y la QA la usan siempre. Si no es absoluta, no hay biblioteca: no se adivina otra ruta.
- **Debe:** un proyecto (un paquete `.jiu`, un proyecto de Clipper) guarda el id y una **copia fijada** de cada ADN que usa, con su digest ([`nu9ve-json`](nu9ve-json-v1.md)). Así se abre igual en otra máquina. Si la biblioteca tiene una versión más nueva, la app avisa y la persona decide si actualiza.
- **Debe:** escribir en la biblioteca es atómico y con candado ([archivos](nu9ve-fs-v1.md)). Nunca se toca un asset original de la persona: se copia.
- Entre máquinas viaja por la [carpeta de intercambio](nu9ve-exchange-v1.md) o con el proyecto. Este contrato no sincroniza nada.

## 2. Colores

```json
"ink": {"value": "#0B0B0C", "role": "ink", "name": "Tinta", "spot": "Proveedor 2728", "cmyk": [75, 68, 67, 90]}
```

- **Debe:** `value` es `#RRGGBB` en sRGB, sin forma corta ni alfa (`color_invalid`).
- `role` es uno de `primary`, `secondary`, `accent`, `background`, `surface`, `ink`, `muted`, `success`, `warning` o `danger`. Otro vale y da el aviso `role_unknown`.
- `spot` es la referencia de tinta plana de la persona, en texto libre.
- `cmyk` es la construcción CMYK aprobada: cuatro números de 0 a 100 (`cmyk_invalid`).

Una **referencia de color** es un id de `colors` o un literal `#RRGGBB`. El literal funciona, pero quien lo usa avisa que no sigue los cambios del ADN (en jiu, `literal_color`).

## 3. Modos

```json
"modes": {"dark-substrate": {"ink": "house"}}
```

En el modo `dark-substrate`, quien pide `ink` recibe `house`. Sirve para «sobre prenda oscura», «versión invertida» o «temporada». **Debe:** los dos lados son ids de `colors` (`token_unknown`).

## 4. Tipografía

Campos:

- `family`, obligatorio (`font_family_missing`);
- `role`: `display`, `text` o `mono`; otro da `role_unknown`;
- `weight`;
- `license`.

**Conviene:** fuentes OFL fijadas por hash, como en [`brand/fonts.json`](../brand/fonts.json). El archivo de la fuente viaja en `assets/`.

## 5. Logos

```json
"mark": {"asset": "assets/mark.svg", "kind": "mark", "min_size_mm": 12, "min_size_px": 48, "clear_space": 0.25,
         "colors": ["house"], "by_technique": {"embroidery": "mark-stitch"}}
```

- `kind` es `primary`, `mark`, `wordmark`, `mono` o `inverted`.
- **Debe:** `min_size_mm` > 0: el ancho impreso más chico. `min_size_px`, si está, también va > 0: el ancho más chico en pantalla (`logo_min_size_invalid`).
- `clear_space` es la zona de respeto, como fracción del ancho.
- **Debe:** `colors` son ids de `colors`, y `by_technique` lleva a ids de `logos` (`token_unknown`). La clave es una técnica de quien produce (bordado, vinil): la versión del logo que va con ella.

## 6. Reglas

Cada regla lleva:

- un `id` único (`rule_duplicate`);
- `severity`: `error` (por omisión) o `warning`;
- un `kind`.

| `kind` | Campos | Se comprueba en | Código |
| --- | --- | --- | --- |
| `min_contrast` | `foreground`, `background`, `ratio` | El ADN | `rule_min_contrast` |
| `substrate_contrast` | `ratio` (1–21) | Cada colocación con fondo: cada color contra la prenda, la taza, el papel o el fondo del post | `rule_substrate_contrast` |
| `forbidden_pair` | `a`, `b` | Cada colocación: `a` sobre un fondo del color `b` | `rule_forbidden_pair` |
| `max_colors` | `max` (≥ 1) | Cada colocación | `rule_max_colors` |

El contraste es el de WCAG 2. APCA llegará como otro `kind`. Un `kind` desconocido es un error de lectura: subirlo pide `nu9ve-brand/2`.

## 7. Por el motor

Una app que lo sirve por su motor ([`nu9ve-engine-v1`](nu9ve-engine-v1.md)) usa estos métodos. Hoy los tiene jiu:

| Método | Recibe | Responde |
| --- | --- | --- |
| `dna_validate` | `{dna, library?}` | `{passes, issues, chain, partners}` |
| `dna_resolve` | `{dna, library?}` | `{passes, issues, chain, partners, dna}` |

Un `dna` con `extends` o `with` necesita `library`; si falta, la respuesta es `invalid_params`. Con la biblioteca de la máquina (§1.3), `library` se vuelve opcional.

## 8. DTCG 2025.10

*Por escribir.* La correspondencia prevista:

| ADN | DTCG |
| --- | --- |
| `colors` | Tokens `$type: "color"` con `$value` en sRGB y el rol en `$extensions["xyz.nu9ve.brand"]` |
| `typography` | `fontFamily` y `fontWeight` |
| `modes` | El módulo *resolver* |
| `logos`, `rules`, `scope`, `extends`, `with` | `$extensions` |

Importar un DTCG ajeno sin extensiones da un ADN válido, sin logos ni reglas.

## 9. Códigos

- **Del ADN:**
  - `format_unknown`, `id_missing`, `token_id_invalid`;
  - `color_invalid`, `role_unknown`, `cmyk_invalid`, `token_unknown`;
  - `font_family_missing`, `logo_min_size_invalid`;
  - `rule_duplicate`, `rule_invalid`, `rule_min_contrast`.
- **De las capas:**
  - `dna_unknown`, `dna_duplicate`;
  - `extends_unknown`, `extends_cycle`, `extends_too_deep`, `scope_order`;
  - `token_overridden`, `rule_override_denied`.
- **De las colaboraciones:** `partner_unknown`, `partner_in_chain`, `partner_scope`.
- **De quien produce:** los de cada colocación son de la app. Los de jiu están en su contrato de productos y preflight.

## 10. Adopción

| App | Estado |
| --- | --- |
| jiu | Usa `rust/nu9ve-brand` desde su copia fijada; su preflight (mm y px) comprueba los diseños contra el ADN resuelto |
| Clipper | Candidata: su *creative profile* elige una o varias marcas en vez de copiar paleta, fuentes y logos |
| video, nove | Candidatas: `brandControls` y la paleta de gráficas |

## 11. Decisiones abiertas

- **Perfil → marcas.** ¿Cada app guarda en su biblioteca qué marcas usa cada perfil, o `profiles.json` gana un campo `brands` por perfil? Propuesta: lo primero, hasta que una segunda app lo pida.
- Escalas generadas (OKLCH) como parte del ADN, o calculadas al vuelo.
- Motivos y patrones (teselas) como sección propia.
- Voz y tono, para el agente.
- Permisos de una colab: hoy cualquier ADN puede nombrar a otra marca como socia. Si un día hay marcas de terceros en la biblioteca, ¿hace falta que la socia lo acepte?

## Cambios

- **2026-12-04:** primera versión, desde `jiu-dna/1`. Se agregan:
  - las colaboraciones (`with`, §1.2);
  - la biblioteca en la máquina (§1.3);
  - `min_size_px` en los logos, para posts y pantallas;
  - la relación con los perfiles (§0).
- **2026-12-04:** `rust/nu9ve-brand`, mudado de `jiu-core`, y los casos de `data/brand-examples-v1.json`.
