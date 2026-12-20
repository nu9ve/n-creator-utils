using System.Text.Json.Nodes;

namespace Nu9ve.Workspace;

// nu9ve-workspace-v1 §6 · origen: swift/Sources/Nu9veWorkspace/WorkspaceCommands.swift. The mosaic's keyboard as
// commands of nu9ve-commands-v1. The app adds them to its own catalog (so the menu, the palette, the controller and the
// person's own keys all see them) and runs them with Apply, on a PanelLayout or on any IMosaicLayout. They change a
// preference of the app, never the document: level `show`.

/// <summary>The mosaic's commands (§6).</summary>
public enum WorkspaceCommand
{
    FocusNext, FocusPrevious, FocusLeft, FocusRight, FocusUp, FocusDown,
    SplitRight, SplitDown, ClosePanel, ToggleMaximize, Equalize, Reset,
}

/// <summary>What <c>WorkspaceCommands.Apply</c> gives back on a <see cref="PanelLayout"/>: the new layout, the panel shown
/// alone (a state of the window, not saved) and whether anything changed.</summary>
public readonly record struct WorkspaceStep(PanelLayout Layout, string? Maximized, bool Changed);

/// <summary>What <c>WorkspaceCommands.Apply</c> gives back on any <see cref="IMosaicLayout{TPanel, TLayout}"/>: the same
/// as <see cref="WorkspaceStep"/>, with the app's own layout.</summary>
public readonly record struct MosaicStep<TLayout>(TLayout Layout, string? Maximized, bool Changed);

public static class WorkspaceCommands
{
    public static IReadOnlyList<WorkspaceCommand> All { get; } = Enum.GetValues<WorkspaceCommand>();

    /// <summary>The command's id in the catalog (<c>workspace.focus_next</c>…).</summary>
    public static string Id(this WorkspaceCommand command) => command switch
    {
        WorkspaceCommand.FocusNext => "workspace.focus_next",
        WorkspaceCommand.FocusPrevious => "workspace.focus_previous",
        WorkspaceCommand.FocusLeft => "workspace.focus_left",
        WorkspaceCommand.FocusRight => "workspace.focus_right",
        WorkspaceCommand.FocusUp => "workspace.focus_up",
        WorkspaceCommand.FocusDown => "workspace.focus_down",
        WorkspaceCommand.SplitRight => "workspace.split_right",
        WorkspaceCommand.SplitDown => "workspace.split_down",
        WorkspaceCommand.ClosePanel => "workspace.close_panel",
        WorkspaceCommand.ToggleMaximize => "workspace.toggle_maximize",
        WorkspaceCommand.Equalize => "workspace.equalize",
        _ => "workspace.reset",
    };

    /// <summary>The command with this catalog id, or null.</summary>
    public static WorkspaceCommand? FromId(string? id) => All.Where(c => c.Id() == id).Select(c => (WorkspaceCommand?)c).FirstOrDefault();

    /// <summary>The Spanish title (theme §9: the app translates it in its catalog).</summary>
    public static string Title(this WorkspaceCommand command) => command switch
    {
        WorkspaceCommand.FocusNext => "Panel siguiente",
        WorkspaceCommand.FocusPrevious => "Panel anterior",
        WorkspaceCommand.FocusLeft => "Ir al panel de la izquierda",
        WorkspaceCommand.FocusRight => "Ir al panel de la derecha",
        WorkspaceCommand.FocusUp => "Ir al panel de arriba",
        WorkspaceCommand.FocusDown => "Ir al panel de abajo",
        WorkspaceCommand.SplitRight => "Dividir a la derecha",
        WorkspaceCommand.SplitDown => "Dividir abajo",
        WorkspaceCommand.ClosePanel => "Cerrar el panel",
        WorkspaceCommand.ToggleMaximize => "Maximizar o restaurar el panel",
        WorkspaceCommand.Equalize => "Igualar los paneles",
        _ => "Restablecer la disposición",
    };

    /// <summary>
    /// The keys by default as the catalog writes them (§6, the same text as the Swift module: ⌃ is Ctrl, ⌥ is Alt, ⇧ is
    /// Shift; on Windows the app shows them as Ctrl+Alt+→). Null: no key by default. The person and the app can change them.
    /// </summary>
    public static string? Keys(this WorkspaceCommand command) => command switch
    {
        WorkspaceCommand.FocusNext => "⌃⇥",
        WorkspaceCommand.FocusPrevious => "⌃⇧⇥",
        WorkspaceCommand.FocusLeft => "⌃⌥←",
        WorkspaceCommand.FocusRight => "⌃⌥→",
        WorkspaceCommand.FocusUp => "⌃⌥↑",
        WorkspaceCommand.FocusDown => "⌃⌥↓",
        WorkspaceCommand.ToggleMaximize => "⌃⌥↩",
        _ => null,
    };

