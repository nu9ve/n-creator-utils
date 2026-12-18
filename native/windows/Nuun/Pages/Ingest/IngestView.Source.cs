using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Ingest;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Pages.Ingest;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages;

/// <summary>Entrada, first half: the source tiles, the batch's project, profile and place (Mac `SourceStep`).</summary>
public sealed partial class IngestView
{
    /// <summary>Compact: the source and assignment block opens and closes (Mac `inputOptionsExpanded`).</summary>
    bool sourceExpanded = true;
    string? sourceExpandedFor;

    IEnumerable<UIElement> EntryParts()
    {
        if (Compact)
        {
            // Opens by itself while there is no source, and closes once one is chosen.
            if (sourceExpandedFor != Draft.Source) { sourceExpanded = Draft.Source.Length == 0; sourceExpandedFor = Draft.Source; }
            var title = Draft.Source.Length == 0 ? (UIElement)UI.Text(Loc.T("Fuente y asignación"), TextRole.Body)
                : UI.Row(Space.S8, UI.Icon(Draft.SourceKind == "stalker" ? Glyphs.Capture : Glyphs.Ingest, 14),
                    Trim(UI.Text(Draft.SourceKind == "stalker" ? "Stalker" : state.Source?.Name ?? IngestUnit.FileName(Draft.Source), TextRole.Body)));
            var toggle = new Button
            {
                Content = UI.Row(Space.S8, UI.Icon(sourceExpanded ? "\uE70D" : "\uE76C", 10, "muted"), title),
                Background = null, BorderThickness = new Thickness(0), Padding = Space.Pad(0, Space.S4),
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            };
            AutomationProperties.SetName(toggle, sourceExpanded ? Loc.T("Ocultar fuente y asignación") : Loc.T("Mostrar fuente y asignación"));
            toggle.Click += (_, _) => { sourceExpanded = !sourceExpanded; Rebuild(); };
            yield return toggle;
        }
        if (!Compact || sourceExpanded) yield return SourceStep();
        yield return UI.Rule();
        yield return ContentStep();
        if (Compact && Draft.Source.Length > 0)
        {
            yield return UI.Rule();
            yield return ProjectField(compact: true);
        }
    }

    UIElement SourceStep()
    {
        var column = UI.Column(Space.S8, SectionHeader.Build(Loc.T("Fuente")));
        if (state.Parked.Count > 0)
        {
            var menu = new MenuFlyout();
            foreach (var path in state.Parked.Keys.Order(StringComparer.Ordinal))
            {
                var item = new MenuFlyoutItem { Text = IngestUnit.FileName(path.TrimEnd('\\', '/')) is { Length: > 0 } name ? name : path };
                item.Click += (_, _) => state.RestoreDraft(path);
                menu.Items.Add(item);
            }
            var resume = new DropDownButton { Content = Loc.T("Retomar otro ingreso de esta sesión"), Flyout = menu, IsEnabled = !state.Busy };
            column.Children.Add(resume);
        }
        column.Children.Add(SourceTiles());
        if (StalkerFolderChoice() is { } folders) column.Children.Add(folders);
        if (!Compact)
        {
            column.Children.Add(SectionHeader.Build(Loc.T("Proyecto")));
            column.Children.Add(ProjectField(compact: false));
        }
        column.Children.Add(DetailsRow());
        column.IsHitTestVisible = !state.Busy;
        return column;
    }

    // ---------- Tiles (Mac `SourceTiles`) ----------

