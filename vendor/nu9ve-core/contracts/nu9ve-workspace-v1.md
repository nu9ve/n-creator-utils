# Paneles configurables v1

Estado: **propuesta** (2026-12-08). Dice cómo una app de Mac reparte su ventana en un **mosaico de paneles** que la persona divide, mueve, cambia de tamaño y restablece, y cómo se guarda esa disposición. Complementa a [apps de macOS v1 §2](macos-app-v1.md#2-ventana-y-tamaños) («los paneles recuerdan visibilidad y tamaño»), a [tema visual v1](nu9ve-theme-v1.md) (quién pinta el cromo) y a [catálogo de comandos v1](nu9ve-commands-v1.md) (los atajos). Ejemplos: [`data/workspace-examples-v1.json`](../data/workspace-examples-v1.json). En Swift: `Nu9veWorkspace` y `Nu9veWorkspaceUI` ([swift/README](../swift/README.md#nu9veworkspace-paneles-configurables)).

**Debe** es obligatorio salvo que la app documente por qué no aplica. **Conviene** es lo recomendado. «Disposición» es el árbol del mosaico con sus paneles. «Espacio de trabajo» es una disposición con nombre dentro de un ámbito (la biblioteca, un proyecto, una etapa).

## 0. Para qué y para qué no

- **Para** que la persona arme su ventana como la necesita en cada espacio de trabajo y la encuentre igual al volver, y que todas las apps lo hagan con las mismas reglas, el mismo teclado y el mismo aspecto por skin.
- **No** dice qué hay dentro de un panel: eso es de la app, que pone un registro de renderers por tipo (§1).
- **No** es parte del documento de la persona (§5).

## 1. Papeles

| Quién | Qué hace |
| --- | --- |
| Módulo común | El árbol y sus operaciones, los límites, la lectura y escritura del registro, los divisores, el marco y la cabecera de cada panel, el foco y el teclado |
| App | Sus tipos de panel (un renderer por `kind`: su vista, su nombre y su símbolo), los presets de cada espacio de trabajo, dónde se guarda (§5) y sus comandos propios |

- **Debe:** ninguna vista del mosaico conoce los tipos de la app. El contenido de un panel llega por el registro.

## 2. La forma

Una disposición es un objeto JSON:

```json
{
  "version": 1,
  "root": {"split": "h", "fractions": [0.6, 0.4], "children": [{"panel": "p1"}, {"panel": "p2"}]},
  "panels": [{"id": "p1", "kind": "viewer"}, {"id": "p2", "kind": "inspector", "title": "Inspector"}],
  "pinned": [],
  "focused": "p1"
}
```

| Campo | Debe | Qué es |
| --- | --- | --- |
| `version` | Sí | `1`. Una lectora que no conoce la versión no la lee (§4) |
| `root` | Sí | El árbol, o `null` sin paneles. Un nodo es `{"panel": "<id>"}` o `{"split": "h"\|"v", "fractions": [...], "children": [...]}`: `h` lado a lado, `v` uno sobre otro; una fracción por hijo, en orden, de izquierda a derecha o de arriba abajo |
| `panels` | Sí | Los paneles del árbol, cada uno `{"id", "kind", "title"?, "options"?}`. `id` y `kind`: 1 a 64 caracteres de `[A-Za-z0-9_.:-]`. `kind` es la clave del renderer en el registro de la app. `title`, hasta 120 caracteres; sin él, la cabecera dice el nombre del tipo. `options` es un objeto del renderer, que documenta sus claves |
| `pinned` | No | Ids de paneles que la app mantiene a la vista (un muelle, una vista fija). Falta = `[]` |
| `hidden` | No | Ids de paneles ocultos: siguen en el árbol con su lugar y su fracción, pero no se dibujan (§3). Falta = `[]`; se escribe sólo si hay alguno |
| `focused` | No | El id del panel con el foco, o `null`. Falta = el primero |

- Una app con paneles más ricos (fuentes, filtros) **puede** sumar campos al panel y a la disposición: viajan como cualquier campo que otra lectora no conoce (§4).
- Escrita, la disposición va en **JSON canónico** ([nu9ve-json-v1](nu9ve-json-v1.md)): claves ordenadas, sin espacios, números como los escribe Python. Así dos copias iguales son los mismos bytes.

## 3. Límites y reparación

- **Debe:** a lo sumo **12 paneles**, **4 niveles** de divisiones anidadas (un panel no es un nivel), ids únicos, cada panel en el árbol y cada id del árbol un panel.
- **Debe:** fracciones finitas, positivas, una por hijo y que suman 1. Arrastrando o reparando, ningún panel baja de **0.08** de su división (o de su parte igual si son más de doce hijos). Al dibujar, ningún panel baja de su mínimo en puntos mientras quepan; si no caben todos, cada uno toma en proporción a su mínimo.
- **Mínimos por tipo.** Cada tipo de panel (`kind`) puede tener su ancho y su alto mínimos, con su cabecera; sin ellos vale el mínimo del mosaico (120 pt por omisión). Una división suma los mínimos de sus hijos a lo largo y toma el mayor a lo ancho. Arrastrar un divisor nunca deja un panel bajo su mínimo. Los mínimos son de la app, no de la disposición: no se guardan.
- **Ocultos.** Un panel en `hidden` **no pierde su lugar**: queda en el árbol con su fracción y no se dibuja; sus hermanos visibles se reparten el espacio según sus propias fracciones, y entre ellos no queda divisor de más. Al mostrarlo vuelve donde estaba y con su tamaño. Mover un divisor entre dos visibles no toca la fracción de un oculto que quede entre ellos. **Debe:** nunca están ocultos todos; ocultar el último visible no hace nada. Ocultar el panel con el foco pasa el foco al siguiente visible; un panel oculto no se maximiza. Cerrar un panel lo quita también de `hidden`, y si no quedara ninguno visible vuelve el primero.
- **Plegar.** Cuando la ventana no da para los mínimos de los visibles, se pliegan paneles **en el orden que da la app** por tipo (el de orden más bajo primero; un tipo sin orden nunca se pliega), uno a uno y sólo hasta que el resto quepa a lo ancho y a lo alto. El último visible nunca se pliega. Plegado es como oculto, pero es de la ventana: no se guarda, se calcula de nuevo con cada tamaño y el panel vuelve solo cuando hay sitio.
- **Debe:** la forma canónica del árbol no tiene divisiones vacías ni de un solo hijo, y una división dentro de otra con la misma dirección se funde en ella (sus fracciones se multiplican). Partir un panel hacia el mismo lado de su fila suma un hermano, no un nivel.
- **Reparar** es lo que hace una lectora con una disposición que se puede leer pero se sale de los límites, en este orden: normaliza el árbol; quita del árbol los ids sin panel; agrega abajo del último los paneles que falten en el árbol; quita los paneles de más (desde el último) y los más profundos hasta caber en 4 niveles; deja en `pinned` y en `hidden` sólo los que siguen, sin repetir; si así quedaran todos ocultos, vuelve el que tiene el foco (o el primero); y si `focused` ya no está o está oculto, enfoca el primero visible. Fracciones que no sirven se vuelven partes iguales.
- Partir un panel que ya no cabe (12 paneles, o un quinto nivel) no hace nada; la interfaz apaga la acción. Mover un panel a un lugar que pasaría de 4 niveles tampoco.

## 4. Leer y escribir

- **Debe:** leer campo por campo y **conservar los campos que no conoce**, de la disposición y de cada panel, y escribirlos de vuelta como llegaron. Una app vieja nunca borra lo que guardó una nueva. `options` se conserva entero.
- **Debe:** si lo guardado no se puede leer (no es JSON, no es un objeto, otra versión, o un problema de abajo), la app muestra su **preset** de ese espacio de trabajo, nunca una disposición a medias. No escribe encima hasta que la persona cambie algo.
- Lo que se repara (§3) no es un problema: se lee reparado.

El primer problema, en este orden, da su código: `not_json`, `not_object`, `bad_version`, `bad_root` (un nodo que no es panel ni división válida), `bad_panels` (`panels` no es un arreglo), `bad_panel` (sin `id` o `kind`, o con un nombre, título u `options` inválido), `duplicate_id`, `bad_pinned`, `bad_hidden` (`hidden` no es un arreglo de ids), `bad_focused`.

## 5. Dónde se guarda

- **Debe: la disposición es una preferencia de la app, nunca parte del documento de la persona.** No va dentro del archivo del proyecto ni de la biblioteca que la persona comparte o exporta: abrir un documento en otra Mac o en otra app no trae ni pisa la disposición de nadie. Lo mismo vale para el ancho de una columna lateral.
- **Debe:** una disposición por espacio de trabajo, con su ámbito (`scope`: la biblioteca, un proyecto, una etapa) y su nombre. Dónde vive es de la app: su motor, o sus preferencias (`UserDefaults` con claves `<app>.workspace.v1.<ámbito>.<nombre>` y el registro canónico `{"layout": …, "revision": n}`).
- **Debe:** se guarda con una **revisión optimista**: cada guardado dice la revisión que leyó. Si otra ventana o máquina guardó antes, la app lee la nueva revisión y guarda su cambio, que es el más reciente, una vez más.
- **Conviene:** guardar un momento después del último cambio (600 ms) y antes de cerrar la ventana o la app, sin perder lo último.
- **Debe — restablecer por espacio de trabajo:** «Restablecer la disposición» vuelve al preset de la app **sólo en el espacio abierto**: borra lo guardado de ese espacio, y los demás quedan. El preset es de la app y no se guarda.
- **Debe:** en QA ([macos-app-v1 §10](macos-app-v1.md#10-validación)) la app guarda las disposiciones fuera de las de la persona (otra suite de preferencias, la biblioteca de QA).
- Lo que es de la ventana y no de la disposición (el panel maximizado, los paneles plegados, una ventana flotante abierta) no se guarda. Un panel oculto sí: es una decisión de la persona.

## 6. Teclado y accesibilidad

- **Debe:** cada panel es un elemento de accesibilidad con el nombre de su cabecera, y el que tiene el foco lleva `.isSelected` ([macos-app-v1 §8](macos-app-v1.md#8-sistema)) y su marco en `focus`. Los botones de la cabecera tienen nombre.
- **Debe:** el foco va de panel en panel con el teclado, en orden de lectura (izquierda a derecha, arriba abajo) y por dirección: al panel que está del todo de ese lado, el más cercano que comparte más del alto (o del ancho) del actual, y entre iguales el más centrado. En el borde del mosaico no se mueve.
- **Debe:** los atajos son **comandos de [nu9ve-commands-v1](nu9ve-commands-v1.md)** del catálogo de la app, con estos ids, `kind: trigger` y `level: show` (cambian una preferencia de la app, no el documento). Las teclas son las de omisión; la persona y la app las cambian:

  | Id | Qué hace | Teclas |
  | --- | --- | --- |
  | `workspace.focus_next` / `workspace.focus_previous` | Panel siguiente o anterior | ⌃⇥ / ⌃⇧⇥ |
  | `workspace.focus_left` · `_right` · `_up` · `_down` | Panel de ese lado | ⌃⌥ y la flecha |
  | `workspace.split_right` / `workspace.split_down` | Una copia del panel al lado o abajo | — |
  | `workspace.close_panel` | Cierra el panel con el foco | — |
  | `workspace.toggle_maximize` | Lo muestra solo o vuelve al mosaico | ⌃⌥↩ |
  | `workspace.equalize` | Partes iguales en todas las divisiones | — |
  | `workspace.reset` | Restablecer la disposición del espacio abierto (§5) | — |

- **Debe:** con un panel maximizado, mover el foco maximiza el siguiente.
- **Debe:** el foco por teclado salta los paneles ocultos y los plegados, como si no estuvieran.
- **Debe:** mostrar y ocultar un panel (el inspector, una lista) es un comando de la app en su catálogo (`kind: trigger`, `level: show`, con su id y su título; el menú lo muestra marcado mientras el panel está a la vista): depende del panel, así que no está en la tabla de arriba.
- **Debe:** un divisor se ajusta con VoiceOver y el acceso completo por teclado (5 % de su división por paso), además de arrastrarlo; doble clic iguala su división. La columna lateral, 20 pt por paso.
- **Debe:** todo lo que hace la cabecera está también en el menú de la app ([macos-app-v1 §4](macos-app-v1.md#4-barra-de-menús)).

## 7. El skin pinta el cromo

- **Debe:** divisores, marcos, cabeceras y el aviso de soltar salen de los roles del [tema §2](nu9ve-theme-v1.md#2-roles-de-color) y de la superficie del skin (`SkinSurface`, [tema §8](nu9ve-theme-v1.md#8-barras-del-sistema-menús-y-controles)): `line` con la opacidad del skin para divisores, marcos y la regla bajo la cabecera; `surface` de fondo; `ink` y `muted` para el título y los íconos; el acento como texto (`accentText`) para el foco y el divisor bajo el puntero; el radio de panel del skin (`ThemeSkin.panelRadius`: 10 en Cristal, 2 en Gótico, 0 en las épocas y Terminal).
- **Debe:** ninguna vista pregunta qué skin está activo ([tema §1](nu9ve-theme-v1.md#1-tres-capas)): leen `MosaicStyle` del entorno, que sale de los roles y el skin, o del `\.skinSurface` que la app ya puso para su barra. Una app que ya resuelve sus colores puede dar el suyo.
- El contenido de un panel que la persona evalúa (un video, una foto, una gráfica) no se tiñe ([tema §2](nu9ve-theme-v1.md#2-roles-de-color)): el marco es del skin, el contenido del renderer.

## 8. Implementación común

En Swift, para macOS ([swift/README](../swift/README.md#nu9veworkspace-paneles-configurables)):

- `Nu9veWorkspace` (sin vistas): `MosaicNode` y `MosaicEdge` con sus operaciones, el protocolo `MosaicLayout` para la disposición de cualquier app, `PanelLayout` y `WorkspacePanel` (el registro de §2 y §4), la geometría y el foco por dirección, los mínimos, ocultos y el plegado (§3), `WorkspaceCommand` (§6) y la persistencia tras `WorkspacePersistence`, con `DefaultsWorkspaces` para `UserDefaults`.
- `Nu9veWorkspaceUI`: `MosaicTreeView` (el árbol y sus divisores, con la vista de cada panel que da la app), `MosaicWorkspaceView` con `PanelRegistry` (marco y cabecera comunes; cada renderer da los mínimos y el orden de plegado de su tipo), `WorkspaceModel` (guardar con demora, conflicto, restablecer), `SidePane` y `MosaicStyle`.

## 9. Decisiones abiertas

1. **Presets compartidos.** Si los presets de cada espacio de trabajo deben poder venir de una [extensión](nu9ve-extension-v1.md) (una plantilla de disposición), y cómo se nombran.
2. **Ventanas flotantes.** Un panel en su propia ventana es hoy cosa de la app; falta decir si su marco y su vuelta al mosaico son comunes.
3. **Windows.** El mismo registro sirve en WinUI; falta la implementación común en C#.

## Cambios

Regla nueva o más estricta: añadirla y avisar a las apps que la usan. Una que rompe sube de versión (`-v2`).
