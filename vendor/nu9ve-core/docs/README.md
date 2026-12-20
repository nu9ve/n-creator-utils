# Documentos

Aquí quedan las guías: cómo se hace lo común. Las reglas están en los [contratos](../contracts/README.md). Dicen el estado de hoy, sin bitácora: la historia está en git.

| Necesitas | Lee |
| --- | --- |
| Aislar la QA, instalar, firmar y notarizar, el gate de cada app, apps con controlador | [Prácticas comunes](practices.md) |
| Construir una app de Windows sobre la base de la suite | [Windows en la suite](platforms/windows.md) |
| Conectar el mosaico de paneles en una app de Windows | [Espacios de trabajo en Windows](workspace-windows-next.md) |
| Qué del Setup con identidad (windows-app-v1 §9) repiten las apps y se propone subir al core | [Setup con identidad en Windows](windows-setup-next.md) |
| Usar en Windows las teclas del catálogo, el progreso de una acción y los sonidos de la interfaz | [Atajos, sonido y progreso en Windows](commands-sound-progress-windows.md) |
| Entender `nu9ve mcp`, el servidor MCP de toda la suite | [MCP de la suite](suite-mcp.md) |

El análisis del motor en Rust de nüün sigue en [n-creator-utils](https://github.com/nu9ve/n-creator-utils/blob/master/docs/platforms/rust-engine.md).

## Cómo se mantienen

- Los encabezados no se renombran a la ligera: otros repos enlazan sus anclas. Si se funde una sección, se deja un `<a id="…">` con el ancla vieja.
