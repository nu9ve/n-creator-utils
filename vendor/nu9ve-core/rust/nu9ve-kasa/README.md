# nu9ve-kasa

TP-Link Kasa para las luces de la suite ([`nu9ve-lights-v1`](../../contracts/nu9ve-lights-v1.md) §10): un
protocolo de `nu9ve-lights`, que usa el agente `nu9ve`.

- `discover` pregunta por UDP a `255.255.255.255:9999` (`get_sysinfo` con el XOR de clave 171, el protocolo
  antiguo) y a `:20002` (la consulta de 16 bytes del protocolo nuevo, que dice `device_model` y
  `encrypt_type`). Junta lo que un mismo aparato dice en los dos puertos por su MAC.
- Cada `Found` dice `model`, `firmware`, `kind`, `encryption` y `needs_klap()`; `legacy()` si habla el
  protocolo antiguo, que es el que v1 lee.
- `KasaDevices` (un `Protocol`) lee por TCP 9999 (largo de 4 bytes y el mismo XOR) enchufes, focos (brillo,
  color en xy desde tono y saturación, temperatura en mirek) y regletas (cada salida es un aparato). Sin
  eventos: lee cada 30 s. Escribir es L2 (`unsupported`). Un aparato con KLAP aparece con su modelo, sin
  estado y `reachable: false`.
- Sin crate de cifrado: el XOR no es criptografía y KLAP no se habla en v1. La consulta de 20002 es la que
  usa `python-kasa`; se confirma con los aparatos de la persona.

## Pruebas

`cargo test -p nu9ve-kasa`: aparatos falsos en `127.0.0.1` (un enchufe y un foco antiguos por UDP y TCP,
una regleta, y un enchufe nuevo que sólo contesta en 20002 y pide KLAP).

## A mano

En la misma red que los Kasa (la primera vez, macOS pide «Red local» para la terminal):

```bash
cargo run -p nu9ve-kasa --example probe
```

Da una línea por aparato con su modelo, firmware y si pide KLAP, y después lo que lee de los antiguos. Esa
lista es el cierre de L0c: decide si hace falta KLAP ([luces §7](../../docs/lights-next.md#7-kasa-y-la-cuenta-tp-link)).