    UIElement SourceTiles()
    {
        var width = Compact ? 210 : 230;
        var row = UI.Row(Space.S8);
        foreach (var card in state.Cards) row.Children.Add(CardTile(card, width));
        // Stalker only with something to back up (or while it is the source).
        if (state.ShowsStalkerSource)
        {
            var selected = Draft.SourceKind == "stalker" && state.CaptureRoots.Contains(Draft.Source);
            row.Children.Add(Tile(selected, Glyphs.Capture, "Stalker", Loc.Count(state.PendingCaptures.Count, "{0} sesión pendiente", "{0} sesiones pendientes"), null, width,
                () => state.SelectStalker(), null));
        }
        var known = state.Cards.Any(c => c.Path == Draft.Source) || state.CaptureRoots.Contains(Draft.Source);
        if (Draft.Source.Length > 0 && !known)
            row.Children.Add(Tile(true, Draft.SourceKind == "stalker" ? Glyphs.Capture : Glyphs.Folder,
                state.Source?.Name ?? IngestUnit.FileName(Draft.Source), Draft.Source, null, width, () => state.GoTo(IngestStage.Content), null));
        row.Children.Add(OtherSourceTile(width));
        var scroll = new ScrollViewer
        {
            Content = row, HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Padding = new Thickness(0, 1, 0, Space.S8),
        };
        var column = UI.Column(Space.S4, scroll);
        if (state.Cards.Count == 0 && !state.AnyDestinationOnline && !state.Maqueta)
            column.Children.Add(Wrap(UI.Text(Loc.T("Conecta tu disco de respaldo para que nüün sugiera las SD conectadas."), TextRole.Muted, 12)));
        return column;
    }

    UIElement CardTile(SourceCard card, double width)
    {
        string subtitle;
        string? detail;
        if (state.Ejecting == card.Path) { subtitle = Loc.T("Expulsando…"); detail = null; }
        else if (card.Hint is { } hint)
        {
            var capacity = J.D(hint, "capacity_bytes");
            subtitle = IngestText.CardKind(hint)
                + (capacity > 0 ? $" · {Presentation.Bytes((long)J.D(hint, "used_bytes"))} / {Presentation.Bytes((long)capacity)}" : "");
            detail = IngestText.CardRecommendation(hint);
        }
        else if (state.Maqueta)
        {
            subtitle = $"{IngestText.Family(card.Family)} · {Presentation.Bytes(card.UsedBytes)}";
            detail = Loc.F("{0} (maqueta)", IngestText.Recommendation(card.Recommendation));
        }
        else { subtitle = Loc.T("SD conectada"); detail = null; }
        var selected = Draft.Source == card.Path && Draft.SourceKind == "card";
        return Tile(selected, Glyphs.Ingest, card.Name, subtitle, detail, width, () => state.ChooseSource(card),
            state.Ejecting is null && !state.Busy ? () => _ = state.EjectAsync(card) : null);
    }

    /// <summary>One source: a card-like toggle with an optional eject button in its corner (Mac `SourceTile`).</summary>
    UIElement Tile(bool selected, string glyph, string title, string subtitle, string? detail, double width, Action choose, Action? eject)
    {
        var text = UI.Column(Space.S2,
            Trim(UI.Text(title, TextRole.Heading, 14)),
            Trim(UI.Text(subtitle, TextRole.Muted, 12)),
            detail is null ? null : Lines(UI.Colored(detail, selected ? "accentText" : "muted", 11), Compact ? 2 : 4));
        var content = UI.Columns((UI.Icon(glyph, 22, selected ? "accentText" : "muted"), new GridLength(32)), (text, new GridLength(1, GridUnitType.Star)));
        var toggle = new NuToggle
        {
            Card = true, Content = content, IsChecked = selected, Width = width, MinHeight = 64,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Top,
            Padding = Space.Pad(Space.S12, Space.S8),
        };
        AutomationProperties.SetName(toggle, Loc.F("Fuente {0}, {1}", title, subtitle));
        // The toggle flips itself on click: the state decides what is selected.
        toggle.Click += (_, _) => { toggle.IsChecked = selected; choose(); };
        if (eject is null) return toggle;
        var button = new Button
        {
            Content = UI.Icon("\uF847", 12), Background = null, BorderThickness = new Thickness(0), Padding = Space.All(Space.S4),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = Space.All(Space.S4),
        };
        AutomationProperties.SetName(button, Loc.T("Expulsar SD de forma segura"));
        ToolTipService.SetToolTip(button, Loc.T("Expulsar SD de forma segura"));
        button.Click += (_, _) => eject();
        var grid = new Grid { Width = width };
        grid.Children.Add(toggle);
        grid.Children.Add(button);
        return grid;
    }