    /// <summary>Its entry for the app's catalog (nu9ve-commands-v1 §2), in <paramref name="group"/> (the app's menu,
    /// «Ventana» by default): <c>kind: trigger</c>, <c>level: show</c>, no <c>run</c>.</summary>
    public static JsonObject Entry(this WorkspaceCommand command, string group = "Ventana")
    {
        var entry = new JsonObject
        {
            ["id"] = command.Id(), ["title"] = command.Title(), ["group"] = group, ["kind"] = "trigger", ["level"] = "show",
        };
        if (command.Keys() is { } keys) entry["keys"] = keys;
        return entry;
    }

    /// <summary>The entries the app adds to its catalog, in menu order.</summary>
    public static JsonArray Catalog(string group = "Ventana")
    {
        var array = new JsonArray();
        foreach (var command in All) array.Add(command.Entry(group));
        return array;
    }

    /// <summary>
    /// Runs a command on the layout (§6). <paramref name="maximized"/> is the panel shown alone, a state of the window and
    /// not of the layout; a hidden panel is never maximized. The focus moves only between panels shown: neither hidden
    /// nor in <paramref name="folded"/>, the ones the window has no room for now (§3 «Plegar»). <paramref name="newPanel"/>
    /// makes the copy a split adds from the focused panel and a free id (null: splitting does nothing).
    /// <see cref="WorkspaceCommand.Reset"/> is the app's: it reads its preset and asks its store to forget this workspace;
    /// here it changes nothing.
    /// </summary>
    public static WorkspaceStep Apply(this PanelLayout layout, WorkspaceCommand command, string? maximized,
        IReadOnlySet<string>? folded = null, Func<WorkspacePanel, string, WorkspacePanel>? newPanel = null)
    {
        var step = Apply<WorkspacePanel, PanelLayout>(layout, command, maximized, folded, newPanel);
        return new WorkspaceStep(step.Layout, step.Maximized, step.Changed);
    }

    /// <summary>
    /// The same as the <c>Apply</c> of a <see cref="PanelLayout"/>, on any layout
    /// (<see cref="IMosaicLayout{TPanel, TLayout}"/>): the same rules, with the app's own panels and layout.
    /// </summary>
    public static MosaicStep<TLayout> Apply<TPanel, TLayout>(this IMosaicLayout<TPanel, TLayout> layout, WorkspaceCommand command,
        string? maximized, IReadOnlySet<string>? folded = null, Func<TPanel, string, TPanel>? newPanel = null)
        where TPanel : IMosaicPanel where TLayout : IMosaicLayout<TPanel, TLayout>
    {
        var next = (TLayout)layout;
        var before = maximized;
        var current = layout.FocusedId();
        var hiding = new HashSet<string>(layout.Hidden);
        if (folded is not null) hiding.UnionWith(folded);
        switch (command)
        {
            case WorkspaceCommand.FocusNext or WorkspaceCommand.FocusPrevious:
                if (layout.Root?.PanelAfter(current, command == WorkspaceCommand.FocusPrevious, hiding) is { } after)
                    next = layout.With(layout.Parts() with { Focused = after });
                break;
            case WorkspaceCommand.FocusLeft or WorkspaceCommand.FocusRight or WorkspaceCommand.FocusUp or WorkspaceCommand.FocusDown:
                var direction = command switch
                {
                    WorkspaceCommand.FocusLeft => MosaicDirection.Left,
                    WorkspaceCommand.FocusRight => MosaicDirection.Right,
                    WorkspaceCommand.FocusUp => MosaicDirection.Up,
                    _ => MosaicDirection.Down,
                };
                if (current is not null && layout.Root?.Neighbor(current, direction, hiding) is { } neighbor)
                    next = layout.With(layout.Parts() with { Focused = neighbor });
                break;
            case WorkspaceCommand.SplitRight or WorkspaceCommand.SplitDown:
                if (current is null || layout.Panel(current) is not { } spec || newPanel is null) break;
                var edge = command == WorkspaceCommand.SplitRight ? MosaicEdge.Trailing : MosaicEdge.Bottom;
                if (layout.Root?.CanSplit(current, edge) != true) break;
                if (layout.TryAdd(newPanel(spec, layout.NextPanelId()), out var added, current, edge)) next = added;
                maximized = null;
                break;
            case WorkspaceCommand.ClosePanel:
                if (current is null) break;
                if (maximized == current) maximized = null;
                next = layout.Remove(current);
                break;
            case WorkspaceCommand.ToggleMaximize:
                if (current is null) break;
                maximized = maximized == current ? null : current;
                break;
            case WorkspaceCommand.Equalize:
                next = layout.With(layout.Parts() with { Root = layout.Root?.Equalized() });
                break;
            case WorkspaceCommand.Reset:
                break;
        }
        if (maximized is not null && (!next.HasPanel(maximized) || next.Hidden.Contains(maximized))) maximized = null;
        if (next.Focused != current && maximized is not null && next.Focused is { } focused) maximized = focused;
        var changed = next.Root != layout.Root
            || !next.Panels.Select(p => p.Id).SequenceEqual(layout.Panels.Select(p => p.Id))
            || next.Focused != layout.Focused
            || maximized != before;
        return new MosaicStep<TLayout>(next, maximized, changed);
    }
}
