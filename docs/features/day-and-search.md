# Jornadas, buscar por lo dicho y pendientes de la lista del 26 dic

**Propuesta del 26 dic 2026, sin código,** salvo donde se indica.

## 1. Vista por jornada

Todo lo que se grabó en un día, junto: cámara, Stalker, H6, dron y notas. El proyecto se asigna una sola vez.

- **Datos:** en el catálogo de la M1 hay 55 días con material y 12 con cámara y Stalker a la vez (leído el 26 dic). Las horas de cámara ya se comparan con las sesiones ([`day_projects.rs`](../../engine/crates/nuun-media/src/day_projects.rs)).
- **Vista:** una sección «Jornadas» en Biblioteca, con una línea de tiempo por fuente. Al elegir un tramo se ve su material; «Asignar proyecto» aplica a lo que aún no tiene.
- **Un día no es siempre un proyecto:** la jornada se corta por huecos de más de seis horas y se puede dividir a mano.
- **Límite:** lo ya archivado con otro proyecto no se mueve; eso es [renombrar](../contracts/media-naming-v1.md), con su propio plan.
- **Primera entrega:** motor `day_overview {day}` de sólo lectura y la vista. Después, asignar.

## 2. Buscar por lo que dijiste

- **Datos:** el cierre de proyecto ya copia las transcripciones de Clipper a MEDIA (`004_datos/clipper/transcripts`), y cada recibo dice de qué video es.
- **Índice:** texto y tiempos en SQLite FTS5, en un archivo aparte que se puede borrar y rehacer. Se busca aunque MEDIA esté desconectado.
- **Resultado:** la frase, el proyecto y el minuto. «Ver» abre el video ahí; «Recuperar clip» usa la entrega desde archivo que ya existe.
- **Límite:** sólo encuentra proyectos cuyo cierre copió transcripciones. Lo demás tendría que transcribirse antes en Clipper.

## 3. Lo que depende de otra pieza

| Pedido | Qué falta | Dónde empieza |
| --- | --- | --- |
| Ofrecer grabaciones con nüün cerrada | Que el agente despierte el motor (`serve`) para responder. El [rumbo](https://github.com/nu9ve/inner-core/blob/main/docs/projects-pages-flows-next.md) ya permite lanzarlo con autorización | Core, agente |
| Notas dentro de «Poner al día» | Una fila «N notas por revisar» que abre la Bandeja en modo revisión. No depende de nadie | nüün |
| Traer, bajar o subir repos desde el teléfono | [P2](code-projects.md#8-hacia-navi-y-las-otras-máquinas): pedidos desde Navi, con confirmación en la Mac | Navi y nüün, después de P1 |

## 4. Orden recomendado

1. Editor de flujos, [F1 y F2](flow-editor.md#5-fases).
2. Notas en «Poner al día»: pequeño y sin dependencias.
3. Vista por jornada.
4. Buscar por lo dicho.
5. Ofertas con nüün cerrada y pedidos desde Navi, cuando el core y Navi tengan su parte.