    /// <summary>Manual sources are tools, not suggestions: one tile with a menu (Mac «Otra fuente…»).</summary>
    UIElement OtherSourceTile(double width)
    {
        var flyout = new Flyout();
        var choose = UI.Button(Loc.T("Carpeta, tarjeta o disco…"), () => { flyout.Hide(); _ = PickFolderAsync(); }, glyph: Glyphs.Folder);
        var typed = new TextBox { PlaceholderText = "D:\\fotos\\viaje", Width = 280, Text = state.Source is { Folder: true } f ? f.Path : "" };
        AutomationProperties.SetName(typed, Loc.T("Carpeta de origen"));
        var use = UI.Button(Loc.T("Usar carpeta"), () => { flyout.Hide(); state.UseFolder(typed.Text); });
        var handycam = UI.Button(Loc.T("Histórico Handycam: organizar MP4 en el archivo…"), glyph: "\uE8B2");
        handycam.IsEnabled = false;
        ToolTipService.SetToolTip(handycam, Loc.T("Todavía no en Windows: el motor de Windows aún no organiza el histórico Handycam."));
        flyout.Content = UI.Column(Space.S8, choose, UI.Row(Space.S8, typed, use), handycam,
            Wrap(UI.Text(Loc.T("Una carpeta se respalda y se conserva: sólo se libera la raíz de una tarjeta montada."), TextRole.Muted, 12)));
        var tile = Tile(false, "\uE8F4", Loc.T("Otra fuente…"), Loc.T("Carpeta, disco o histórico"), null, width, () => { }, null);
        if (tile is NuToggle toggle)
        {
            toggle.Click += (_, _) =>
            {
                if (state.Maqueta) { state.Report(Loc.T("Maqueta: elegir una carpeta necesita el motor de Rust junto a la app")); return; }
                flyout.ShowAt(toggle);
            };
        }
        return tile;
    }

    /// <summary>Sessions in several Stalker folders: each one is its own reviewed plan (Mac `StalkerFolderChoice`).</summary>
    UIElement? StalkerFolderChoice()
    {
        if (Draft.SourceKind != "stalker" || state.PendingCaptureRoots.Count <= 1 || !state.CaptureRoots.Contains(Draft.Source)) return null;
        var row = UI.Row(Space.S4);
        foreach (var root in state.PendingCaptureRoots)
            row.Children.Add(UI.Toggle($"{IngestUnit.FileName(root.TrimEnd('\\', '/'))} · {state.PendingSessions(root)}", root == Draft.Source,
                () => state.SelectStalker(root)));
        return UI.Column(Space.S4, row,
            UI.Text(Loc.T("Hay sesiones en varias carpetas; cada una se respalda en su propio plan."), TextRole.Muted, 12));
    }

    // ---------- Project, profile and place ----------

    /// <summary>The batch's project (Mac `ProjectField`): it fills the units without a project of their own.</summary>
    UIElement ProjectField(bool compact)
    {
        var hint = state.SelectedCard?.Hint;
        var lastProject = J.S(hint, "last_project");
        var lastProfile = J.S(hint, "last_profile");
        var placeholder = Draft.SourceKind == "stalker" ? Loc.T("Proyecto para sesiones sin asignar (opcional)")
            : state.ContentLoaded && Draft.Project.Length == 0 && state.ProjectIsReady ? Loc.T("Proyecto común (opcional)") : Loc.T("Nombre del proyecto");
        var prefer = new List<string>();
        if (lastProject.Length > 0) prefer.Add(lastProject);
        prefer.AddRange(state.ContextProjectNames.Where(n => n != lastProject));
        var picker = new ProjectPicker(state, Draft.Project, placeholder, prefer, chips: compact ? 0 : 6, large: !compact, showPreview: !compact,
            onChange: value => { state.Project = value; RefreshFooter(); },
            onPick: title =>
            {
                if (title == lastProject && lastProfile.Length > 0) state.ChangePlanOptions(() => Draft.Profile = lastProfile);
            },
            onSubmit: state.Next);
        projectFields["batch"] = picker.Field;
        if (compact) return picker.Root;
        var column = UI.Column(Space.S8, picker.Root);
        if (Draft.Project.Length == 0 && lastProject.Length > 0)
            column.Children.Add(Link(Loc.F("Usado antes con esta tarjeta: {0}", lastProject), () =>
            {
                picker.SetText(lastProject);
                if (lastProfile.Length > 0) state.ChangePlanOptions(() => Draft.Profile = lastProfile);
            }));
        else if (Draft.Project.Length == 0 && state.LastProject.Length > 0 && Draft.SourceKind != "stalker")
            column.Children.Add(Link(Loc.F("Último proyecto: {0}", state.LastProject), () => picker.SetText(state.LastProject)));
        if (Draft.SourceKind == "stalker")
            column.Children.Add(Wrap(UI.Text(Loc.T("Cada sesión conserva su proyecto; éste sólo completa las que no tengan uno. Puedes asignarlas en Contenido."), TextRole.Muted, 12)));
        else if (state.ContentLoaded && Draft.Units.Any(u => u.Project.Length > 0))
            column.Children.Add(UI.Text(Loc.T("Algunas unidades tienen su propio proyecto; éste completa las demás."), TextRole.Muted, 12));
        return column;
    }

