# Espacios de trabajo en Windows

Cómo conecta una app de Windows el mosaico de paneles de [nu9ve-workspace-v1](../contracts/nu9ve-workspace-v1.md): la misma forma, las mismas reglas y los mismos ejemplos ([`data/workspace-examples-v1.json`](../data/workspace-examples-v1.json)) que `Nu9veWorkspace` y `Nu9veWorkspaceUI` en Swift. Estado: el modelo, `MosaicWorkspaceView` y `WorkspaceTests` compilan y pasan en el PC; el layout genérico (`IMosaicLayout`, `MosaicLayoutTests`) y `MosaicTreeView` están escritos **sin compilar ni probar todavía**.

| Pieza | Dónde | Qué es |
| --- | --- | --- |
| Modelo | `windows/Nu9ve.Core.Portable/Workspace` (`Nu9ve.Workspace`, net10.0) | El árbol, la disposición, la geometría, ocultos y plegado, los comandos y las medidas del cromo, como funciones puras |
| JSON canónico | `windows/Nu9ve.Core.Portable/Json` (`Nu9ve.Json`) | El escritor de [nu9ve-json-v1](../contracts/nu9ve-json-v1.md), para que una disposición dé los mismos bytes en Swift, en C# y en el motor |
| Vistas | `windows/Nu9ve.WinUI/Workspace` (`Nu9ve.WinUI.Workspace`) | `MosaicTreeView` (el árbol, para paneles propios), `MosaicWorkspaceView` (el espacio entero, sobre ella), `PanelRegistry`, `SidePane` y `MosaicStyle` |
| Pruebas | `windows/Nu9ve.Core.Portable.Tests` | `WorkspaceTests` (los casos de `swift/Tests/Nu9veWorkspaceTests`), `MosaicLayoutTests` (un layout propio sin `kind`) y `CanonicalJsonTests` (con `data/json-vectors-v1.json`) |

El modelo va en el proyecto portable y no en uno hermano: ya es el hogar de lo que no necesita Windows y ya tiene su proyecto de pruebas; un proyecto nuevo obligaría a cada app a sumarlo a su manifiesto de `sync-core.sh` y a sus referencias sin ganar nada.

## Modelo (`Nu9ve.Workspace`)

Todo es inmutable: cada operación devuelve un valor nuevo y el de antes no cambia.

