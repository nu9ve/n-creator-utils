# nu9ve-surface

El lado de la app de [`nu9ve-surface-v1`](../../contracts/nu9ve-surface-v1.md) en Rust: una app que maneja un controlador a través del agente `nu9ve` en vez de abrirlo ella. Hace lo mismo que `SurfaceClient` de `Nu9veSurface` en Swift, más los argumentos objeto (§4) y las páginas dentro de una app (§11, propuesta).

## Piezas

- **`Session`**, el protocolo sin sockets ni hilos. `hello` (con `features: ["object_arguments"]`), `update` (sólo los estados que cambiaron, y nada sin conexión), `set_catalog`, `effect`, `stop_effect` y `stop_all_effects` (un efecto se guarda siempre y va sólo a un agente que dibuja su `kind`), `focus`, `leave` (cada acción a `off` y los efectos fuera), `bye`, y `receive`, que dice qué significa un mensaje del agente (`Event`) y qué mandarle de vuelta: tras el `welcome`, los efectos que ese agente dibuja y los estados con objeto si los enruta. `lost` olvida la conexión; un efecto `once` que no terminó no se repite.
- **`Client`**, la conexión, por socket en Unix y por named pipe en Windows. `Client::start(config, session, aviso)` conecta si el agente está y, si no, deja a la app en `Mode::Direct`. Los avisos (`Notice::Mode` y `Notice::Event`) llegan en orden, en los hilos del cliente; el primero llega antes de que `start` vuelva. `Mode::Agent` llega **antes** de conectar: en ese aviso la app suelta el aparato (`blackout` y cerrar su puerto), y así el agente nunca pinta un aparato que la app sigue pintando. Si la conexión se cierra (`released`, un agente que se actualiza o se cae), `Mode::Waiting` y reintentos durante 2 s; después, `Mode::Direct` y la app abre el aparato. En modo directo el cliente espera al agente con kqueue, o con los avisos de cambio de Windows, sobre `runtime/` (o la carpeta más cercana que exista), sin temporizador. `leave(LEAVE_DELAY)` es la salida en orden de [§7.1](../../contracts/nu9ve-surface-v1.md#71-la-vida-del-aparato); `stop`, sólo `bye`. Soltar el `Client` es `stop`.
- **`trusted`** comprueba el socket con `lstat`: de este usuario, `0600` o más cerrado, nunca por un enlace (§2). En Windows lee el archivo que nombra el pipe y comprueba su contrato, su nombre y que su proceso siga vivo, sea de este usuario y tenga esa hora de inicio (§2.1). **`agent_folder`** es la carpeta del agente: `NU9VE_AGENT_DIR` (sólo absoluta) o, en macOS, `~/Library/Application Support/nu9ve/agent`, y en Windows `%LOCALAPPDATA%\nu9ve\agent`.
- **`pages`**: `Condition` (`when` y `unless`, un nombre o una lista), `PagedDeviceMap` (un aparato del mapa con `pages` y condiciones por mapeo) y `Pages` (qué página se muestra, `act` para `surface.page.next`, `surface.page.previous` y `surface.page.<id>`, que dan la vuelta, y `set_capabilities`, que pasa a la primera página que se muestra si la de ahora deja de cumplir). Mientras el agente no lleve páginas, `PagedDeviceMap::device_map(página, capacidades)` da el mapa plano de §6 que la app escribe en su `controllers/<perfil>/<app>.json` al cambiar de página.
- **`frame`**: 4 bytes big-endian más JSON, hasta 64 KiB.

## Uso

```rust
use nu9ve_surface::{ActionState, Client, Config, Event, Item, Mode, Notice, Session, State, agent_folder};

let session = Session::new("curado", None, vec![Item::trigger("deck.play_pause", "Play", "Deck")]);
let client = Client::start(Config::new(&agent_folder().unwrap()), session, move |notice| match notice {
    Notice::Mode(Mode::Agent) => grid.release(),       // blackout y cerrar el puerto, aquí mismo
    Notice::Mode(Mode::Direct) => grid.open(),         // forget: init y todo apagado
    Notice::Mode(Mode::Waiting) => {}                  // nada: ni el agente ni la app pintan
    Notice::Event(Event::Action(a)) => run(a),         // como si viniera del menú
    Notice::Event(_) => {}
});
client.update([State::new("deck.play_pause", ActionState::Active)]);
client.focus();                                        // al pasar al frente
// Al salir (menú, bandeja, SIGTERM, SIGINT): un solo camino.
client.leave(nu9ve_surface::LEAVE_DELAY);
```

Un argumento objeto (`State::new("deck.hot_cue", …).argument(Argument::Object(…))`) va sólo a un agente que dijo `object_arguments` (0.6.1 o después); a uno anterior no se le manda, porque lo leería como el estado sin argumento. `session(|s| s.object_arguments())` dice si lo enruta.

## Pruebas

`tests/session.rs` (el protocolo), `tests/client.rs` (un agente falso en una carpeta temporal: los modos, la espera de 2 s, el modo directo hasta que el agente aparece, aunque su carpeta no exista todavía, `leave` con su espera, un socket que otros alcanzan, un archivo que no nombra a un agente vivo, `stop`; corren en la Mac y en Windows) y las de `pages`. `nu9ve-mcp/tests/surface.rs` corre el cliente contra el agente real con un MIDI falso, de `hello` a `leave` con todos los pads apagados.

```bash
cd rust && cargo test -p nu9ve-surface && cargo test -p nu9ve-mcp --test surface
```

## Fijar

En `vendor/nu9ve-core.paths`: `rust/nu9ve-surface`, `rust/nu9ve-midi`, `rust/nu9ve-json`, `rust/nu9ve-ipc` y `rust/nu9ve-fs` (de `nu9ve-ipc`), con los `data/midi/` que ya pide `nu9ve-midi`.
