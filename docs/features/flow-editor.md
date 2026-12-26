# Editor de flujos

**F1 y F2 instaladas en la M1 desde el 26 dic 2026**; F3 y F4 siguen como propuesta. Falta probarlo en ventana con una tarjeta real. El usuario pidió entender todos los flujos y editarlos como grafos: nativo, fluido, «casi como un Figma de grafos», con un panel derecho al picar un nodo. Lo que nüün hace hoy queda como preset de cada caso. Esto sustituye la recomendación anterior de no usar un lienzo libre ([flujos de producto](product-flows.md#flujos)); las reglas de seguridad de ahí siguen.

## 1. Lo que hay hoy

Diez flujos en la [receta](../../engine/crates/nuun-recipe/template.json), dibujados en Flujos. Cada bloque es de uno de cinco tipos: fuente, filtro, copia, acción o salida.

| Flujo | Recorrido | Dónde se corre |
| --- | --- | --- |
| Video de cámara | Tarjeta → proyecto → respaldo + edición (opcional) → limpiar tarjeta → editar | Ingreso |
| Stalker | Sesión → proyecto → respaldo + edición (opcional) → reenlazar Clipper → liberar original | Inicio, Ingreso |
| Finales | Carpeta de finales → respaldo → publicar → liberar | Flujos, Proyectos |
| Música | Enlace → tanda en Descargas → SSD → Papelera + respaldo | Inicio (Tandas) |
| Conversaciones | Historiales → respaldo + copia de trabajo | Ajustes, «Poner al día» |
| Copias entre discos | Disco → sólo lo nuevo → otro disco | «Poner al día» |
| Fotos | Tarjeta → respaldo + edición → limpiar → Kyū | Ingreso |
| Audio | Zoom H6 → respaldo + disco de audio → limpiar | Ingreso |
| Dron | Tarjeta → dispositivo → ¿misión? → respaldo + JPG a edición → limpiar → Atlas | Ingreso |
| Carpetas vivas | Carpeta → sólo lo nuevo → respaldo | CLI; `mix` desde la app |

**El dibujo manda en los que empiezan en tarjeta o Stalker.** Ingreso y «Poner al día» planean por el flujo ([`flow_plan`](../../engine/crates/nuun-media/src/flow_plan.rs)); con un preset, el plan es el mismo de antes. Los demás se ven y se acomodan, pero todavía no se editan. Las sesiones traídas de otra Mac siguen con su propio plan.

### Lo que ya se puede hacer

- **Lienzo:** arrastrar nodos con guías, desplazarse con dos dedos o arrastrando el fondo, pellizcar o ⌘ + rueda, ⌘+ ⌘− ⌘0, «Ordenar los nodos». Teclado: flechas, Tab, ⇧ + flechas para mover, Suprimir para apagar un paso, Esc, ⌘Z, ⇧⌘Z, ⌘D y ⌘S.
- **Panel derecho:** opciones del nodo, cómo se comporta y su error. Sin nodo elegido, el flujo entero: proyecto, perfil y lugar que llegan escritos, versiones guardadas y eliminar. En ventanas angostas baja debajo del lienzo.
- **Variantes:** cambiar un preset empieza una propia con nombre; el preset no se toca. «Usar en Ingreso» la deja como la inicial para lo que se conecte; en Ingreso también se elige una sola vez, en «Flujo».
- **Opciones de hoy:** disco de respaldo y de edición; hacer o no la copia para editar, cómo empieza (todo, elegir, ninguna) y si espera al disco; ofrecer o no la limpieza y si llega marcada. Una variante puede quitar la limpieza, nunca encenderla ni confirmarla.
- **«Ahora»,** junto a «Flujo», conserva lo pendiente, los discos y las carpetas de finales.

## 2. La vista

```text
┌ Flujos ─────┬ Video de cámara ▾   ● Activo   ↶ ↷   Probar   Guardar ┬ Respaldo ────────┐
│ Video       │                                                       │ Disco  MEDIA502 ▾│
│  · Bodas    │  [Tarjeta]─○─[Proyecto]─○─┬─[Respaldo]─┬─○─[Limpiar]   │ Requerida    sí  │
│ Stalker     │                           └─[Edición]──┘              │ Verificar  siempre│
│ Finales     │                                                       │ Si falta el disco│
│ + Nuevo     │  [+]                                  − 100 % +  ⤢    │  Esperar ▾       │
└─────────────┴───────────────────────────────────────────────────────┴──────────────────┘
```

- **Lienzo:** arrastrar para mover, dos dedos para desplazarse, pellizcar para acercar, ajuste a guías y «Ordenar».
- **Conectar:** se jala del puerto de un nodo a otro. Sólo se iluminan los destinos válidos. Soltar en el vacío abre la lista de nodos que caben ahí.
- **Agregar:** «+» en el lienzo o sobre una línea, para insertar en medio.
- **Panel derecho:** qué hace el nodo, sus opciones, qué necesita y qué pasa si falta. Sin selección, muestra el flujo completo en una frase y cuándo se usa.
- **Errores en el nodo,** con palabras («Limpiar va después de una copia verificada») y un arreglo cuando es obvio.
- **Teclado:** ⌘Z, ⌘D, Suprimir, flechas y Tab entre nodos. Con VoiceOver, el flujo se lee como lista.
- **Presets:** no se modifican. Editar uno crea una variante con nombre; siempre se puede volver al preset.
- **Probar:** arma el plan con una tarjeta conectada, sin copiar nada, y resalta el camino de cada grupo de archivos.

## 3. Nodos y opciones

| Tipo | Nodos | Opciones | En el motor |
| --- | --- | --- | --- |
| Fuente | Tarjeta, Stalker, carpeta, finales, enlace | Familias o cámaras; carpeta; sugerir al conectar | Tarjeta y Stalker por `flow_plan`; los demás, con su propio plan |
| Filtro | Tipo, cámara, misión, sólo lo nuevo, elegir a mano | Foto, video o audio; RAW, JPG o ambos | Existe por separado; falta leerlo del flujo |
| Asignar | Proyecto, perfil, lugar | Preguntar, fijo o sugerido por Stalker | Sí; la sugerencia es del 26 dic |
| Copia | Respaldo, edición, audio, otro disco | Disco, carpeta, requerida u opcional, qué hacer sin el disco | Sí para respaldo y una copia de trabajo; más copias, no |
| Acción | Reenlazar Clipper, abrir Kyū, Clipper o Atlas, expulsar, avisar | Automática o con un clic | Reenlazar y expulsar, sí; abrir otra app y avisar al terminar, no |
| Salida | Limpiar tarjeta, liberar original, Papelera | Ofrecer o dejar apagada | Sí |

**No se puede configurar:** copiar sin verificar, limpiar antes de verificar toda copia requerida, limpiar sin confirmación ni cambiar un plan ya revisado.

## 4. Datos

**Hoy (F1 y F2).** Una variante guarda sólo lo que cambia de su preset ([`variants.rs`](../../engine/crates/nuun-recipe/src/variants.rs)): si el preset mejora, ella también. Vive en el catálogo de esta Mac, en `flow-variants`, aparte de la receta: guardar la receta completa congelaría qué cámaras reconoce ([`flow_variants.rs`](../../engine/crates/nuun-media/src/flow_variants.rs)). `recipe` devuelve presets y variantes con lo que admite cada bloque (`editable`, `options`). Los métodos son `flow_check`, `flow_save` (rechaza una revisión vieja y conserva las 10 anteriores), `flow_restore`, `flow_activate`, `flow_delete` y `flow_layout`, que sólo guarda posiciones. Los discos se guardan por su identificador; si esta Mac no lo tiene, usa el habitual.

**Para F3 y F4:**

- La receta gana `flows/2`: `nodes` y `edges` en vez de `stages`. El motor lee ambas; los presets se convierten sin cambiar su plan.
- El motor sigue validando: la app no decide si un grafo es válido.
- Los discos se guardan por función («respaldo», «edición») y cada Mac los asocia a los suyos.

## 5. Fases

| Fase | Entrega | Cómo se comprueba |
| --- | --- | --- |
| F1 · El dibujo manda · **en código** | Ingreso planea por `flow_plan`; validar, guardar y activar | Prueba: el mismo plan que antes en cámara, fotos, audio y dron, con las cuatro combinaciones de copia y limpieza; en Stalker, los mismos parámetros |
| F2 · Lienzo · **en código** | Mover, acercar, seleccionar, panel derecho; editar opciones de cámara, fotos, audio y dron; variantes | Prueba: una variante sin copia de edición cambia el plan real |
| F3 · Conectar | Agregar, quitar y conectar nodos; `flows/2`; filtros por tipo; probar | Un grafo inválido no se guarda; el plan revisado no cambia |
| F4 · Los demás | Finales, música, conversaciones y copias entre discos; más de una copia de trabajo | Cada uno, contra su plan actual |

F1 y F2 dan ya un editor útil. Automatizar copias al conectar queda después, con pruebas en discos reales.

## 6. Por decidir

- **Dónde nace el lienzo.** El rumbo de la suite dice que `Nu9veNodeCanvas` [nace en nove](https://github.com/nu9ve/inner-core/blob/main/docs/projects-pages-flows-next.md#34-editor-de-nodos-nu9venodecanvas), pero el 26 dic no hay código suyo en ese repo. Nació aquí, genérico y sin tipos de nüün ([`NodeCanvas.swift`](../../native/Nuun/Sources/Nuun/NodeCanvas.swift)); sube al core cuando nove lo use.
- **Windows** no lo recibe en estas fases.
