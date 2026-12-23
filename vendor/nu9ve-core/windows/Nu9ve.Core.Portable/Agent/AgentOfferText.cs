namespace Nu9ve.Agent;

/// <summary>
/// The words of the offer in Spanish and English, the same in every app (nu9ve-agent-v1 §3.2), with what each app adds:
/// its name and what the agent enables in it. The Windows pair of Swift's <c>AgentOfferText</c>.
/// </summary>
/// <param name="Enables">What it enables here, already in the app's language: «Ajustes › Cuenta y Otras máquinas.»</param>
public sealed record AgentOfferText(string AppName, string Enables, bool English = false)
{
    string Pick(string es, string en) => English ? en : es;

    public string Title => Pick("Funciones de la suite", "Suite features");
    public string EnablesTitle => Pick("Qué habilita", "What you get");
    public string Here => Pick($"En {AppName}: {Enables}", $"In {AppName}: {Enables}");

    /// <summary>The common list. Without the account module, the account's line says so.</summary>
    public IReadOnlyList<string> Common(bool carriesAccount)
    {
        var account = Pick("Entrar con tu cuenta y ver tus máquinas.", "Sign in to your account and see your machines.");
        var apart = Pick(" El módulo de la cuenta se instala aparte.", " The account module is installed separately.");
        return
        [
            carriesAccount ? account : account + apart,
            Pick("Que tus otras máquinas sepan qué tiene ésta.", "Your other machines know what this one has."),
            Pick("Que Claude u otro asistente use tus apps por MCP.", "Claude or another assistant can use your apps over MCP."),
            Pick("Las luces.", "Your lights."),
        ];
    }

    public string InstallsTitle => Pick("Qué instala", "What it installs");
    public string Installs => Pick(
        "Un servicio pequeño que corre al iniciar sesión: uno por PC, compartido por todas las apps de la suite. No sube nada a ningún lado sin que entres con tu cuenta. Se puede apagar en el Programador de tareas de Windows.",
        "A small service that runs when you sign in to Windows: one per PC, shared by every app of the suite. It uploads nothing anywhere unless you sign in to your account. You can turn it off in Windows Task Scheduler.");

    public string PermissionsTitle => Pick("Qué puede pedir el sistema", "What the system may ask");
    public string Permissions => Pick(
        "No pide permisos de administrador. Windows puede avisar que no conoce al editor: la suite todavía no tiene certificado de firma.",
        "It asks for no administrator rights. Windows may say it does not know the publisher: the suite has no signing certificate yet.");

    /// <summary>The short explanation where something needs the agent.</summary>
    public string Short => Pick(
        "Esto necesita el servicio de la suite: uno pequeño que corre al iniciar sesión, compartido por todas sus apps. No sube nada sin que entres con tu cuenta.",
        "This needs the suite service: a small one that runs when you sign in to Windows, shared by all its apps. It uploads nothing unless you sign in to your account.");

    public string Activate => Pick("Activar", "Activate");
    public string NotNow => Pick("Ahora no", "Not now");
    public string Close => Pick("Cerrar", "Close");
    public string Installing => Pick("Activando…", "Activating…");
    public string Done => Pick("Listo: las funciones de la suite están activas en esta PC.", "Done: the suite features are active on this PC.");

    public string Stopped => Pick("El agente está instalado pero no corre.", "The agent is installed but not running.");
    public string Start => Pick("Arrancar", "Start");
    public string Outdated => Pick($"{AppName} trae un agente más nuevo que el instalado.", $"{AppName} carries a newer agent than the installed one.");
    public string Update => Pick("Actualizar", "Update");

    /// <summary>For Settings, once, after an update (§3.1).</summary>
    public string Updated(string version) => Pick($"Se actualizó el agente a {version}", $"The agent was updated to {version}");

    /// <summary>Why this copy of the app may not install it, and what to do: never a dry code.</summary>
    public string Unavailable(string reason) => reason switch
    {
        "not_in_app" or "app_elsewhere" => Pick($"Para activarlas, instala {AppName} con su instalador y ábrela desde Inicio.",
            $"To activate them, install {AppName} with its installer and open it from Start."),
        "unsigned" or "team_not_suite" or "team_mismatch" => Pick(
            $"Esta copia de {AppName} no lleva la firma de la suite, así que no puede activarlas. Instala la versión oficial.",
            $"This copy of {AppName} is not signed by the suite, so it cannot activate them. Install the official version."),
        _ => Pick($"{AppName} no puede activarlas en esta PC ({reason}).", $"{AppName} cannot activate them on this PC ({reason})."),
    };

    public string Failed(AgentCommandException? error)
    {
        var why = error?.Problem switch
        {
            AgentCommandProblem.NotRunnable => Pick($"no se pudo abrir el servicio que trae {AppName}", $"the service inside {AppName} could not be opened"),
            AgentCommandProblem.TimedOut => Pick("está tardando demasiado; puede terminar solo en un momento", "it is taking too long; it may still finish on its own"),
            AgentCommandProblem.Refused when error.Words.Length > 0 => error.Words.TrimEnd('.'),
            _ => Pick("el instalador no dijo por qué", "the installer did not say why"),
        };
        return Pick($"No se pudieron activar: {why}.", $"They could not be activated: {why}.");
    }

    /// <summary>What to show and say to Narrator for <paramref name="offer"/> now, or null when there is nothing to say.</summary>
    public string? Status(AgentOffer offer) => offer.Phase switch
    {
        AgentOfferPhase.Installing => Installing,
        AgentOfferPhase.Activated => Done,
        AgentOfferPhase.Failed => Failed(offer.Error),
        AgentOfferPhase.Unavailable => Unavailable(offer.Reason ?? "unknown"),
        AgentOfferPhase.Present when offer.Presence == AgentPresence.Installed => Stopped,
        AgentOfferPhase.Present when offer.Presence == AgentPresence.Outdated => Outdated,
        _ => null,
    };
}
