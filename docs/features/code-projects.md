# Proyectos de código

Estado: **propuesta** (pedido del usuario, 17 dic 2026, en la [revisión de UX](ux-review-2026-12-17.md)). Nada está en código. El orden está en el [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#ux--revisión-del-17-dic).

## 1. Lo que pidió el usuario

Hoy usa cmux, una terminal con pestañas por proyecto, sólo para ver los repos organizados en grupos: «core» (core, inner-core), las utilidades de creador (nüün, Stalker y las apps de la suite) y Fractos (iOS, web, el scrapper y otros servicios). Cada pestaña es un acceso directo para hacer `git status` y ver si el repo está al día con su remoto, si falta push o pull, y hacer commit. Ya casi no la usa porque trabaja desde los propios proyectos.

Lo quiere en nüün:

- Ver sus proyectos ordenados por tipo (video, código…).
- En los de código, ver de un vistazo si cada uno está al día, si le falta push o pull, y dónde vive (GitHub, GitLab, sin publicar).
- Hacer pull o push con un clic desde la tarjeta.
- Encontrar también repos que nunca publicó o que no tienen que ver con video.
- Con un proyecto abierto, saber si está al día con `origin`. «Creo que es todo lo que necesitaría.»

## 2. Lo que ya hay y con qué se alinea

- **Acumulados** ya recorre las carpetas de código: lee el remoto de cada repo desde `.git/config` (`repo_remote` en [`accumulations.rs`](../../engine/crates/nuun-media/src/accumulations.rs)) y muestra el ícono del proyecto. Es el mismo inventario, visto por lo que pesa.
- **La suite ya le da a nüün la vista de proyectos de código.** En [proyectos y secretos](https://github.com/nu9ve/inner-core/blob/main/docs/proyectos-y-secretos-next.md), «proyecto» es un repo en una carpeta de la máquina. Su bóveda de secretos (S5) y su catálogo de respaldos (R4) llegan a nüün después de la terminal (decisión 99). Esta vista es su base: la tarjeta de un repo es donde después vivirán «Secretos» y «Respaldos».
- **La clave del repo** es su remoto normalizado (`github.com/dueño/repo`), la misma que usa la bóveda. Así la misma clave sirve en la M1 y en la M4. Un repo sin remoto se identifica por su ruta en esa máquina.
- **Biblioteca → Proyectos** hoy sólo tiene proyectos de media. Los de código entran como un tipo más ([revisión §4](ux-review-2026-12-17.md#4-biblioteca--proyectos)), no como una app aparte.

## 3. El motor

En Rust, en `nuun-media`, llamando al `git` del sistema. No hace falta una dependencia nueva. Métodos de RPC nuevos:

| Método | Hace | Red |
| --- | --- | --- |
| `code_projects` | Inventario: por repo, la ruta, el nombre, el remoto y su servicio (GitHub, GitLab, otro, sin remoto), la rama, el upstream, cuántos commits va adelante y atrás según el último fetch, los cambios sin commit (preparados, sin preparar, sin rastrear), el último commit, la fecha del último fetch y el grupo | No |
| `code_project_fetch` | `git fetch` de un repo o de todos, con tiempo límite | Sí |
| `code_project_pull` | Sólo `git pull --ff-only` | Sí |
| `code_project_push` | `git push` de la rama actual a su upstream, nunca con force | Sí |

**Reglas:**

- **Lectura barata.** Se usa `git status --porcelain=v2 --branch`, que ya trae rama, upstream y ahead/behind. No hay escaneo profundo cada vez: el inventario de carpetas se guarda y se renueva al pedirlo.
- **Nada que pida credenciales en la app.** `GIT_TERMINAL_PROMPT=0` y SSH en modo batch. Si un remoto pide contraseña, el repo queda «necesita la terminal» con el mensaje de git. nüün no guarda credenciales: usa las de git y del agente SSH de la persona.
- **Pull sólo fast-forward.** Si las ramas divergieron, no se mezcla ni se rebasa: se dice «divergió» y se ofrece abrirlo en la terminal.
- **Push sin force,** y sólo con un clic de la persona.
- **No se toca nada más:** ni stash ni checkout ni cambios de rama. Los cambios sin commit se cuentan, no se mueven.
- **Fetch sólo a pedido o con la vista abierta** (pregunta 3 de la revisión): nunca en segundo plano ni al arrancar la app.

## 4. La vista

- **Biblioteca → Proyectos, tipo «Código».** Hay lista o cuadrícula. Cada tarjeta lleva:
  - el nombre, el ícono del proyecto y el servicio del remoto;
  - la rama y una insignia de estado: al día, ↑N por subir, ↓N por bajar, divergió, cambios sin commit, sin remoto, necesita la terminal;
  - acciones directas: ↓ pull, ↑ push y ⟳ fetch. Debajo, Abrir en Finder, Abrir en terminal (la de la persona, cmux incluida) y Abrir en el editor.
- **Grupos como los de cmux:** se arman solos por carpeta padre y la persona los renombra, junta o reordena. Un grupo muestra su resumen («core: 1 por subir»).
- **Arriba,** «Actualizar todo», que hace fetch de todos con progreso como acción común, y los filtros por estado (por subir, por bajar, con cambios, al día).
- **El detalle** de un repo muestra los últimos commits, qué archivos cambiaron sin commit y, cuando lleguen, Secretos (S5) y Respaldos (R4).

## 5. En Inicio

Cuando hay repos por subir o por bajar, un chip «Código» en «Poner al día» los lista, sin marcar por omisión: subir o bajar código es decisión de la persona. En el espacio libre de Inicio ([revisión §2.6](ux-review-2026-12-17.md#2-inicio-todo-lo-que-tiene-algo-que-hacer-es-principal)) pueden ir los proyectos con actividad reciente, de media y de código.

## 6. Fases

| Fase | Qué | Cierra cuando |
| --- | --- | --- |
| C1 | `code_projects` sin red y el tipo «Código» en Proyectos, con insignias, grupos por carpeta y Abrir en terminal, editor o Finder | La persona ve sus repos de `~/code` agrupados, con rama, cambios y ahead/behind según el último fetch |
| C2 | Fetch, pull fast-forward y push desde la tarjeta y «Actualizar todo» | Subir y bajar un repo de prueba desde nüün; uno divergido o que pide contraseña lo dice sin quedarse colgado |
| C3 | Grupos editables y el chip de Inicio | La persona arma sus grupos de cmux y ve en Inicio lo que falta subir |
| C4 | Commit desde nüün (pregunta 4) y, de la suite, Secretos (S5) y Respaldos (R4) en la tarjeta | Lo que decida el usuario; S5 y R4 según su orden en inner-core |

**Pruebas:** con repos de prueba creados en carpetas temporales (un remoto `--bare` local, ramas adelante, atrás y divergidas, cambios sin commit) y nunca con los repos reales del usuario. Fixtures con `git init` en `tempdir`.
