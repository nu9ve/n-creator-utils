using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Pages.FlowRun;
using Nuun.Pages.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Home;

/// <summary>
/// «Poner al día» at the top of Inicio's right column (Mac CatchupPanel, two rows): the state and its summary with
/// «Actualizar», «Elegir fuente…» and the batch button; then one chip per kind of pending, with its count, its color
/// and a menu («Incluir en «Poner al día»», «Ver contenido», «Expulsar SD de forma segura», «Ahora no», «No volver a
/// preguntar», «Descartar aviso…»). A chip opens the run at its first row.
/// </summary>
public static class CatchUpPanel
{
    public static UIElement Build(AppState state, MainWindow shell)
    {
        var entries = CatchUpState.Entries();
        var summary = CatchUpChips.Summarize(entries);
        var selectable = CatchUpState.Items.Count(CatchUpState.Selectable);
        var busy = CatchUpState.Run is { Stage: RunStage.Applying };

        var stateIcon = CatchUpState.Loading ? (UIElement)LibraryKit.Spinner(16)
            : UI.Icon(summary.IsEmpty ? Glyphs.Check : Glyphs.CatchUp, 16, summary.Role);
        var title = UI.Text(Loc.T("Poner al día"), TextRole.Heading, 15);
        var line = UI.Colored(!state.Calls.IsLive ? Loc.T("Sin el motor no hay pendientes que leer.") : CatchUpState.Loaded ? summary.Text : Loc.T("Leyendo pendientes…"),
            summary.IsEmpty ? "muted" : summary.Role, 12);
        line.TextTrimming = TextTrimming.CharacterEllipsis;

        var refresh = LibraryKit.IconButton(Glyphs.Refresh, Loc.T("Actualizar"), () => _ = CatchUpState.RefreshAsync(state));
        refresh.IsEnabled = state.Calls.IsLive && !CatchUpState.Loading;
        var choose = UI.Button(Loc.T("Elegir fuente…"), () =>
        {
            if (!state.Busy) state.NewIngest();
            shell.Navigate("ingest");
        }, glyph: Glyphs.Folder);
        choose.IsEnabled = !state.Busy && !busy;
        var batch = UI.Button(selectable > 0 ? Loc.F("Poner al día · {0}", selectable) : Loc.T("Poner al día"), () =>
        {
            CatchUpState.StartCatchUp(state);
            shell.Navigate("ingest");
        }, prominent: selectable > 0, glyph: Glyphs.Play);
        batch.IsEnabled = selectable > 0 && !busy && !state.Busy;
        if (busy)
        {
            batch = UI.Button(Loc.T("Ver el recorrido"), () => shell.Navigate("ingest"), prominent: true, glyph: Glyphs.Play);
        }
        AutomationProperties.SetName(batch, selectable > 0 ? Loc.F("Poner al día, {0} pendientes marcados", selectable) : Loc.T("Poner al día"));

        var first = UI.Columns(
            (stateIcon, new GridLength(24)),
            (UI.Column(0, title, line), new GridLength(1, GridUnitType.Star)),
            (UI.Row(Space.S4, refresh, choose, batch), GridLength.Auto));
        first.ColumnSpacing = Space.S8;

        var chips = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal };
        foreach (var chip in CatchUpChips.Chips(entries))
        {
            var button = Chip(state, shell, chip, entries);
            button.Margin = new Thickness(0, 0, Space.S4, Space.S4);
            chips.Children.Add(button);
        }
        var column = UI.Column(Space.S8, first);
        if (chips.Children.Count > 0) column.Children.Add(chips);
        if (CatchUpState.Error is { } error) column.Children.Add(UI.Colored(error, "danger", 12));
        var surface = UI.Surface(SurfaceKind.Panel, column, Space.S12);
        AutomationProperties.SetName(surface, Loc.T("Poner al día"));
        return surface;
    }

    static NuButton Chip(AppState state, MainWindow shell, CatchUpChip chip, IReadOnlyList<CatchUpEntry> entries)
    {
        var role = CatchUpChips.Role(chip.Status);
        var name = CatchUpChips.Name(chip.Kind);
        var content = UI.Row(Space.S4, UI.Icon(CatchUpChips.Glyph(chip.Kind), 12, role), UI.Text(name, TextRole.Body, 12),
            UI.Colored(chip.CountLabel, role, 12, strong: true));
        var button = new NuButton { Content = content, Padding = new Thickness(8, 2, 8, 2), MinHeight = 26 };
        var status = chip.Status switch { CatchUpStatus.Blocked => Loc.T("bloqueado"), CatchUpStatus.Review => Loc.T("por revisar"), _ => Loc.T("se prepara solo") };
        AutomationProperties.SetName(button, Loc.F("{0}: {1}, {2}. Abre el recorrido; menú con más acciones", name, chip.Count, status));
        ToolTipService.SetToolTip(button, $"{name} · {chip.CountLabel} · {status}");
        button.Click += (_, _) =>
        {
            if (CatchUpState.Run is { Stage: RunStage.Applying }) { shell.Navigate("ingest"); return; }
            CatchUpState.OpenChip(state, chip);
            shell.Navigate("ingest");
        };
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var items = chip.Ids.Select(id => CatchUpState.Items.FirstOrDefault(i => i.Id == id)).OfType<CatchUpItem>().ToList();
            if (items.Count == 1) Fill(menu.Items, state, shell, items[0]);
            else
                foreach (var item in items)
                {
                    var sub = new MenuFlyoutSubItem { Text = item.Title };
                    Fill(sub.Items, state, shell, item);
                    menu.Items.Add(sub);
                }
            if (menu.Items.Count == 0) menu.Items.Add(LibraryKit.Item(Loc.T("Sin pendientes"), null));
        };
        menu.Items.Add(LibraryKit.Item(name, null));
        button.ContextFlyout = menu;
        return button;
    }

    /// <summary>A row's menu (Mac catchupChip contextMenu): only what applies to its kind.</summary>
    static void Fill(IList<MenuFlyoutItemBase> items, AppState state, MainWindow shell, CatchUpItem item)
    {
        var include = new ToggleMenuFlyoutItem
        {
            Text = Loc.T("Incluir en «Poner al día»"), IsChecked = CatchUpState.Selectable(item), IsEnabled = item.Blocked is null,
        };
        include.Click += (_, _) => _ = CatchUpState.SetIncludedAsync(state, item, include.IsChecked);
        items.Add(include);
        if (item.Blocked is { } reason) items.Add(LibraryKit.Unavailable(Loc.T("Bloqueado"), Glyphs.Info, reason));

        // Mac openCatchupItem: a copy between work disks opens «Copiar al otro disco» prefilled with the suggestion.
        if (item.Action == StepAction.Suite && !item.IsConversations && item.Payload is { } suggestion)
            items.Add(LibraryKit.Item(Loc.T("Copiar al otro disco…"), () => Nuun.Pages.Disks.WorkCopyView.Open(state, shell, suggestion), "\uE8C8",
                enabled: item.Blocked is null && !state.Busy));
        items.Add(Content(shell, item));
        if (item.Action == StepAction.Card)
        {
            var identity = J.At(item.Payload, "identity");
            items.Add(LibraryKit.Item(Loc.T("Expulsar SD de forma segura"), identity is JsonObject ? () => _ = EjectAsync(state, item, identity) : null, "\uE7E8"));
        }
        items.Add(new MenuFlyoutSeparator());
        if (item.Action is StepAction.Card or StepAction.Suite)
            items.Add(LibraryKit.Item(Loc.T("Ahora no"), () => CatchUpState.Hide(item), Glyphs.Cancel));
        if (item.Action == StepAction.Suite && !item.IsConversations)
            items.Add(LibraryKit.Item(Loc.T("No volver a preguntar"), () => _ = CatchUpState.SilenceSuggestionAsync(state, item)));
        if (item.Action == StepAction.Job)
            items.Add(LibraryKit.Item(Loc.T("Descartar aviso…"), () => _ = DismissAsync(state, shell, item)));
    }

    /// <summary>«Ver contenido»: the folder in the Explorer, or the screen where the row is looked at.</summary>
    static MenuFlyoutItem Content(MainWindow shell, CatchUpItem item)
    {
        const string glyph = "\uE8A7";
        return item.Action switch
        {
            StepAction.Card or StepAction.Stalker => LibraryKit.Item(Loc.T("Ver contenido"), () => LibraryKit.Reveal(item.Key), glyph),
            StepAction.Finals when J.S(item.Payload, "folder") is { Length: > 0 } folder => LibraryKit.Item(Loc.T("Ver contenido"), () => LibraryKit.Reveal(folder), glyph),
            StepAction.Work => LibraryKit.Item(Loc.T("Ver contenido"), () => shell.ShowLibrary("files"), glyph),
            StepAction.Job => LibraryKit.Item(Loc.T("Ver actividad"), () => shell.ShowLibrary("activity"), glyph),
            StepAction.Suite when item.IsConversations => LibraryKit.Item(Loc.T("Ver conversaciones"), () => shell.Navigate("flows"), glyph),
            StepAction.Suite => LibraryKit.Item(Loc.T("Ver discos"), () => shell.ShowLibrary("disks"), glyph),
            StepAction.Missions => LibraryKit.Unavailable(Loc.T("Ver contenido"), glyph, CatchUpItems.MissionsUnavailable),
            StepAction.Closure when item.Blocked is null => LibraryKit.Item(Loc.T("Ver proyecto"), () => shell.ShowProjects(item.Title), glyph),
            StepAction.Closure => LibraryKit.Unavailable(Loc.T("Ver contenido"), glyph, item.Blocked ?? CatchUpItems.ClosureUnavailable),
            StepAction.LocalRelease => LibraryKit.Unavailable(Loc.T("Ver contenido"), glyph, CatchUpItems.ReleaseUnavailable),
            _ => LibraryKit.Item(Loc.T("Ver contenido"), null, glyph),
        };
    }

    /// <summary>«Expulsar SD de forma segura» (`eject_card`): the engine checks the card is still the one it read.</summary>
    static async Task EjectAsync(AppState state, CatchUpItem item, JsonNode? identity)
    {
        var parameters = new JsonObject { ["source"] = item.Key, ["identity"] = J.Copy(identity) };
        var problem = await state.OperateAsync(Loc.F("Expulsando «{0}»…", item.Title), () => state.Calls.WriteAsync("eject_card", parameters),
            Loc.F("«{0}» se puede retirar", item.Title));
        if (problem is not null) state.Report(problem);
        else await CatchUpState.RefreshAsync(state);
    }

    /// <summary>«Descartar aviso…» (`dismiss_job`): the warning leaves Inicio; the job keeps its state and Actividad lists it.</summary>
    static async Task DismissAsync(AppState state, MainWindow shell, CatchUpItem item)
    {
        var text = UI.Text(Loc.T("El aviso deja Inicio y «Poner al día». El trabajo conserva su estado y su diario, y sigue en Biblioteca → Actividad."));
        text.TextWrapping = TextWrapping.Wrap;
        if (!await LibraryKit.AskAsync(shell, Loc.F("Descartar el aviso de «{0}»", item.Title), text, Loc.T("Descartar aviso"))) return;
        var problem = await state.OperateAsync(Loc.T("Descartando el aviso…"),
            () => state.Calls.WriteAsync("dismiss_job", new JsonObject { ["job_id"] = item.Key, ["dismissed"] = true }), Loc.T("Aviso descartado"));
        if (problem is not null) state.Report(problem);
    }
}
