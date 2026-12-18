using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Library;
using Nuun.Pages.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Home;

/// <summary>
/// Inicio's «Código» (HomeFlowRow in HomeQuick.swift, 18 dic): the repos with changes or commits to pull or push,
/// the most pressing first, each with its one next step: «Commit…» when there are changes (pushing would leave them
/// out), «Bajar» when it is only behind, «Subir» when it is only ahead, else «Ver…» in Biblioteca → Proyectos → Código.
/// The inventory is the one Código uses (`code_projects`, local only), so both show the same.
/// </summary>
public static class CodeQuickPanel
{
    const int Shown = 6;

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var column = UI.Column(Space.S8);
        void Draw()
        {
            column.Children.Clear();
            var rows = CodeProjects.QuickRows(CodeProjectsList.Repos);
            var open = UI.Button(Loc.T("Ver repos"), () => ProjectsPage.ShowCode(shell), glyph: "\uE943");
            var refresh = LibraryKit.IconButton("\uE72C", Loc.T("Actualizar"), () => _ = RefreshAsync(state));
            refresh.IsEnabled = state.Calls.IsLive;
            column.Children.Add(UI.Columns(
                (SectionHeader.Build(Loc.T("Código"), rows.Count == 0 ? null : rows.Count), new GridLength(1, GridUnitType.Star)),
                (UI.Row(Space.S4, refresh, open), GridLength.Auto)));
            if (!state.Calls.IsLive)
            {
                column.Children.Add(UI.Text(LibraryKit.NoEngine, TextRole.Muted, 12));
                return;
            }
            if (!CodeProjectsList.Loaded)
            {
                column.Children.Add(LibraryKit.Spinner());
                return;
            }
            if (rows.Count == 0)
            {
                column.Children.Add(UI.Text(CodeProjectsList.HasRepos ? Loc.T("Sin repos por subir o bajar.") : Loc.T("Sin repos: elige sus carpetas en Biblioteca → Proyectos → Código."),
                    TextRole.Muted, 12));
                return;
            }
            foreach (var repo in rows.Take(Shown)) column.Children.Add(Row(state, shell, repo));
            if (rows.Count > Shown)
                column.Children.Add(UI.Text(Loc.F("y {0} más en Código", rows.Count - Shown), TextRole.Muted, 12));
        }

        void OnChanged() => Draw();
        column.Loaded += (_, _) => { CodeProjectsList.Changed += OnChanged; _ = CodeProjectsList.EnsureLoadedAsync(state); Draw(); };
        column.Unloaded += (_, _) => CodeProjectsList.Changed -= OnChanged;
        Draw();
        var surface = UI.Surface(SurfaceKind.Panel, column);
        AutomationProperties.SetName(surface, Loc.T("Código"));
        return surface;
    }

    /// <summary>The inventory again (local), then a fetch of the stale remotes (15 min), as Código's own timer.</summary>
    static async Task RefreshAsync(AppState state)
    {
        await CodeProjectsList.EnsureLoadedAsync(state, force: true);
        await CodeProjectsList.FetchAsync(state, staleOnly: true);
    }

    static UIElement Row(AppState state, MainWindow shell, JsonNode? repo)
    {
        var path = J.S(repo, "path");
        var name = UI.Text(J.S(repo, "name"), TextRole.Body, 13);
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.TextWrapping = TextWrapping.NoWrap;
        ToolTipService.SetToolTip(name, path);
        var detail = UI.Text(CodeProjects.QuickDetail(repo), TextRole.Mono, 11);
        detail.TextTrimming = TextTrimming.CharacterEllipsis;
        detail.TextWrapping = TextWrapping.NoWrap;
        var text = UI.Column(Space.S2, name, detail);

        UIElement action;
        if (CodeProjectsList.Busy.Contains(path))
        {
            action = LibraryKit.Spinner();
        }
        else
        {
            var button = CodeProjects.NextStep(repo) switch
            {
                CodeProjects.Step.Commit => UI.Button(Loc.T("Commit…"), () => _ = CodeProjectsDialogs.CommitAsync(state, shell, repo), prominent: true, glyph: "\uE73E"),
                CodeProjects.Step.Pull => UI.Button(Loc.T("Bajar"), () => _ = CodeProjectsList.RunAsync(state, "code_project_pull", repo), glyph: "\uE896"),
                CodeProjects.Step.Push => UI.Button(Loc.T("Subir"), () => _ = CodeProjectsList.RunAsync(state, "code_project_push", repo), glyph: "\uE898"),
                _ => UI.Button(Loc.T("Ver…"), () => ProjectsPage.ShowCode(shell)),
            };
            AutomationProperties.SetName(button, $"{AutomationProperties.GetName(button)} {J.S(repo, "name")}".Trim());
            action = button;
        }
        return UI.Columns(
            (UI.Icon("\uE943", 14, CodeProjects.NeedsAttention(repo) ? "warning" : "muted"), new GridLength(20)),
            (text, new GridLength(1, GridUnitType.Star)),
            (action, GridLength.Auto));
    }
}
