using System.Globalization;

namespace Nu9ve.Account;

/// <summary>
/// The words of the suite account's page in Spanish and English, the same in every app. They speak of «esta PC» and never
/// of the app: the account belongs to the machine and its agent.
/// </summary>
public sealed record AccountTexts(bool English = false)
{
    string Pick(string es, string en) => English ? en : es;

    public string Title => Pick("Cuenta de la suite", "Suite account");
    public string Explanation => Pick("La cuenta la guarda el agente de la suite. La app nunca guarda una contraseña, un token ni una llave.",
        "The suite agent keeps the account. The app never stores a password, a token or a key.");
    public string NoModule => Pick("El agente de esta PC no trae el módulo de la cuenta: se instala aparte.",
        "The agent on this PC does not carry the account module: it is installed separately.");
    public string Retry => Pick("Reintentar", "Try again");
    public string Cancel => Pick("Cancelar", "Cancel");
    public string Save => Pick("Guardar", "Save");

    public string SignedOut => Pick("Esta PC no ha entrado a la cuenta de la suite.", "This PC is not signed in to the suite account.");
    public string LogIn => Pick("Entrar", "Sign in");
    public string LogOut => Pick("Salir", "Sign out");
    public string LogOutHelp => Pick("Salir cierra la sesión en esta PC; la PC sigue en la cuenta. Revocarla la saca de la cuenta.",
        "Signing out ends the session on this PC; the PC stays in the account. Revoking it takes it out.");
    public string WaitingForBrowser => Pick("Esperando a que termines en el navegador…", "Waiting for you to finish in the browser…");
    public string BrowserHelp => Pick("Si el navegador no se abrió, abre esta dirección:", "If the browser did not open, open this address:");
    public string OpenBrowser => Pick("Abrir en el navegador", "Open in the browser");
    public string CopyAddress => Pick("Copiar la dirección", "Copy the address");

    public string Account => Pick("Cuenta", "Account");
    public string ThisMachine => Pick("Esta PC", "This PC");
    public string Machines => Pick("Máquinas de la cuenta", "Machines in the account");
    public string NoMachines => Pick("La cuenta no tiene máquinas que mostrar.", "The account has no machines to show.");
    public string Reload => Pick("Volver a consultar", "Check again");
    public string Rename => Pick("Renombrar", "Rename");
    public string Name => Pick("Nombre", "Name");
    public string Revoke => Pick("Revocar…", "Revoke…");
    public string RevokeTitle(string name) => Pick($"¿Revocar «{name}»?", $"Revoke “{name}”?");
    public string RevokeAction(bool current) => current ? Pick("Revocar y salir de la cuenta", "Revoke and leave the account") : Pick("Revocar", "Revoke");
    public string RevokeHelp(bool current) => current
        ? Pick("Esta PC sale de la cuenta: se borran aquí su llave y su sesión. Para volver, hay que entrar de nuevo.",
            "This PC leaves the account: its key and session are erased here. To come back, sign in again.")
        : Pick("Esa máquina sale de la cuenta y tendrá que volver a entrar.", "That machine leaves the account and will have to sign in again.");

