# MCP de nüün

El servidor MCP de nüün deja que un agente (Claude Code u otro cliente MCP) lea el catálogo de media y lleve la app a un lugar para que la persona lo vea. Sigue [`nu9ve-mcp-v1`](https://github.com/nu9ve/core/blob/main/contracts/nu9ve-mcp-v1.md). El código está en [`mcp.rs`](../engine/nuun-engine/src/mcp.rs), sobre el bucle común [`nu9ve-mcp-server`](../vendor/nu9ve-core/rust/nu9ve-mcp-server/README.md) desde el 2026-12-08; su historia y cómo se compara con el Python que reemplazó, en [media-cli-callers](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/history/media-cli-callers.md).

## Conectar

```bash
claude mcp add nuun -- ~/Applications/nuun.app/Contents/Resources/backend/nuun-engine media mcp
```

Es stdio y JSON-RPC; no abre puertos. Lee el catálogo de la biblioteca personal (`--state-dir` elige otra; las pruebas usan carpetas temporales). No hay registro con `--allow-actions`: nüün no tiene herramientas de Editar ni de Actuar.

## El bucle

Lo pone `nu9ve-mcp-server` del core; nüün sólo registra sus herramientas, cada una con su nivel, su esquema y su handler. Lo que eso fija, igual que en las demás apps:

- `initialize` acepta `2025-11-25`, `2025-06-18`, `2025-03-26` y `2024-11-05`; antes de él sólo responde `ping` (lo demás es `-32000`). Acepta lotes.
- Los argumentos se comprueban contra el esquema antes de llegar al motor: una herramienta desconocida, una clave de más, un tipo equivocado o un texto de más de 1024 caracteres es `-32602`, con el motivo en el mensaje.
- Una línea de más de 1 MiB es `-32600` y la sesión sigue.
- Una respuesta de más de 200 KiB no sale: llega el error de herramienta `output_too_large` con su tamaño. Con el catálogo de la M1 (2026-12-08), la página de 50 assets de omisión pesa 63 KB y una de 200 pasa del tope (244 KB): caben unos 150.

## Herramientas por nivel

| Nivel | Herramienta | Qué hace |
| --- | --- | --- |
| Leer | `media_library_search` | Biblioteca, filtrable por proyecto y estado de la copia para editar, por páginas (abajo) |
| Leer | `media_asset_resolve` | Un elemento por id |
| Leer | `media_jobs`, `media_job_status` | Operaciones recientes y una con su plan y avance |
| Leer | `media_volumes` | Volúmenes registrados |
| Leer | `media_storage_overview`, `media_storage_collections`, `media_storage_tree` | Discos indexados, colecciones y una carpeta del índice |
| Mostrar | `show_in_app` | Lleva la app a un lugar; no guarda nada |

Todas llevan `readOnlyHint: true` y `openWorldHint: false`. Los nombres y rutas de discos y personas llegan bajo `*_untrusted`, sin caracteres de control ni bidi y acotados: 300 caracteres un nombre y 1024 una ruta (§4).

## Páginas de la biblioteca

`media_library_search` no devuelve la biblioteca entera: responde `{"assets", "total", "next_cursor"}`, con los assets ordenados por id y como mucho `limit` (50 por omisión, 500 como máximo). `total` cuenta todos los que cumplen los filtros. Para la página siguiente se devuelve `next_cursor` como `cursor`; en la última es `null`. El cursor es el id del último asset de la página, así que un asset que entra o sale entre dos páginas no repite ni salta los demás. Un `limit` fuera de rango o de otro tipo es `-32602`. Las páginas se cortan en el MCP: el método `library` del motor sigue entero para la app y la CLI.

## Mostrar: `show_in_app` y `nuun://show`

`show_in_app` abre una URL `nuun://show?…` con `open`; la app la recibe (`application(_:open:)`), la valida con [`ShowRequest`](../native/Nuun/Sources/NuunCore/ShowRequest.swift) y cambia de pestaña, sección, búsqueda, disco o carpeta ([`ShowInApp.swift`](../native/Nuun/Sources/Nuun/ShowInApp.swift)). El esquema lo declara el `Info.plist` que arma [`build_media_app.py`](../scripts/build_media_app.py).

| `view` | Lleva a | Parámetros |
| --- | --- | --- |
| `home`, `ingest`, `flows` | Inicio, Ingreso, Flujos | — |
| `projects` | Biblioteca → Proyectos | `query`: la búsqueda (pone el filtro en «Todos») |
| `files` | Biblioteca → Archivos | `query`: la búsqueda |
| `disks` | Biblioteca → Discos | `target`: id de `media_storage_overview`; `path`: carpeta relativa a su raíz, como la da `media_storage_tree` |
| `controllers`, `activity` | Biblioteca → Controladores, Actividad | — |
| `settings` | Ajustes | — |

Cualquier vista acepta además `note` (§2.1): una frase del agente para la persona que dice por qué se movió la app, de 300 caracteres como mucho. La app la muestra tal cual, como texto, en una barra «Nota del agente» arriba de la vista, que se cierra con ×; una petición sin `note` la quita. Nada de lo que diga se ejecuta.

Reglas, iguales en el MCP y en la app:

- **Lista cerrada.** Otra vista, un parámetro desconocido o repetido, o uno que no corresponde a la vista se rechaza (`-32602` en el MCP; la app lo ignora y lo anota en el log).
- **Texto acotado y visible.** `query` hasta 300 caracteres, `target` hasta 200, `path` hasta 1024, `note` hasta 300; sin control ni bidi. `path` es relativa: sin `/` al inicio, sin `.` ni `..`.
- **Sólo pantalla.** Nunca prepara, aplica, borra ni guarda nada; tampoco cambia un ajuste. Mientras un recorrido aplica (ventana de progreso), sólo trae la ventana al frente.
- **Cualquier proceso de la Mac puede abrir `nuun://`.** Por eso nada en esa URL hace trabajo: lo peor que hace es cambiar lo que se ve.
- Un disco que ya no existe cae al preferido, y una carpeta que salió del índice a la raíz del disco.
- En pruebas, `NUUN_SHOW_OPENER` reemplaza a `open` para no lanzar la app.

## Qué nunca hace

Importar, copiar, limpiar, liberar o expulsar. Eso pide el plan revisado en la app (plan ID + digest + autorización de la persona). Tampoco expone contenido de media, tokens ni rutas de credenciales.

## Qué no está probado

- Las pruebas automáticas usan el motor real con un `open` falso y la app sólo con `ShowRequestTests`. En vivo, con la app instalada (`ef74066af7a9`), el usuario probó `show_in_app` y funciona (2026-12-07). La barra de `note` (2026-12-08) y el bucle de `nu9ve-mcp-server` no se han visto en ventana ni con Claude Code.
- El paso del recorrido actual no se puede leer: vive en la memoria de la app. Es el paso 3 propuesto abajo.

## Siguientes pasos

1. **Hecho (2026-12-07):** `show_in_app` y `nuun://show`.
2. Resaltar: `show_in_app` con los ids de lo que hay que señalar (assets, jobs, carpetas) y la app los marca un momento.
3. Guía del paso actual: la app publica en el motor el estado del recorrido y una herramienta `media_flow_status` lo lee.
4. **Aplazado (2026-12-07): un lector persistente del catálogo.** No es el momento de medirlo bien: estos tiempos se tomaron con otros procesos trabajando a la vez en la M1, así que valen para comparar herramientas entre sí, no como tiempos absolutos. El servidor MCP ya es un proceso que vive toda la sesión; lo único que repite en cada llamada es abrir `catalog.sqlite3` en sólo lectura, y eso cuesta menos de 10 ms (20 aperturas con consulta del esquema en 0,19 s, con el catálogo real de 90 MB). Medido con la build `ef74066af7a9` contra el catálogo de la M1, primera y segunda llamada:

   | Herramienta | Tiempo | Respuesta |
   |---|---|---|
   | `media_library_search` sin filtros | 0,9–1,2 s | **16 MB** (6153 assets) |
   | `media_jobs` | 60–95 ms | 70 KB |
   | `media_volumes` | 0,4–0,7 s | 3,5 KB |
   | `media_storage_overview` | 0,7–0,8 s | 19 KB |
   | `media_storage_collections` | 1,9–5,1 s | 40 KB |

   Con esa medida, lo que más pesa es otra cosa: el tamaño de `media_library_search`, que no cabe en el contexto de un agente, y el recorrido de discos de `media_storage_collections`. Se vuelve a medir con la máquina tranquila antes de decidir.
5. **Hecho (2026-12-07):** `media_library_search` por páginas ([arriba](#páginas-de-la-biblioteca)). Con el catálogo de la M1 la primera página pesa 130 KB en vez de 16 MB (63 KB el 2026-12-08, con el bucle común). Queda por ver si conviene un resumen por proyecto antes de la lista.
