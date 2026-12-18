# Proyectos de una máquina v1

Estado: **borrador** (2026-12-18). Dice cómo una máquina describe sus proyectos de código, y opcionalmente de media, en **una foto**: `nu9ve-projects-snapshot/1`, un documento por máquina que se reemplaza entero y que otra máquina o un teléfono leen para mostrar qué hay y en qué estado, sin ver nada de la máquina que no haga falta. Ejemplos: [`data/projects-examples-v1.json`](../data/projects-examples-v1.json), escritos por la referencia `scripts/projects-examples.py`. En Rust, el crate `nu9ve-projects`; en Swift, `Nu9veProjects` (macOS e iOS).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Foto» es el documento. «Repo» es un repositorio de git de la persona en esa máquina. «Clave» es la del remoto de un repo (§3).

## 0. Para qué y para qué no

- **Para** que la persona vea desde otro equipo los repos de cada máquina con su estado (adelante, atrás, cambios, conflictos), y junte en una fila el mismo repo de varias máquinas por su clave.
- **No** dice cómo viaja ni cómo se cifra la foto: lo pone quien la publica. Si sale de la máquina, **debe** ir cifrada de punta a punta con una llave que el servicio no tiene (por ejemplo, [objeto sellado v1](nu9ve-sealed-v1.md)), y publicarse sólo si la persona lo activó para esa máquina.
- **No** es un inventario: no sirve para encontrar un repo en el disco ni para actuar sobre él. Pedir algo sobre un repo (traer, subir) es otro contrato, que nombra el repo por su `id` (§4.2).
- **No** es una historia: la foto nueva sustituye a la anterior. No hay lotes ni diferencias.

## 1. Papeles

| Quién | Qué hace |
| --- | --- |
| Quien arma la foto | Lee los repos de la máquina en sólo lectura y escribe el documento con lo de §4 y nada más |
| Quien la publica | Un solo escritor por máquina. La cifra, la publica si cambió y la persona lo activó |
| Quien la lee | Valida (§4), muestra cada repo bajo su máquina con la antigüedad de `taken_at` y junta las claves iguales de varias máquinas |

- **Debe:** quien arma la foto no hace red ni toma candados de git por armarla: los números son los del último fetch, y `last_fetch` dice cuándo fue.
- **Conviene** publicarla sólo cuando cambia, como mucho una vez por minuto, y una vez al día aunque no cambie, para que la antigüedad diga algo.

## 2. Qué no lleva

La foto sale de la máquina, así que **debe** llevar sólo lo que hace falta para la vista de §0:

- **Debe:** ninguna ruta local, ni completa ni parcial; ni el nombre de la carpeta cuando la persona no lo eligió como nombre; ni la URL del remoto (puede llevar credenciales y rutas); ni nombres de archivo; ni diffs; ni el texto de los cambios. Del último commit, sólo su hora y su asunto.
- **Debe:** un lector rechaza un repo con un campo `path`, `remote`, `url`, `files`, `diff` o `worktrees` (`forbidden_field`), aunque el resto sea válido. Es la equivocación más fácil: copiar el inventario de la máquina tal cual.
- **Debe:** el `id` de un repo (§4.2) no se deriva sólo de su ruta. Un hash de una ruta se adivina probando rutas comunes. Conviene un valor aleatorio que la máquina guarda por repo, o un HMAC de la ruta con un secreto que no sale de la máquina.

## 3. La clave de un repo

La clave junta el mismo repo de varias máquinas. Sale del remoto (`origin`, o el único que haya) y es `host/ruta` en minúsculas, sin esquema, usuario, credenciales, puerto, `.git` ni barras sobrantes: `git@github.com:Ana/Notas.git`, `https://github.com/ana/notas` y `ssh://git@ssh.github.com:443/ana/notas.git` dan las tres `github.com/ana/notas`.

**Debe** calcularse así, en este orden; si un paso no se cumple, el repo **no tiene clave**:

