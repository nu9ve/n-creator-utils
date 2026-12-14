# nu9ve-items

Los [elementos](../../contracts/nu9ve-items-v1.md) de la suite: notas, enlaces, sonidos e ideas en un solo formato, con un escritor por app y lectores que juntan todas las carpetas. Tiene las mismas reglas que `Nu9veItems` en Swift y que la referencia, `scripts/items-examples.py`.

- `problem(bytes)` dice por qué una línea no es una versión válida, con los códigos de §2.5 (`too_large`, `missing_body`, `bad_time_order`, `deleted_with_content`…), o `None`; `value_problem` hace lo mismo con un valor ya leído y `parse` da el valor de una línea válida.
- `next_problem(última, último_seq, nueva)` es la regla del escritor (§3): `bad_rev`, `kind_changed`, `created_at_changed`, `bad_seq` o `deleted_item`.
- `read_folder(app, índice, meses)` junta una carpeta (§4) desde su índice y su registro, y cuenta las líneas inválidas y los conflictos. `read_app(raíz, app)` y `read_root(raíz)` la leen del disco, sin seguir enlaces y con tope por archivo.
- `resolve(versiones)` da la vista de cada elemento visible con sus anotaciones aplicadas (§5): título, etiquetas, `done`, `pinned`, `project` y quién lo anotó.
- `Writer::open(raíz, app)` crea las carpetas (`0700`); `create`, `update` y `delete` toman el candado, releen la carpeta, completan `rev`, `seq` y las fechas, validan, agregan la línea al mes y reescriben el índice. `delete` purga las versiones anteriores del registro.
- `directory_for` y `directory` resuelven la raíz de la §1, con `NU9VE_ITEMS_DIR` y la raíz de QA, en macOS y en Windows.

## Fijar y verificar

```text
rust/nu9ve-items
rust/nu9ve-fs
rust/nu9ve-json
```

Desde `rust/`: `cargo test --locked -p nu9ve-items`, que pasa `data/items-examples-v1.json` caso por caso y prueba el escritor en una carpeta temporal, y `cargo clippy --locked -p nu9ve-items --all-targets -- -D warnings`.
