# Mapa de la documentación

## Empieza aquí

| Si quieres… | Lee |
| --- | --- |
| Entender nüün en cinco minutos | [CONTEXT](CONTEXT.md) |
| Saber qué funciona hoy y con qué evidencia | [STATUS](STATUS.md) |
| Ver todas las features, su estado y dónde vive su código | [Features](features/README.md) |
| Saber qué sigue | [PLAN](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md) (en la bitácora, privada) |
| Instalar la app, registrar discos, operar y recuperar | [Operación](operations.md) |
| Cambiar código o retomar una sesión | [Desarrollo](development.md) y el [AGENTS](../AGENTS.md) de la raíz |
| Preparar una build para distribuir | [Gates de release](release.md) |

## Para quien instala (persona o agente)

1. Requisitos y la app: [operación › arranque](operations.md#arranque-desde-código) y [app de desarrollo](operations.md#app-de-desarrollo-y-launcher). Necesita macOS 15+, Swift 6.2+ y el toolchain de Rust fijado en `engine/rust-toolchain.toml`.
2. Instalar o actualizar: `python3 scripts/install_media_app.py`. Se niega si la app está abierta. La build anterior se guarda en `app-backups/`.
3. Registrar los discos y revisar un plan antes de aplicarlo: [operación](operations.md). Ninguna operación sobre media real se hace sin un plan revisado por la persona.
4. Las utilidades viejas (descargas, stems, `legacy-save`): [instalación base](installation.md), [comandos](commands.md) y [configuración](configuration.md).
5. Windows: [`native/windows`](../native/windows/README.md).

Un agente que ayude a instalar debe:
- seguir el [AGENTS](../AGENTS.md);
- no usar nunca tarjetas ni discos reales en pruebas;
- pedirle a la persona cada paso que toque su media.

## Cómo está armado

| Pieza | Qué hace | Dónde |
| --- | --- | --- |
| App de macOS | La ventana: Ingreso, Inicio, Biblioteca, Proyectos, Flujos, Ajustes | `native/Nuun` ([ventana](features/nuun-window.md)) |
| Motor en Rust | Planear, copiar, verificar, catálogo, CLI, RPC y MCP | `engine/` ([README](../engine/README.md), [módulos](modules.md)) |
| Recetas | Qué es cada tarjeta y a dónde va, como datos | `engine/crates/nuun-recipe` |
| Core compartido | Tema, shell de Mac, agente, MIDI, luces, elementos, volúmenes | copia fijada en `vendor/nu9ve-core/` (se edita en `nu9ve/core`) |
| Agente `nu9ve` | Corre en segundo plano: MIDI, luces, la cuenta y la nube | viene dentro de la app; contrato en el core |
| Otras apps | Stalker captura, Clipper edita, Atlas y nove trabajan con dron, Navi es el iPhone | [contratos](contracts/README.md) |

La arquitectura de media y la experiencia buscada están en [arquitectura](media-architecture.md) y [experiencia](media-experience.md). Son diseño: lo que ya existe lo dice STATUS.

## Contratos y suite

- [Contratos entre apps](contracts/README.md): qué acuerda nüün con Stalker, Clipper y Atlas, y qué está adoptado.
- Los contratos de la suite (tema, shell de macOS, agente, items, luces, MCP, avisos, Windows) están en la [copia fijada del core](../vendor/nu9ve-core/contracts). Se leen aquí y se cambian en `nu9ve/core`; después se vuelve a fijar la copia con `vendor/nu9ve-core/scripts/sync-core.sh` y el gate lo comprueba con `--check`.
- La coordinación de la suite (estado de cada app, decisiones, diseños entre repos) está en `nu9ve/inner-core`, que es privado. Con acceso, empieza por el `SUITE.local.md` de tu checkout.
- [Abrir nüün](open-source.md): licencia, aportes y lo que todavía es personal.

## Historia

- Las entregas de cada quincena, las corridas físicas y los cierres están en la [bitácora](https://github.com/nu9ve/bitacora/tree/main/apps/nuun/releases), que es privada.
- Las revisiones y auditorías cerradas también están en la bitácora, en [historia](https://github.com/nu9ve/bitacora/tree/main/apps/nuun/history): la auditoría inicial de media, la revisión de la app de octubre, el análisis de pasar a Rust, el retiro de Python, la validación Sony y el inventario de SONIDO.
- El importador anterior (`legacy-save`) sigue en el código: [importador histórico](importing.md).

## Cómo se mantiene

- **STATUS** es la foto de hoy. Al cerrar una entrega se actualiza la fila de su área y se agrega una línea en «Entregas recientes». El detalle va a la bitácora de la quincena.
- **Features** tiene una fila por feature. Una feature nueva agrega su fila y, si tiene diseño, su documento en `features/`.
- **Los contratos** dicen por separado qué está implementado de cada lado.
- **Lo fechado y lo personal va a la bitácora:** corridas con discos reales, inventarios, revisiones cerradas y builds.
- **El PLAN es el único plan.** No se escribe otro aquí.
