# Mapa de almacenamiento

Subtab Discos de Biblioteca: [navegación y flujos](product-flows.md). **Fase 1 implementada**, con evidencia en [STATUS](../STATUS.md); las acciones de fases posteriores están marcadas abajo.

Herramientas como DaisyDisk o GrandPerspective dicen cuánto ocupa algo. nüün puede decir además **si es seguro retirarlo**, porque sabe qué tiene copia verificada, de qué proyecto es y quién depende de ello.

## Preguntas que responde

1. ¿Qué está llenando este disco?
2. ¿Qué existe sólo aquí?
3. ¿Qué puedo liberar sin riesgo, y cuánto?
4. ¿Esto ya lo tengo en otro disco, aunque esté desconectado?

## Mediciones que la justifican

Tomadas el 2026-10-30 en sólo lectura. MEDIA9 estaba desconectado.

En GiB, como `df -h`; la app muestra GB decimales (449 GiB son 482 GB).

| Dato | Valor |
| --- | --- |
| EDICION | 445 GiB usados de 465 GiB, 80,061 archivos |
| Recorrido de metadatos de EDICION con `du` | 10.4 s |
| Conocido por el catálogo en EDICION | 19.1 GiB (cerca del 4 %) |
| `001_proyectos` / `0000_acomodar` / `002_finales` | 234.6 / 141.1 / 43.0 GiB |
| Interno | 888 GiB usados de 926 GiB, 12 GiB disponibles |

**Conclusión de diseño:** recorrer metadatos es barato; lo caro es hashear. La auditoría actual (`media coverage`) no guarda hashes entre corridas y, en el peor caso, toma horas. Por eso el índice se separa de la verificación: el mapa nunca lee contenido por sí solo. Falta medir el recorrido en el HDD MEDIA9.

## Índice

Swift y la CLI piden el recorrido al servicio JSON. [Rust](../../engine/crates/nuun-media/src/storage/write.rs) define el esquema del índice y el bloqueo `storage.lock` (antes lo compartía con Python, borrado el 2026-11-29).

Base **separada** del catálogo (`storage-index.sqlite3`): es derivada y reconstruible, no bloquea al escritor del catálogo y no infla sus instantáneas. Las decisiones humanas, como reglas de carpeta o adopciones, sí viven en el catálogo.

Guarda ejecuciones, un índice publicado por disco, archivos, carpetas con sus totales, clasificación y hashes. Un escaneo escribe aparte y sólo reemplaza el índice anterior al terminar: cancelarlo o perder el disco deja el anterior intacto.

Para que el índice nunca sea lo que llena un disco casi lleno:

- En discos registrados guarda cada archivo.
- En carpetas elegidas guarda archivos desde 10 MB y carpetas desde 50 MB. Lo demás queda sumado en su carpeta padre.
- Devuelve el espacio de lo reemplazado y se detiene si quedan menos de 512 MB libres.

### Cómo evita recalcular

- Un hash se reutiliza mientras `(volume_id, path, size, mtime_ns)` no cambie.
- Los recibos del catálogo siembran `hashes` con `origin=receipt`, sin leer el archivo.
- Una comparación sólo hashea candidatos del mismo tamaño, los más grandes primero, y guarda el resultado. Interrumpirla no pierde lo ya calculado.
- Un escaneo vuelve a leer los metadatos y conserva los hashes de lo que no cambió. Detectar cambios con `FSEvents` entre escaneos queda para cuando haga falta; ExFAT debe comprobarse.

### Un índice no autoriza a borrar

| Evidencia | Permite |
| --- | --- |
| Tamaño igual | Mostrar «probable» |
| Hash en caché o recibo | Mostrar «verificado el <fecha>» |
| Índice de un disco desconectado | Responder «según el índice del <fecha>, está en MEDIA» |
| **Rehash actual de origen y destino** | **Liberar**, como ya hace `plan_release` |