    public string SpaceUnsupported => Pick("El agente de esta PC todavía no trae la llave de tus archivos ni las notas de otros dispositivos (hace falta la versión 0.12).",
        "The agent on this PC does not carry the key of your files or the notes of other devices yet (version 0.12 is needed).");
    public string Key => Pick("Llave de tus archivos", "Key of your files");
    public string NoKey => Pick("Tus notas viajan cifradas entre tus dispositivos con una llave que sólo ellos tienen. Esta cuenta todavía no la tiene.",
        "Your notes travel encrypted between your devices with a key only they have. This account does not have one yet.");
    public string CreateKey => Pick("Crear la llave", "Create the key");
    public string Recover => Pick("Recuperar con tus 24 palabras", "Recover with your 24 words");
    public string NeedsApproval => Pick("Esta PC espera a otra: en una máquina que ya tenga la llave, abre la página de la cuenta en una app de la suite y aprueba esta PC comparando las seis palabras.",
        "This PC is waiting for another one: on a machine that already has the key, open the account page in an app of the suite and approve this PC by comparing the six words.");
    public string HasKey(int? epoch) => epoch is { } e ? Pick($"Esta PC tiene la llave (época {e}).", $"This PC has the key (epoch {e}).") : Pick("Esta PC tiene la llave.", "This PC has the key.");
    public string Holders(IEnumerable<string> names) => Pick("La tienen: ", "Held by: ") + string.Join(", ", names) + ".";
    public string NoRecovery => Pick("Esta cuenta no tiene recuperación con 24 palabras.", "This account has no recovery with 24 words.");
    public string Rotating => Pick("Se revocó un dispositivo: el agente hará una llave nueva para los demás.", "A device was revoked: the agent will make a new key for the others.");
    public string WordsHelp => Pick("Escribe estas 24 palabras en papel, en orden, y guárdalas donde no se pierdan. No son una contraseña: sirven para recuperar tus archivos en una máquina nueva.",
        "Write these 24 words on paper, in order, and keep them where they will not get lost. They are not a password: they recover your files on a new machine.");
    public string WordsWarning => Pick("Si pierdes todas tus máquinas y estas palabras, nadie puede abrir tus archivos: tampoco nu9ve. Sólo se muestran ahora.",
        "If you lose all your machines and these words, nobody can open your files, not even nu9ve. They are shown only now.");
    public string WordsKept => Pick("Ya las guardé", "I have kept them");
    public string RecoverHelp => Pick("Escribe tus 24 palabras en orden, separadas por espacios.", "Type your 24 words in order, separated by spaces.");
    public string RecoverAction => Pick("Recuperar", "Recover");
    public string WordsTyped(int count) => Pick($"{count} de 24", $"{count} of 24");

    public string NewDevices => Pick("Dispositivos nuevos", "New devices");
    public string CompareWords => Pick("Compara estas seis palabras con las que muestra ese dispositivo. No son una contraseña.",
        "Compare these six words with the ones that device shows. They are not a password.");
    public string Approve => Pick("Son las mismas: aprobar", "They match: approve");
    public string Reject => Pick("Rechazar…", "Reject…");
    public string RejectAction => Pick("Rechazar", "Reject");
    public string RejectTitle(string name) => Pick($"¿Rechazar «{name}»?", $"Reject “{name}”?");
    public string RejectHelp => Pick("No recibe la llave de tus archivos. Si no reconoces ese dispositivo, revócalo también en «Máquinas de la cuenta».",
        "It does not get the key of your files. If you do not recognize that device, also revoke it in “Machines in the account”.");

    public string Notes => Pick("Notas de otros dispositivos", "Notes from other devices");
    public string BringNotes => Pick("Traer a esta PC las notas de mis otros dispositivos", "Bring the notes of my other devices to this PC");
    public string SearchNow => Pick("Buscar ahora", "Check now");
    public string LastSearch(string when) => Pick($"Última búsqueda: {when}.", $"Last check: {when}.");
    public string NoNotes => Pick("Todavía no llegan notas de otros dispositivos.", "No notes from other devices yet.");
    public string Forget => Pick("Quitar de esta PC", "Remove from this PC");

    public string Publishing => Pick("Lo que publica esta PC", "What this PC publishes");
    public string PublishingHelp => Pick("Las notas de estas apps salen cifradas hacia tus otros dispositivos.", "The notes of these apps go out, encrypted, to your other devices.");
    public string NotPublishing => Pick("Esta PC todavía no publica nada.", "This PC publishes nothing yet.");
    public string StopPublishing => Pick("Dejar de publicar…", "Stop publishing…");
    public string PublishAgain => Pick("Volver a publicar", "Publish again");
    public string PublishingOff => Pick("apagada", "turned off");
    public string StopPublishingTitle(string app) => Pick($"¿Dejar de publicar «{app}»?", $"Stop publishing “{app}”?");
    public string StopPublishingAction => Pick("Dejar de publicar", "Stop publishing");
    public string StopPublishingHelp => Pick("Sus notas salen de la nube. Las que ya tienen tus otros dispositivos se quedan ahí.",
        "Its notes leave the cloud. The ones your other devices already have stay there.");

