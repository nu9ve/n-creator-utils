# nu9ve-models

Llamadas a modelos de lenguaje para la suite, sin saldo ni cobro. Contrato: [nu9ve-usage-v1](../../contracts/nu9ve-usage-v1.md); ejemplos en [data/usage-examples-v1.json](../../data/usage-examples-v1.json).

Fija `rust/nu9ve-models` con `rust/nu9ve-json` (y `data` si corres sus pruebas). Depende de `serde_json`, `rustls` (con `ring`) y `rustls-native-certs`.

## Dinero

```rust
use nu9ve_models::{Decimal, Round};
let cost = Decimal::parse("0.041230000000")?;          // USD, 12 decimales
let rate = Decimal::parse("17.12345678")?;             // tipo de cambio, 8
let mxn = cost.mul(&rate, 6, Round::HalfAway)?;        // 0.706000
let charge = mxn.div(&Decimal::parse("0.70")?, 6, Round::Ceiling)?; // 1.008572
```

Un `i128` escalado: cada operación es exacta (productos y cocientes por 256 bits) y redondea una vez. `Display` escribe exactamente la escala del valor; dos valores iguales con distinta escala son `==`.

## El asiento y la carpeta

- `usage::problem(línea)` da el primer problema de §2, con los mismos códigos que la referencia de Python.
- `usage::Ledger::new(raíz).append(carpeta, &asiento)` lo agrega a `<raíz>/<carpeta>/<AAAA-MM>.jsonl`: comprueba el asiento, toma el candado del archivo, cierra una última línea cortada, escribe, `fsync`, y crea con `0600` (la carpeta, `0700`). `usage::default_root()` es la carpeta `usage` de la suite (o `NU9VE_USAGE_DIR`). Una app sin agente escribe en `<device_id>-<app>`.
- `read_month`, `months` y `folders` leen; `current` quita lo corregido y `totals` suma (§5).

## OpenRouter

```rust
let client = openrouter::Client::new(clave).title("nu9ve");
let reply = client.chat(&Call { model: "openai/gpt-5.6-terra", messages: &msgs, tools: None,
    response_schema: None, max_output_tokens: 2048, reasoning_effort: Some("low") }, plazo)?;
// reply.text, reply.tool_calls, reply.tokens, reply.cost (USD a 12 decimales o None), reply.provider_call_id
```

- Manda siempre `provider.data_collection: "deny"`, `usage.include` y `stream: false`; con herramientas o `response_schema`, `require_parameters`.
- `input` incluye la caché y `output` el razonamiento, como el contrato. Con `is_byok` de OpenRouter, el costo es la tarifa más `cost_details.upstream_inference_cost`.
- Errores (`ProviderError::code()`): `provider_auth`, `provider_balance`, `provider_refused`, `provider_rate_limit` (con `retry_after`), `provider_timeout`, `provider_request`, `provider_unavailable`, `invalid_provider_response`. `sent` dice si la petición pudo llegar (y cobrarse). Nunca reintenta.
- `model_allowed` aplica la regla de slugs: nada de `openrouter/…`, `~`, `latest`, `:free`, `:nitro`, `:floor` ni `:online`. `Client::models` da el catálogo ya filtrado, con precios por token.

## Pruebas

Sin red ni claves. `tests/usage_examples.rs` corre los ejemplos del contrato (asientos, dinero, rutas, sumas) y el escritor. `tests/openrouter.rs` sirve desde 127.0.0.1 las respuestas de `tests/data/` (con la forma de las respuestas documentadas de OpenRouter, escritas a mano: no son capturas de una cuenta real), en partes y enteras: llamada con caché y razonamiento, herramientas y JSON Schema con lo que se mandó, BYOK, cada error, un plazo vencido y un puerto cerrado, y el catálogo.