Una huella rápida (tamaño + inicio/fin, como `q1` en Kyū) puede ordenar candidatos, nunca probar identidad. La corrupción silenciosa que no cambia tamaño ni mtime la cubre el rehash periódico pendiente en la [política de réplicas](replication-policy.md).

### Cuándo se escanea

- **Manual** con «Analizar», con cancelación y progreso real. Desde el 2026-12-08 ese botón hace las dos pasadas de sólo metadatos, una tras otra: el disco en pantalla y después [Acumulados](#acumulados). Así el mapa y lo acumulado son del mismo momento. Con el disco desconectado, o con un escaneo ya en curso (por ejemplo desde la CLI), sólo busca acumulados; si el escaneo se cancela o falla, no sigue. «Comprobar» queda aparte porque lee contenido y puede tardar horas. El botón está en el pie de Discos, en la página de un disco sin índice y en la hoja de Acumulados.
- **Opcional al conectar** un disco registrado, en Ajustes. Desactivado por defecto.
- **Nunca** en reposo ni sobre SDs. Se mantiene sin sondeo periódico.
- Los discos desconectados muestran su último índice con fecha, nunca como si fueran datos actuales.

## Clasificación

Dos ejes independientes, intercambiables en la vista.

**Seguridad**

| Clase | Significado | Acción principal |
| --- | --- | --- |
| En respaldo | Mismo SHA-256 en el respaldo, por comparación o recibo. Las dependencias se revisan al liberar | Revisar liberación |
| Probable | Mismo tamaño en el respaldo, sin hashes en ambos lados | Comprobar |
| Sólo aquí | Sin copia en el índice del respaldo | Respaldar |
| Regenerable | Declarado así por su app o por la persona | Revisar retiro |
| Sin revisar | Aún sin comparar | Comprobar |

Una carpeta sólo toma una clase cuando al menos el 90 % de su tamaño la tiene. Si no, aparece como **Mixto**, con su reparto a escala: media carpeta sin copia nunca debe verse segura.

Dos carpetas en un mismo disco físico nunca cuentan como réplica. Esto se pregunta mientras ambos discos están conectados, porque los números de disco cambian entre conexiones.

**Contenido:** video, RAW, foto, audio, captura Stalker, proyecto de edición, regenerable y otros. Se usa la extensión, y los paquetes (`.stalker`, `.fcpbundle`, proyecto Clipper) se tratan como una sola unidad, sin ofrecer acciones sobre su interior.

Un nombre como `Caches` o `node_modules` sólo produce una sugerencia; nada se retira por su nombre. La vista por proyecto llega con la fase 2.

**Esta Mac** siempre aparece en la lista. Analiza el volumen de datos del disco interno (`/System/Volumes/Data`): todo menos el sistema sellado. Se trata como una carpeta elegida, sin poder olvidarla.

**Carpetas elegidas:** **Añadir carpeta…** permite ver otra carpeta u otro disco. Viven fuera de la tabla de discos, así que nunca pueden elegirse como archivo o trabajo ni activan el aviso de tarjetas. Se rechazan la raíz, las carpetas del sistema, las tarjetas y lo que se solape con otro disco.

El uso real del sistema de archivos menos lo recorrido se muestra como **«Sin contar»**: sistema, instantáneas, purgable o carpetas fuera de alcance. Mejor un hueco explícito que un total que no cuadra.

## Colecciones

Carpetas que no son media pero ocupan disco. La primera es **Agentes**: `~/.claude`, `~/.codex` y `~/Library/Application Support/Claude` (nove: A49 en `docs/decisions.md` y §3 de `docs/data-hub.md`). nüün sólo mide su espacio. Leer el contenido de las sesiones es trabajo de nove.

`storage_collections` (lectura, sin parámetros) lo calcula en el momento [Rust](../../engine/crates/nuun-media/src/agent_storage.rs), con el mismo JSON que daba Python antes del 2026-11-29. No usa el índice de discos y no guarda nada. Por MCP es `media_storage_collections`.

- **Sólo metadatos.** Lista carpetas y hace `lstat` para obtener tamaño, bloques y fechas. No abre ningún archivo, no sigue enlaces, no sale del dispositivo de la raíz y cuenta una sola vez cada hard link.
- **Sólo nombres de primer nivel**, como `projects`, `sessions` o `Cache`. Los nombres más profundos llevan rutas de repos e ids de sesión, así que se suman a su parte. Los nombres que casan con un patrón se agrupan bajo el patrón: los `*.tmp-*` con id son una sola línea.
- **Clase por nombre de primer nivel**, según una tabla fija por raíz:
  - `history`: sesiones, historial de hilos y lo creado en ellas.
  - `state`: ajustes, plugins y almacenamiento de la app.
  - `cache`: regenerable.
  - `logs`.
  - `other`: lo que no reconoce. Nunca se supone regenerable.
- **Crecimiento semanal:** los bytes de cada archivo cuentan en la semana (lunes, UTC) en que apareció, según `st_birthtime` en macOS y mtime en otros sistemas. Da 8 semanas completas y la actual, con el promedio de las últimas 4 en total y en `history`. Es una estimación: una sesión que crece después cuenta en su semana de creación, y lo borrado no se ve. La serie real se forma al muestrear esta respuesta con el tiempo, y eso lo hace nove.
- **Liberar:** `release.candidates` suma la clase `cache`, con `automatic: false` y `needs: reviewed_plan`. Nunca hay una acción directa. El plan revisado para retirar cachés queda para después, como el resto de [Acciones](#acciones). Las cachés de una app abierta pueden volver a crecer enseguida.
- **Sandbox:** la app de Mac corre el motor con su `HOME` de contenedor, así que esas raíces salen `missing` hasta que se le dé acceso. La lectura real usa la CLI o el motor fuera del sandbox.


```text
┌ Discos ───────────────────────────────────────────────────────────┐
│ EDICION 445/465 GB · hoy 10:42   MEDIA9 · desconectado, índice 28 oct │
│ [██████ proyectos ████ acomodar ██ finales ░ libre]               │
│                                                                   │
│ 141 GB sin clasificar · 19 GB en catálogo · 0 GB liberables aún   │
│                                                                   │
│ Ver por: [Seguridad] Contenido Proyecto      Analizar · Comprobar │
│ EDICION › 001_proyectos                                              │
│ ┌ mapa ──────────────────┐  Carpeta          Tamaño  Estado       │
│ │ visuales  │ atlas-der. │  visuales         83.7 GB Sin revisar  │
│ │           ├─────┬──────│  atlas-derived    34.1 GB Sin revisar  │
│ │           │ 0cl │ ...  │  demo         24.0 GB Sin revisar  │
│ └────────────────────────┘  [ panel de la carpeta y sus acciones ]│
└───────────────────────────────────────────────────────────────────┘
```

- **Respuestas primero:** arriba, la barra del disco y su leyenda con bytes por clase. Los ejemplos de esta maqueta no son resultados de una comparación.
- **Lista como vista principal, treemap como compañía.** La lista ordena, se lee con VoiceOver y permite atajos. El treemap da la forma de un vistazo. Se prefiere a un sunburst porque aprovecha mejor el área y deja espacio para etiquetas.
- **Dibujo:** SwiftUI `Canvas`, sin dependencias, con el resto agrupado en «otros» por nivel. Datos paginados por carpeta, sin enviar 80,000 filas al modelo.
- **El color no es la única señal:** cada clase lleva icono y texto. Respeta Reduce Motion, y el modo oscuro usa la paleta existente.
- **Vacío y error:** sin índice, se muestra `df` y el botón para escanear; con índice antiguo, la fecha; con error de permisos, qué carpeta y cómo otorgar acceso.

## Acciones

Ninguna borra directamente. **No hay botón «Eliminar».**

| Acción | Resultado | Disponible |
| --- | --- | --- |
| Mostrar en Finder | Abre la ruta | Fase 1 |
| Comprobar | Hash incremental contra archivo; no modifica nada | Fase 1 |
| Revisar liberación | `plan_release` existente, con rehash actual | Fase 1, sólo en discos de trabajo |
| Respaldar | Plan de sólo archivo; el planner aún rechaza proyectos de edición | Fase 1, sólo en discos de trabajo |
| Adoptar carpeta | Asocia a un proyecto sin mover nada | Fase 3 |
| Respaldar carpeta viva o proyecto de edición | Plan incremental hacia MEDIA | Fase 3 |
| Marcar regenerable o ignorar | Regla guardada en el catálogo | Fase 3 |
| Duplicados | Grupos con mismo SHA-256 y plan de cuál conservar | Posterior |

El retiro de regenerables pasa por un plan explícito. Mandar a la Papelera en un disco externo no libera espacio hasta vaciarla, por lo que no es un sustituto.

## Por acomodar

Un cajón como `0000_acomodar` se revisa por partes. Abre la carpeta y pulsa **Comprobar**:

| Lo que ves | Significa | Qué hacer hoy |
| --- | --- | --- |
| En respaldo | Ya lo tienes, aunque tenga otro nombre | **Revisar liberación…**, que vuelve a verificar antes de retirar |
| Sólo aquí | No está en el respaldo | Decidir. Respaldar con **Respaldar…**, o dejarlo |
| Probable | Falta leer el contenido | **Comprobar** |

Las carpetas de `0000_acomodar` quedan fuera del prefijo de trabajo; si la liberación las rechaza, la fase 3 añade las salidas «sirve» (asignar proyecto y respaldar) y «ya fue» (descartar con confirmación).

## Interfaz del servicio

Con la misma envoltura JSON para CLI y app. Las lecturas van por el lector persistente; escaneo y comparación corren en su propio proceso y nunca comparten cancelación con una transferencia. Un solo análisis a la vez por catálogo.

| Método | Tipo | Función |
| --- | --- | --- |
| `storage_overview` | Lectura | Discos, uso y clases, con fecha del índice |
| `storage_tree` | Lectura | Carpetas y archivos más grandes de una carpeta, paginados |
| `storage_progress` | Lectura | Análisis en curso |
| `storage_scan` | Índice | Escaneo cancelable; sólo metadatos |
| `storage_compare` | Índice | Hash incremental contra el respaldo; no modifica nada |
| `storage_add_folder`, `storage_remove_folder` | Catálogo e índice | Comparten `storage.lock` con escaneo y comparación. Olvidar una carpeta retira sus filas derivadas y su registro; conserva sus archivos. |

| `storage_collections` | Lectura | [Colecciones](#colecciones) fuera de los discos (Agentes), sólo metadatos |
| `storage_accumulations` | Lectura (motor Rust, `rpc`) | El último escaneo de [acumulados](#acumulados), con el plan, los discos ahora y la historia |
| `storage_accumulations_scan` | Escaneo | Sólo metadatos; guarda la revisión en `<catálogo>/accumulations/` |
| `storage_accumulations_settings` | Catálogo | Carpetas de código, umbrales de disco casi lleno y `kinds`, los tipos del análisis (`null`, todos, por omisión) |

MCP expone `media_storage_overview`, `media_storage_tree` y `media_storage_collections`, de sólo lectura.

## Pruebas y aceptación

`tests/test_media_storage.py` (Python, borrado el 2026-11-29; su cobertura en Rust, en la [auditoría](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/history/python-retirement-audit-2026-11-29.md)) usaba directorios temporales e identidades de fixture; nunca discos personales. Cubre, entre otros: el escaneo no abre archivos; enlaces sin seguir y hard links contados una vez; cancelar o perder el disco conserva el índice anterior; hashes reutilizados hasta que cambia tamaño o fecha; copias renombradas reconocidas e impostores del mismo tamaño rechazados; un archivo cambiado no se da por bueno; mismo disco físico no cuenta; recibos con nombres descompuestos; índice dañado reconstruido; sin espacio se detiene; y un respaldo alterado después de comparar hace fallar la liberación.

`tests/test_agent_storage.py` (Python, borrado el 2026-11-29; [auditoría](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/history/python-retirement-audit-2026-11-29.md)) cubría las colecciones con un `HOME` de fixture: clases y bytes, hard link contado una vez, enlace sin seguir, ningún archivo abierto (`open` prohibido durante la lectura), ningún nombre profundo ni contenido en la respuesta, raíz ausente o carpeta ilegible, temporales agrupados, semanas, y Rust igual a Python.

**Aceptación física:** una corrida explícita en EDICION debe cuadrar con `df`, y lo no explicado debe aparecer en «Sin contar». Pendiente medir el HDD MEDIA9, que fija el presupuesto de rendimiento.

## Acumulados

Pedido del usuario (2026-11-25): saber qué se acumula en disco, como builds, dependencias, cachés y respaldos, y decidir qué liberar sin riesgo. En la M1 se veían un `target/` de Rust de 36 GiB en nove, builds viejas en `dist/`, respaldos `nove-update-backups/` de unos 200 MB por instalación y discos internos con 169 y 303 MiB libres. Evidencia y estado en [STATUS](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-11-22_2026-12-08.md#perfiles-y-acumulados--2026-11-25).

**Fase 1, hecha: inventario y plan en sólo lectura.** Motor Rust ([`accumulations.rs`](../../engine/crates/nuun-media/src/accumulations.rs)), CLI [`scripts/suite_storage.py`](../../scripts/suite_storage.py) y Discos → **Acumulados…**.

- **Reglas como datos** en [`rules.json`](../../engine/crates/nuun-media/src/accumulations/rules.json). Cada tipo trae su señal, si se regenera, su costo, su riesgo, su acción (`trash` o `manual`) y cuántas confirmaciones pide. Una carpeta llamada `target` sin `CACHEDIR.TAG` ni `Cargo.toml` al lado nunca es un hallazgo.

  | Tipo | Señal | Se regenera |
  | --- | --- | --- |
  | Rust `target/` | `CACHEDIR.TAG` o `.rustc_info.json`, junto a `Cargo.toml` | Sí; horas en release |
  | Next/Turbo | `.next/` o `.turbo/` junto a `package.json` | Sí |
  | `node_modules/` | Con `package.json` al lado | Sí, por red |
  | Python | `.venv`/`venv` con `pyvenv.cfg`; `__pycache__`, sumado por proyecto | Sí |
  | Xcode y SwiftPM | `~/Library/Developer/Xcode/DerivedData/*`; `.build/` junto a `Package.swift` | Sí |
  | Empaquetado | `dist/` o `build/` con `.app`, `.dmg`, `.msix`, `.zip`… | Depende |
  | git | `.git`: packs, objetos sueltos y worktrees huérfanos | Parcial; manual (`git gc`, `git worktree prune`) |
  | Modelos y cachés | `~/.cache/huggingface`, `torch`, `.ollama/models`, `~/Library/Caches/*` desde 50 MB, Docker (manual) | Sí, por red |
  | Respaldos de apps | `nove-update-backups/<fecha>`, `nu9ve/app-backups/*` | **No**: dos confirmaciones |

- **Dónde busca.** En las carpetas de código elegidas (por omisión `~/code`, `~/Developer`, `~/Projects`, `~/src`, `~/dev`) y en las rutas fijas de la tabla. Sólo metadatos, como el índice: no sigue enlaces, no sale del disco y cuenta cada hard link una vez. Sólo abre los `gitdir` de los worktrees y, desde el 2026-11-27, el `.git/config` de cada repo para su remoto.
- **Por hallazgo** guarda ruta, tipo, tamaño en disco y aparente, archivos y último uso. El último uso es el mtime más nuevo, porque el atime de APFS no es fiable. También guarda el repo y su última actividad (reflog), la última sesión de agentes del proyecto (mtime de `~/.claude/projects/<ruta>`), la app y el perfil dueños, si se regenera y su costo. En APFS un clon cuenta en cada copia; mejor de más que de menos.
- **Perfiles.** Las bibliotecas de cada perfil y app en `profiles.json` ([nu9ve-profile-v1](../../vendor/nu9ve-core/contracts/nu9ve-profile-v1.md)) son datos vivos: nunca son hallazgo ni se recorren. Se muestran aparte, agrupadas por perfil.
- **Por disco.** Se agrupa por volumen. Hay aviso de casi lleno con un umbral del interno configurable, 20 GiB por omisión, y un 5 % en los externos.
- **Revisiones.** Cada escaneo se guarda en `<catálogo>/accumulations/`, hasta 26. La vista compara contra el anterior para ver qué crece, y la suite recibe el más nuevo como dataset `storage-accumulations` (`table`, `personal`) por `data_catalog`/`data_export`.

**En Discos (U2, primer corte del 2026-11-27).** Cada cuadro del mapa dice cuánto de lo que encontró el último escaneo de Acumulados está dentro de esa carpeta, y el detalle de la selección lo suma con «Ver acumulados…». («Volver a medir», que sólo repetía Acumulados, se quitó el 2026-12-08: lo hace «Analizar» junto con el disco.) Cada hallazgo trae el remoto del repo (`repo_remote`, `origin` o el primero, sin usuario ni clave) y el icono del proyecto (`project_icon`: un favicon o icono de los lugares de siempre, sólo por su existencia), que la tabla muestra. **Grupos y tipo de análisis (U2, 2026-11-29).** El plan trae `selections`, grupos que la persona elige de una vez para revisar. Cada uno lleva los `ids` de sus hallazgos, los bytes, lo que dejó fuera por estar en uso (`held_in_use`) y cuántas confirmaciones pedirá. Nunca incluye un hallazgo `manual`, y los grupos pueden solaparse:

- `previous_builds`: en cada carpeta que guarda builds o respaldos (`packaging`, `app-backups`), todas menos la más reciente. Un `dist/` con una sola build es la más reciente. Desde el 18 dic, un `dist/` o `build/` con dos o más builds directas (un `.dmg`, un `.app`, un `.zip`… o una carpeta como `dist/1.2.0/` que tiene una) se separa en un hallazgo por build, así que «todas menos la más reciente» conserva la última de esa carpeta; lo demás del `dist/` (`latest.yml`, mapas) no se cuenta. La fecha de una build es su mtime más nuevo, incluida la de su carpeta.
- `regenerable_caches`: lo que se regenera (`regenerates: yes`) salvo los modelos. Deja fuera lo que está en uso: el hallazgo, su repo o las conversaciones de agentes de su proyecto se movieron en los últimos 14 días (`in_use_days`). Eso es lo que usa el próximo build.
- `hidden_downloads`: los modelos de ML y las descargas de red de 1 GiB o más en una carpeta oculta, sin uso en esos 14 días.
- `everything`: todo lo que puede ir a la Papelera, también lo que está en uso.

En la hoja, «Por grupo» filtra la tabla. «Análisis» elige los tipos (`kinds` en los ajustes; por omisión, todos). Un tipo que queda fuera no se mide ni se recorre por dentro. Cada escaneo guarda sus `kinds`, y la comparación con el anterior sólo se hace si coinciden. Desde la fase 2, el grupo elegido se puede revisar para la Papelera.

**Fase 2, hecha en código el 2026-12-03: a la Papelera, con recibo.** Motor en [`accumulations/release.rs`](../../engine/crates/nuun-media/src/accumulations/release.rs); en la hoja, «Revisar para la Papelera…» bajo el grupo elegido. Tres pasos, como las tandas de música, porque macOS no deja al motor escribir en `~/.Trash` sin acceso total al disco:

1. `storage_accumulations_release_plan {selection, ids?}` toma un grupo de `plan.selections` del último escaneo (o sólo algunos de sus `ids`), **vuelve a medir cada ruta** y guarda el plan revisado (id y digest) en el catálogo. Marca lo que cambió desde el escaneo y deja fuera lo que ya no está. Nunca entra un hallazgo `manual`, un enlace, el home, una raíz de código ni una biblioteca de un perfil (ni la carpeta que la contiene).
2. `storage_accumulations_release_check {plan_id, digest, confirmations}`, justo antes de mover: pide las confirmaciones del plan (dos si algo no se regenera; la segunda es un diálogo aparte) y vuelve a medir. Si algo cambió desde la revisión, no se mueve nada y hay que revisar de nuevo (`source_changed`).
3. La app manda cada carpeta a la Papelera del sistema (`FileManager.trashItem`). `storage_accumulations_released` comprueba qué rutas faltan de verdad, mide el espacio libre de cada volumen con `statvfs` antes y después y guarda el recibo: lo movido (con su sitio en la Papelera), lo que siguió en su sitio (`kept`, estado `partial`) y `frees_when: trash_emptied`.

**Elegir carpetas sueltas (pedido del usuario, 2026-12-09, instalado en `c36d1ea64518`).** Un grupo ya no obliga a mandar todo: elegirlo **marca** sus carpetas y la tabla tiene una casilla por fila. Se desmarca lo que se sigue usando y se marcan otras desde cualquier vista de la tabla (por grupo, por tipo o todas); las marcas se conservan al cambiar de vista y se recortan al volver a escanear o tras limpiar. El menú contextual de la tabla marca o desmarca varias filas seleccionadas a la vez, y «Marcar las visibles» y «Desmarcar todo» van en la barra de abajo, que suma lo marcado y avisa cuántas carpetas tuvieron uso en los últimos `in_use_days` días. «Revisar para la Papelera…» pide el grupo entero si las marcas son justo ese grupo y, si no, `{selection: "everything", ids}` con lo marcado; la revisión dice «carpetas elegidas» y «Revisar de nuevo» repite esos mismos ids. Lo `manual` no se puede marcar. Sin cambios en el motor. Lógica en [`AccumulationPick`](../../native/Nuun/Sources/NuunCore/AccumulationPick.swift), con pruebas. El usuario confirmó Acumulados en ventana el 9 dic. Pendiente: «no tocar» persistente para una carpeta (pediría guardarlo en el motor).

**Progreso y recibo compacto (9 dic).** La revisión conserva el espacio para la tabla. Al aplicar, la app muestra la comprobación del plan, la carpeta en curso y el avance por carpetas procesadas. Los movimientos de la Papelera se hacen uno por uno fuera del hilo de la interfaz. Al terminar, el recibo ocupa sólo lo que necesita, con una lista desplazable si algunas carpetas siguen en su lugar. Si falla el registro del recibo, «Reintentar guardar el recibo» vuelve a pedir el registro con los movimientos ya realizados durante esa sesión.

Lo movido deja de ser hallazgo del escaneo en que se revisó, y la hoja muestra la última limpieza. **La Papelera no libera espacio hasta vaciarla, en el disco interno y en los externos**: el recibo guarda lo movido, no lo liberado, y la vista lo dice. No hay borrado definitivo desde nüün. Falta probarlo en ventana con un grupo real.

## Fuera de alcance

Limpiar el sistema, desinstalar apps, tocar `/System` o `~/Library` como acción de nüün, sincronizar con la nube, servicios en segundo plano.
