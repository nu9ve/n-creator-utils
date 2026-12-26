# Proyectos de código

Estado: **C1 a C4 (el commit) en código, sin instalar** (17 dic 2026); Secretos (S5) y Respaldos (R4) esperan a la suite con las decisiones del usuario ([revisión de UX](ux-review-2026-12-17.md) y sus respuestas en [§7](#7-lo-que-decidió-el-usuario)). Lo hecho, en [STATUS](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/releases/status-log-2026-12-09_2026-12-17.md#proyectos-de-código-c1--2026-12-17). El orden está en el [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md#ux--revisión-del-17-dic-pedido-del-usuario).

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
- **Cuándo se pregunta a los remotos** (decidido, §7): a pedido; cada 15 minutos con la vista abierta (para probar, se ajusta con el uso); y en segundo plano como mucho una vez al día, cuando pasó un día sin preguntar. Esa pasada diaria puede avisar «tienes commits por subir» o «hay cambios por bajar».
- **Dónde están los repos:** en carpetas distintas, sin un orden por carpeta. La persona elige las carpetas raíz que se recorren (las que quiera, en cualquier disco interno) y puede agregar un repo suelto. El inventario encuentra todos los repos debajo; la carpeta no decide nada más.

## 4. La vista

- **Biblioteca → Proyectos, tipo «Código».** Hay lista o cuadrícula. Cada tarjeta lleva:
  - el nombre, el ícono del proyecto y el servicio del remoto;
  - la rama y una insignia de estado: al día, ↑N por subir, ↓N por bajar, divergió, cambios sin commit, sin remoto, necesita la terminal;
  - acciones directas: ↓ pull, ↑ push y ⟳ fetch, y Abrir en Finder.
- **Todo se resuelve en la app.** La terminal y el editor no son el camino normal: aparecen sólo cuando nüün no puede resolverlo (ramas divergidas, un conflicto, un remoto que pide credenciales). Entonces la tarjeta ofrece abrir los archivos en conflicto en el editor de preferencia (Ajustes) o el repo en la terminal.
- **Grupos como los de cmux, desde cero:** ningún repo entra en un grupo por omisión. La persona crea un grupo y elige sus repos, o asigna un repo a un grupo existente o nuevo. Al crear un grupo, nüün puede **sugerir** repos que parecen ir juntos (misma carpeta, mismo dueño en el remoto), sin agregarlos. Lo que no tiene grupo va en «Sin grupo». Un grupo muestra su resumen («core: 1 por subir»).
- **Arriba,** «Actualizar todo», que hace fetch de todos con progreso como acción común, y los filtros por estado (por subir, por bajar, con cambios, al día).
- **El detalle** de un repo muestra los últimos commits, qué archivos cambiaron sin commit y, cuando lleguen, Secretos (S5) y Respaldos (R4).

## 5. En Inicio

Cuando hay repos por subir o por bajar, un chip «Código» en «Poner al día» los lista, sin marcar por omisión: subir o bajar código es decisión de la persona. En el espacio libre de Inicio ([revisión §2.6](ux-review-2026-12-17.md#2-inicio-todo-lo-que-tiene-algo-que-hacer-es-principal)) pueden ir los proyectos con actividad reciente, de media y de código.

## 6. Fases

| Fase | Qué | Cierra cuando |
| --- | --- | --- |
| C1 | `code_projects` sin red, las carpetas raíz y los repos sueltos que elige la persona, y el tipo «Código» en Proyectos con insignias y «Sin grupo» | La persona ve todos sus repos, estén donde estén, con rama, cambios y ahead/behind según el último fetch |
| C2 | Fetch, pull fast-forward y push desde la tarjeta, «Actualizar todo», cada 15 minutos con la vista abierta, y el editor o la terminal sólo para lo que no se resuelve | Subir y bajar un repo de prueba desde nüün; uno divergido o que pide contraseña lo dice sin quedarse colgado y ofrece el editor |
| C3 | Grupos desde cero con sugerencias, el chip de Inicio y la pasada diaria con su aviso | La persona arma sus grupos de cmux; tras un día sin preguntar, nüün avisa de lo que falta subir o bajar |
| C4 | Commit desde nüün, para no tener que ir a la terminal, y de la suite, Secretos (S5) y Respaldos (R4) en la tarjeta | Un commit con mensaje desde la tarjeta; S5 y R4 según su orden en inner-core |

**C1, cómo quedó (17 dic).** [`code_projects.rs`](../../engine/crates/nuun-media/src/code_projects.rs):

- `code_projects` recorre las raíces elegidas (o, sin elegir, las carpetas de código de siempre que existan, como los acumulados) hasta 6 niveles. Se para en el primer `.git` y no entra en carpetas ocultas, de dependencias ni en enlaces.
- Por repo devuelve `path`, `name`, `key` (remoto normalizado o ruta), `remote`, `host`, `service` (`github`, `gitlab`, `other`, `local` para un remoto en disco, `none`), `branch`, `upstream`, `ahead`, `behind`, `staged`, `unstaged`, `untracked`, `conflicts`, `last_commit`, `last_fetch` (fecha de `FETCH_HEAD`) y un `state`: `conflict`, `error`, `no_remote`, `no_upstream`, `diverged`, `behind`, `ahead`, `changes` o `clean`.
- `code_projects_settings` guarda `roots` (null vuelve a las de siempre) y `repos` sueltos en el catálogo.
- No hay inventario guardado: cada lectura recorre de nuevo, que es barato porque se para en cada repo. Si con muchas raíces resulta lento, se guarda.

En la app, Proyectos ofrece «Medios / Código» cuando hay repos. Código tiene lista o cuadrícula, filtros por estado que sólo salen con repos, insignias, «Sin grupo», «Mostrar en Finder» y el menú «Carpetas».

**C2, cómo quedó (17 dic).**

- **Motor:** `code_project_fetch` (`git fetch --all`, sin podar), `code_project_pull` (`--ff-only --no-rebase`, sea cual sea `pull.rebase`) y `code_project_push` (sin force). Una rama sin upstream se publica sólo con `publish: true`, en `origin` o en el único remoto.
- **Límites:** 120 s por operación, `GIT_TERMINAL_PROMPT=0`, SSH en batch con `ConnectTimeout=15` y `GCM_INTERACTIVE=never`.
- **Respuesta:** `{ok, reason, message, repo}`, con el repo ya releído. `reason` vale `needs_terminal`, `diverged`, `rejected`, `local_changes`, `timeout` o `failed`.
- **App:** con la vista abierta se trae lo que lleva más de 15 minutos sin fetch, al entrar y cada 15 minutos. «Actualizar todo» trae los demás de cuatro en cuatro, con progreso.
- **Tarjeta:**
  - ↓ sólo si es fast-forward; ↑ sólo si no hay nada por bajar.
  - «Publicar la rama» si no tiene upstream; ⟳ y Finder siempre.
  - Si algo no pasa, queda una línea naranja con lo que dijo git.
- **Terminal y editor:** la terminal sale con una rama divergida, un conflicto o un fallo que la pide; el editor, con un conflicto o cambios que se pisarían.
- **Preferencias:** el editor y la terminal se eligen en el menú «Carpetas», no en Ajustes como decía el diseño. La terminal por omisión es la de macOS. El editor abre la carpeta del repo, no cada archivo en conflicto.

**C3, cómo quedó (17 dic).**

- **Grupos:** `code_project_groups` guarda los grupos en el catálogo, con las carpetas. Sin `action` los lee; con `create`, `rename`, `delete` o `assign` los cambia.
  - Un grupo es `{id, name, repos}`, y los repos van por su clave, así que el grupo los sigue a otra carpeta o máquina.
  - Ningún repo entra solo, y un repo está en un grupo a lo sumo.
  - Al borrar un grupo, sus repos vuelven a «Sin grupo».
  - El inventario dice el `group` de cada repo.
- **En la vista:**
  - Cada grupo va con su resumen («3 repos · 1 por bajar»), en el orden en que se crearon, y al final «Sin grupo».
  - El menú de un repo (clic derecho) lo mueve a un grupo, a uno nuevo o lo quita del suyo.
  - «Nuevo grupo…» muestra aparte, como sugerencia y sin marcar, los repos sin grupo de la misma carpeta o del mismo dueño en el remoto que los elegidos.
- **En Inicio:** un panel de flujo «Código» lista los repos por bajar o por subir, con su botón (↓ sólo fast-forward, ↑ sin force). Uno divergido lleva a Proyectos → Código. Como el resto de Inicio, sin pendientes se va a la línea «Al día».
  - Es un panel y no un chip de «Poner al día»: así subir o bajar es siempre un clic de la persona y no entra en la tanda.
- **Pasada diaria:** nüün la hace al abrir y al despertar la Mac, como mucho una vez al día. Trae todos los repos y, si hay algo por subir o bajar, avisa con una notificación (nu9ve-notifications-v1, sólo con nüün en segundo plano).
  - Con nüün cerrada no hay pasada: queda como la recomendación de abajo, para el agente.

**C4, cómo quedó (17 dic).**

- **Motor, `code_project_changes`:** lista cada ruta sin commit (preparada, sin preparar, sin rastrear o en conflicto) con `secret_like`. Lee `git status --porcelain=v2 -z`, así que los nombres con espacios o acentos salen bien.
- **Motor, `code_project_commit {path, message, files, allow_secrets?}`:** hace `git add -A -- <rutas>` y `git commit --only`, así que sólo entra lo elegido y lo demás preparado se queda preparado.
  - En un renombre se incluye también la ruta original.
  - Usa la identidad de git, los hooks y la firma de la persona. No hace amend, no sube y no resetea nada.
  - Rechaza antes de llamar a git: una ruta que no tiene cambios, un repo en conflicto, o algo que parece un secreto (`.env`, llaves, `.pem`, `credentials.json`…) sin `allow_secrets`.
- **App:** «Hacer commit…» sale en la tarjeta cuando hay cambios y no hay conflicto. La hoja lista los cambios y marca lo ya preparado, o si no hay nada preparado, todo lo que no parece secreto.
  - Lo que parece secreto lleva una advertencia y pide un «sí» explícito.
  - Si git falla (un hook, la firma), su mensaje queda en la hoja.
- **S5 y R4:** no se tocaron. En inner-core esperan K4 y sus fases previas; la tarjeta es donde llegarán.

**Pruebas:** con repos de prueba creados en carpetas temporales (un remoto `--bare` local, ramas adelante, atrás y divergidas, cambios sin commit) y nunca con los repos reales del usuario. Fixtures con `git init` en `tempdir`.

**Revisión del 18 dic** ([UX §7](ux-review-2026-12-17.md#7-revisión-de-la-build-bf7342de35c7-18-dic)).

- **Fase 1:** la lista se ordena por el último commit por omisión, con «Pendientes primero» y «Nombre». Con cambios sin commit, la acción es «Commit…» antes que subir (`CodeProjects.step`), también en el panel de Inicio.
- **Fase 2, lo que se acumula en cada repo,** aparte de su estado de git:
  - **Builds viejas,** con su única acción. `code_projects_accumulations` (sólo lectura) agrupa por repo el último escaneo de Acumulados; las builds viejas son la selección `previous_builds` dentro del repo: todas las de cada `dist/` o `build/` menos la más reciente ([Acumulados](storage-map.md#acumulados)). «N builds viejas» en la tarjeta abre la revisión de Acumulados sólo con esas (`storage_accumulations_release_plan` con sus `ids`): se miden otra vez, se confirman y van a la Papelera con recibo. La última build se queda, para seguir desarrollando.
  - **Lo demás, sólo nombrado:** el resto del escaneo por tipo (`node_modules`, `target/`, `.git`…, con «en uso» si se movió en los últimos 14 días), las ramas que sólo están en esta Mac (sin upstream o con el upstream borrado, sin contar la actual: `local_branches` en `code_projects`) y los worktrees aparte (`worktrees.extra`, y `prunable` los que ya no tienen carpeta). Nada de esto se borra desde aquí.
  - La lista dice de cuándo es el escaneo y lleva a Acumulados para repetirlo. Sin escaneo, las tarjetas no muestran acumulados.

**C5, tras usar la build (26 dic, en código).**

- **Hoja de commit:** «Commit» deja el commit en esta Mac; «Commit y subir» (⌘⇧⏎) además lo sube, o publica la rama si no tiene upstream. Si el commit queda hecho y la subida falla, la hoja lo dice y ofrece «Volver a subir». Con commits por bajar, subir se apaga y dice por qué.
- **`.gitignore`:** en lo que git no rastrea, un botón al final de la fila (o clic derecho) agrega el archivo, cualquiera de sus carpetas o su extensión. `code_project_ignore {path, kind, target}` añade una línea al final, no repite, respeta los finales de línea y rechaza lo ya rastreado, porque ignorarlo no haría nada.
- **Barra de Código:** filtros con el skin de la app; ordenar, nuevo grupo, actualizar todo y carpetas son íconos cuadrados que no se aplastan.

## 7. Lo que decidió el usuario

El 17 dic, sobre las preguntas de la [revisión §6](ux-review-2026-12-17.md#6-lo-que-decidió-el-usuario):

- **Los repos están en carpetas distintas** y hay que tomarlos todos en cuenta: la carpeta no agrupa ni decide.
- **Los grupos se hacen desde cero.** Nada entra a un grupo por omisión; al crear uno, nüün sólo sugiere.
- **Fetch:** cada 15 minutos con la vista abierta, para probar; en segundo plano, una vez al día si pasó un día sin preguntar, con avisos de lo pendiente.
- **Sin terminal en el camino normal.** Primero el estado y lo que se puede hacer (pull, push); la terminal o el editor, sólo para lo que nüün no resuelve.

**Abierto, técnico:** con nüün cerrada, ¿quién hace la pasada diaria? Recomendación: al principio, nüün al abrir o al despertar la Mac, si pasó un día; después, el agente (que ya corre como LaunchAgent) como tarea programada, cuando el core tenga cómo despertar el host de fondo de una app ([proyectos y flujos](https://github.com/nu9ve/inner-core/blob/main/docs/projects-pages-flows-next.md)).

## 8. Hacia Navi y las otras máquinas

El usuario pidió el 17 dic ver desde el celular los proyectos de cada máquina y actuar sobre ellos. El diseño de la suite está en [Proyectos en Navi](https://github.com/nu9ve/inner-core/blob/main/docs/proyectos-en-navi-next.md) (propuesta, sin código). Lo que le toca a nüün:

- **P1b · la foto, en código (18 dic, core `258458e`).** El contrato es [`nu9ve-projects-v1`](../../vendor/nu9ve-core/contracts/nu9ve-projects-v1.md).
  - **Motor, `code_projects_snapshot`:** arma `nu9ve-projects-snapshot/1` desde el inventario, sin red y sin tocar los repos. Por repo lleva `id`, `name`, `service`, `key`, `group` (su nombre), `branch`, `state`, `ahead`, `behind`, `changes`, `conflicts`, `last_commit {at, subject}` y `last_fetch`. Sin `media` por ahora.
  - **La clave y el servicio salen del `remote_key` del crate `nu9ve-projects`,** no del de nüün: el inventario y los grupos siguen con el suyo. Así `ssh.github.com` se junta con `github.com`, y un host sin punto, una unidad de Windows o un tramo vacío no tienen clave (`service: local`).
  - **El `id` es aleatorio y se guarda** en el catálogo por carpeta (`code-projects-snapshot-ids`), así que no se deriva de la ruta y se mantiene entre fotos. Es lo único que el método escribe.
  - **El nombre** es el último tramo de la clave cuando la hay; sin clave, el de la carpeta, que es como nüün lo muestra.
  - **No lleva** rutas, la URL del remoto, nombres de archivo ni diffs. Antes de responder, la foto pasa el validador del crate; si no pasa, es un error (`invalid_snapshot`), nunca una foto a medias. Sin `device.json` responde `device_unavailable`.
  - **Orden:** por grupo, en el orden en que se crearon, y al final «Sin grupo»; dentro, por nombre.
  - **Ajustes › Cuenta › «Publicar mis proyectos»:** sólo esta Mac, apagado por omisión, y sólo con la llave de los archivos en esta Mac. Encendido, nüün entrega la foto al agente cuando cambia el inventario (como mucho una vez por minuto; una foto igual salvo `taken_at` no se repite) y en la pasada diaria de C3, aunque no cambie. Apagado, no se arma ni se entrega nada. Quien publica es el agente, no nüün.
  - **La entrega** (core `dc90120`, agente 0.14.0, `cloud_v1` 0.13, [agente §5.4](../../vendor/nu9ve-core/contracts/nu9ve-agent-v1.md#54-lo-que-publica-esta-máquina-cloud_v1-013)) va detrás de `ProjectsDelivery` (NuunCore) y usa `setDocPublishing`, `publishDoc` y `publishState` de `Nu9veAccount` con `AccountClient.projectsSnapshot`. `waiting` no es un error: el agente la publica sola al terminar su minuto, y Ajustes dice cuándo. La pasada diaria siempre llama `publishDoc`, porque el turno del agente vive en su memoria. Si el agente responde `not_enabled` con el interruptor encendido aquí, nüün se lo vuelve a decir una vez. El agente rechaza una foto que no pase el validador o que nombre otra máquina (`invalid_params`); la foto lleva el `device_id` del mismo `device.json`. Un agente anterior a 0.14 responde `unknown_method` y el interruptor queda apagado.
- **P2 · los pedidos:** nüün atiende los pedidos que llegan de Navi como réplicas (`x-navi.request`): `code.refresh`, `code.pull` y `code.push`.
  - Usa los mismos métodos de C2, sólo si la acción está en la lista de permitidos de esta Mac, y deja un registro de cada pedido.
  - `pull` y `push` se confirman en la Mac con un aviso de nüün (repo, acción y dispositivo de origen); `refresh` puede ir sin confirmar. Cada pedido caduca a los 10 minutos.
  - Responde con un elemento `x-nuun.request_result` en `items/nuun/`, ligado al pedido.
  - `code.commit` nunca se ejecuta solo: el pedido abre la hoja de commit de C4 para que la persona elija las rutas. Es también lo que hace, por ahora, «Abrir sesión» de la maqueta de Navi.

Para verla en Navi hace falta instalar nüün con el agente 0.14, la prueba de K4 entre la M1 y la M4 y la vista de Navi (P1d). P2 ya tiene la pregunta 141 decidida y espera a P1.

**Lo que decidió la sesión de Navi (17 dic)** ([§9 del diseño](https://github.com/nu9ve/inner-core/blob/main/docs/proyectos-en-navi-next.md#9-lo-abierto)): no hay enlace local entre Navi y nüün para esto. La foto va sólo por la nube y Navi la muestra en su pantalla Equipos, que ya tiene una maqueta DEMO. Las luces del iPhone tampoco pasan por la Mac: Navi busca los Kasa solo en su subred, y el directorio del hogar que nüün podría pasarle queda como complemento ([luces](home-lights.md#equipos-del-hogar-para-navi-propuesta-2026-12-17)). Lo único que toca a nüün de la pregunta 139 es que, si se retira Navi Notas en la Mac, Ajustes › Cuenta queda como el lugar para crear la llave y aprobar el teléfono.
