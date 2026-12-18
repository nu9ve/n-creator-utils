# nüün

**Una multiherramienta para creadores:** organiza archivos, almacenamiento y pequeños flujos que conectan el trabajo creativo con sus herramientas y dispositivos.

nüün es la app de este repositorio, `n-creator-utils`. En macOS está en uso diario. La app nativa usa sólo el motor de Rust, sin Python de respaldo desde el 2026-11-27, y desde el 2026-11-29 el repositorio ya no tiene el motor de Python (`media/`). El [motor compartido en Rust](engine/README.md) es la base de macOS y Windows, con Linux en la ruta de trabajo. En Windows hay un cliente nativo ([`native/windows`](native/windows/README.md)) que lee discos con Rust. En Windows la ventana ya planea, respalda, pausa y reanuda con el motor de Rust (probado con carpetas locales en una raíz de QA; falta la corrida con una SD y un disco USB reales). Hoy su área más desarrollada es **media**: ingresar, respaldar y preparar video, audio, fotos y capturas para trabajar. También hay utilidades de línea de comandos para música y audio; a futuro, el proyecto puede crecer hacia dispositivos, iluminación y automatización.

> **En desarrollo.** El motor de media y la app tienen pruebas y una instalación local de desarrollo, pero aún faltan validación física, endurecimiento y distribución. Consulta el [estado actual](docs/STATUS.md) y los [requisitos para una release](docs/release.md).

<img src="docs/images/nuun-compacto.png" alt="Vista compacta de nüün en Flujo, con el respaldo en MEDIA, la copia para editar en EDICION y la limpieza de la tarjeta después de verificar" width="440">

*Entrada → Flujo → Resultado: destinos y plan juntos, con una autorización final para respaldar y liberar. Ventana nativa y datos ficticios.*

## Media y almacenamiento

Desde nüün o la CLI puedes revisar una fuente, asignar archivos a proyectos y preparar un plan antes de ejecutarlo. El flujo principal cubre:

- **Ingreso y respaldo:** copia a los destinos elegidos y verifica su contenido con SHA-256. La limpieza de la fuente sigue la política del plan y sólo ocurre después de verificar los destinos requeridos.
- **Copias de trabajo:** prepara material para edición en un SSD o registra una entrega pendiente desde el archivo. El respaldo sin copia de trabajo requiere una decisión explícita por operación.
- **Biblioteca y espacio:** consulta el catálogo, recupera o entrega archivos, revisa pendientes, ve qué ocupa cada disco y qué ya tiene copia, y prepara planes de liberación de espacio.
- **Capturas Stalker:** reúne sesiones finalizadas en una bandeja, conserva sus bundles completos y permite asignarlas a proyectos. La liberación del original depende de las verificaciones y de las dependencias de edición.

La app ofrece modos compacto, selección y completo con un ingreso en tres pantallas (Entrada → Flujo → Resultado), asignación por lotes, vista previa de archivos, biblioteca con proyectos, actividad y mapa de discos, y ajustes, en español e inglés. La CLI y la app usan el mismo motor de planificación y transferencia.