- **`MosaicNode`**: `Panel(id)` o `Split(horizontal, fractions, children)`; igual por valor. Lectura: `PanelIds`, `Depth`, `Key`, `Contains`, `NodeAt(path)`, `PathTo(id)`. Cambios: `Normalized()`, `Removing(id)`, `Inserting(nuevo, junto, MosaicEdge)`, `CanSplit`, `Swapping`, `Moving`, `WithFractions(fracciones, path)`, `Equalized()`. Tamaños: `Fitted`, `Resized` (tres formas: un mínimo, mínimos por panel, y entre dos hijos con ocultos en medio), `Lengths`, `MinimumLength`, `MinimumSize`. Geometría: `Frames`, `PanelAfter`, `Neighbor`. Visibilidad: `IsShown`, `ShownPanelIds`, `Folding`. Límites: `MaxPanels` (12), `MaxDepth` (4), `MinFraction` (0.08).
- **`MosaicEdge`** (`Leading`, `Trailing`, `Top`, `Bottom`, `Center`) con `MosaicEdges.At(punto, tamaño)` y `HintRect`; **`MosaicDirection`**; `MosaicRect`, `MosaicSize`, `MosaicPoint` en DIPs, con la y hacia abajo.
- **`PanelLayout`** (`record`): `Version`, `Root`, `Panels`, `Pinned`, `Hidden`, `Focused` y `Unknown` (las claves que esta versión no lee). Leer: `Parse(bytes|texto)` lanza `PanelLayoutException` con `Code` (los de `PanelLayoutProblems`, en el orden del contrato); `TryParse(bytes, out layout, out problem)`; `Read(bytes, preset)` da el preset reparado si no se puede leer; `FromJson(JsonNode)` para la respuesta del motor ya parseada. Lo que se sale de los límites se repara al leer (`Normalized()`). Escribir: `ToBytes()` (JSON canónico), `ToCanonicalString()`, `ToJson()`. Cambiar: `TrySetHidden`, `TryToggleHidden`, `TryAdd`, `TryMove` (con `out` la nueva; falso si nada cambió), `Remove`, `WithFractions`, `Focus(id)`, `Update(panel)`, y `with { … }`. Igual cuando sus bytes canónicos lo son.
- **`WorkspacePanel`** (`record`): `Id`, `Kind`, `Title`, `Options` y `Unknown` (`JsonObject`). Se conservan enteros y vuelven como llegaron; trátalos como de sólo lectura y cámbialos con `with` y un objeto nuevo.
- **Layout genérico** (`MosaicLayout.cs`, el par de `MosaicPanel`/`MosaicLayout` de Swift): `IMosaicPanel` (sólo `Id`) e `IMosaicLayout<TPanel, TLayout>` (`Version`, `Root`, `Panels`, `Pinned`, `Hidden` —por omisión ninguno—, `Focused` y `TLayout With(MosaicLayoutParts<TPanel>)`). Las extensiones de **`MosaicLayouts`** dan sobre cualquier layout lo mismo que `PanelLayout`: `Parts()`, `Panel(id)`, `HasPanel(id)`, `FocusedPanel()`, `FocusedId()`, `Hiding()`, `IsShown(id)`, `NextPanelId()`, `IsValid()`, `Normalized()`, `TrySetHidden`, `TryToggleHidden`, `TryAdd`, `Remove`, `TryMove`, `WithFractions`, `Focus(id)` y `Update(panel)`; y `layout.Apply(…)` → `MosaicStep<TLayout>`. `PanelLayout` y `WorkspacePanel` los implementan y sus miembros de siempre llaman a estas extensiones, así que la API y el JSON de `PanelLayout` no cambian. Ver [Paneles propios](#paneles-propios).
- **`WorkspaceCommand`** y **`WorkspaceCommands`**: `Id()` (`workspace.focus_next`…), `FromId`, `Title()`, `Keys()` (el mismo texto que el módulo de Swift, `⌃⌥→`), `Entry(grupo)` y `Catalog(grupo)` para el catálogo de comandos de la app, y `layout.Apply(comando, maximizado, plegados, nuevoPanel)` → `WorkspaceStep(Layout, Maximized, Changed)` sobre un `PanelLayout`, o `MosaicStep<TLayout>` sobre otro layout.
- **`PanelKind`**: lo que la app dice de un tipo (`Kind`, `Title`, `Glyph` de Segoe Fluent Icons, `Closable`, `MinimumWidth`, `MinimumHeight`, `FoldOrder`), con `MinimumSize`, `HeaderTitle` y `FoldingOrder`. **`MosaicMetrics`** (`Gap` 6, `MinimumPane` 120, `KeyStep` 5 %, `SideStep` 20, `HeaderHeight` 28). **`MosaicSplitRoom`**: la cuenta de un divisor (en pantalla, arrastrado, igualado), la misma para el ratón, el teclado y Narrador. **`MosaicChrome.For(skin)`**: radio, grosor y opacidades del cromo por skin.

## Vistas (`Nu9ve.WinUI.Workspace`)

### Registrar un renderizador

```csharp
var registry = new PanelRegistry()
    .Add(new PanelKind("table", "Tabla", Glyph: "\uE80A", MinimumWidth: 320, FoldOrder: 1),
         context => new MyTableView(context))
    .Add(new PanelKind("chart", "Gráfica", Glyph: "\uE9D2", MinimumHeight: 200),
         context => new MyChartView(context.Panel.Options));
```

- La fábrica corre **una vez por panel**: mover, cambiar de tamaño, ocultar o maximizar no rehace la vista. Sólo se rehace si cambia el `kind` del panel o se pone otro `Registry`.
- `PanelContext` trae `Panel` (con sus `Options`), `IsFocused` e `IsMaximized`, y avisa con `Changed` cuando cambian. `context.Update(panel with { Options = … })` cambia el panel: la vista lo propone como cualquier otro cambio.
- Un `kind` que ningún renderizador conoce se dibuja con `PanelRegistry.Fallback`: un estado vacío que nombra el tipo y nada más. No muestra ni inventa datos, y el panel conserva su lugar, sus opciones y sus claves desconocidas.
- Los mínimos incluyen la cabecera. Un tipo con `FoldOrder` se pliega cuando la ventana no da para todos (el menor primero); sin él, nunca.

### Conectar la vista

```csharp
var view = new MosaicWorkspaceView { Registry = registry, Layout = PanelLayout.Read(saved, preset) };
view.LayoutChanged += async (_, e) =>
{
    view.Layout = e.Layout;                 // optimista: se ve ya
    await store.SaveAsync(e.Layout.ToBytes(), revision);   // el motor, con su revisión (§5)
};
view.ResetRequested += async (_, _) => { await store.DeleteAsync(revision); view.Layout = preset; };
```

- **La vista no guarda ni calcula el layout por su cuenta.** Cada cambio sale por `LayoutChanged` con `Layout` (la disposición propuesta, ya aplicada la función pura) y `Reason` (`MosaicChange.Fractions`, `Focus`, `Move`, `Close`, `Panel`, `Command`). Hasta que quien la usa asigna `Layout`, la vista sigue mostrando la que tiene (un divisor soltado queda donde se soltó). Asignar `Layout` termina cualquier arrastre.
- Lo que es de la ventana vive en la vista y no se guarda: `Maximized` (con `MaximizedChanged`) y `Folded` (con `FoldedChanged`). `IsDrawn(id)` dice si un panel se dibuja ahora.
- Los comandos (§6) son de la app: los pone en su catálogo con `WorkspaceCommands.Catalog()` y, al dispararse, llama a `view.Run(comando, nuevoPanel)`; `view.CanRun(comando)` sirve para apagar un menú. `workspace.reset` levanta `ResetRequested`. La vista no escucha teclas globales: el catálogo de la app decide.
- Otras propiedades: `Metrics` (`MosaicMetrics`), `CustomStyle` (un `MosaicStyle` propio; sin él sigue al tema y se repinta con `ThemeService.Changed`), `EmptyContent` (sin paneles; por omisión «Sin paneles»).
- Lo que hace la vista: divisores arrastrables con cursor de cambio de tamaño, doble clic que iguala, flechas que mueven 5 % y Narrador por el patrón RangeValue; marco y cabecera con el glifo del tipo, el título, maximizar y cerrar (si el tipo lo permite); clic o foco de teclado dentro del panel lo enfoca; arrastrar la cabecera sobre otro panel lo pone a un lado o lo intercambia (el tercio del centro), con el aviso de dónde cae; el panel con el foco lleva su marco en el acento y está seleccionado para Narrador.

### Paneles propios

Una app cuyos paneles no son `WorkspacePanel` (sin `kind`: un renderizador, una fuente, sus filtros) usa el modelo con su propio layout y dibuja el árbol con `MosaicTreeView`, poniendo ella el panel entero, cabecera incluida. Es lo que en Swift hacen `MosaicLayout` y `MosaicTreeView`.

```csharp
// El modelo: los seis campos de §2 y lo que la app quiera además (no lo lee el módulo; cada edición lo conserva).
sealed record SourcePanel(string Id, string Renderer, string Source) : IMosaicPanel;

sealed record MyLayout : IMosaicLayout<SourcePanel, MyLayout>
{
    public int Version { get; init; } = MosaicLayouts.CurrentVersion;
    public MosaicNode? Root { get; init; }
    public IReadOnlyList<SourcePanel> Panels { get; init; } = Array.Empty<SourcePanel>();
    public IReadOnlyList<string> Pinned { get; init; } = Array.Empty<string>();
    public IReadOnlyList<string> Hidden { get; init; } = Array.Empty<string>();   // omítelo si no hay ocultos
    public string? Focused { get; init; }
    public string Page { get; init; } = "";                                       // de la app

    public MyLayout With(MosaicLayoutParts<SourcePanel> parts) => this with
    {
        Version = parts.Version, Root = parts.Root, Panels = parts.Panels,
        Pinned = parts.Pinned, Hidden = parts.Hidden, Focused = parts.Focused,
    };
}

// Las mismas ediciones que PanelLayout, puras:
layout = layout.Normalized();
if (layout.TryAdd(new SourcePanel(layout.NextPanelId(), "chart", "items"), out var added, edge: MosaicEdge.Bottom)) layout = added;
var step = layout.Apply(WorkspaceCommand.FocusNext, maximized, folded);   // MosaicStep<MyLayout>; folded: tree.Folded

// La vista: la app da el elemento de cada panel por su id y aplica lo que la vista propone.
var tree = new MosaicTreeView
{
    PanelContent = id => layout.Panel(id) is { } panel ? new MyPanelFrame(panel) : null,
    Minimum = id => new MosaicSize(260, 180),
    FoldOrder = Array.Empty<string>(),
};
tree.TreeChanged += (_, e) => Apply(layout.WithFractions(e.Fractions, e.Path));
void Apply(MyLayout next)
{
    layout = next;
    tree.Batch(() => { tree.Root = layout.Root; tree.Hidden = layout.Hiding(); });
    SaveLater(layout);
}
```

- **`MosaicTreeView` no guarda ni recalcula**: un divisor soltado, con doble clic (partes iguales entre los visibles) o movido con las flechas (5 %) o con Narrador (patrón RangeValue) levanta `TreeChanged` con `Root` (el árbol cambiado), `Path` y `Fractions` del split. Mientras no se asigne `Root`, el split se queda donde se soltó; asignar `Root` termina cualquier arrastre.
- `PanelContent` (`Func<string, UIElement?>`) se llama **una vez por id** mientras el id esté en el árbol: mover, cambiar de tamaño, ocultar o plegar no rehace el elemento. Devolver `null` deja el hueco vacío y se vuelve a preguntar en el siguiente redibujo. `Refresh(id)` (o `Refresh()` para todos) suelta el elemento y lo pide de nuevo; `ContentOf(id)` da el que hay. La vista no toca la `Visibility` del elemento de la app: lo envuelve en su propio `Border`.
- `Hidden` (§3 «Ocultos»; el último visible se dibuja igual), `Minimum` (el mínimo de cada panel, cabecera incluida; sin él, `Metrics.MinimumPane`), `FoldOrder` (quién se pliega primero; vacío, nadie) con `Folded` y `FoldedChanged`, `Alone` (el panel maximizado, que llena la vista sin cambiar de padre), `Metrics`, `CustomStyle` e `IsDrawn(id)`. `Batch(acción)` cambia varias con un solo redibujo.
- **Lo que pone la app**: la cabecera, el foco, cerrar y maximizar, y arrastrar un panel sobre otro para moverlo o intercambiarlo (en Swift eso es de la vista completa, no del árbol). Para el arrastre, `MosaicEdges.At(punto, tamaño)` dice el borde y `HintRect` el aviso, y `layout.TryMove(id, destino, borde, out var movido)` hace el cambio; `MosaicWorkspaceView` es el ejemplo.
- `MosaicWorkspaceView` está construida sobre `MosaicTreeView`, como en Swift: sus marcos son el `PanelContent` del árbol.

### `SidePane`

```csharp
var side = new SidePane { Edge = SidePaneEdge.Leading, Key = "library", MinimumPaneWidth = 180, MaximumPaneWidth = 420, Pane = list };
```

Una columna lateral con su asidero: arrastrar, flechas o Narrador (20 DIPs por paso). Con `Key`, el ancho se guarda en `Storage` como `pane.width.<key>` (una preferencia de la ventana, nunca del documento). `PaneWidthChanged` avisa cada ancho elegido.

### `MosaicStyle`

`MosaicStyle.Current()` sale de los pinceles compartidos del tema (`line`, `surface`, `ink`, `muted`), el acento como texto para el foco y el divisor bajo el puntero, y el radio de panel del skin; en alto contraste, los colores del sistema. Ninguna vista pregunta qué skin está activo.

## Lo que no se portó

- **`WorkspaceModel`** (guardar con demora de 600 ms, revisión optimista y conflicto, restablecer) y **`WorkspacePersistence`/`DefaultsWorkspaces`**: en Windows los guarda quien usa la vista, en su motor; la vista sólo propone.
- **La lectura y escritura de un layout propio**: `IMosaicLayout` da las comprobaciones y ediciones, no el JSON; una app con su propio layout lo lee y escribe ella (o guarda lo suyo en `Options` y las claves propias de un `PanelLayout`, que se conservan, §4).
- **Atajos por omisión en la vista**: los ids, títulos y teclas están en `WorkspaceCommands`; el atajo lo une el catálogo de la app.
- **Ventanas flotantes** y **presets compartidos**: siguen abiertos en el contrato (§9).

## Lo que falta comprobar en el PC

Que compilen con `TreatWarningsAsErrors` el layout genérico y `MosaicTreeView` (también dentro de una app, con el analizador de CsWinRT), que pasen `WorkspaceTests`, `MosaicLayoutTests` y `CanonicalJsonTests`, que `MosaicWorkspaceView` se comporte igual sobre el árbol, y en una ventana real: el arrastre de divisores y de cabeceras, el cursor, el foco por clic y por teclado, el plegado al achicar la ventana, Narrador sobre divisores, paneles y la columna lateral, y el aspecto en cada skin y en alto contraste.
