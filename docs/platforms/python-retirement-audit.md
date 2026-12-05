# Antes de borrar `media/*.py`: qué cubre Rust · 2026-11-29

**Borrado el mismo día** (F5 g, [paso (g)](media-cli-callers.md#paso-g-hecho-el-2026-11-29)). El error de `reclaim` que salió en el hueco 7 quedó corregido antes de borrar: `replaced_rows_give_their_space_back` ya no está ignorada. Lo de abajo es la revisión que lo autorizó.

Revisión de sólo lectura de F5 (g) ([PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#tras-la-semana-de-uso-pedido-del-usuario-2026-11-26), [quién llama a `media`](media-cli-callers.md)). Cada prueba de Python en `tests/` se comparó con las de Rust en `engine/`, buscando el mismo comportamiento y los mismos códigos de error. No se corrió nada. «Cubierto» quiere decir que hay una prueba de Rust que comprueba sustancialmente lo mismo; que el código exista no cuenta.

## Lo que cambia al borrar

- **El dorado queda congelado.** Unas 26 pruebas de Rust `*_match_python`, y `nuun-recipe/tests/golden.rs`, son `#[ignore]` y reproducen `tests/fixtures/engine-golden/`. Ese dorado lo escribe `scripts/engine_golden.py`, que importa `media/`, `tests/test_mission_match.py` y `tests/test_devices.py`. Sin `media/` ya no se puede regenerar, y lo que sólo cubre el dorado deja de poder crecer.
- **Siguen usando Python o `media/`:**
  - `scripts/engine_golden.py`, `engine_shadow.py`, `engine_bench.py` y `sandbox.py` (`compare`);
  - `nu9ve.py media` y su vuelta a Python;
  - el bundle: `build_media_app.py` copia `media/`, `manager/` y un runtime de Python, aunque la app ya no los ejecuta;
  - `tests/fixtures/native_plan_backend.py`, que usa `ProtocolTests.swift`;
  - `tests/fixtures/contracts/stalker-producer.py`, que lanzan las pruebas de `retitle.rs` con `python3` (no importa `media/`).
- **Archivos de Rust sin pruebas propias:** `delivery.rs`, `restore.rs`, `handoff.rs`, `coverage.rs`, `settings.rs`, `catalog.rs`, `sony.rs`, `clipper_release.rs`, `units_map.rs`, `storage/write.rs` y `mcp.rs`.

## Se quedan

- **No son de `media/`:** `test_media_install.py`, y `test_import.py`, `test_inventory.py` y `test_media_integration.py` (`manager/`, legacy-save).
- **`test_commands.py`:** ojo, `save --help`, `save` y `save /missing` corren `media/save.py`.
- **Comparan Rust con respuestas congeladas, sin `media/`:** `test_media_cli_rust.py` y `test_media_mcp_rust.py`, salvo sus casos de vuelta a Python.
- **Escritura cruzada Rust–Python de `profiles.json`:** la prueba de dos escritores de `test_suite_storage.py`; hay que cambiarle el catálogo por `nuun_fixture`.
- **Ya corren sobre el motor:** `test_engine_closure.py` y `test_nuun_fixture.py`.
- **Se van con Python:** `test_engine_boundary.py` y `test_engine_shadow.py`.

## Cubiertas en Rust

| Área | Pruebas |
| --- | --- |
| Ingreso | La copia y la limpieza del ingreso, cuyo núcleo está en `transfer.rs` con los mismos nombres. |
| Recuperación | La recuperación y la restauración. |
| Nombres | Los vectores de nombres. |
| Tarjetas y fotos | El sandbox, la receta y las familias de tarjeta, y los metadatos de foto y dron. |
| Expulsión | La expulsión: listado, identidad y mismo disco. |
| Misiones | La revisión y la incorporación de misiones. |
| Transcripciones | Las transcripciones. |
| Retitulado | La idempotencia y los locks del retitulado. |
| Liberación | La verificación completa del archivo, la caída después de borrar, los relinks y el ACK de Clipper. |
| DNG y colecciones vivas | El primer y segundo pase con versiones. |

## Portado el 2026-11-29: huecos 1 a 6

Sólo se añadieron pruebas de Rust; ningún cambio de comportamiento. En ningún caso Rust resultó menos seguro que Python. Las diferencias que siguen son seguras y se dicen en cada prueba. [STATUS](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-09_2026-11-29.md#pruebas-de-seguridad-en-rust-antes-de-borrar-python--2026-11-29).

| Hueco | Archivo | Pruebas nuevas |
| --- | --- | --- |
| 1. Ingreso | `transfer.rs` | `a_transient_bad_source_read_never_cleans_the_card`, con un punto de inyección `#[cfg(test)]` que corrompe una lectura de copia; `a_wrong_disk_with_the_same_name_or_low_space_blocks_before_copy`; `links_in_the_source_or_a_destination_are_never_followed` |
| 2. Liberación | `release.rs` (10) | disco desconectado, origen cambiado, material nuevo, mismo disco físico (también al aplicar), origen ausente sin `intent`, enlaces en el origen y en el archivo, caída antes del diario y después de podar, fallo del respaldo de metadatos |
| 3. Finales | `projects.rs`, `transfer.rs` (7) | `source_in_use` al planear y al aplicar, mismo disco físico, Clipper desconocido o desconectado, `destination_conflict`, `no_published_folder` y `archive_offline`, plan manipulado |
| 4. Cierre | `closeout.rs` (7) | dependencias desconocidas o disco desconectado, corrupción durante la liberación, copia no publicada que cambió, cambio de vínculos, regenerables sólo con respuesta completa, raws ya liberados, sellos de los respaldos |
| 5. Colecciones | `collection_release.rs` (7) | motivos sin copia, `source_changed`, `plan_changed` y archivo desconectado, reanudar desde `intent`, raíces solapadas y mismo disco, dependencia y Clipper desconectado |
| 6. DNG | `dng.rs` (3) | límites de `trash_unbacked`, `review_changed`, DNG de trabajo distinta |

**No se portó:**
- cancelar el recorrido de `finals_status`: es una lectura de una vez y se detiene terminando el proceso;
- `clipper.invoke` simulado con un ACK incompleto: el motor valida el ACK; ver `release.rs::clipper_lock_token_and_relink_ack…`.

**Lo que leen fuera del temporal:** las pruebas de finales con Clipper de prueba leen el `~/Downloads/clipper-projects` real, sólo lectura, como la prueba de limpieza de finales que ya existía.

## Huecos, por riesgo para los datos

Los puntos 1 a 6 quedaron portados (arriba) y los 7 a 11 también (abajo).

## Portado el 2026-11-29: huecos 7 a 11

Otras 61 pruebas de Rust, también sin cambios de comportamiento. Una dejó ver un error.

| Hueco | Archivo | Pruebas nuevas |
| --- | --- | --- |
| 7. Almacenamiento | `storage/write.rs` (10) | el índice no autoriza una liberación, ni manipulado; carpetas denegadas; enlaces y enlaces duros; índice dañado o de otra versión; `only_here` frente a `probable` sin hashear; impostores; mismo disco físico; recibos sin hashear |
| 8. Ingreso y misiones | `planner.rs` (11), `transfer.rs` (2), `recovery.rs` (1) | proyecto explícito; ya en trabajo; carpeta de quien consume; ya respaldado; `source_on_work_disk`; foto descartada con y sin limpieza y cambiada; levantamiento sin registrar; media disfrazada de soporte; sólo soporte sin proyecto; recibo de versión mayor desconocida; id de trabajo viejo |
| 9. Colecciones vivas | `living.rs` (5) | tocado pero idéntico; cambiado después de revisar; falta en el archivo; informe de Ableton; rechazos |
| 10. Retitulado | `retitle.rs` (12) | productor viejo; archivado y referencias de Clipper; dependencias o cola desconocidas; ACK que no coincide; plan cancelado; lock de un dueño muerto; versiones de Stalker; despacho después de renombrar; pendiente inválido; fallo que queda pendiente; `retitle_operations`; `clipper_profile` explícito |
| 11. Bajo riesgo | `settings.rs` (7), `volumes.rs` (3), `captures.rs` (3), `delivery.rs` (1), `agent_storage.rs` (5), `release.rs` (1) | perfiles, valores por omisión, `project_preview`, `confirm_device`, `integration_settings`; expulsión fallida o incierta; descartar una captura; medidas de progreso de la entrega y la liberación; almacenamiento de agentes |

**El error que salió**, en `storage/write.rs` `replaced_rows_give_their_space_back`, ignorada como BUG: después de reemplazar filas, el índice no devuelve su espacio. `reclaim` corre `PRAGMA incremental_vacuum` con `execute_batch`, que al parecer sólo libera una página, y Python lo corre hasta el final. Pierde espacio en disco, no datos.

**No portado:**
- la guarda de disco lleno del escaneo: lee el espacio real del disco y no tiene costura;
- nombres que no son UTF-8: APFS no los acepta, así que no se puede armar el fixture;
- el `diskutil` de la expulsión;
- la validación con JSON Schema del sobre de la CLI de retitulado;
- el paso a paso del progreso de la entrega: sólo se comprueba el registro cerrado.

**Fixture de Swift:** `tests/fixtures/native_plan_backend.py` ya usa el motor de prueba (`nuun_fixture`) y no `media/`. `ProtocolTests.swift` pasa con él.

**Diferencias seguras:**
- `same_physical_disk` también se rechaza al aplicar, y no sólo al planear;
- el cierre vuelve a hashear los respaldos en vez de fiarse de sus sellos;
- la etapa final común de una acción es `finishing`, donde Python decía `release_complete`.

1. **El último guardián del ingreso:** volver a leer el origen antes de borrarlo, para detectar una lectura mala pasajera. El código de `transfer.rs` existe, pero ninguna prueba lo comprueba. Tampoco hay prueba de los enlaces simbólicos en el plan y en `apply`, ni de que falte espacio antes de copiar.
2. **Rechazos al aplicar una liberación** (`test_media_release`):
   - disco de archivo desconectado;
   - origen cambiado o material nuevo después de la revisión;
   - archivo en el mismo disco físico;
   - origen ausente sin `intent`;
   - enlaces simbólicos;
   - caída antes del commit del diario o después de podar;
   - fallo del respaldo de metadatos antes de limpiar.
3. **Mover finales** (`test_media_projects`): `source_in_use`, el mismo disco físico, Clipper desconocido o desconectado, `destination_conflict` y una disposición manipulada.
4. **Cierre de proyecto** (`test_project_closeout`, 36 pruebas contra 8 en Rust):
   - dependencias desconocidas o discos desconectados;
   - corrupción durante la liberación;
   - una copia de trabajo no publicada que cambió;
   - un cambio de vínculos;
   - una respuesta incompleta de Clipper sobre lo regenerable;
   - raws ya liberados.
5. **Liberar colecciones:**
   - `source_changed`, `plan_changed` y disco de archivo desconectado;
   - el estado `intent` al reanudar;
   - raíces solapadas y el mismo disco;
   - dependencias de Clipper fuera de Ableton.
6. **DNG:** los límites de `trash_unbacked` (`../`, respaldado o JPG) y una diferencia de checksum del lado de trabajo. Es el camino que puede mandar a la Papelera algo sin respaldo.
7. **Almacenamiento:** que el índice no pueda autorizar una liberación; carpetas denegadas, enlaces, un índice dañado y nombres que no se decodifican.
8. **Ingreso de misiones:**
   - una foto descartada que cambió o sin limpieza;
   - no copiar dos veces a trabajo;
   - `source_on_work_disk`;
   - media disfrazada de soporte;
   - un recibo de versión mayor desconocida;
   - reusar el id de un trabajo viejo.
9. **Colecciones vivas:**
   - un archivo cambiado después de la revisión;
   - un archivo que falta en el archivo;
   - adoptado frente a versionado;
   - los rechazos.
10. **Retitulado:**
    - archivado;
    - referencias de Clipper;
    - dependencias desconocidas;
    - un ACK que no coincide;
    - un pendiente inválido;
    - un Stalker viejo o de versión mayor desconocida.
11. **Bajo riesgo:**
    - perfiles y `confirm_device`, porque `settings.rs` no tiene pruebas;
    - fallos de expulsión;
    - las medidas de progreso de la liberación y la entrega;
    - `agent_storage`;
    - descartar una captura;
    - el transporte de Swift con `native_plan_backend.py`;
    - los valores por omisión y `project_preview`.
