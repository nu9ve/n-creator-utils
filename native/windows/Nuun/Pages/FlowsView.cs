using Microsoft.UI.Xaml;

namespace Nuun.Pages;

/// <summary>Flujos (FlowsView.swift): the sidebar of flows and the detail of the selected one; see <see cref="Flows.FlowsPage"/>.</summary>
public static class FlowsView
{
    /// <summary>The flow on screen (Mac `flowSelection`): a flow id, `disks` or `development`.</summary>
    public static string Selection { get; set; } = "camera";

    public static UIElement Build(AppState state, MainWindow shell) => Flows.FlowsPage.Build(state, shell);
}
