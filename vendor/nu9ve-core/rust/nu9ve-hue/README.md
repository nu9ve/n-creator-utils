# nu9ve-hue

Philips Hue para las luces de la suite ([`nu9ve-lights-v1`](../../contracts/nu9ve-lights-v1.md) §9): un
protocolo de `nu9ve-lights`. Lo usa el agente `nu9ve`; ninguna app le habla a un puente por su cuenta.

- `mdns::discover` pregunta por `_hue._tcp.local` (con el bit de respuesta unicast) y lee `bridgeid` y
  `modelid` del TXT. Sin crate de mDNS: el mensaje es pequeño y está probado con compresión de nombres.
  `mdns::discover_on(interfaces, …)` hace la pregunta desde cada interfaz IPv4 (`socket2`,
  `IP_MULTICAST_IF`): el agente la usa para que una máquina en dos redes vea el puente de cualquiera.
- `pair(dirección, id)` lee `/api/0/config`, comprueba que es el puente encontrado y hace `POST /api`;
  sin el botón pulsado da `link_button`. Devuelve la clave de app, la de Entertainment y la **huella
  SHA-256 del certificado** que presentó el puente.
- `HueBridge` (un `Protocol`): lee CLIP v2 (`bridge`, `device`, `light`, `room`, `zone`, `scene`,
  `zigbee_connectivity`), escribe luces y grupos (`grouped_light`), recuerda escenas y sigue
  `/eventstream/clip/v2` en su propio hilo, que se reconecta con espera creciente y pide releer todo después
  de un corte.
- **TLS:** `rustls` con `ring` y un verificador que sólo acepta el certificado fijado (`pin_mismatch` si es
  otro) y siempre verifica la firma del apretón con su clave. Al emparejar no hay huella todavía: se acepta el
  que presenta el puente y se fija; la prueba de que es el de la persona es el botón físico. Sin DTLS
  (Entertainment es L3).

## Pruebas

`cargo test -p nu9ve-hue`: un puente falso en `127.0.0.1` con TLS y los certificados de prueba de
`tests/fixtures/` (hechos para las pruebas, no son secretos): descubrimiento por un respondedor UDP,
emparejado con y sin botón, otro certificado rechazado, lectura, escritura, escenas, eventos partidos entre
trozos de `chunked` y una clave olvidada por el puente.

## A mano, contra el puente real

En la misma red que el puente. La primera vez, macOS pide el permiso «Red local» para la terminal.

```bash
cargo run -p nu9ve-hue --example probe -- discover
```

Da `<bridge id> <nombre> <modelo> <ip>:443`. Pulsa el botón del puente y, en menos de 30 s:

```bash
cargo run -p nu9ve-hue --example probe -- pair <ip> <bridge id> ~/hue-probe.json
```

`~/hue-probe.json` (`0600`) guarda la clave y la huella; bórralo al terminar (el agente las guarda en el
Llavero). Después:

```bash
cargo run -p nu9ve-hue --example probe -- read <ip> ~/hue-probe.json
```

Lista puente, luces (con modelo y firmware), habitaciones y escenas. Con `watch`, cambia una luz desde la app
de Hue y debe aparecer su `Update::State` en menos de un segundo. Con
`set <ip> ~/hue-probe.json hue:<id de luz> on 40` la luz prende al 40 %.

Qué anotar en el informe: modelo y firmware del puente, cuántas luces y de qué modelos, si `watch` vio los
cambios, y la huella (`pin`) para compararla con la del agente cuando empareje.
