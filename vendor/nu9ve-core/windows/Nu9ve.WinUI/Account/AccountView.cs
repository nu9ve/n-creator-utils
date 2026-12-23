using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Account;
using Nu9ve.Agent;
using Nu9ve.Theme;
using Nu9ve.WinUI.Agent;
using Nu9ve.WinUI.Controls;
using Windows.ApplicationModel.DataTransfer;

namespace Nu9ve.WinUI.Account;

/// <summary>
/// The page «Cuenta» of the suite (nu9ve-agent-v1 §5.2 to §5.4), the same in every app: logging in in the system browser,
/// the account's machines and, when the store reads the space, the key of the person's files, the devices waiting for it,
/// the notes that arrive and what this PC publishes. Without an agent it shows the <see cref="AgentOffer"/>, if given.
/// It reads everything as it appears. The app puts it inside its own scroller.
/// </summary>
public sealed partial class AccountView : UserControl
{
    readonly SuiteAccountStore store;
    readonly AgentOffer? offer;
    readonly TextBox newName = new() { MinWidth = 220 };
    readonly TextBox typed = new() { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 84, IsSpellCheckEnabled = false };
    readonly TextBlock typedCount = UI.Text("", TextRole.Muted, 12);
    string? renaming;
    bool recovering;
    bool shown;
    bool lookingForAgent;

    public AccountView(SuiteAccountStore store, AgentOffer? offer = null)
    {
        this.store = store;
        this.offer = offer;
        IsTabStop = false;
        typed.TextChanged += (_, _) => CountWords();
        Loaded += async (_, _) =>
        {
            Forget();
            shown = true;
            store.Changed += Draw;
            ThemeService.Current.Changed += OnTheme;
            if (offer is not null) offer.Changed += OnOffer;
            Draw();
            await store.RefreshAsync();
        };
        Unloaded += (_, _) =>
        {
            // WinUI may raise it after the Loaded of an element that moved.
            if (IsLoaded) return;
            Forget();
            // The words never wait in a page nobody looks at.
            typed.Text = "";
            recovering = false;
        };

        void Forget()
        {
            shown = false;
            store.Changed -= Draw;
            ThemeService.Current.Changed -= OnTheme;
            if (offer is not null) offer.Changed -= OnOffer;
        }
    }

    static AccountTexts T => new(NuText.English);
    static DateTimeOffset Now => DateTimeOffset.UtcNow;

    void OnTheme(bool _) => Draw();

    /// <summary>An agent just activated or started needs a moment before it announces the account.</summary>
    async void OnOffer()
    {
        if (lookingForAgent || store.IsAvailable || offer!.Phase is not (AgentOfferPhase.Activated or AgentOfferPhase.Present)) return;
        lookingForAgent = true;
        try
        {
            for (var i = 0; i < 15 && shown; i++)
            {
                store.CheckAvailability();
                if (store.IsAvailable) { await store.RefreshAsync(); return; }
                await Task.Delay(1000);
            }
        }
        finally { lookingForAgent = false; }
    }

    AgentOfferInline? inline;

    void Draw()
    {
        // The fields are kept between drawings, with what the person typed; each one leaves its old parent first.
        foreach (var field in new FrameworkElement[] { newName, typed, typedCount })
            if (field.Parent is Panel parent) parent.Children.Remove(field);

        var column = UI.Column(12, UI.Text(T.Title, TextRole.Heading), UI.Text(T.Explanation, TextRole.Muted));
        if (store.Notice is { } notice) column.Children.Add(Banner(notice));
        if (!store.IsAvailable)
        {
            if (offer is null || offer.Presence == AgentPresence.Running) column.Children.Add(Info(T.NoModule));
            if (offer is not null)
            {
                inline ??= new AgentOfferInline(offer);
                if (inline.Parent is Panel old) old.Children.Remove(inline);
                column.Children.Add(inline);
            }
        }
        else
        {
            inline = null;
            switch (store.Phase)
            {
                case AccountPhase.Unknown: column.Children.Add(Ring(NuText.Loading)); break;
                case AccountPhase.SignedOut: column.Children.Add(SignedOut()); break;
                case AccountPhase.Waiting: column.Children.Add(Waiting()); break;
                case AccountPhase.SignedIn: SignedIn(column); break;
            }
        }
        // One action at a time.
        IsEnabled = !store.Busy;
        Content = column;
    }

