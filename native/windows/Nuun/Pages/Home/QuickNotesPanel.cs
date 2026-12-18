using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Pages.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Home;

/// <summary>
/// Inicio's «Notas rápidas» (LinksView.swift's quick panel): one field that saves with `items_save`, where the engine
/// keeps a lone URL as a link and anything else as a note; a pasted list of URLs is one `bookmark_save` each. Below,
/// what is not done, pinned first. A link opens; a note opens selected in Biblioteca → Bandeja.
/// </summary>
public static class QuickNotesPanel
{
    // Its own Bandeja state: Inicio never moves the Biblioteca's filters or selection.
    static readonly TrayStore store = new() { Filter = new TrayFilter(ShowDone: false) };
    static string saved = "";
    static bool saving;

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var header = new Border();
        var list = new Border();
        var status = UI.Text("", TextRole.Muted, 12);
        var entry = new TextBox { PlaceholderText = Loc.T("Escribe una nota o pega un enlace"), AcceptsReturn = false };
        AutomationProperties.SetName(entry, Loc.T("Nota rápida"));
        var save = UI.Button(Loc.T("Guardar"), null, prominent: true, glyph: "\uE74E");

        void Draw()
        {
            var items = Tray.QuickItems(store.Page.Items);
            var refresh = LibraryKit.IconButton("\uE72C", Loc.T("Actualizar"), () => _ = store.LoadAsync(state));
            refresh.IsEnabled = state.Calls.IsLive && !store.Loading;
            var all = UI.Button(Loc.T("Ver notas"), () => shell.ShowLibrary("tray"));
            header.Child = UI.Columns(
                (SectionHeader.Build(Loc.T("Notas rápidas"), items.Count == 0 ? null : items.Count), new GridLength(1, GridUnitType.Star)),
                (UI.Row(Space.S4, refresh, all), GridLength.Auto));
            save.IsEnabled = state.Calls.IsLive && !saving && Tray.Quick(entry.Text) is not null;
            entry.IsEnabled = state.Calls.IsLive;
            var message = store.Status.Length > 0 ? store.Status : saved;
            status.Text = message;
            status.Visibility = message.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            list.Child = Rows(state, shell, items);
        }

        async Task SaveAsync()
        {
            if (saving || Tray.Quick(entry.Text) is not { } quick) return;
            saving = true;
            saved = "";
            store.Status = "";
            Draw();
            try
            {
                switch (quick)
                {
                    case QuickEntry.Links links:
                        foreach (var url in links.Urls) await state.Calls.WriteAsync("bookmark_save", new JsonObject { ["url"] = url });
                        saved = links.Urls.Count == 1 ? Loc.T("Enlace guardado.") : Loc.F("{0} enlaces guardados.", links.Urls.Count);
                        break;
                    case QuickEntry.Text text:
                        var answer = await state.Calls.WriteAsync("items_save", new JsonObject { ["text"] = text.Value });
                        saved = J.S(answer, "saved_as") == "link" ? Loc.T("Guardado como enlace.") : Loc.T("Nota guardada.");
                        break;
                }
                entry.Text = "";
            }
            catch (EngineFailure failure) { store.Status = Tray.Explain(failure.Code, failure.Message); }
            finally { saving = false; }
            await store.LoadAsync(state);
            Draw();
        }

        save.Click += (_, _) => _ = SaveAsync();
        entry.TextChanged += (_, _) => { save.IsEnabled = state.Calls.IsLive && !saving && Tray.Quick(entry.Text) is not null; };
        entry.KeyDown += (_, e) =>
        {
            if (e.Key != Windows.System.VirtualKey.Enter) return;
            e.Handled = true;
            _ = SaveAsync();
        };

        var column = UI.Column(Space.S8, header, UI.Columns((entry, new GridLength(1, GridUnitType.Star)), (save, GridLength.Auto)), status, list);
        void OnChanged() => Draw();
        column.Loaded += (_, _) => { store.Changed += OnChanged; _ = store.LoadAsync(state); };
        column.Unloaded += (_, _) => store.Changed -= OnChanged;
        Draw();
        var surface = UI.Surface(SurfaceKind.Panel, column);
        AutomationProperties.SetName(surface, Loc.T("Notas rápidas"));
        return surface;
    }

    static UIElement Rows(AppState state, MainWindow shell, List<TrayItem> items)
    {
        if (!state.Calls.IsLive) return UI.Text(LibraryKit.NoEngine, TextRole.Muted, 12);
        if (items.Count == 0)
            return store.Loading ? LibraryKit.Spinner() : (UIElement)UI.Text(Loc.T("Sin notas pendientes: lo que guardes aquí aparece en la Bandeja."), TextRole.Muted, 12);
        var column = UI.Column(Space.S2);
        foreach (var item in items)
        {
            var label = UI.Text(Tray.Label(item), TextRole.Body, 13);
            label.TextTrimming = TextTrimming.CharacterEllipsis;
            label.TextWrapping = TextWrapping.NoWrap;
            var marks = UI.Row(Space.S4);
            if (item.Pinned) marks.Children.Add(UI.Icon("\uE718", 11, "muted"));
            var row = UI.Columns(
                (UI.Icon(Tray.Glyph(item.Kind, item.Voice, item.Favorite), 13, item.Favorite ? "accentText" : "muted"), new GridLength(18)),
                (label, new GridLength(1, GridUnitType.Star)),
                (marks, GridLength.Auto));
            var button = new Button
            {
                Content = row, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Background = null, BorderThickness = new Thickness(0), Padding = new Thickness(Space.S4, Space.S2, Space.S4, Space.S2),
            };
            var target = item.Kind == "link" ? item.OpenTarget : null;
            var id = item.Id;
            ToolTipService.SetToolTip(button, target ?? Loc.T("Abrir en la Bandeja"));
            AutomationProperties.SetName(button, $"{Tray.KindName(item.Kind)}: {Tray.Label(item)}");
            button.Click += (_, _) =>
            {
                if (target is null) TrayPage.ShowItem(shell, id);
                else if (!LibraryKit.OpenUrl(target)) { store.Status = Loc.T("No se pudo abrir ese enlace."); store.Notify(); }
            };
            column.Children.Add(button);
        }
        return column;
    }
}
