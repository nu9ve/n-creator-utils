using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// The sheets of «Código»: a commit with the paths the person picks (C4), a new group (C3) and renaming one. Each is a
/// dialog with the app's theme; nothing is committed, grouped or renamed until its button.
/// </summary>
public static class CodeProjectsDialogs
{
    static ContentDialog Dialog(MainWindow shell, string title, UIElement content, string primary) => new()
    {
        XamlRoot = shell.Content.XamlRoot, Title = title, Content = content,
        PrimaryButtonText = primary, CloseButtonText = "Cancelar", DefaultButton = ContentDialogButton.Primary,
        RequestedTheme = ThemeService.Current.ElementTheme,
        Background = ThemeService.Current.Brush("surface"), Foreground = ThemeService.Current.Brush("ink"),
    };

    static async Task ShowAsync(ContentDialog dialog)
    {
        try { await dialog.ShowAsync(); }
        // Only one dialog at a time: a second one is not shown.
        catch (Exception error) when (error is InvalidOperationException or System.Runtime.InteropServices.COMException) { }
    }

    /// <summary>
    /// A commit from nüün, so the terminal is not needed for it: the uncommitted paths to pick and a message. It uses
    /// the person's own git identity, hooks and signing, and commits only what is picked. What looks like a secret
    /// is never picked by default and needs an explicit «sí»; the engine refuses it otherwise too.
    /// </summary>
    public static async Task CommitAsync(AppState state, MainWindow shell, JsonNode? repo)
    {
        var path = J.S(repo, "path");
        IReadOnlyList<JsonNode?> files = [];
        var picked = new HashSet<string>();
        var allowSecrets = false;
        var failure = UI.Colored("", "warning", 12);
        failure.IsTextSelectionEnabled = true;
        var list = UI.Column(Space.S4, LibraryKit.Spinner());
        var secrets = new CheckBox { Content = "Sí, incluir lo que parece un secreto (un secreto va en la bóveda, no en git)", Visibility = Visibility.Collapsed };
        secrets.Foreground = ThemeService.Current.Brush("warning");
        var message = new TextBox { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 80, PlaceholderText = "Mensaje del commit" };
        AutomationProperties.SetName(message, "Mensaje");
        var title = UI.Columns((UI.Text($"Commit en {J.S(repo, "name")}", TextRole.Heading), new GridLength(1, GridUnitType.Star)),
            (UI.Text(J.S(repo, "branch"), TextRole.Mono), GridLength.Auto));
        var all = UI.Button("Todos");
        var none = UI.Button("Ninguno");
        var scroll = new ScrollViewer { Content = list, MinHeight = 180, MaxHeight = 260 };
        var content = UI.Column(Space.S12,
            title,
            UI.Columns((SectionHeader.Build("Cambios"), new GridLength(1, GridUnitType.Star)), (UI.Row(Space.S4, all, none), GridLength.Auto)),
            scroll, secrets,
            SectionHeader.Build("Mensaje"), message, failure,
            UI.Text("Con tu nombre de git y tus hooks. No se sube: eso es «Subir».", TextRole.Muted, 12));
        content.Width = 520;
        var dialog = Dialog(shell, "Hacer commit", content, "Hacer commit");

        void Update()
        {
            var pickedSecrets = CodeProjects.PickedSecrets(files, picked);
            secrets.Visibility = pickedSecrets ? Visibility.Visible : Visibility.Collapsed;
            dialog.IsPrimaryButtonEnabled = CodeProjects.CanCommit(files, picked, message.Text, allowSecrets);
        }
        void Fill()
        {
            list.Children.Clear();
            foreach (var file in files)
            {
                var filePath = J.S(file, "path");
                var label = UI.Row(Space.S8, UI.Text(CodeProjects.Mark(file), TextRole.Mono, 11), UI.Text(filePath, TextRole.Body, 13));
                if (J.B(file, "secret_like")) label.Children.Add(UI.Row(Space.S4, UI.Icon("\uE192", 11, "warning"), UI.Colored("Parece un secreto", "warning", 12)));
                var check = new CheckBox { Content = label, IsChecked = picked.Contains(filePath) };
                AutomationProperties.SetName(check, filePath);
                check.Checked += (_, _) => { picked.Add(filePath); Update(); };
                check.Unchecked += (_, _) => { picked.Remove(filePath); Update(); };
                list.Children.Add(check);
            }
            if (files.Count == 0) list.Children.Add(UI.Text("Sin cambios por commit.", TextRole.Muted, 12));
            Update();
        }
        all.Click += (_, _) => { picked = CodeProjects.AllButSecrets(files); Fill(); };
        none.Click += (_, _) => { picked.Clear(); Fill(); };
        secrets.Checked += (_, _) => { allowSecrets = true; Update(); };
        secrets.Unchecked += (_, _) => { allowSecrets = false; Update(); };
        message.TextChanged += (_, _) => Update();
        dialog.IsPrimaryButtonEnabled = false;
        dialog.PrimaryButtonClick += async (_, e) =>
        {
            var deferral = e.GetDeferral();
            try
            {
                failure.Text = "";
                dialog.IsPrimaryButtonEnabled = false;
                var reply = await state.Calls.WriteAsync("code_project_commit",
                    CodeProjects.CommitParameters(path, message.Text, picked, allowSecrets && CodeProjects.PickedSecrets(files, picked)));
                CodeProjectsList.Apply(reply);
                if (!J.B(reply, "ok")) { failure.Text = J.S(reply, "message"); e.Cancel = true; }
            }
            catch (EngineFailure error)
            {
                failure.Text = error.Code == "secret_like"
                    ? "Lo elegido parece un secreto: confirma «Sí, incluir» o quítalo de la lista."
                    : LibraryKit.Explain(error);
                e.Cancel = true;
            }
            finally
            {
                Update();
                deferral.Complete();
            }
        };
        dialog.Opened += async (_, _) =>
        {
            try
            {
                var reply = await state.Calls.ReadAsync("code_project_changes", new JsonObject { ["path"] = path });
                files = J.Arr(reply, "files").Select(J.Copy).ToList();
                // What is staged, if anything is; otherwise every change. Never what looks like a secret.
                picked = CodeProjects.DefaultPicks(files);
            }
            catch (EngineFailure error) { failure.Text = LibraryKit.Explain(error); }
            Fill();
        };
        await ShowAsync(dialog);
        await CodeProjectsList.EnsureLoadedAsync(state, force: true);
    }