    NuBanner Banner(AccountNotice notice)
    {
        var banner = new NuBanner
        {
            Role = notice.Kind is AccountNoticeKind.Revoked or AccountNoticeKind.Offline or AccountNoticeKind.WordCount ? BannerRole.Warning : BannerRole.Danger,
            Message = T.Notice(notice),
        };
        if (notice.Kind == AccountNoticeKind.Offline)
        {
            banner.ActionTitle = T.Retry;
            banner.ActionInvoked += async (_, _) => await store.RefreshAsync();
        }
        banner.Loaded += (_, _) => banner.Announce();
        return banner;
    }

    static NuBanner Info(string words) => new() { Role = BannerRole.Info, Message = words };

    static StackPanel Ring(string words)
    {
        var ring = new ProgressRing { Width = 16, Height = 16, IsActive = true, Foreground = ThemeService.Current.Brush("accent") };
        AutomationProperties.SetAccessibilityView(ring, AccessibilityView.Raw);
        return UI.Row(8, ring, UI.Text(words, TextRole.Muted));
    }

    static TextBlock Small(string words) => UI.Text(words, TextRole.Muted, 12);

    static NuButton Do(string title, Func<Task> run, bool prominent = false) => UI.Button(title, async () => await run(), prominent);

    NuEmptyState SignedOut()
    {
        var empty = new NuEmptyState { Message = T.SignedOut, Glyph = "\uE77B", ActionTitle = T.LogIn, Compact = true };
        empty.ActionInvoked += async (_, _) => await store.LoginAsync();
        return empty;
    }

    StackPanel Waiting()
    {
        var address = store.Login?.Address;
        return UI.Column(8, Ring(T.WaitingForBrowser), Small(T.BrowserHelp), UI.Text(address?.AbsoluteUri ?? "", TextRole.Mono),
            UI.Row(8,
                Do(T.OpenBrowser, async () => { if (address is not null) await Windows.System.Launcher.LaunchUriAsync(address); }),
                UI.Button(T.CopyAddress, () =>
                {
                    var package = new DataPackage();
                    package.SetText(address?.AbsoluteUri ?? "");
                    Clipboard.SetContent(package);
                }),
                Do(T.Cancel, store.CancelLoginAsync)));
    }

    void SignedIn(StackPanel column)
    {
        var principal = UI.Text(store.State?.Principal ?? "—");
        principal.IsTextSelectionEnabled = true;
        column.Children.Add(UI.Column(4, Fact(T.Account, principal), Fact(T.ThisMachine, UI.Text(store.ThisMachine?.Name ?? "—"))));
        column.Children.Add(new NuSectionHeader { Title = T.Machines, Count = store.Devices.Count, IsLoading = store.Busy, Actions = Do(T.Reload, store.RefreshAsync) });
        if (store.Devices.Count == 0) column.Children.Add(new NuEmptyState { Message = T.NoMachines, Glyph = "\uE977", Compact = true });
        foreach (var device in store.Devices)
        {
            column.Children.Add(Machine(device));
            column.Children.Add(UI.Rule());
        }
        if (store.IncludesSpace)
        {
            if (!store.SpaceSupported) column.Children.Add(Info(T.SpaceUnsupported));
            if (store.Space is { } space)
            {
                Key(column, space);
                if (space.Here == SpaceHere.Ready) Pending(column, space);
                if (store.Sync is { } sync) Notes(column, sync);
                if (space.Here == SpaceHere.Ready && store.Publishing is { } publishing) Publishing(column, publishing);
            }
        }
        var logOut = Do(T.LogOut, store.LogoutAsync);
        logOut.HorizontalAlignment = HorizontalAlignment.Right;
        column.Children.Add(logOut);
        column.Children.Add(Small(T.LogOutHelp));
    }

    static Grid Fact(string name, TextBlock value) =>
        UI.Columns((UI.Text(name, TextRole.Muted), new GridLength(110)), (value, new GridLength(1, GridUnitType.Star)));

    static FontIcon Device(string? platform, bool strong) =>
        UI.Icon(platform is "ios" or "android" ? "\uE8EA" : platform == "windows" ? "\uE977" : "\uE7F8", 18, strong ? "success" : "muted");

    /// <summary>An icon, two lines and the actions at the right; the lines take what is left.</summary>
    static Grid Row(FontIcon icon, UIElement lines, params UIElement?[] actions)
    {
        var right = UI.Row(6, actions);
        right.VerticalAlignment = VerticalAlignment.Center;
        return UI.Columns((icon, GridLength.Auto), (lines, new GridLength(1, GridUnitType.Star)), (right, GridLength.Auto));
    }

