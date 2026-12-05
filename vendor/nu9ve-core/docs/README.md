# Documentos

Aquí quedan las guías: cómo se hace lo común. Las reglas están en los [contratos](../contracts/README.md). Los documentos de coordinación de la suite (estado, decisiones, preguntas, adopción por app y las propuestas) viven en [`nu9ve/inner-core`](https://github.com/nu9ve/inner-core/blob/main/docs/README.md), privado. Dicen el estado de hoy, sin bitácora: la historia está en git.

| Necesitas | Lee |
| --- | --- |
| Aislar la QA, instalar, firmar y notarizar, el gate de cada app, apps con controlador | [Prácticas comunes](practices.md) |
| Construir una app de Windows sobre la base de la suite | [Windows en la suite](platforms/windows.md) |
| Hacer que una app use lo privado sin dejar de compilar sola; el módulo `nu9ve-cloud` | [Apps con y sin la parte privada](suite-modules.md) |
| Saber qué se abre, qué es de pago y qué falta antes de abrir un repo | [Licencias](licensing.md) |
| Entender `nu9ve mcp`, el servidor MCP de toda la suite | [MCP de la suite](suite-mcp.md) |

El análisis del motor en Rust de nüün sigue en [n-creator-utils](https://github.com/nu9ve/n-creator-utils/blob/master/docs/platforms/rust-engine.md).

## Cómo se mantienen

- Un cambio en una guía pone al día el [estado](https://github.com/nu9ve/inner-core/blob/main/docs/estado.md) de inner-core en el mismo paso.
- Los encabezados no se renombran a la ligera: otros repos enlazan sus anclas. Si se funde una sección, se deja un `<a id="…">` con el ancla vieja.