    /// <summary>The words of the line over the page.</summary>
    public string Notice(AccountNotice notice) => notice.Kind switch
    {
        AccountNoticeKind.Revoked => Pick("La cuenta quitó esta PC: vuelve a entrar.", "The account removed this PC: sign in again."),
        AccountNoticeKind.LoginFailed when notice.Message.Length > 0 => Pick($"No se pudo entrar: {notice.Message}", $"Could not sign in: {notice.Message}"),
        AccountNoticeKind.LoginFailed => Pick("No se pudo entrar.", "Could not sign in."),
        AccountNoticeKind.Offline => Pick("Sin conexión con la cuenta.", "No connection to the account."),
        AccountNoticeKind.WordCount => Pick($"Son 24 palabras; escribiste {notice.Count}.", $"It takes 24 words; you typed {notice.Count}."),
        _ => notice.Message,
    };

    /// <summary>«windows · visto hace 3 h».</summary>
    public string Details(AccountDevice device, DateTimeOffset now) =>
        Join(device.Platform, Ago(device.LastSeenAt, now) is { } seen ? Pick($"visto {seen}", $"seen {seen}") : null);

    public string Details(PendingDevice device, DateTimeOffset now) => Join(device.Platform, Ago(device.CreatedAt, now));

    public string Details(SyncFeed feed, DateTimeOffset now) => Join(
        feed.Items == 1 ? Pick("1 nota", "1 note") : Pick($"{feed.Items} notas", $"{feed.Items} notes"),
        Ago(feed.LastChangeAt, now) is { } last ? Pick($"última {last}", $"last {last}") : null,
        feed.State switch
        {
            SyncFeedState.Gap => Pick("falta algo, vuelve a intentar", "something is missing, trying again"),
            SyncFeedState.Conflict => Pick("en conflicto", "in conflict"),
            SyncFeedState.Paused => Pick("en pausa: dispositivo revocado", "paused: device revoked"),
            SyncFeedState.Error => Pick("con error", "with an error"),
            _ => null,
        });

    public string Details(PublishedApp app, DateTimeOffset now) => app.State switch
    {
        PublishStatus.Waiting => Pick("espera su primera salida", "waiting to go out for the first time"),
        PublishStatus.Error => app.Message is { Length: > 0 } m ? m : Pick("con error", "with an error"),
        _ => Ago(app.PublishedAt, now) is { } when ? Pick($"publicada {when}", $"published {when}") : Pick("publicada", "published"),
    };

    static string Join(params string?[] parts) => string.Join(" · ", parts.Where(p => !string.IsNullOrEmpty(p)));

    /// <summary>How long ago <paramref name="iso"/> was («hace 3 min»), or null when it is not a time.</summary>
    public string? Ago(string? iso, DateTimeOffset now)
    {
        if (!DateTimeOffset.TryParse(iso, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var at)) return null;
        var past = now - at;
        if (past < TimeSpan.FromMinutes(1)) return Pick("ahora", "just now");
        if (past < TimeSpan.FromHours(1)) return Pick($"hace {(int)past.TotalMinutes} min", $"{(int)past.TotalMinutes} min ago");
        if (past < TimeSpan.FromDays(1)) return Pick($"hace {(int)past.TotalHours} h", $"{(int)past.TotalHours} h ago");
        var days = (int)past.TotalDays;
        return days == 1 ? Pick("hace 1 día", "1 day ago") : Pick($"hace {days} días", $"{days} days ago");
    }
}