1. Se quitan los espacios, tabuladores y saltos de línea de los extremos.
2. Con `://`, el esquema (sin distinguir mayúsculas) es `https`, `http`, `ssh`, `git`, `git+ssh` o `ssh+git`; `file` y cualquier otro no tienen clave. Sin `://`, es la forma de scp (`usuario@host:ruta`) si hay `:` y lo de antes tiene dos caracteres o más y ninguna barra (`/` o `\`): una sola letra es una unidad de Windows (`C:\code`), y con barra es una ruta. Lo demás es una ruta local.
3. Se corta en el primer `?` o `#`. Lo que queda debe tener una `/` después del host.
4. El host es lo que hay después de la última `@` y antes de `:` o `/`, en minúsculas. Un host entre corchetes (IPv6) no tiene clave. `ssh.github.com` es `github.com` y `altssh.gitlab.com` es `gitlab.com` (el mismo servicio por el puerto 443). Debe ser un nombre DNS con al menos un punto: `localhost` o `servidor` no tienen clave, porque en otra máquina serían otro equipo.
5. La ruta pierde las `/` de los extremos y un `.git` final (y las `/` que queden antes), y pasa a minúsculas. Cada tramo entre `/` cumple `[a-z0-9._~-]+` y no es `.` ni `..`; un tramo vacío (`a//b`) no vale.
6. La clave es `host/ruta`, de 256 bytes como mucho.

- Minúsculas siempre, aunque algún servidor distinga mayúsculas: dos remotos que sólo difieren en eso se tratan como el mismo repo.
- Una clave válida es un punto fijo: calcular la clave de `https://<clave>` da la misma clave. Así la valida un lector (`bad_key`).

`service` dice de dónde es el remoto:

| `service` | Cuándo | `key` |
| --- | --- | --- |
| `github` | El host es `github.com` o termina en `.github.com` | Debe |
| `gitlab` | El host es `gitlab.com` o empieza con `gitlab.` | Debe |
| `other` | Cualquier otro host con clave | Debe |
| `local` | Tiene remoto, pero sin clave (una ruta, `file://`, un host sin punto) | No lleva |
| `none` | No tiene remoto | No lleva |

Un repo sin clave se muestra sólo bajo su máquina; nunca se junta con otro por el nombre.

## 4. La foto

```json
{
  "contract": "nu9ve-projects-snapshot/1",
  "device_id": "5577236d-8f1e-4c2b-9a3d-0e1f2a3b4c5d",
  "device_name": "M1",
  "taken_at": "2026-12-17T20:00:00Z",
  "code": [
    {
      "id": "a7Qe2",
      "key": "github.com/ana/notas",
      "name": "notas",
      "group": "Escritura",
      "service": "github",
      "branch": "main",
      "state": "ahead",
      "ahead": 2, "behind": 0, "changes": 3, "conflicts": 0,
      "last_commit": {"at": "2026-12-17T18:42:10Z", "subject": "Índice por fecha"},
      "last_fetch": "2026-12-17T19:55:00Z"
    }
  ],
  "media": [{"key": "terra", "name": "Terra", "stage": "editing", "pending": 4}]
}
```

### 4.1 El documento

| Campo | Qué | Regla |
| --- | --- | --- |
| `contract` | `"nu9ve-projects-snapshot/1"` | Debe. Otro valor: `unknown_contract` |
| `device_id` | El de [identidad de dispositivo v1](nu9ve-device-v1.md) | Debe. UUID 4 en minúsculas: `bad_device_id` |
| `device_name` | El nombre que la persona dio a la máquina | Debe. 1 a 64 caracteres sin controles: `bad_device_name` |
| `taken_at` | Cuándo se armó la foto | Debe. RFC 3339 en UTC con `Z`: `bad_taken_at` |
| `code` | Los repos (§4.2), en el orden en que la máquina los muestra | Debe. Puede ir vacío |
| `media` | Los proyectos de media (§4.4) | Puede faltar o ser `null` |

- Un archivo de 1 MiB como mucho (`too_large`), UTF-8 sin BOM (`bom`), un objeto JSON (`not_json`, `not_object`; `NaN` e `Infinity` no son JSON). A lo sumo 2000 repos y 2000 proyectos de media (`too_many`).
- Un campo que falta es `missing_field`; uno del tipo equivocado, `wrong_type`.
- **Debe:** un lector ignora los campos que no conoce, arriba y en cada entrada, salvo los de §2. Un escritor no agrega otros sin una versión menor de este contrato.
- «Caracteres» son puntos de código Unicode, y «controles» los de U+0000 a U+001F y de U+007F a U+009F.

### 4.2 Un repo

| Campo | Qué | Regla |
| --- | --- | --- |
| `id` | Lo nombra en esta máquina: estable mientras el repo exista, opaco (§2) | Debe. `[A-Za-z0-9_-]{1,64}` (`bad_id`), único en la foto (`duplicate_id`) |
| `name` | Cómo lo muestra la máquina | Debe. 1 a 128 caracteres sin controles, sin `/` ni `\` (`bad_name`) |
| `service` | §3 | Debe. Uno de la tabla de §3 (`bad_service`) |
| `key` | §3 | Con `github`, `gitlab` y `other` debe estar y ser una clave válida (`bad_key`); con `local` y `none` falta o es `null`. Una clave de otro servicio que el dicho es `bad_service` |
| `group` | El grupo en que la persona lo puso en esa máquina | Puede. 1 a 64 caracteres sin controles (`bad_group`) |
| `branch` | La rama actual | Puede. `null` con HEAD suelto o sin leer. 1 a 255 caracteres sin controles (`bad_branch`) |
| `state` | Lo primero que hay que decir (§4.3) | Debe (`bad_state`) |
| `ahead`, `behind` | Commits por subir y por traer respecto de su upstream, al último fetch | Debe. Enteros de 0 a 2^53−1 (`bad_count`) |
| `changes` | Archivos con cambios: preparados, sin preparar y sin seguimiento | Debe, igual |
| `conflicts` | Archivos en conflicto | Debe, igual |
| `last_commit` | `{"at": <RFC 3339 UTC>, "subject": <0 a 200 caracteres sin controles>}` | Puede. Falta en un repo sin commits (`bad_last_commit`). Quien arma la foto corta un asunto más largo |
| `last_fetch` | Cuándo se trajo por última vez | Puede. RFC 3339 UTC (`bad_last_fetch`) |

- La misma clave puede salir dos veces en una foto: dos clones del mismo remoto en la máquina. El `id` los distingue.
- `ahead`, `behind`, `changes` y `conflicts` se leen como números enteros de JSON: `2.0`, `"2"` y `true` son `wrong_type`.

### 4.3 El estado

`state` es uno de estos, y **debe** ser el primero que aplique, en este orden:

| `state` | Cuándo |
| --- | --- |
| `error` | No se pudo leer el repo. Los números no dicen nada (van en 0) |
| `conflict` | `conflicts` > 0 |
| `no_remote` | `service` es `none` y `changes` es 0 |
| `changes` | `service` es `none` y `changes` > 0 |
| `no_upstream` | La rama no sigue a una remota. `ahead` y `behind` en 0 |
| `diverged` | `ahead` > 0 y `behind` > 0 |
| `behind` | `behind` > 0 |
| `ahead` | `ahead` > 0 |
| `changes` | `changes` > 0 |
| `clean` | Nada de lo anterior |

- **Debe:** un lector rechaza un `state` que los números contradicen (`state_mismatch`). Salvo `error` y `no_upstream`, el estado se calcula de `conflicts`, `service`, `ahead`, `behind` y `changes`; `no_upstream` exige `service` distinto de `none`, sin conflictos y `ahead` y `behind` en 0.
- Así dos lectores muestran lo mismo aunque uno ordene por estado y otro por números.

### 4.4 Proyectos de media

Opcional. **Conviene** empezar sin `media`: no hay datos personales de media que cuidar y lo primero es el código.

| Campo | Qué | Regla |
| --- | --- | --- |
| `key` | El `project_key` de [catálogo de datos v1](nu9ve-data-v1.md) | Debe. `[a-z0-9-]{1,64}` (`bad_key`), único en la foto (`duplicate_key`) |
| `name` | Su título | Debe. 1 a 128 caracteres sin controles (`bad_name`) |
| `stage` | En qué etapa está, como la nombra la app | Debe. `[a-z][a-z0-9_]{0,31}` (`bad_stage`) |
| `pending` | Cuántas cosas esperan a la persona | Debe. Entero de 0 a 2^53−1 (`bad_count`) |

### 4.5 El problema de una foto

Un lector valida la foto entera antes de mostrar nada y da el **primer** problema, con dónde (`at`: `code/<i>` o `media/<i>`, `null` si es del documento):

1. Tamaño, BOM, JSON y objeto.
2. Los campos de §4.1, en el orden de la tabla: si están y su tipo; después `media`, si no es `null`, es una lista.
3. Sus valores, en el mismo orden; luego `too_many`.
4. Cada repo, en orden: que sea un objeto (`bad_entry`); §2; los campos obligatorios en el orden `id`, `name`, `service`, `state`, `ahead`, `behind`, `changes`, `conflicts` (si están y su tipo); el tipo de `key`, `group`, `branch`, `last_fetch` y `last_commit`; y los valores en el orden de la tabla de §4.2, con `state_mismatch` después de los números.
5. Cada proyecto de media, igual, con sus campos en el orden de §4.4.

- **Debe:** una foto con un problema no se muestra a medias: el lector sigue con la anterior de esa máquina, si la tiene, y dice que la nueva no se pudo leer.
- Los ejemplos dan, para cada foto, el problema y dónde. Las piezas de Rust y Swift los pasan igual.

## 5. Lo abierto

1. **Nombres de grupo entre máquinas.** Cada máquina tiene los suyos; si dos nombran distinto el mismo repo, el lector elige. Conviene el de la foto más reciente, hasta que haya una sincronización de grupos.
2. **Juntar varias fotos.** Cómo se agrupan por clave, el orden y qué se muestra de cada máquina es del lector. Si dos lectores llegan a hacerlo igual, entra aquí con sus ejemplos.
