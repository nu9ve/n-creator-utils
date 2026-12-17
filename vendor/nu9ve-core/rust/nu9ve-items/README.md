# nu9ve-items

Los [elementos](../../contracts/nu9ve-items-v1.md) de la suite: notas, enlaces, sonidos e ideas en un solo formato, con un escritor por app y lectores que juntan todas las carpetas. Tiene las mismas reglas que `Nu9veItems` en Swift y que la referencia, `scripts/items-examples.py`.

- `problem(bytes)` dice por qué una línea no es una versión válida, con los códigos de §2.5 (`too_large`, `missing_body`, `bad_time_order`, `deleted_with_content`…), o `None`; `value_problem` hace lo mismo con un valor ya leído y `parse` da el valor de una línea válida.
- `next_problem(última, último_seq, nueva)` es la regla del escritor (§3): `bad_rev`, `kind_changed`, `created_at_changed`, `bad_seq` o `deleted_item`.
- `read_folder(app, índice, meses)` junta una carpeta (§4) desde su índice y su registro, y cuenta las líneas inválidas y los conflictos. `read_app(raíz, app)` y `read_root(raíz)` la leen del disco, sin seguir enlaces y con tope por archivo.
- `resolve(versiones)` da la vista de cada elemento visible con sus anotaciones aplicadas (§5): título, etiquetas, `done`, `pinned`, `project` y quién lo anotó.
- `Writer::open(raíz, app)` crea las carpetas (`0700`); `create`, `update` y `delete` toman el candado, releen la carpeta, completan `rev`, `seq` y las fechas, validan, agregan la línea al mes y reescriben el índice. `delete` purga las versiones anteriores del registro.
- `directory_for` y `directory` resuelven la raíz de la §1, con `NU9VE_ITEMS_DIR` y la raíz de QA, en macOS y en Windows.

**1.1, réplicas de otra máquina:**

- `read_root` junta cada carpeta de app con sus réplicas de `_remote/<space_id>/<device_id>/<app>/` por `(app, id)` (§5.1): devuelve lo mismo que en 1.0, una carpeta por app, así que quien ya lo usa trae las réplicas sin cambiar. `read_sources` da cada carpeta aparte, con el `replica.json` de cada réplica (el `writer` sirve para mostrar el origen); `join` es la regla pura.
- `ReplicaWriter::open(raíz, space_id, device_id, app)` es el escritor de una réplica (§3.2), para el proceso que trae la fuente, nunca una app: `apply(líneas, writer, cursor)` aplica en orden con el `seq` de la réplica, salta duplicados y lo inválido, purga al borrar y reescribe `replica.json` al final; `rebuild` la escribe entera al lado y la cambia con rename; `forget` la borra. `replica_apply` es la regla pura y `forget_space` borra las réplicas de un espacio.
- `nu9ve-items-feed/1` (§10): `head_problem(bytes)` valida una cabeza en claro con sus códigos; `plan(cabeza, seq_applied)` dice `up_to_date`, `apply`, `rebuild` o `conflict` y qué objetos bajar; `take` da las versiones a aplicar o un hueco; del lado del escritor, `spill` mantiene la cola en 16 KiB, `base_parts` corta una base en partes de 1000 KiB y `ndjson` escribe un lote o una parte. Sin transporte ni cifrado: eso lo pone quien lo usa.

## Fijar y verificar

```text
rust/nu9ve-items
rust/nu9ve-fs
rust/nu9ve-json
```

Desde `rust/`: `cargo test --locked -p nu9ve-items`, que pasa `data/items-examples-v1.json` caso por caso y prueba el escritor y una réplica (aplicar, purgar, juntar, reconstruir y olvidar) en una carpeta temporal, y `cargo clippy --locked -p nu9ve-items --all-targets -- -D warnings`.
