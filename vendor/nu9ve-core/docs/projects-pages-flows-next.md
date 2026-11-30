# Proyectos, páginas embebidas, tareas programadas y flujos: qué subir al core

Estado: **propuesta** para una sesión del core (2026-11-27). La escribió una sesión de nove a pedido del usuario, después de recorrer la build 37 de nove en la M1. No cambia ningún contrato ni ninguna pieza: dice qué pidió el usuario, qué hay hoy en la suite y qué convendría compartir. Lo que nove hace en su repo está en su [revisión de la build 37](../../nove/docs/ux/revision-build-37.md) y sus [hitos de UX](../../nove/docs/ux/hitos.md) (H1–H6).

Leído en: este repo en `0d103c7` (`docs/suite-browser{,-v2}.md`, `contracts/nu9ve-{agent,action,data,profile,exchange}-v1.md`, `docs/profiles-pages-actions-next.md`, `docs/suite-ui.md`), nove en `c194f21`. Antes de empezar, la sesión del core **debe** releerlos por si cambiaron.

## 1. Lo que pidió el usuario (2026-11-27)

En sus palabras, resumidas:

- **Proyectos:** Clipper maneja proyectos, nüün también (por archivo) y nove tiene los suyos. «Muchas veces nos estamos refiriendo al mismo concepto o separación de data», aunque no siempre coincida. Revisar si se estandariza desde el core, bien coordinado con los perfiles.
- **Páginas embebidas y sesiones:** al seguir un dato de una página, que la página viva embebida en la app, con un resaltado tipo «inspeccionar elemento» para marcar el campo. Que no haya que volver a iniciar sesión (Twitter y similares). Imagina perfiles personal, de trabajo y uno o varios de seguimiento, cuyas sesiones se vean tanto en el navegador de la suite como embebidas.
- **Tareas programadas:** cómo van los crons y jobs con el core para hacer chequeos, y cómo serían seguros: ¿la app abierta, minimizada, o un aviso nativo antes de la hora para que se abra y el navegador interno vaya por el dato?
- **Flujos:** un editor de nodos usable y a pantalla completa, «quizá compatible con los de nüün, usando el mismo componente».
- **Forma de la ventana:** paneles que se expanden y colapsan como los de VS Code, Inicio fijo y sin scroll que se adapte al perfil y al proyecto.

## 2. Lo que ya hay

| Tema | En el core | En las apps |
| --- | --- | --- |
| Proyecto | Sólo la clave `project_key` y su catálogo en [`nu9ve-data-v1`](../contracts/nu9ve-data-v1.md) («la misma clave es el mismo proyecto»), y `leases` por `(app, project_key)` en [`nu9ve-exchange-v1`](../contracts/nu9ve-exchange-v1.md) | nove: `projects-v1` (subproyectos, fuentes, archivos en sitio). Clipper: `clipper-project.json`. nüün: proyecto por archivo |
| Perfil | [`nu9ve-profile-v1`](../contracts/nu9ve-profile-v1.md) (nove escribe), capas de ajustes suite → app → perfil ([perfiles y páginas](profiles-pages-actions-next.md)) | nove adoptó `e64` (A98) |
| Navegador | [Versión 2](suite-browser-v2.md), propuesta: Chromium ajeno, perfiles por carpeta, host Rust, runtime de fondo con perfiles con lease (fase 5: nove recolecta). No comparte cookies con vistas embebidas | nove: selector W2 con WebKit no persistente (laboratorio). Windows: WebView2 y la extensión de Chrome sobre la sesión del usuario |
| Tareas programadas | No hay contrato. `nu9ve agent` es LaunchAgent pero no despierta apps ni avisa antes de una corrida. `nu9ve-controls-v1` dice «un horario lo calcula el motor»; `Nu9veScheduleField` propuesto desde nove | nove: intervalos y calendarios IANA en Rust, host de fondo con intención durable, cola de avisos. Aceptación física pendiente |
| Editor de nodos | No hay (buscado en core, nüün, soundshop, curado y forja) | Ninguna |
| Paneles acordeón / Inicio | `macos-app-v1` §2 (paneles que recuerdan visibilidad y tamaño), `Nu9vePanel`, `Nu9veDisclosure`, tres tamaños de acción | nove: mosaico de paneles en Datos (A93) |

## 3. Propuesta

### 3.1 Proyecto común mínimo (`nu9ve-project-v1`, cuando dos apps lo pidan)

No unificar los modelos: cada app conserva el suyo. Compartir sólo lo que ya se repite:

- clave (`project_key`, la de `nu9ve-data-v1`), título, perfil dueño (`profile_id`), carpetas en sitio por disco (`volume_id` + ruta) y máquina con lease;
- dónde vive el archivo de cada app (`apps/<app>/projects/<key>.json` en la biblioteca del perfil, o lo que la app ya use);
- que un proyecto de una app pueda **referir** a uno de otra (Clipper graba → nove analiza la misma clave) sin copiar datos.

Pregunta al usuario: ¿los proyectos son por perfil (cada perfil sus proyectos) o un proyecto puede vivir en varios perfiles?

