using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Agent;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;

namespace Nu9ve.WinUI.Agent;

/// <summary>
/// Opens «Funciones de la suite» (nu9ve-agent-v1 §3.2) over the main window when an <see cref="AgentOffer"/> asks for it.
/// One per window, made in its constructor. It starts nothing: the app calls <see cref="AgentOffer.StartAsync"/> once.
///
/// While <c>when</c> is false (the app records) the sheet waits; call <see cref="Update"/> when that changes. An open one
/// goes away, which answers nothing, and comes back.
/// </summary>
public sealed class AgentOfferSheet
{
    readonly AgentOffer offer;
    readonly FrameworkElement root;
    readonly Func<bool> when;
    NuDialog? dialog;
    bool opening;
    bool takenAway;

    public AgentOfferSheet(AgentOffer offer, FrameworkElement root, Func<bool>? when = null)
    {
        this.offer = offer;
        this.root = root;
        this.when = when ?? (() => true);
        root.Loaded += (_, _) => Follow();
        // WinUI may raise Unloaded after the Loaded of an element that moved.
        root.Unloaded += (_, _) => { if (!root.IsLoaded) offer.Changed -= Update; };
        if (root.IsLoaded) Follow();
    }

    void Follow()
    {
        offer.Changed -= Update;
        offer.Changed += Update;
        Update();
    }

    /// <summary>Opens, redraws or takes away the sheet, as the offer and <c>when</c> say now. On the UI thread.</summary>
    public async void Update()
    {
        if (dialog is { } open)
        {
            if (offer.IsPresented && when()) { Draw(open); return; }
            takenAway = true;
            open.Hide();
            return;
        }
        if (opening || !offer.IsPresented || !when() || root.XamlRoot is null) return;
        opening = true;
        try
        {
            if (!await offer.MaySheetOpenAsync() || !when() || root.XamlRoot is not { } xamlRoot) return;
            var sheet = new NuDialog(xamlRoot);
            sheet.PrimaryButtonClick += async (_, e) =>
            {
                // The result shows in the same sheet.
                e.Cancel = true;
                await offer.ActivateAsync();
            };
            sheet.Closing += (_, e) =>
            {
                if (takenAway) return;
                if (offer.Phase == AgentOfferPhase.Installing) { e.Cancel = true; return; }
                // «Ahora no» and Escape answer; «Cerrar» has nothing left to answer.
                if (Asks(offer.Phase)) offer.Decline();
            };
            takenAway = false;
            dialog = sheet;
            Draw(sheet);
            var shown = await sheet.ShowSafelyAsync();
            dialog = null;
            // Null: another dialog was open. The offer keeps wanting it, and the next change tries again.
            if (shown is not null && !takenAway) offer.Close();
        }
        finally
        {
            dialog = null;
            opening = false;
        }
        // `when` may have changed while it closed.
        if (takenAway)
        {
            takenAway = false;
            Update();
        }
    }

    static bool Asks(AgentOfferPhase phase) =>
        phase is AgentOfferPhase.Unknown or AgentOfferPhase.Offered or AgentOfferPhase.Installing or AgentOfferPhase.Failed;

    void Draw(NuDialog sheet)
    {
        var text = offer.Text;
        var asks = Asks(offer.Phase);
        var installing = offer.Phase == AgentOfferPhase.Installing;
        sheet.Title = text.Title;
        sheet.PrimaryButtonText = asks ? text.Activate : "";
        sheet.IsPrimaryButtonEnabled = !installing;
        sheet.CloseButtonText = installing ? "" : asks ? text.NotNow : text.Close;
        sheet.DefaultButton = asks ? ContentDialogButton.Primary : ContentDialogButton.Close;
        var here = Item(text.Here);
        ((TextBlock)here.Children[1]).FontWeight = FontWeights.SemiBold;
        var column = UI.Column(14,
            Part(text.EnablesTitle, [here, .. text.Common(offer.CarriesAccount).Select(Item)]),
            Part(text.InstallsTitle, UI.Text(text.Installs)),
            Part(text.PermissionsTitle, UI.Text(text.Permissions)),
            AgentOfferInline.Status(offer));
        column.MaxWidth = 460;
        sheet.Content = new ScrollViewer { Content = column, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
    }

    static StackPanel Part(string title, params UIElement[] content)
    {
        var label = UI.Text(title, TextRole.Label, 13);
        AutomationProperties.SetHeadingLevel(label, AutomationHeadingLevel.Level2);
        return UI.Column(5, [label, .. content]);
    }

    static Grid Item(string words)
    {
        var bullet = UI.Colored(ThemeService.Current.Roles.Skin == ThemeSkin.Terminal ? ">" : "•", "accent", 14);
        AutomationProperties.SetAccessibilityView(bullet, AccessibilityView.Raw);
        var grid = UI.Columns((bullet, GridLength.Auto), (UI.Text(words), new GridLength(1, GridUnitType.Star)));
        grid.ColumnSpacing = 7;
        return grid;
    }
}

/// <summary>
/// The offer where something needs the agent (Settings, the account): the short explanation and «Activar», also after
/// «Ahora no»; «Arrancar» when it is installed and stopped, and «Actualizar» when the app carries a newer one. Draws
/// nothing when it runs. Appearing only looks: it installs and updates nothing.
/// </summary>
public sealed partial class AgentOfferInline : UserControl
{
    readonly AgentOffer offer;

