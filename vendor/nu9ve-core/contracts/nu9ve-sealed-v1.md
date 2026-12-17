# Objeto sellado v1

Estado: **propuesta** (2026-12-14). Un formato de archivo para guardar bytes cifrados y autenticados con una llave simétrica que ya tienen quienes deben leerlos. No dice de dónde sale esa llave ni quién la tiene: eso lo decide quien lo usa (por ejemplo, una nube que guarda archivos de una persona sin poder leerlos).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Escritor» es el código que sella; «lector», el que abre. «Llave» es una llave simétrica de 32 bytes, nombrada por un **llavero** y una **época**.

## 0. Para qué y para qué no

- **Para** que un objeto cifrado se lea igual en cualquier sistema y lenguaje, y que no se pueda cambiar, cortar, alargar ni reordenar sin que el lector lo note.
- **Para** objetos grandes: se sella y se abre por trozos, sin tener todo en memoria.
- **No** reparte llaves, no firma (no dice quién lo escribió: quien tiene la llave puede sellar) y no esconde el tamaño.

## 1. Forma

```text
"N9S1"                  4 bytes ASCII
largo del encabezado    4 bytes, entero sin signo big-endian, de 1 a 4096
encabezado              JSON canónico (nu9ve-json-v1 §1), en UTF-8
trozos                  el contenido cifrado, trozo tras trozo
```

El encabezado es un objeto con exactamente estos campos:

| Campo | Qué es |
| --- | --- |
| `v` | `1` |
| `alg` | `"AES-256-GCM"` |
| `keyring` | El llavero: de 1 a 64 caracteres `[A-Za-z0-9._-]` |
| `epoch` | La época de la llave en ese llavero: un entero de 1 a 2^53 − 1 |
| `chunk` | Bytes de contenido por trozo: una potencia de dos de 1024 a 1048576 |
| `salt` | 32 bytes al azar, en base64url sin relleno (43 caracteres) |

```json
{"alg":"AES-256-GCM","chunk":65536,"epoch":3,"keyring":"k7q2m9x4b8c1d5f6g0h3j7n2p4","salt":"5WbPav2RcaA-ud9-YbOa8eC42MrUwmQcqIJrz6UH4-4","v":1}
```

- **Debe** el escritor escribir el encabezado canónico, sin campos de más, y **conviene** que use `chunk` 65536.
- **Debe** el lector rechazar un encabezado que no sea canónico, que tenga un campo de más o de menos, o un valor fuera de su forma.

## 2. La llave del objeto

```text
llave del objeto = HKDF-SHA256(ikm = la llave del llavero en esa época,
                               salt = salt del encabezado (32 bytes),
                               info = "nu9ve-sealed/1" (14 bytes ASCII) ‖ SHA-256(bytes del encabezado) (32 bytes),
                               largo = 32)
```

- **Debe** el escritor usar una `salt` nueva, de un generador seguro, en cada objeto. Así cada objeto tiene su propia llave aunque todos usen la del llavero, y dos objetos con el mismo contenido son distintos.
- Cambiar un byte del encabezado cambia la llave: ningún trozo abre.
- La llave del objeto sirve para dar a alguien ese objeto, y sólo ése, sin darle la del llavero.

## 3. Los trozos

El contenido se corta en trozos de `chunk` bytes; el último puede ser más corto. Cada trozo se cifra con AES-256-GCM y la llave del objeto, sin datos adicionales, y se escribe como su cifrado seguido de su etiqueta de 16 bytes.

```text
nonce del trozo i = i como entero big-endian de 11 bytes ‖ 1 byte: 0x01 si es el último, 0x00 si no
```

- **El último trozo** lleva la marca `0x01`; ningún otro. Un contenido vacío es un solo trozo vacío, el último. Un contenido que es múltiplo exacto de `chunk` termina en un trozo lleno, sin un trozo vacío después.
- **Debe** el lector decidir qué trozo es el último por el tamaño: tras el encabezado lee de `chunk + 16` bytes en `chunk + 16`; un bloque al que le siguen más bytes no es el último, y el que termina el objeto sí. Así un objeto cortado, alargado o reordenado no abre: el trozo que queda al final no tiene la marca, o la tiene uno que no está al final.
- **Debe** el lector rechazar un trozo final vacío después de otros trozos, y lo que mida menos de 16 bytes donde va un trozo.
- **Debe** el lector que escribe el contenido a medida que abre tratarlo como no confiable hasta abrir el último trozo: si algo falla, lo descarta entero (escribe a un temporal y lo renombra al final).

## 4. El id del objeto

El id de un objeto sellado es el SHA-256 de todos sus bytes, en hexadecimal minúscula: 64 caracteres. Sirve para nombrarlo en un almacén y comprobar que llegó entero sin abrirlo.

## 5. Lo que dice el lector

| Problema | Cuándo |
| --- | --- |
| `bad_magic` | No empieza con `N9S1` |
| `bad_header` | El largo está fuera de 1 a 4096, el objeto termina antes, o el encabezado no cumple §1 |
| `unknown_key` | No hay llave para ese llavero y esa época |
| `truncated` | Donde va un trozo hay menos de 16 bytes, o no hay ningún trozo |
| `cannot_open` | Un trozo no abre: otra llave, un byte cambiado, trozos de menos, de más o en otro orden, o un trozo final vacío después de otros |

Se comprueban en ese orden, y el lector dice el primero.

## 6. Ejemplos

[`data/sealed-examples-v1.json`](../data/sealed-examples-v1.json), escrito por [`scripts/sealed-examples.py`](../scripts/sealed-examples.py), que es la referencia: sella y abre con un AES-256-GCM en Python puro ([`scripts/nu9ve_aesgcm.py`](../scripts/nu9ve_aesgcm.py), comprobado con los vectores de la especificación de GCM antes de escribir nada). Las llaves y las sales son de prueba, derivadas de textos públicos.

- `valid`: objetos con su llave, su encabezado y su contenido. **Debe** abrir cada uno y dar su contenido, y sellar ese contenido con esa llave y esa `salt` y dar los mismos bytes. Usan `chunk` 1024 para ser cortos.
- `invalid`: objetos que no abren, cada uno con su problema de §5.

El crate [`nu9ve-sealed`](../rust/nu9ve-sealed) y `Nu9veSealed` en Swift (macOS e iOS, con CryptoKit) los pasan todos.