### 3.2 Páginas embebidas y sesiones

El dilema que decide el usuario:

- **A · perfil de seguimiento por app** (WebKit con `WKWebsiteDataStore(forIdentifier:)`, WebView2 con carpeta propia): embebido de verdad; la sesión vive en la app.
- **B · perfil del navegador de la suite**, leído por CDP con lease desde el runtime de fondo (fase 5 de la versión 2): la misma sesión en el navegador y en la app; la vista en la app sería una ventana del navegador, no nativa.

WebKit y Chromium no comparten cookies; copiar cookies entre motores rompe el aislamiento por carpeta y la regla de no exponerlas. Recomendación: A para el selector y chequeos de nove ahora, y que la versión 2 del navegador agregue un **perfil de seguimiento** con nombre propio para B. El selector tipo inspector (mundo aislado, resaltado al pasar el cursor, texto y valor interpretado) nació en nove; sube al core cuando Clipper o el navegador lo usen.

### 3.3 Tareas programadas de la suite

Hoy cada motor programa lo suyo, y así debe seguir (el motor es dueño de su verdad). Lo que falta en común:

1. **Vista de lo programado:** que cada motor publique sus próximas corridas (`schedule_upcoming`: id, título, hora, si necesita ventana o sesión), para que el agente o un Inicio de la suite las muestre juntas.
2. **Aviso previo:** cuando una corrida necesita la app visible (página con sesión, algo que el usuario confirma), el motor encola un aviso «en 5 minutos» por [`nu9ve-notifications-v1`](../contracts/nu9ve-notifications-v1.md) con acción «Abrir». Sin abrir, la corrida se salta y el hueco queda visible.
3. **Despertar:** el agente podría lanzar el host de fondo de una app que lo tenga autorizado. Es un permiso nuevo y sensible; sólo con autorización explícita por app y perfil.
4. Mac dormida o apagada no vigila: se dice así en la vista.

### 3.4 Editor de nodos (`Nu9veNodeCanvas`)

Grafo dibujado por la app, validado por el motor: nodos con puertos tipados, conexiones, selección, zoom, minimapa, teclado y pantalla completa. El grafo es un dato del motor de cada app (en nove, recetas y publicaciones). Nace en nove (H3) y sube cuando nüün lo use para sus procesos.

### 3.5 Patrones de ventana

Agregar a `suite-ui` dos patrones con su regla: **barra lateral de modos** (acordeón con un modo abierto, orden fijo, lo anidado vive en su modo, animación corta) e **Inicio fijo** (zonas con scroll propio, sin scroll de ventana, lo que corre y lo programado siempre visibles). Nacen en nove (H1, H2).

## 4. Piezas y orden

| # | Pieza | Quién empieza | Cuándo sube al core |
| --- | --- | --- | --- |
| 1 | `schedule_upcoming` y aviso previo | nove | Con la segunda app que programe (Clipper o nüün) |
| 2 | Perfil de seguimiento en el navegador (B) | Sesión del navegador | Fase 5 de la versión 2 |
| 3 | `nu9ve-project-v1` mínimo | Core, con nove y Clipper | **Ya:** 3.1 contestada y rumbo aprobado (§5.4) |
| 4 | `Nu9veNodeCanvas` | nove | Cuando nüün lo pida |
| 5 | Patrones de ventana en `suite-ui` | nove | Tras el diseño H1–H2 de nove |

## 5. Decisiones del usuario (2026-11-28)

1. **3.1, proyectos:** un proyecto es **de un perfil**. Pero un análisis de otro perfil puede **incluir datos** de ese proyecto si la persona lo pide (por ejemplo, datos del trabajo en un análisis personal): se refiere, no se copia ni se mueve. Falta decir cómo se pide y qué ve el otro perfil (sólo lectura).
2. **3.2, páginas embebidas:** **A ahora y B después.** Y desde ya, diseñar cómo se obtiene y se guarda la sesión para usarla y mantenerla segura entre apps y por perfil, sin tener que reconfigurarla en cada app.
3. **3.3.3, despertar:** **sí**, el agente puede lanzar el host de fondo de una app para una tarea programada, sólo si la persona lo autorizó para esa app y ese perfil.
4. **Visto bueno al rumbo (2026-11-29):** `nu9ve-project-v1`, `schedule_upcoming` y el editor de nodos le parecen bien al usuario porque pueden crecer y escalar. Con eso:
   - **`nu9ve-project-v1` puede empezar en el core** como propuesta: la pregunta de 3.1 ya está contestada (§5.1). Falta escribir cómo un perfil refiere datos de otro y qué ve (sólo lectura), y lo hace la sesión del core con nove y Clipper como primeros usuarios.
   - **`schedule_upcoming` y `Nu9veNodeCanvas` nacen genéricos en nove**, con nombre `nu9ve-` y sin tipos de nove (como `nu9ve-algo`), para subir al core sin reescribirse cuando llegue la segunda app (Clipper o nüün para lo programado, nüün para los nodos).