    public AgentOfferInline(AgentOffer offer)
    {
        this.offer = offer;
        IsTabStop = false;
        Loaded += async (_, _) =>
        {
            Forget();
            offer.Changed += Draw;
            ThemeService.Current.Changed += OnTheme;
            Draw();
            await offer.LookAsync();
        };
        // WinUI may raise Unloaded after the Loaded of an element that moved.
        Unloaded += (_, _) => { if (!IsLoaded) Forget(); };

        void Forget()
        {
            offer.Changed -= Draw;
            ThemeService.Current.Changed -= OnTheme;
        }
    }

    void OnTheme(bool _) => Draw();

    void Draw()
    {
        var text = offer.Text;
        var column = UI.Column(10);
        if (offer.UpdatedVersion is { } version)
        {
            var updated = new NuBanner { Role = BannerRole.Success, Message = text.Updated(version), CanClose = true };
            updated.Closed += (_, _) => { offer.ForgetUpdate(); Draw(); };
            column.Children.Add(updated);
        }
        // Without an agent, or while it failed to come: what it is.
        if (offer.Presence is null && offer.Phase is AgentOfferPhase.Offered or AgentOfferPhase.Unavailable or AgentOfferPhase.Failed or AgentOfferPhase.Installing)
            column.Children.Add(UI.Text(text.Short));
        if (Status(offer) is { } status) column.Children.Add(status);
        var button = (offer.Presence, offer.Phase) switch
        {
            (_, AgentOfferPhase.Installing or AgentOfferPhase.Activated or AgentOfferPhase.Unknown or AgentOfferPhase.Unavailable) => null,
            (AgentPresence.Installed, _) => Action(text.Start, offer.StartAgentAsync),
            (AgentPresence.Outdated, _) => Action(text.Update, offer.UpdateAsync),
            (null, AgentOfferPhase.Offered or AgentOfferPhase.Failed) => Action(text.Activate, offer.ActivateAsync),
            _ => null,
        };
        if (button is not null)
        {
            button.HorizontalAlignment = HorizontalAlignment.Left;
            column.Children.Add(button);
        }
        Content = column;
    }

    NuButton Action(string title, Func<Task> run) => UI.Button(title, async () =>
    {
        // Answered here: a sheet that was waiting has nothing to say.
        offer.Close();
        await run();
    }, prominent: true);

    /// <summary>How it goes: activating, done, why it failed or why it cannot be. Narrator hears each change.</summary>
    internal static UIElement? Status(AgentOffer offer)
    {
        if (offer.Text.Status(offer) is not { } words) return null;
        if (offer.Phase == AgentOfferPhase.Installing)
        {
            var line = UI.Text(words, TextRole.Muted);
            AutomationProperties.SetLiveSetting(line, AutomationLiveSetting.Polite);
            line.Loaded += (_, _) => (FrameworkElementAutomationPeer.CreatePeerForElement(line))?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            var ring = new ProgressRing { Width = 16, Height = 16, IsActive = true, Foreground = ThemeService.Current.Brush("accent") };
            AutomationProperties.SetAccessibilityView(ring, AccessibilityView.Raw);
            return UI.Row(8, ring, line);
        }
        var banner = new NuBanner
        {
            Role = offer.Phase switch
            {
                AgentOfferPhase.Activated => BannerRole.Success,
                AgentOfferPhase.Failed => BannerRole.Danger,
                AgentOfferPhase.Present when offer.Presence == AgentPresence.Installed => BannerRole.Warning,
                _ => BannerRole.Info,
            },
            Message = words,
        };
        banner.Loaded += (_, _) => banner.Announce();
        return banner;
    }
}
