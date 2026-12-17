# Palabras v1

Estado: **propuesta** (2026-12-14). Cómo se escriben bytes como palabras en español para que una persona los lea, los compare o los escriba: **una llave de recuperación de 24 palabras** y **la huella de una llave en seis palabras**, para comparar dos pantallas al emparejar o aprobar una máquina.

**Debe** es obligatorio. **Conviene** es lo recomendado.

## 1. La lista

[`data/bip39-es.txt`](../data/bip39-es.txt): las 2048 palabras de la lista española de BIP-39, en orden, una por línea, en NFC, con un salto de línea al final. Su SHA-256 es `0c639b0d58b6e56c18dcf418017ff341418a129e45fbf303361e8569edb02efe`.

- La palabra número *i* (desde 0) es el valor *i*, de 11 bits.
- **Sin acentos**, cada palabra se distingue de las demás por sus primeras cuatro letras. Eso deja escribirlas sin acentos y, si se quiere, sólo con cuatro letras.

## 2. Una llave en palabras

Como el mnemónico de BIP-39, sin su derivación de semilla: los bytes **son** la llave.

1. Los bytes (16, 20, 24, 28 o 32) seguidos de los primeros `largo × 8 / 32` bits de su SHA-256: la suma de comprobación.
2. Se cortan en grupos de 11 bits, del más significativo al menos; cada grupo es una palabra.

32 bytes dan **24 palabras**, con 8 bits de comprobación: una palabra mal escrita casi siempre se nota (falla 255 de cada 256 veces).

**Leer** lo que escribió una persona:

- **Debe** separar por espacios, tabuladores, saltos de línea o comas; pasar a minúsculas; quitar los acentos y la diéresis (`á é í ó ú ü` → `a e i o u u`, `ñ` → `n`), también si vienen como marcas combinadas.
- **Debe** aceptar una palabra si es igual a una de la lista sin acentos, o si tiene al menos cuatro letras y es el comienzo de una sola palabra de la lista sin acentos.
- **Debe** decir el primer problema, en este orden:

| Problema | Cuándo |
| --- | --- |
| `wrong_count` | No son 12, 15, 18, 21 ni 24 palabras |
| `unknown_word` | Una palabra no es de la lista; dice cuál, contando desde 1 |
| `bad_checksum` | Las palabras son de la lista, pero la comprobación no coincide |

## 3. La huella en seis palabras

Para comparar una llave pública en dos pantallas. La huella son los primeros **66 bits** del SHA-256 de los bytes que la identifican (quien la usa dice cuáles; por ejemplo, la llave pública P-256 sin comprimir), en seis grupos de 11 bits: seis palabras, sin comprobación.

- **Debe** la pantalla mostrarlas con acentos, en orden y numeradas, y decir que **no** son una llave: sólo sirven para comparar.
- 66 bits bastan para comparar a ojo: fabricar otra llave con las mismas seis palabras cuesta del orden de 2^66 intentos.

## 4. Ejemplos

[`data/words-examples-v1.json`](../data/words-examples-v1.json), escrito por [`scripts/words-examples.py`](../scripts/words-examples.py), la referencia, que comprueba la lista (2048, en orden, su SHA-256, las cuatro letras) antes de escribirlo. Trae llaves con sus palabras (los cinco largos), textos escritos por una persona que deben leerse igual (sin acentos, con mayúsculas, sólo cuatro letras, separados por comas) y que no (con su problema), y huellas de seis palabras.

El crate [`nu9ve-words`](../rust/nu9ve-words) y `Nu9veWords` en Swift (macOS e iOS, con la lista dentro, escrita por el mismo script) los pasan todos.
