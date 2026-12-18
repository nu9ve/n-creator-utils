using Microsoft.UI.Xaml;
using Nu9ve.Workspace;
using Nu9ve.WinUI.Controls;

namespace Nu9ve.WinUI.Workspace;

// nu9ve-workspace-v1 §1 · origen: swift/Sources/Nu9veWorkspaceUI/PanelRegistry.swift. The module draws the mosaic and
// the panels' chrome; what is inside each panel is the app's. The app registers one renderer per kind and the module
// asks it for the view of each panel. A kind no renderer knows gets a fallback that says so and shows no data.

/// <summary>
/// What a renderer receives for one panel. The view keeps one context per panel for as long as the panel lives, and
/// updates it in place: a renderer that shows the focus or more when maximized listens to <see cref="Changed"/>.
/// </summary>
public sealed class PanelContext
{
    readonly Action<WorkspacePanel> update;

    internal PanelContext(WorkspacePanel panel, Action<WorkspacePanel> update)
    {
        Panel = panel;
        this.update = update;
    }

    /// <summary>The panel as the layout has it now: its id, kind, title and options.</summary>
    public WorkspacePanel Panel { get; private set; }
    public bool IsFocused { get; private set; }
    /// <summary>Shown alone (maximized): a renderer may show more.</summary>
    public bool IsMaximized { get; private set; }

    /// <summary>Raised on the UI thread when <see cref="Panel"/>, <see cref="IsFocused"/> or <see cref="IsMaximized"/> changed.</summary>
    public event EventHandler? Changed;

    /// <summary>
    /// Changes this panel (its title or options). The view raises <see cref="MosaicWorkspaceView.LayoutChanged"/> with
    /// the new layout; it is saved as any other change, by whoever owns the layout.
    /// </summary>
    public void Update(WorkspacePanel next) => update(next with { Id = Panel.Id });

    internal void Set(WorkspacePanel panel, bool focused, bool maximized)
    {
        if (panel.Equals(Panel) && focused == IsFocused && maximized == IsMaximized) return;
        Panel = panel;
        IsFocused = focused;
        IsMaximized = maximized;
        Changed?.Invoke(this, EventArgs.Empty);
    }
}

/// <summary>One kind of panel: its <see cref="PanelKind"/> (name, glyph, leasts, fold order) and the factory of its view.</summary>
public sealed class PanelRenderer(PanelKind kind, Func<PanelContext, UIElement> create)
{
    public PanelKind Kind { get; } = kind;
    /// <summary>Makes the view of a panel of this kind, once per panel (moving or resizing never makes it again).</summary>
    public Func<PanelContext, UIElement> Create { get; } = create;
}

/// <summary>The app's renderers by kind (§1). No view of the mosaic knows the app's kinds: their content comes from here.</summary>
public sealed class PanelRegistry
{
    readonly Dictionary<string, PanelRenderer> renderers = new(StringComparer.Ordinal);

    public PanelRegistry(IEnumerable<PanelRenderer>? initial = null)
    {
        foreach (var renderer in initial ?? []) Add(renderer);
    }

    /// <summary>Adds a renderer, or replaces the one of the same kind.</summary>
    public PanelRegistry Add(PanelRenderer renderer)
    {
        renderers[renderer.Kind.Kind] = renderer;
        return this;
    }

    /// <summary>Adds a renderer from its kind and its factory.</summary>
    public PanelRegistry Add(PanelKind kind, Func<PanelContext, UIElement> create) => Add(new PanelRenderer(kind, create));

    public IReadOnlyCollection<PanelRenderer> Renderers => renderers.Values;

    public PanelRenderer? Renderer(string kind) => renderers.GetValueOrDefault(kind);

    public PanelKind? Kind(string kind) => Renderer(kind)?.Kind;

    /// <summary>A panel's least size: its kind's, or <paramref name="pane"/> on the axes its kind does not set.</summary>
    public MosaicSize MinimumSize(WorkspacePanel panel, double pane) => PanelKind.MinimumSize(Kind(panel.Kind), pane);

    /// <summary>The panels of a layout that may fold, in the order they fold (§3 «Plegar»).</summary>
    public IReadOnlyList<string> FoldOrder(PanelLayout layout) => PanelKind.FoldingOrder(layout, Kind);

    /// <summary>What the header says: the panel's title, or its kind's.</summary>
    public string Title(WorkspacePanel panel) => PanelKind.HeaderTitle(panel, Kind(panel.Kind));

    /// <summary>The kind's glyph, or a generic panel glyph for a kind no renderer knows.</summary>
    public string Glyph(WorkspacePanel panel) => Kind(panel.Kind)?.Glyph ?? "\uE737";

    /// <summary>Whether the person can close the panel (a kind no renderer knows can be closed).</summary>
    public bool Closable(WorkspacePanel panel) => Kind(panel.Kind)?.Closable ?? true;

    /// <summary>The view of a panel: its renderer's, or <see cref="Fallback"/>.</summary>
    public UIElement Create(PanelContext context) =>
        Renderer(context.Panel.Kind) is { } renderer ? renderer.Create(context) : Fallback(context.Panel);

    /// <summary>
    /// The panel of a kind no renderer knows: an empty state that names the kind and nothing else. It shows no data and
    /// does not guess one, so a layout saved by a newer app opens without losing or inventing anything; the panel keeps
    /// its place, its options and its unknown keys.
    /// </summary>
    public static UIElement Fallback(WorkspacePanel panel) => new NuEmptyState
    {
        Message = MosaicText.UnknownKind(panel.Kind), Glyph = "\uE9CE",
    };
}
