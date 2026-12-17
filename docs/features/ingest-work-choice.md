# Archivo y trabajo por unidad en Ingreso

Archivo (MEDIA) y trabajo (EDICION) son destinos distintos ([CONTEXT](../CONTEXT.md)). Este documento explica cómo
se decide hoy, por unidad, qué va sólo al archivo y qué va también a la copia de trabajo. También documenta la
marca «+ Edición» del selector, que pidió el usuario el 17 dic: con un toque, un clip de una fuente propuesta
como sólo respaldo (Handycam, Insta360) va también a edición.

## Quién decide: cuatro capas

| Capa | Dónde | Qué decide |
|---|---|---|
| Lote | Swift `Model.copyChoice` (`none` / `all` / `some`) e `IngestPolicy.parameters` | Si el plan lleva disco de trabajo (`work`), si es archivo-solo confirmado (`archive_only` + `confirm_archive_only`) y si el trabajo queda `pending` o `skipped`. |
| Unidad | `assignments[path].work` en `plan_document` → `unit.work_selected` (planner) | Si esa unidad recibe copia de trabajo. Sin asignación, la unidad la recibe, salvo las familias propuestas como sólo respaldo (abajo). |
| Tipo de archivo | Receta: `categories.<cámara>.work_kinds` (p. ej. dron: `video`, `image`) y misiones `work_kinds`; `work_raw` por unidad (U1.6) | Dentro de una unidad, qué tipos llegan a trabajo. El DNG del dron se queda en archivo salvo `work_raw`. |
| Carpeta | `profile_routes` (de `creative-profiles.<perfil>.raw_dir`, congelado en el plan) o `<perfil>_raw` | La ruta de trabajo: `<ruta del perfil>/<proyecto>/<nombre>`. Misiones: `work_folder` de la receta. |

El layout (`layout.rs build_layout`) escribe por archivo `{"archive": …, "work": …}`. Transfer copia a trabajo
sólo si `work` no es nulo y la unidad tiene `work_selected` distinto de `false`
(`destination_path(…, selected_only = true)`). Una ingesta archivo-solo con trabajo `pending` guarda el mismo
layout, y la copia de trabajo se entrega después desde el archivo verificado (`delivery.rs`).

### Familias propuestas como sólo respaldo

No sale de la receta. Las tarjetas de la receta (`cards[].recommendation`: `archive_and_work`,
`audio_needs_work_disk`, `sony_format_in_camera`, `dji_choose_category`…) no tienen un valor «sólo respaldo». La
regla está en código, en ambos lados:

- **Insta360.** El planner pone `work_selected: false` a cada unidad `insta360`, y Swift abre la fuente con
  `copyChoice = "none"`. Una unidad va a trabajo si la asignación trae `work: true`. Antes, eso se hacía sólo con
  «Elegir archivos» y el círculo de cada miniatura.
- **Handycam** (HDD por USB con MPG, o «Histórico Handycam» con MP4). Antes de este cambio, el motor la
  bloqueaba en cuatro sitios: `build` exigía `archive_only` y `work` nulo, `validate_plan` exigía `work_id` nulo,
  el layout escribía `work: null` en cada clip y Swift (`isHandycamArchiveOnly`) forzaba `noWork` y ocultaba los
  controles de copia.

## Lo que cambió (17 dic)

**Motor (`nuun-media`)**

- `planner.rs`: la Handycam (USB o histórico) ya no exige archivo-solo. Sigue sin limpiar nunca el origen. Sus
  unidades nacen con `work_selected: false`, como las de Insta360. Un plan con disco de trabajo y ninguna unidad
  marcada se rechaza con `confirmation_required`: hay que marcar una unidad o confirmar archivo-solo.
- `layout.rs`: un clip Handycam con `work_selected: true` recibe `work` = `<ruta del perfil>/<proyecto>/<mismo
  nombre que en archivo>`. Uno sin marcar sigue con `work: null`, así que los planes archivo-solo no cambian su
  digest.