[Conocer la app](docs/features/nuun-window.md) · [Mapa del Launchpad](docs/features/save-all.md#resultado-en-el-launchpad--2026-12-01) · [Guía de uso y almacenamiento](docs/operations.md) · [Política de copias](docs/features/replication-policy.md)

## Notas, cuenta y proyectos de código

- **Bandeja y Notas rápidas:** las notas y enlaces de las apps de la suite en un solo lugar. Incluye las notas de voz de Stalker y las que llegan del iPhone por Navi, cifradas de punta a punta con la cuenta.
- **Proyectos de código:** tus repos de git, estén donde estén. Muestra si les falta subir o bajar; traer, bajar, subir y hacer commit es un clic, sin terminal para lo normal.
- **Hacia dónde va:** ver esos proyectos de cada máquina desde el celular y pedir acciones desde ahí ([diseño](docs/features/code-projects.md#8-hacia-navi-y-las-otras-máquinas)).

## Un ecosistema de herramientas

nüün se ocupa de almacenamiento y coordinación; cada herramienta conserva la responsabilidad de sus propios datos:

- **Stalker** graba sesiones y mantiene sus manifiestos. nüün puede descubrir y archivar sesiones terminadas.
- **[Clipper](https://github.com/nu9ve/clipper)** gestiona edición y colas. Hay coordinación para entregar y reenlazar archivos mediante su CLI; las pruebas de integración usan datos temporales y la aceptación física sigue pendiente.
- **Final Cut** participa en la edición manual. **Atlas** trabaja con información geoespacial e imágenes de dron. Sus flujos requieren revisión humana y no se presentan como integraciones automáticas completas.

Las integraciones con Stalker y Clipper son opcionales para el funcionamiento básico de media. [Contratos y estado de adopción](docs/contracts/README.md).

## Más utilidades y hacia dónde puede crecer

El repositorio también conserva comandos para **descargar video, canciones o samples** y **separar audio en stems**. Son flujos anteriores con configuración y dependencias propias; todavía no comparten todo el ciclo del catálogo de media. [Comandos y límites](docs/commands.md#descargas-y-stems) · [Configuración](docs/configuration.md).

El **Launchpad** permite recorrer el ingreso y «Poner al día». En Inicio, nüün controla **luces Hue y Kasa** mediante el agente de la suite. El [mapa de luces del Launchpad](docs/features/home-lights.md#control-de-luces-desde-el-launchpad) ofrece los controles disponibles para cada foco desde Inicio. La intención es que nüün pueda reunir utilidades distintas sin que cada idea tenga que convertirse en una función de media.

## Empezar

Para explorar la CLI desde el código necesitas Python 3.9 o posterior; `nu9ve media` y `nu9ve save` ceden el proceso al motor de Rust (la app instalada, o `cargo build -p nuun-engine` en `engine/`):

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -e .
nu9ve --help
nu9ve media --help
```

Para compilar e instalar la app localmente se necesita macOS 15+ y Swift 6.2+.

El motor en Rust se compila y prueba sin descargar nada más que el compilador fijado en `engine/rust-toolchain.toml`:

```sh
cd engine
cargo test --offline
```

Para probar el ingreso con imágenes de disco y un catálogo de prueba, sigue la [guía del sandbox](engine/README.md#sandbox-de-macos).

El cliente de Windows necesita Windows 11 y el SDK de .NET fijado en `native/windows/global.json`; los pasos están en su [README](native/windows/README.md).

Antes de operar con archivos, registra tus destinos y revisa el plan y sus opciones de limpieza. La [guía operativa](docs/operations.md) explica la instalación, los discos, el respaldo y la recuperación. Algunas utilidades de audio y video requieren herramientas adicionales.

El importador anterior sigue disponible como `legacy-save` y tiene garantías distintas; consulta la [referencia de comandos](docs/commands.md) antes de usarlo.

## Documentación

- [Contexto del proyecto](docs/CONTEXT.md): flujo actual y decisiones importantes.
- [Estado y evidencia](docs/STATUS.md): qué funciona hoy, pruebas y límites pendientes.
- [Features](docs/features/README.md): cada feature con su estado, su código y con qué se coordina.
- [Mapa de la documentación](docs/README.md): por dónde empezar según lo que quieras hacer, también para instalar con ayuda de un agente.
- [Operación e instalación](docs/operations.md): app, CLI, discos y recuperación.
- [Desarrollo](docs/development.md) · [Contratos entre apps](docs/contracts/README.md) · [AGENTS](AGENTS.md) para agentes de código.
- [Plan de trabajo](https://github.com/nu9ve/bitacora/blob/main/apps/nuun/PLAN.md) e historia, en la bitácora privada. Con acceso a la coordinación de la suite, consulta el `SUITE.local.md` de tu checkout.

## Licencia

nüün es abierta: **MIT o Apache-2.0, a elección de quien la use** ([LICENSE-MIT](LICENSE-MIT), [LICENSE-APACHE](LICENSE-APACHE)), como `nu9ve/core`, del que trae una copia fijada en `vendor/nu9ve-core/`. Los nombres, logotipos e íconos de nu9ve y de nüün son marcas y la licencia no los cubre. Para aportar, lee [CONTRIBUTING](CONTRIBUTING.md).
