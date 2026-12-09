# nu9ve-kasa

TP-Link Kasa para las luces de la suite ([`nu9ve-lights-v1`](../../contracts/nu9ve-lights-v1.md) §10): un
protocolo de `nu9ve-lights`, que usa el agente `nu9ve`.

- `discover_from` pregunta por UDP al 9999 (`get_sysinfo` con el XOR de clave 171, el protocolo antiguo) y al
  20002 y 20004 (el protocolo nuevo, TDP, que dice `device_model` y `encrypt_type`: la cabecera fija de 16
  bytes y `probe_query`, la sonda de versión 2 con una llave RSA pública y su CRC-32), con un
  socket por interfaz (`Asking::interface`: su *broadcast* y `255.255.255.255`). El agente le da las
  interfaces de la máquina. Junta lo que un mismo aparato dice en los dos puertos por su MAC. En 20002 sólo
  cuentan los tipos `IOT.*` y `SMART.*` (un nodo Deco no es un aparato).
- Cada `Found` dice `model`, `firmware`, `kind`, `encryption` y `needs_klap()`; `legacy()` si habla el
  protocolo antiguo, que es el que v1 lee.
- `KasaDevices` (un `Protocol`) lee por TCP 9999 (largo de 4 bytes y el mismo XOR) enchufes, focos (brillo,
  color en xy desde tono y saturación, temperatura en mirek) y regletas (cada salida es un aparato). Sin
  eventos: lee cada 30 s. Escribe (`command`) con `set_relay_state` (en una regleta, con
  `context.child_ids`) y `transition_light_state` en los focos, y `confirm` vuelve a leer el aparato. Un
  aparato con KLAP aparece con su modelo, sin estado, `reachable: false` y `read_only` (`needs_klap`).
- Sin crate de cifrado: el XOR no es criptografía y KLAP no se habla en v1. La llave de la sonda es una
  constante (`PROBE_KEY`): el descubrimiento sólo lee los campos en claro, y la privada no se guardó.
  Vectores del CRC, de las dos preguntas y de una respuesta en
  [`data/lights/kasa-discovery-v1.json`](../../data/lights/kasa-discovery-v1.json).

## KL125 que no aparecen (diagnóstico, 2026-12-08)

Con el protocolo falso y la documentación de `python-kasa` (`SUPPORTED.md`, `discover.py`), sin tocar los
aparatos:

- **No es KLAP por sí solo.** Un aparato KLAP que contesta el descubrimiento sale en el inventario, sin
  estado y de sólo lectura (`needs_klap`), como el KP125M; no desaparece. `SUPPORTED.md` lista el KL125 en
  hardware 1.20, 2.0 y 4.0 (EE. UU.) **sin** la marca «requiere autenticación».
- **Lo probable es el descubrimiento.** `python-kasa` dejó de mandar la cabecera fija al 20002: hoy manda la
  sonda TDP de versión 2 con una llave RSA pública, al 20002 y al 20004. La cabecera fija es esa misma sonda
  sin carga (su CRC cuadra), y el firmware que exige la llave no la contesta. Un KL125 así, que tampoco
  contesta el XOR del 9999, no aparecía en absoluto. Desde el agente 0.6.5 se mandan las dos preguntas a los
  dos puertos (`a_device_that_answers_only_the_probe_is_found`).
- **Lo que falta, a mano:** correr `probe` (abajo) en la red de los KL125. Si salen con `encryption=KLAP`,
  aparecerán de sólo lectura y escribirlos pide KLAP (§10, «después»); si salen sin cifrado, se leen y
  escriben como hoy. Si no salen ni así, la causa está fuera del descubrimiento (otra red, la interfaz o el
  aparato sin conexión).

## Pruebas

`cargo test -p nu9ve-kasa`: aparatos falsos en `127.0.0.1` (un enchufe y un foco antiguos por UDP y TCP,
una regleta, y un enchufe nuevo que sólo contesta en 20002 y pide KLAP; en `tests/write.rs`, una KP303 y un
KL125 que aceptan escrituras, un nodo Deco y dos «redes»). Nunca los aparatos de la persona.

## A mano

En la misma red que los Kasa (la primera vez, macOS pide «Red local» para la terminal):

```bash
cargo run -p nu9ve-kasa --example probe 192.168.68.57/192.168.68.255 192.168.1.20/192.168.1.255
```

(una dirección local y su *broadcast* por interfaz; sin argumentos, sólo el *broadcast* limitado). Sólo lee.

Da una línea por aparato con su modelo, firmware y si pide KLAP, y después lo que lee de los antiguos. Esa
lista es el cierre de L0c: decide si hace falta KLAP.