    Grid Machine(AccountDevice device)
    {
        var icon = Device(device.Platform, device.Current);
        if (renaming == device.KeyThumbprint)
        {
            async Task Rename() { renaming = null; await store.RenameAsync(device, newName.Text); }
            AutomationProperties.SetName(newName, T.Name);
            return Row(icon, UI.Row(8, newName, Do(T.Save, Rename, prominent: true), UI.Button(T.Cancel, () => { renaming = null; Draw(); })));
        }
        var name = UI.Row(6, UI.Colored(device.Name, "ink", 14, strong: true), device.Current ? UI.Badge(T.ThisMachine) : null);
        var rename = UI.Button(T.Rename, () =>
        {
            newName.Text = device.Name;
            renaming = device.KeyThumbprint;
            Draw();
            newName.SelectAll();
            newName.DispatcherQueue.TryEnqueue(() => newName.Focus(FocusState.Programmatic));
        });
        var revoke = Do(T.Revoke, async () =>
        {
            if (await NuDialog.ConfirmAsync(XamlRoot, T.RevokeTitle(device.Name), T.RevokeHelp(device.Current), T.RevokeAction(device.Current), destructive: true))
                await store.RevokeAsync(device);
        });
        // Narrator reads which machine each button is for.
        AutomationProperties.SetName(rename, $"{T.Rename}: {device.Name}");
        AutomationProperties.SetName(revoke, $"{T.Revoke} {device.Name}");
        return Row(icon, UI.Column(2, name, Small(T.Details(device, Now))), rename, revoke);
    }

    // The key of the person's files (§5.3)

    void Key(StackPanel column, SpaceState space)
    {
        column.Children.Add(new NuSectionHeader { Title = T.Key });
        if (store.Creation is { } creation)
        {
            column.Children.Add(UI.Text(T.WordsHelp));
            column.Children.Add(Words(creation.Words, 4));
            column.Children.Add(new NuBanner { Role = BannerRole.Danger, Message = T.WordsWarning });
            column.Children.Add(UI.Row(8, Do(T.WordsKept, store.ConfirmCreationAsync, prominent: true), UI.Button(T.Cancel, store.CancelCreation)));
            return;
        }
        var recover = UI.Button(T.Recover, () => { recovering = true; Draw(); });
        switch (space.Here)
        {
            case SpaceHere.NoSpace:
                column.Children.Add(UI.Text(T.NoKey, TextRole.Muted));
                column.Children.Add(UI.Row(8, Do(T.CreateKey, store.CreateSpaceAsync), recover));
                break;
            case SpaceHere.NeedsApproval:
                column.Children.Add(new NuBanner { Role = BannerRole.Warning, Message = T.NeedsApproval });
                recover.HorizontalAlignment = HorizontalAlignment.Left;
                column.Children.Add(recover);
                break;
            default:
                column.Children.Add(UI.Row(8, UI.Icon("\uE8D7", 16, "success"), UI.Text(T.HasKey(space.Epoch))));
                if (space.Holders.Count > 0) column.Children.Add(Small(T.Holders(space.Holders.Select(h => h.Name))));
                if (!space.Recovery) column.Children.Add(Small(T.NoRecovery));
                if (space.Rotate) column.Children.Add(Small(T.Rotating));
                return;
        }
        if (!recovering) return;
        AutomationProperties.SetName(typed, T.RecoverHelp);
        recoverAction = Do(T.RecoverAction, async () =>
        {
            if (!await store.RecoverAsync(typed.Text)) return;
            typed.Text = "";
            recovering = false;
            Draw();
        }, prominent: true);
        CountWords();
        column.Children.Add(UI.Column(6, Small(T.RecoverHelp), typed,
            UI.Row(8, typedCount, recoverAction, UI.Button(T.Cancel, () => { typed.Text = ""; recovering = false; Draw(); }))));
    }

    NuButton? recoverAction;

    void CountWords()
    {
        var count = SuiteAccountStore.WordsIn(typed.Text).Count;
        typedCount.Text = T.WordsTyped(count);
        if (recoverAction is not null) recoverAction.IsEnabled = count == 24;
    }