- `handycam.rs` (`review_history`): al renombrar una variante (`-2`, `-3`), el nombre de trabajo sigue al de
  archivo.
- `transfer.rs`: el MPG se convierte una sola vez, en el disco de archivo, y el mismo MP4 se copia y verifica en
  archivo y en trabajo. El recibo de cada copia lleva la `derivation` del MPG.
- Pruebas en `tempdir`: `a_marked_handycam_clip_also_goes_to_the_editing_copy`,
  `a_marked_handycam_history_clip_also_goes_to_the_editing_copy` y
  `a_marked_handycam_clip_is_converted_once_and_copied_to_archive_and_work` (con FFmpeg).

**App (`native/Nuun`)**

- Miniatura (`ImportViews.swift UnitPreview`): en una fuente con copia por lote distinta de «Todo el lote», el
  puntero sobre la miniatura muestra la insignia **«+ Edición»** (tijeras, arriba a la izquierda). No es una
  estrella, para no leerse como favorito. Un toque marca la unidad. Con nada elegido, el lote pasa a «Elegir
  archivos». Marcada, la insignia queda fija con el color de acento («✓ Edición»). En una fuente propuesta como
  sólo respaldo, quitar la última marca vuelve a «Ninguno». Con «Elegir archivos», las insignias están siempre a
  la vista (reemplazan el círculo).
- `Model.swift`: `toggleEditingCopy(_:)`, `proposesBackupOnly` y `marksEditingPerUnit`. `noWork` ya no fuerza
  archivo-solo a la Handycam si hay marcas. El MPG que se convierte cuenta como editable.
- `IngestFlow.swift`: Contenido y Destinos dejan de decir «sin copia para editar» a la Handycam. Muestran cuántos
  clips van también a edición y, si hay alguno, el disco de trabajo y la opción de dejarlo pendiente.

Los demás flujos no cambian. «Todo el lote» y «Ninguno» se comportan igual, el selector no aparece en entregas
ni en una carpeta que ya está en el disco de edición, y las unidades de soporte, «otros» y descartadas no se marcan.

## Decisiones abiertas (para el usuario)

1. **Carpeta de trabajo de un clip Handycam.** Hoy va a donde va cualquier familia, `<ruta del perfil>/<proyecto>/`,
   con el nombre de archivo (`…_SONYDCRSR42_…-M2U00001[].MP4`). Alternativa: una subcarpeta propia (`handycam/`)
   dentro del proyecto, o una ruta de la receta. Esto último pide un campo nuevo en `categories` (la Handycam no
   es una categoría de la receta hoy).
2. **Que la receta declare «sólo respaldo».** La propuesta sigue en código (Insta360 y Handycam). Para que el
   editor de Flujos la muestre y edite, haría falta un campo como `categories.<cámara>.work_default: false` (o
   en `cards[]`), leído por el planner y por Swift en lugar de los dos `if`. No se agregó: cambia el digest de la
   receta y conviene decidir antes dónde vive.
3. **El bloque «Disco de edición» en Flujos** (flujo `camera`, `work`: «Copia para editar, opcional») no dice aún
   que Handycam e Insta360 van sólo a respaldo salvo lo marcado. Se puede agregar al `detail` o, mejor, derivarlo
   del campo del punto 2.
4. **Histórico ya respaldado.** Si un MP4 del histórico ya está en el archivo (mismo SHA-256), el plan lo omite
   entero, también su marca de edición. Llevarlo a trabajo hoy pide «Copias pendientes» desde el archivo. Falta
   decidir si la marca debe crear esa entrega sola.

## No verificado

- La app no se compiló ni se probó a mano en esta rama: sólo pasó `swift build` del paquete, dentro de
  `scripts/check_localization.py`. Falta ver la insignia (hover, toque, color en cada skin) y el plan completo con
  una Handycam real, según los [gates de release](../release.md).
- Espacio: no se revisó cómo la revisión de «Poner al día» suma la copia de trabajo de un MPG convertido (la reserva
  temporal de conversión, `transfer_budget`, se calcula en el archivo).