    /// <summary>Profile, country and city of the batch (Mac `DetailsRow`).</summary>
    UIElement DetailsRow()
    {
        var country = new TextBox { Text = Draft.Country, PlaceholderText = Loc.T("País"), Width = 64 };
        AutomationProperties.SetName(country, Loc.T("País"));
        country.TextChanged += (_, _) => { if (country.Text.Trim() != Draft.Country) state.ChangeUnits(d => d.Country = country.Text.Trim()); };
        var city = new TextBox { Text = Draft.City, PlaceholderText = Loc.T("Ciudad"), Width = Compact ? 120 : 180 };
        AutomationProperties.SetName(city, Loc.T("Ciudad"));
        city.TextChanged += (_, _) => { if (city.Text.Trim() != Draft.City) state.ChangeUnits(d => d.City = city.Text.Trim()); };
        return UI.Row(Space.S8, ProfilePicker(), country, city);
    }

    /// <summary>The creative profile and its workspace (Mac `ProfilePicker`).</summary>
    UIElement ProfilePicker()
    {
        var menu = new MenuFlyout();
        foreach (var profile in state.Snapshot.Profiles)
        {
            var item = new MenuFlyoutItem { Text = profile.RawDir.Length > 0 ? $"{profile.Name} · {profile.RawDir}" : profile.Name };
            var id = profile.Id;
            item.Click += (_, _) => state.SelectProfile(id);
            menu.Items.Add(item);
        }
        if (state.Snapshot.Profiles.Count == 0) menu.Items.Add(new MenuFlyoutItem { Text = Loc.T("Sin perfiles guardados"), IsEnabled = false });
        menu.Items.Add(new MenuFlyoutSeparator());
        var manage = new MenuFlyoutItem { Text = Loc.T("Administrar perfiles…") };
        manage.Click += (_, _) => shell.OpenSettings("profiles");
        menu.Items.Add(manage);
        var button = new DropDownButton { Content = UI.Row(Space.S8, UI.Icon(Glyphs.Profile, 14), UI.Text(state.ProfileName(Draft.Profile))), Flyout = menu };
        AutomationProperties.SetName(button, Loc.F("Perfil: {0}", state.ProfileName(Draft.Profile)));
        ToolTipService.SetToolTip(button, Loc.T("Perfil creativo y espacio de trabajo"));
        return button;
    }

    static HyperlinkButton Link(string text, Action click)
    {
        var link = new HyperlinkButton { Content = text, Padding = Space.Pad(0, Space.S2), FontSize = 12 };
        link.Click += (_, _) => click();
        return link;
    }

    static TextBlock Lines(TextBlock text, int lines)
    {
        text.TextWrapping = TextWrapping.Wrap;
        text.TextTrimming = TextTrimming.CharacterEllipsis;
        text.MaxLines = lines;
        return text;
    }
}
