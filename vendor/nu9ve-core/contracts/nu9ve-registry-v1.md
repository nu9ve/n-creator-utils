# Registro de motores v1

Estado: **vigente** desde el 2026-12-04. Cambia sólo por versión. Define cómo un motor que corre se anuncia a los demás procesos del mismo usuario, para que un cliente de la suite (hoy `nu9ve mcp`, [diseño](../docs/suite-mcp.md)) sepa qué apps están abiertas y cómo hablarles sin adivinar rutas. Nace de nove data-hub §6 y de lo que nove ya hace para publicar su pipe (`runtime/ipc-pipe.json`, [motor §9](nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario)). Ejemplos: [`data/registry-examples-v1.json`](../data/registry-examples-v1.json). Versión menor del 2026-11-28: las apps instaladas que no corren y cómo se lanza su motor ([§10](#10-apps-instaladas-versión-menor-del-2026-11-28)).

**Debe** es obligatorio. **Conviene** es lo recomendado. «Motor» y «cliente» como en [`nu9ve-engine-v1`](nu9ve-engine-v1.md). «Registro» es el archivo de un motor; «carpeta», donde viven todos.

## 0. Para qué y para qué no

- **Para** descubrir: qué app tiene su motor vivo, por dónde se le habla, qué versión y qué capacidades tiene.
- **No** es un canal: nada se pide ni se responde por el registro. Se habla con el motor por su transporte, con las reglas y comprobaciones de [`nu9ve-engine-v1`](nu9ve-engine-v1.md).
- **No** arranca motores por su cuenta. Un cliente que no encuentra un registro vivo dice que la app no está abierta, como ya pide [MCP v1 §0](nu9ve-mcp-v1.md#0-principios). Desde la versión menor del 2026-11-28, un cliente que **necesita** el motor de otra app (no `nu9ve mcp`) puede lanzarlo como su hijo si la app está instalada: lo dice la §10.
- **No** sustituye lo que cada app publica dentro de su raíz privada (nove `runtime/ipc-pipe.json`): eso sigue para sus propios clientes. El registro es la copia pública para la suite, del mismo usuario.

## 1. Dónde

| Sistema | Carpeta |
| --- | --- |
| macOS | `~/Library/Application Support/nu9ve/engines/` |
| Windows | `%LOCALAPPDATA%\nu9ve\engines\` |

- **Debe:** la variable `NU9VE_ENGINES_DIR` (ruta absoluta) reemplaza la carpeta, para el motor y para el cliente. Las pruebas y la QA la usan **siempre**: un motor con raíz de QA (`<APP>_QA_ROOT` o similar) **no debe** escribir en la carpeta de la persona. Si la variable no es absoluta, el motor no se registra y el cliente no lee nada.
- **Debe:** con `NU9VE_AGENT_DIR` puesta ([agente §1](nu9ve-agent-v1.md#1-dónde)) y sin `NU9VE_ENGINES_DIR`, tampoco hay carpeta, con cualquier valor: la de la persona es de otro agente. Vale para todo proceso con ese entorno: el agente y todas sus órdenes, `nu9ve mcp`, los motores y los clientes. El agente sirve sin registrarse y lo dice en su registro de actividad.
- **Debe** en Windows: una app MSIX escribe la carpeta **sin virtualizar**, igual que su biblioteca ([Windows §9](windows-app-v1.md#9-paquete-y-distribución), `unvirtualizedResources`). Si no, el archivo queda en la copia privada del paquete y ningún otro proceso lo ve. Sin probar todavía en un paquete real (§9).
- Otros sistemas: sin carpeta en v1. Ninguna app de la suite corre ahí.

## 2. Archivo

Un archivo por app: `<app>.json`, con `<app>` que cumple `^[a-z][a-z0-9-]{0,31}$` y es el **nombre corto de la app en minúsculas y sin acentos** (`nove`, `nuun`, `clipper`). Es el mismo que va en el prefijo de sus herramientas en `nu9ve mcp`.

```json
{
  "contract": "nu9ve-registry/1",
  "app": "nove",
  "app_version": "0.12.0",
  "pid": 4242,
  "process_start_us": 1795100645123456,
  "transport": {"kind": "unix", "path": "/Users/ana/Library/Application Support/nove-development/engine/runtime/ipc"},
  "engine": {"contract": "nu9ve-engine/1", "protocol": "nove/1", "engine": "rust", "version": "0.12.0"},
  "capabilities": ["data_catalog_v1", "mcp_tools_v1"],
  "written_at": "2026-11-19T15:04:05Z"
}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `contract` | Sí | `"nu9ve-registry/1"` |
| `app` | Sí | Igual al nombre del archivo sin `.json` |
| `app_version` | Sí | La versión de la app que lanzó el motor (la de su «Acerca de») |
| `pid` | Sí | El proceso que **sirve** el transporte (el motor, no la app), entero entre 1 y 2^32 − 1 |
| `process_start_us` | Sí | Cuándo empezó ese proceso, en microsegundos desde 1970 UTC, **leído del sistema** (§4), nunca del reloj del motor al arrancar |
| `transport` | Sí | §3 |
| `engine` | Sí | `contract`, `protocol`, `engine` y `version` copiados de su `engine_info` ([motor §4](nu9ve-engine-v1.md#4-engine_info)) |
| `capabilities` | Sí | Las de su `engine_info`, tal cual. Puede ir vacío. Las que lee la suite: `data_catalog_v1` ([`nu9ve-data-v1`](nu9ve-data-v1.md)), `mcp_tools_v1` ([diseño](../docs/suite-mcp.md#4-herramientas-de-cada-app)) |
| `written_at` | Sí | Cuándo se escribió, RFC 3339 en UTC con `Z`. Sólo para personas: la vida la decide §4 |

- **Debe:** UTF-8 sin BOM, un objeto JSON, como mucho **16 KiB**. Todos los enteros caben en 2^53 − 1.
- **Debe** al cliente: ignorar campos de primer nivel que no conoce; tratar como inválido (§5) un registro al que le falta uno de la tabla o lo trae de otro tipo.
- **No debe:** secretos, tokens, la ruta de la biblioteca de la persona más allá de lo que exige el transporte, ni datos de sus proyectos. El registro dice que la app está abierta y cómo llamarla; nada más.
- **Conviene:** `library` (cadena corta: `personal`, `development`) cuando la app tiene varias bibliotecas, para que la persona sepa cuál está abierta. No cambia cómo se le habla.
- **Versión menor del 2026-11-25:** `profile_id` (opcional) es el perfil de [`nu9ve-profile-v1`](nu9ve-profile-v1.md#2-archivo) de la biblioteca que sirve el motor (`^[a-z0-9][a-z0-9-]{0,31}$`). Falta = el motor no tiene perfil. Un valor que no es una cadena con esa forma hace inválido el registro (`bad_profile_id`). Un cliente anterior lo ignora, como cualquier campo que no conoce. El registro dice el id, nunca la ruta de la biblioteca del perfil.

## 3. Transporte

El de [motor §1](nu9ve-engine-v1.md#1-transporte) en modo **marcos, un marco por conexión**, que es lo único que un proceso ajeno puede usar (stdio es del padre).

| `kind` | Campos | Comprobaciones antes de enviar ([motor §9](nu9ve-engine-v1.md#9-seguridad-sólo-local-sólo-el-usuario)) |
| --- | --- | --- |
| `unix` | `path`: ruta absoluta del socket | `lstat`: es un socket, del usuario actual, `mode & 0o077 == 0`; tras conectar, el uid del par es el del usuario |
| `pipe` | `name`: `\\.\pipe\<nombre>` | El servidor del pipe es el proceso `pid` del registro y es del usuario actual |

- **Debe:** un motor que sólo habla por stdio con su app (nüün `rpc-serve`, Clipper `serve`) **no se registra** hasta que sirva un socket o un pipe con esas reglas. El registro no inventa otro canal.
- **Debe** al cliente: un `kind` desconocido hace inválido el registro (§5); no se intenta otro.

## 4. Vida: pid con hora de inicio

Un pid se reutiliza. Por eso un registro está **vivo** sólo si, en este momento:

1. existe un proceso con ese `pid`;
2. es del usuario actual;
3. su hora de inicio, leída del sistema y truncada a microsegundos, es **igual** a `process_start_us`.

Si falla una, el registro está **viejo** y se ignora: la app no está abierta.

| Sistema | Hora de inicio del proceso |
| --- | --- |
| macOS | `proc_pidinfo(pid, PROC_PIDTBSDINFO)`: `pbi_start_tvsec * 1_000_000 + pbi_start_tvusec` |
| Windows | `GetProcessTimes`: `CreationTime` (FILETIME, 100 ns desde 1601) → `(ft − 116444736000000000) / 10` |

- **Debe:** el motor obtiene su propia hora con la **misma** llamada que el cliente usará, sobre su propio pid. Así la igualdad es exacta, sin tolerancia.
- **Debe:** el cliente comprueba la vida **cada vez** que va a usar un registro, no una vez al arrancar: el motor puede haberse ido entre dos llamadas.
- Pasar la vida no prueba quién es el proceso, sólo que es el mismo que escribió el archivo. Lo que prueba el canal es §3.

## 5. Escribir, reemplazar, borrar

El motor:

- **Debe:** escribir su registro cuando **ya acepta conexiones** en su transporte, no antes. Escribe con [`nu9ve-fs`](nu9ve-fs-v1.md) (temporal hermano y rename; durabilidad `Plain` basta), crea la carpeta si falta y la deja `0700` en macOS. El archivo, `0600`. En Windows, carpeta y archivo heredan la DACL del perfil del usuario.
- **Debe:** si ya hay un `<app>.json` **vivo** de otro proceso, no lo pisa: no se registra y lo dice en su registro local. Hay a lo más un motor registrado por app. Si está viejo o es inválido, lo reemplaza.
- **Debe:** al salir de forma ordenada, borrar su registro **sólo si** el archivo sigue siendo suyo (mismo `pid` y `process_start_us`). Otro motor pudo haberlo reemplazado.
- **Debe:** reescribirlo si cambia algo de lo que publica (otro socket). Nunca deja un registro que no corresponde a lo que sirve.
- Si el motor muere sin limpiar, el registro queda y §4 lo declara viejo.

El cliente:

- **Debe:** antes de leer, comprobar en macOS que la carpeta es del usuario y sin permisos de grupo ni otros, y que el archivo es regular (no enlace), del usuario y con `mode & 0o077 == 0`. Si no, lo ignora y no sigue enlaces.
- **Debe:** leer con tope (16 KiB) antes de interpretar JSON.
- **No debe:** borrar registros. Un registro viejo lo reemplaza el siguiente motor de esa app; borrarlo desde fuera compite con un motor que lo está escribiendo.
- **Debe:** listar sólo archivos `*.json` cuyo nombre cumple §2; los temporales y lo demás se ignoran.

## 6. Qué ve el cliente

Por cada `<app>.json`, uno de cuatro estados, que es lo que dicen las herramientas de la suite («nove no está abierto»):

| Estado | Cuándo |
| --- | --- |
| `live` | Válido (§2, §3) y vivo (§4) |
| `stale` | Válido, pero el proceso no existe, es de otro usuario o tiene otra hora de inicio |
| `invalid` | No se pudo leer, pasa de 16 KiB, no es JSON, le falta un campo, el `app` no coincide con el archivo, `contract` o `transport.kind` desconocidos, `profile_id` mal formado, o permisos inseguros |
| (ausente) | No hay archivo: la app nunca se abrió o salió en orden |

- **Debe:** un `contract` con otro mayor (`nu9ve-registry/2`) es `invalid` para un cliente v1. Un motor v2 que quiera seguir visible para clientes v1 escribe v1.
- Después de `live`, el cliente igual pide `engine_info` antes de usar el motor ([motor §4](nu9ve-engine-v1.md#4-engine_info)): el registro dice cómo llegar, el motor dice qué es.

## 7. Ejemplos

[`data/registry-examples-v1.json`](../data/registry-examples-v1.json): registros válidos e inválidos con su motivo (también con `profile_id`), la vida contra una tabla de procesos (pid ausente, pid reutilizado, otro usuario), la conversión de la hora de inicio en Windows y, desde el 2026-11-28, las anotaciones de apps instaladas (§10) con su motivo y la línea de comando que sale de cada una. `python3 -I scripts/registry-examples.py --check` comprueba el archivo contra una implementación de referencia de §2 a §6.

## 8. Adopción

- **Rust:** `nu9ve_ipc::registry`. El motor: `Record::for_current_process` y `Registration` (escribe, no pisa uno vivo y borra sólo si es suyo). El cliente: `read_entry`, `scan` e `is_live`.
- **Swift:** `Nu9veRegistry`, sólo el motor: `EngineRegistration` escribe el registro de §2 a §5 con la hora de `EngineProcess.info` (§4), y `EngineHost` sirve un `EngineServer` de `Nu9veEngine` por su socket y lo registra ([`swift/README.md`](../swift/README.md#nu9veregistry-el-registro-del-motor-vivo)). No hay lector de Swift: un cliente de Swift lanza el motor instalado (§10.3).

## 9. Decisiones abiertas

1. **Windows sin probar.** La carpeta sin virtualizar desde una app MSIX y la hora de inicio con `GetProcessTimes` están escritas, no probadas en un paquete real. Lo prueba la primera app que se registre en Windows (nove).
2. **Una instancia por app.** Dos bibliotecas abiertas de la misma app no se registran a la vez (§5). Si hace falta, sería un `<app>~<instancia>.json` en una versión menor.

## 10. Apps instaladas (versión menor del 2026-11-28)

Decisión del usuario del 2026-11-28: **el motor de otra app se encuentra por el registro, no por el checkout de su código**. Lo esperaban Clipper (el worker de nüün), Kyū (su N2), Stalker (`nuun-engine` de la app instalada) y nüün (su F5 g). Hasta aquí el registro sólo tenía motores vivos; esta sección anota también la app **instalada que no corre** y dice cómo se lanza su motor sin ejecutar «un comando leído de un archivo» (decisión del 2026-11-19, [`nu9ve mcp` §4](../docs/suite-mcp.md#4-herramientas-de-cada-app)). Un cliente anterior no cambia: es otra carpeta.

### 10.1 Dónde y qué

| Sistema | Carpeta |
| --- | --- |
| macOS | `~/Library/Application Support/nu9ve/installed/` |
| Windows | `%LOCALAPPDATA%\nu9ve\installed\` |

- **Debe:** `NU9VE_INSTALLED_DIR` (ruta absoluta) reemplaza la carpeta, como `NU9VE_ENGINES_DIR` en §1, con las mismas reglas: la QA la usa siempre, y una ruta relativa, o `NU9VE_AGENT_DIR` sin ella, apaga la carpeta.
- Un archivo por app, `<app>.json`, con el nombre de §2 y los permisos de §5 (carpeta `0700`, archivo `0600`, regular, del usuario). Como mucho 16 KiB.

```json
{
  "contract": "nu9ve-installed/1",
  "app": "nuun",
  "app_version": "0.40.0",
  "bundle": "/Users/ana/Applications/nuun.app",
  "engine": "Contents/Resources/backend/nuun-engine",
  "serve": "lines",
  "profile_arg": true,
  "team_id": "CL6T53DD56",
  "written_at": "2026-11-28T18:00:00Z",
  "color": "cyan"
}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `contract` | Sí | `"nu9ve-installed/1"` |
| `app` | Sí | Igual al nombre del archivo sin `.json` (§2) |
| `app_version` | Sí | La versión de su «Acerca de»: 1 a 64 caracteres, sin caracteres de control |
| `bundle` | Sí | Ruta **absoluta** de la app instalada (el `.app` en macOS, la carpeta del paquete en Windows), hasta 1024 caracteres, sin caracteres de control ni componentes `.` o `..` |
| `engine` | Sí | Ruta **relativa** del ejecutable del motor **dentro** de `bundle`, con `/` como separador, hasta 512 caracteres, sin componentes vacíos, `.` ni `..`, sin `\` y sin caracteres de control |
| `serve` | Sí | `lines` o `frames`: el modo de [motor §1](nu9ve-engine-v1.md#1-transporte) en que el motor habla por stdin y stdout cuando se lanza con `serve` (§10.3) |
| `profile_arg` | Sí | `true` si el motor acepta `--profile <profile_id>` ([`nu9ve-profile-v1`](nu9ve-profile-v1.md)) |
| `team_id` | Sí | Quién firmó la app, o `null` si va firmada ad hoc o sin firmar. En macOS, el identificador de equipo (`^[A-Z0-9]{10}$`); en Windows, el del editor (`^[0-9a-hjkmnp-tv-z]{13}$`, §10.6) |
| `written_at` | Sí | RFC 3339 en UTC con `Z` |
| `color` | No | El color propio de la app, uno de los nueve de [mapa §2](nu9ve-controller-map-v1.md#2-luces-que-pide-una-app) (`red`, `orange`, `yellow`, `green`, `cyan`, `blue`, `purple`, `pink`, `white`), para lo que muestra la app entre otras: la página de la suite la pinta con él ([surface §12.4](nu9ve-surface-v1.md#124-luces)). Lo elige la app, distinto del de las demás; la persona lo cambia en cada mapeo. Uno que no es de los nueve se ignora, no el archivo. Versión menor del 2026-12-14 |
| `open` | No | Sólo en Windows y fuera de un paquete (NSIS, una carpeta): el ejecutable que abre la app, relativo a `bundle` y con las reglas de `engine`. Lo usa quien abre la app sin ser ella, como la página de la suite ([surface §12.2](nu9ve-surface-v1.md#122-dónde-y-cómo-se-configura)). Un paquete no lo lleva: lo dice su manifiesto. Uno que no cumple se ignora, no el archivo. Versión menor del 2026-12-24 |

- **Debe** al cliente: ignorar campos que no conoce. El primer problema da su código, en este orden: `unsafe_permissions`, `too_large`, `not_json`, `not_object`, `missing_field`/`wrong_type` (en el orden de la tabla), `unknown_contract`, `bad_app`, `app_mismatch`, `bad_version`, `bad_bundle`, `bad_engine`, `bad_serve`, `bad_team_id`, `bad_time`.
- **No debe:** argumentos, variables de entorno, ni nada que se ejecute tal cual. El archivo dice **dónde** está la app; qué se ejecuta lo dice este contrato.

### 10.2 Quién escribe

- **Debe:** la app la escribe ella misma **cada vez que arranca desde su bundle instalado**, si algo cambió (fuera de `written_at`). Es la app, no su motor: sólo ella sabe dónde está su bundle. Su instalador puede escribirla también.
- **Debe:** una build de desarrollo (Xcode, `swift run`, una carpeta de build) o una app con raíz de QA escribe **sólo** en un `NU9VE_INSTALLED_DIR` explícito. Si no, una build de prueba robaría el lugar de la instalada.
- **Conviene:** contar como instalada una app `.app` que está justo dentro de `/Applications` o `~/Applications`, o una carpeta más abajo. Así lo hace `Nu9veRegistry`; una herramienta dentro de otra app (el ejecutor de pruebas de Xcode) no cuenta.
- **Debe:** escribe como §5, con [`nu9ve-fs`](nu9ve-fs-v1.md) (temporal hermano y rename), y pisa lo que haya: la última app que arrancó es la instalada (si hay dos copias, la que la persona abrió por última vez).
- **Debe:** `team_id` es el de la firma **de la app que corre**, leído del sistema (en macOS `SecCodeCopySelf` y `kSecCodeInfoTeamIdentifier`), nunca escrito a mano. En Windows, el final del nombre de familia de su paquete (`Package.Current.Id.PublisherId`).
- Nadie borra el archivo: si la persona borra la app, el cliente ve `bundle_missing` (§10.4) y dice que no está instalada.

### 10.3 Cómo se lanza

Un cliente que necesita el motor de `<app>`:

1. **Si hay un registro `live`** de esa app en `engines/` (§6) y sirve lo que necesita, usa ése por su socket o pipe. Un motor de más sobre la misma biblioteca es lo último.
2. **Si no**, lee `installed/<app>.json` y hace las comprobaciones de §10.4. Si pasan, lanza el motor **como su hijo**, con esta línea de comando y ninguna otra:

   ```text
   <bundle>/<engine> serve
   <bundle>/<engine> serve --profile <profile_id>      (sólo con profile_arg: true)
   ```

   - El ejecutable es la ruta ya resuelta de §10.4, no la del archivo.
   - `profile_id` lo da el cliente y cumple `^[a-z0-9][a-z0-9-]{0,31}$`. Pedir un perfil a un motor con `profile_arg: false` es `profile_unsupported`, y no se lanza: abrir otra biblioteca de la que se pidió es peor que no abrir.
   - Habla en el modo `serve` del archivo y empieza, como siempre, con `engine_info` ([motor §4](nu9ve-engine-v1.md#4-engine_info)): el archivo dice dónde, el motor dice qué es.
   - El hijo es del cliente: lo cierra cerrando stdin, con las reglas de vida y cancelación de [motor §8](nu9ve-engine-v1.md).
3. **Si no hay archivo**, la app no está instalada: `not_installed` (§10.5).

- **Debe** a la app que publica: su motor acepta `serve` en el modo que dice, y `--profile` si lo dice, y convive con el motor de su propia app abierta sobre la misma biblioteca (los candados son de la app).
- **No debe** el cliente: buscar en el `PATH`, en `/Applications` o `~/Applications` por su cuenta, ni en un checkout del código, como rodeo. La variable propia de cada app que apunta a un motor (`NUUN_ENGINE`, `CLIPPER_NU9VE`) sigue sólo para QA y desarrollo, y gana sobre esta sección.

### 10.4 Comprobaciones antes de lanzar

Cada vez, en este orden; la primera que falla da el motivo y no se lanza nada:

| Motivo | Qué se comprueba |
| --- | --- |
| `bundle_missing` | `bundle` existe y es una carpeta |
| `engine_missing` | `bundle/engine` existe |
| `engine_outside_bundle` | La ruta real del motor (sin enlaces) queda **dentro** de la ruta real de `bundle` |
| `engine_unsafe` | Es un archivo regular y ejecutable, de la persona o de `root`, y ni el grupo ni otros pueden escribirlo |
| `signature_invalid` | Con `team_id`: la firma de `bundle` es válida (en macOS, `SecStaticCodeCheckValidity` estricta, con sus recursos, que cubren el motor) |
| `team_mismatch` | Con `team_id`: la firma es de ese equipo (`anchor apple generic and certificate leaf[subject.OU] = "<team_id>"`) |

- En Windows, lo mismo con sus medios: [§10.6](#106-en-windows). Un `team_id` de otro sistema es `unsupported`.
- Con `team_id: null` no se mira la firma: la app va ad hoc. El cliente lanza igual y lo dice (`signed: false`), para que la interfaz pueda decir «sin firma».
- Estas comprobaciones no prueban quién escribió el archivo (cualquier proceso de la persona puede), igual que §4. Lo que evitan es ejecutar algo que no esté dentro de una app instalada, o una app firmada que alguien cambió.

### 10.5 Qué ve el cliente

| Estado | Cuándo | Qué dice |
| --- | --- | --- |
| `live` | §6 | Se habla con el motor abierto |
| `installed` | Archivo válido y §10.4 pasa | Se lanza el hijo de §10.3 |
| `rejected` | Archivo válido y §10.4 falla | `engine_rejected` con el motivo: «nüün está instalada, pero su motor no pasó la comprobación (`team_mismatch`)» |
| `invalid` | El archivo no cumple §10.1 | `engine_rejected` con el código del archivo |
| (ausente) | No hay archivo | `not_installed`: «nüün no está instalada» |

- **Debe:** `bundle_missing` se dice como `not_installed`: la app se borró o se movió y no ha vuelto a arrancar.
- `not_installed` y `engine_rejected` son códigos del cliente ([motor §7](nu9ve-engine-v1.md)), con `details.app` y, en el segundo, `details.reason`. Nunca la ruta: en un registro de errores, la ruta dice el nombre de la persona.

### 10.6 En Windows

Versión menor del 2026-12-24. Antes, `find` daba `unsupported` en Windows.

- **El editor.** Windows resume el asunto del certificado (`CN=…, O=…`) en 13 caracteres: el final del nombre de familia de un paquete. Es el mismo para un MSIX y para un ejecutable firmado con ese certificado, así que `team_id` vale para los dos.
- **La firma de un paquete (MSIX)** la comprueba Windows al instalarlo, y sólo el sistema escribe en su carpeta. `signature_invalid` si `bundle` no es la carpeta donde Windows lo tiene, o si se registró sin firmar (modo de desarrollador). Un paquete con el certificado de desarrollo cuenta como firmado: la persona confió en él para instalarlo.
- **La firma fuera de un paquete** es la Authenticode **del motor**, no la de la carpeta: Windows no firma carpetas. Se comprueba sin red, así que un certificado revocado sólo se nota si el sistema ya lo sabía.
- **`engine_unsafe`:** el motor es un `.exe`, de la persona, de los administradores o del sistema, y nadie más puede escribirlo según sus permisos. El de una carpeta creada en la raíz del disco suele heredar que cualquiera escriba.
- **La carpeta de un paquete cambia en cada actualización**, y la app sólo reescribe su archivo al arrancar. **Debe** el cliente, si `bundle` ya no está y su nombre es el de un paquete, buscar dónde está hoy ese mismo paquete.
- **Debe** la app empaquetada: declarar su motor con un alias en el manifiesto (`windows.appExecutionAlias`, uno propio por app). Sin él, Windows niega lanzarlo a cualquier programa de fuera del paquete (`ERROR_ACCESS_DENIED`), aunque se pueda leer. Con él se lanza por su ruta; el alias no hace falta.
- **Debe** la app escribir en el `%LOCALAPPDATA%` real: Windows puede dar a una app empaquetada una copia privada de una carpeta nueva, que nadie más ve. Su manifiesto pide datos sin virtualizar (`unvirtualizedResources`, [app de Windows](windows-app-v1.md)).

### 10.7 Implementaciones

- **Rust:** `nu9ve_ipc::installed` (`parse`, `read`, `publish`, `publish_with_color` y `publish_with`, `color`, `folder`, `find`, que da la línea de comando de §10.3, `verify_signature` y, en Windows, `opener` y `publisher_id`).
- **Swift:** `Nu9veRegistry` (`InstalledApps.publish(…, color:)` desde la propia app y `InstalledApps.find`, que da un `EngineConfiguration` de `Nu9veEngine`).
- **Una app sin motor en Rust** sirve su motor con el servidor de `Nu9veEngine` en Swift: su propio ejecutable con el argumento `serve`, que habla por stdin y stdout y empieza con `engine_info` como cualquier motor ([motor](nu9ve-engine-v1.md)).
- **Sin probar:** en Windows, una app fuera de un paquete firmada con un certificado de la suite: todavía no hay uno.