    /// <summary>
    /// «Nuevo grupo»: a name and the repos the person picks. Repos that seem to go with the picked ones are listed
    /// apart as suggestions, never picked by nüün (decided 17 dic).
    /// </summary>
    public static async Task NewGroupAsync(AppState state, MainWindow shell, IEnumerable<string> initial)
    {
        var picked = new HashSet<string>(initial);
        var repos = CodeProjects.Sorted(CodeProjectsList.Repos, "pending");
        var groups = CodeProjectsList.GroupList;
        var name = new TextBox { PlaceholderText = "Nombre del grupo" };
        AutomationProperties.SetName(name, "Nombre del grupo");
        var lists = new Border();
        var scroll = new ScrollViewer { Content = lists, MinHeight = 160, MaxHeight = 320 };
        var content = UI.Column(Space.S12, name, scroll,
            UI.Text("Un repo que ya está en otro grupo se mueve a este.", TextRole.Muted, 12));
        content.Width = 460;
        var dialog = Dialog(shell, "Nuevo grupo", content, "Crear grupo");

        UIElement Check(JsonNode? repo)
        {
            var key = J.S(repo, "key");
            var label = UI.Row(Space.S8, UI.Text(J.S(repo, "name")));
            if (groups.FirstOrDefault(g => J.S(g, "id") == J.S(repo, "group")) is { } group)
                label.Children.Add(UI.Text(J.S(group, "name"), TextRole.Muted, 12));
            var where = UI.Text(J.S(repo, "path"), TextRole.Muted, 12);
            where.TextTrimming = TextTrimming.CharacterEllipsis;
            where.MaxWidth = 220;
            label.Children.Add(where);
            var check = new CheckBox { Content = label, IsChecked = picked.Contains(key) };
            AutomationProperties.SetName(check, J.S(repo, "name"));
            check.Checked += (_, _) => { picked.Add(key); Draw(); };
            check.Unchecked += (_, _) => { picked.Remove(key); Draw(); };
            return check;
        }
        void Draw()
        {
            var suggested = CodeProjects.Suggestions(picked, repos).ToHashSet();
            var column = UI.Column(Space.S8);
            if (suggested.Count > 0)
            {
                column.Children.Add(SectionHeader.Build("Parecen ir juntos"));
                column.Children.Add(UI.Text("Misma carpeta o mismo dueño en el remoto que los que elegiste. No se agregan solos.", TextRole.Muted, 12));
                foreach (var repo in repos.Where(r => suggested.Contains(J.S(r, "key")))) column.Children.Add(Check(repo));
            }
            column.Children.Add(SectionHeader.Build("Repos"));
            foreach (var repo in repos.Where(r => !suggested.Contains(J.S(r, "key")))) column.Children.Add(Check(repo));
            lists.Child = column;
        }
        Draw();
        dialog.IsPrimaryButtonEnabled = false;
        name.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = name.Text.Trim().Length > 0;
        var create = false;
        dialog.PrimaryButtonClick += (_, _) => create = true;
        await ShowAsync(dialog);
        if (!create || name.Text.Trim().Length == 0) return;
        await CodeProjectsList.GroupsAsync(state, "create", new JsonObject
        {
            ["name"] = name.Text.Trim(),
            ["repos"] = J.Array(picked.OrderBy(k => k, StringComparer.Ordinal)),
        });
    }

    public static async Task RenameGroupAsync(AppState state, MainWindow shell, JsonNode? group)
    {
        var name = new TextBox { Text = J.S(group, "name"), PlaceholderText = "Nombre", Width = 320 };
        AutomationProperties.SetName(name, "Nombre");
        var dialog = Dialog(shell, "Renombrar grupo", name, "Renombrar");
        name.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = name.Text.Trim().Length > 0;
        var rename = false;
        dialog.PrimaryButtonClick += (_, _) => rename = true;
        await ShowAsync(dialog);
        if (!rename || name.Text.Trim().Length == 0) return;
        await CodeProjectsList.GroupsAsync(state, "rename", new JsonObject { ["id"] = J.S(group, "id"), ["name"] = name.Text.Trim() });
    }
}
