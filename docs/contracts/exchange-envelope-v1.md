# Sobre común de intercambio v1 · propuesta 2026-12-03

Estado: **propuesta, sin implementar.** Es el paso 4 de P1 ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#p1--escalabilidad-del-motor-en-curso)). Ningún documento cambia todavía. Se aplica sólo cuando cada consumidor confirme que acepta los campos nuevos. La decisión de la forma la toma la sesión del core, porque Atlas, Clipper, Stalker y Kyū leen estos documentos.

No es la carpeta de intercambio entre máquinas del core ([`nu9ve-exchange-v1`](../../vendor/nu9ve-core/contracts/nu9ve-exchange-v1.md)), que lleva registros firmados por dispositivo. Tampoco es el sobre del protocolo RPC (`{id, ok, data | error}`), que ya es común. Aquí se trata de los documentos que una app deja para otra: quién los produjo, con qué forma, qué contenido exacto llevan y cómo responde quien los consume.

## Lo que hay hoy

| Documento | Productor → consumidor | Forma | Productor | Digest | Respuesta (ACK) |
| --- | --- | --- | --- | --- | --- |
| Handoff de fuentes | nüün → Clipper | `schema: creator-media-handoff/1`, `handoff_id`, `created_at`, `project_id`, `assets[]` | Implícito | No | No |
| `units.ndjson` | nüün → Atlas | Una línea por unidad, cada una con `schema` (`UNIT_SCHEMA`), `asset_id`, `job_id`, `updated_at`; sin cabecera | Implícito | Sólo `sha256` por archivo | No |
| `cleanup-plan` | Clipper → nüün | `schema: clipper-regenerable-files/1`, `project_root`, `digest`, `entries[]` | Implícito (por quién se invoca) | Sí, del productor | Lo valida `editorial::validate_document` |
| Exportación de transcripciones | Clipper → nüün | `schema: clipper-transcript-export/1`, `project_root`, `digest`, `entries[]` | Implícito | Sí | `nu9ve-data-receipt/1` de nüün |
| Reenlace | Clipper → nüün | `schema: clipper-relink-ack/1`, `status`, `asset_id`, `operation_id`, `revision` | Implícito | No | Es la propia respuesta |

Cada par resolvió por su cuenta los mismos cuatro problemas: nombrar la forma (todos tienen `schema`), decir quién produjo el documento (nadie lo dice), fijar el contenido (dos de cinco tienen digest, y cada uno lo calcula a su manera) y responder (dos formas distintas de recibo).

## Propuesta

Campos de cabecera, **aditivos**: un documento v1 sigue siendo válido y lleva sus campos de siempre.

```json
{"schema": "creator-media-handoff/1",
 "envelope": "nu9ve-envelope/1",
 "id": "8d0c…",
 "producer": {"app": "nuun", "version": "0.2.0", "build": "e271611f0450"},
 "created_at": "2026-12-03T23:11:58Z",
 "digest": "sha256 del JSON canónico del documento sin `digest`",
 "…": "los campos propios del documento, sin cambios"}
```

- **`envelope`** marca que la cabecera existe. Quien no la conoce la ignora, como cualquier campo desconocido.
- **`id`** es estable por documento. Los que ya tienen uno (`handoff_id`, `operation_id`) lo repiten aquí y conservan el suyo.
- **`producer`** dice qué app y qué build lo escribió. Nunca lleva rutas personales ni el nombre de la máquina.
- **`digest`** se calcula con el canónico de [`nu9ve-json`](../../vendor/nu9ve-core/rust/nu9ve-json/src/lib.rs) (claves ordenadas, sin espacios, UTF-8), el mismo que ya fija los planes. Los documentos que ya traen `digest` lo conservan si coincide con esa regla. Si no coincide, se anota la diferencia y se decide si se cambia.
- **NDJSON** (`units.ndjson`): una primera línea de cabecera `{"envelope": "nu9ve-envelope/1", "schema": …, "producer": …, "created_at": …, "count": n, "digest": "sha256 de las líneas siguientes"}`. Hace falta que Atlas acepte la línea o la salte.

Respuesta común, también aditiva:

```json
{"schema": "nu9ve-ack/1",
 "of": {"schema": "creator-media-handoff/1", "id": "8d0c…", "digest": "…"},
 "consumer": {"app": "clipper", "version": "…"},
 "state": "accepted | applied | rejected",
 "reason": "texto para la persona, sólo si se rechaza",
 "at": "2026-12-03T23:12:04Z"}
```

`clipper-relink-ack/1` y `nu9ve-data-receipt/1` siguen como están. El ACK común se suma cuando el consumidor lo produzca, y nüün aceptaría las dos formas durante la transición.

## Orden propuesto

1. **Core:** decidir los nombres (`envelope`, `nu9ve-ack/1`) y si el canónico de `nu9ve-json` es la regla del digest para toda la suite. Llevar la forma a un contrato del core con ejemplos en `data/`.
2. **nüün, como productor:** añadir la cabecera al handoff y a `units.ndjson` detrás de una prueba que compare con el ejemplo del core. Al principio, la línea de cabecera de `units.ndjson` sólo se escribe si Atlas declara que la lee.
3. **Consumidores:** Clipper, Atlas y Kyū confirman que ignoran los campos nuevos (o los usan) y producen `nu9ve-ack/1`.
4. **nüün, como consumidor:** verificar `digest` y `producer` en `cleanup-plan` y en la exportación de transcripciones cuando vengan, sin rechazar los v1 que no los traen.

## Preguntas para la sesión del core

- ¿El digest canónico de `nu9ve-json` vale para todos los productores, incluido Swift (Stalker y Kyū)?
- ¿`producer.build` se publica o basta con `version`?
- ¿Una cabecera en `units.ndjson` rompe a Atlas hoy? Si es así, ¿mejor un archivo hermano `units.ndjson.envelope.json`?