    void Pending(StackPanel column, SpaceState space)
    {
        if (space.Pending.Count == 0) return;
        column.Children.Add(new NuSectionHeader { Title = T.NewDevices, Count = space.Pending.Count });
        foreach (var device in space.Pending)
        {
            column.Children.Add(Row(Device(device.Platform, false), UI.Column(2, UI.Colored(device.Name, "ink", 14, strong: true), Small(T.Details(device, Now)))));
            column.Children.Add(Small(T.CompareWords));
            column.Children.Add(Words(device.Words, 3));
            column.Children.Add(UI.Row(8, Do(T.Approve, () => store.ApproveAsync(device)), Do(T.Reject, async () =>
            {
                if (await NuDialog.ConfirmAsync(XamlRoot, T.RejectTitle(device.Name), T.RejectHelp, T.RejectAction, destructive: true))
                    await store.RejectAsync(device);
            })));
            column.Children.Add(UI.Rule());
        }
    }

    /// <summary>Numbered, in order, with their accents (nu9ve-words-v1 §3); never copied for the person.</summary>
    static NuSurface Words(IReadOnlyList<string> words, int columns)
    {
        var grid = new Grid { ColumnSpacing = 12, RowSpacing = 4 };
        for (var c = 0; c < columns; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        for (var i = 0; i < words.Count; i++)
        {
            if (i % columns == 0) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var word = UI.Text($"{i + 1}. {words[i]}", TextRole.Mono, 14);
            Grid.SetColumn(word, i % columns);
            Grid.SetRow(word, i / columns);
            grid.Children.Add(word);
        }
        return UI.Surface(SurfaceKind.Well, grid, 12);
    }

    // The notes of other devices (§5.3) and what this PC publishes (§5.4)

    void Notes(StackPanel column, SyncState sync)
    {
        var search = Do(T.SearchNow, store.SyncNowAsync);
        search.IsEnabled = sync.Enabled;
        column.Children.Add(new NuSectionHeader { Title = T.Notes, Count = sync.Feeds.Count, Actions = search });
        var bring = new CheckBox { Content = T.BringNotes, IsChecked = sync.Enabled, Foreground = ThemeService.Current.Brush("ink"), FontFamily = ThemeService.Current.UiFont };
        bring.Click += async (_, _) => await store.SetSyncAsync(bring.IsChecked == true);
        column.Children.Add(bring);
        if (T.Ago(sync.LastPollAt, Now) is { } last) column.Children.Add(Small(T.LastSearch(last)));
        if (sync.Feeds.Count == 0) column.Children.Add(new NuEmptyState { Message = T.NoNotes, Glyph = "\uE8EA", Compact = true });
        foreach (var feed in sync.Feeds)
        {
            var problem = feed.Message is { Length: > 0 } message ? UI.Colored(message, "danger", 12) : null;
            var forget = !feed.Device.Active || feed.State is SyncFeedState.Conflict or SyncFeedState.Paused ? Do(T.Forget, () => store.ForgetAsync(feed)) : null;
            column.Children.Add(Row(Device(feed.Device.Platform, feed.State == SyncFeedState.Ok),
                UI.Column(2, UI.Colored($"{feed.Device.Name} · {feed.App}", "ink", 14, strong: true), Small(T.Details(feed, Now)), problem), forget));
        }
    }

    void Publishing(StackPanel column, PublishState publishing)
    {
        column.Children.Add(new NuSectionHeader { Title = T.Publishing, Count = publishing.Apps.Count });
        if (publishing.Apps.Count == 0 && publishing.Off.Count == 0)
        {
            column.Children.Add(new NuEmptyState { Message = T.NotPublishing, Glyph = "\uE898", Compact = true });
            return;
        }
        column.Children.Add(Small(T.PublishingHelp));
        foreach (var app in publishing.Apps)
        {
            var stop = Do(T.StopPublishing, async () =>
            {
                if (await NuDialog.ConfirmAsync(XamlRoot, T.StopPublishingTitle(app.App), T.StopPublishingHelp, T.StopPublishingAction, destructive: true))
                    await store.SetPublishingAsync(app.App, false);
            });
            AutomationProperties.SetName(stop, $"{T.StopPublishing} {app.App}");
            column.Children.Add(Row(UI.Icon("\uE898", 16, app.State == PublishStatus.Ok ? "success" : "muted"),
                UI.Column(2, UI.Colored(app.App, "ink", 14, strong: true), Small(T.Details(app, Now))), stop));
        }
        foreach (var app in publishing.Off)
        {
            var again = Do(T.PublishAgain, () => store.SetPublishingAsync(app, true, withHistory: true));
            AutomationProperties.SetName(again, $"{T.PublishAgain}: {app}");
            column.Children.Add(Row(UI.Icon("\uE898", 16, "muted"), UI.Column(2, UI.Colored(app, "ink", 14, strong: true), Small(T.PublishingOff)), again));
        }
    }
}
