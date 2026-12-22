#if os(macOS)
import Foundation

/// The words of the offer in Spanish and English, the same in every app (nu9ve-agent-v1 §3.2), with what each app
/// adds: its name and what the agent enables in it.
public struct AgentOfferText: Equatable, Sendable {
    public enum Language: String, CaseIterable, Sendable {
        case es, en

        /// The language the app shows, from its own localizations; Spanish unless it is English. A bundle that declares
        /// none (a build that is not packaged) shows its Spanish keys, though the system calls it English.
        public static func of(_ bundle: Bundle) -> Language {
            guard !bundle.localizations.isEmpty else { return .es }
            return bundle.preferredLocalizations.first?.hasPrefix("en") == true ? .en : .es
        }
    }

    public var appName: String
    /// What it enables here, already in the app's language: «Ajustes › Cuenta y Otras máquinas.»
    public var enables: String
    public var language: Language

    public init(appName: String, enables: String, language: Language = .of(.main)) {
        self.appName = appName
        self.enables = enables
        self.language = language
    }

    private func pick(_ es: String, _ en: String) -> String { language == .en ? en : es }

    public var title: String { pick("Funciones de la suite", "Suite features") }
    public var enablesTitle: String { pick("Qué habilita", "What you get") }
    public var here: String { pick("En \(appName): \(enables)", "In \(appName): \(enables)") }

    /// The common list. Without the account module, the account's line says so.
    public func common(carriesAccount: Bool) -> [String] {
        let account = pick("Entrar con tu cuenta y ver tus máquinas.", "Sign in to your account and see your machines.")
        let apart = pick(" El módulo de la cuenta se instala aparte.", " The account module is installed separately.")
        return [
            carriesAccount ? account : account + apart,
            pick("Que tus otras Macs sepan qué tiene ésta.", "Your other Macs know what this one has."),
            pick("Que Claude u otro asistente use tus apps por MCP.", "Claude or another assistant can use your apps over MCP."),
            pick("El controlador y las luces.", "Your controller and lights."),
        ]
    }

    public var installsTitle: String { pick("Qué instala", "What it installs") }
    public var installs: String {
        pick("Un servicio pequeño que corre al iniciar sesión: uno por Mac, compartido por todas las apps de la suite. No sube nada a ningún lado sin que entres con tu cuenta. Se puede apagar en Ajustes del Sistema › General, en los elementos de inicio.",
             "A small service that runs when you log in: one per Mac, shared by every app of the suite. It uploads nothing anywhere unless you sign in to your account. You can turn it off in System Settings › General, under login items.")
    }

    public var permissionsTitle: String { pick("Qué puede pedir el sistema", "What the system may ask") }
    public var permissions: String {
        pick("macOS puede avisar que se agregó un elemento de inicio de sesión: es este servicio. Más adelante puede pedir Accesibilidad, sólo para los atajos de la página de la suite.",
             "macOS may say that a login item was added: it is this service. Later it may ask for Accessibility, only for the shortcuts of the suite page.")
    }

    /// The short explanation where something needs the agent.
    public var short: String {
        pick("Esto necesita el servicio de la suite: uno pequeño que corre al iniciar sesión, compartido por todas sus apps. No sube nada sin que entres con tu cuenta.",
             "This needs the suite service: a small one that runs when you log in, shared by all its apps. It uploads nothing unless you sign in to your account.")
    }

    public var activate: String { pick("Activar", "Activate") }
    public var notNow: String { pick("Ahora no", "Not now") }
    public var close: String { pick("Cerrar", "Close") }
    public var installing: String { pick("Activando…", "Activating…") }
    public var done: String {
        pick("Listo: las funciones de la suite están activas en esta Mac.", "Done: the suite features are active on this Mac.")
    }

    /// For Settings, once, after `--auto` updated it (§3.1).
    public func updated(to version: String) -> String {
        pick("Se actualizó el agente a \(version)", "The agent was updated to \(version)")
    }

    /// Why this copy of the app may not install it, and what to do: never a dry code.
    public func unavailable(_ reason: String) -> String {
        switch reason {
        case "not_in_app", "app_elsewhere":
            pick("Para activarlas, mueve \(appName) a la carpeta Aplicaciones y ábrela desde ahí.",
                 "To activate them, move \(appName) to the Applications folder and open it from there.")
        case "unsigned", "team_not_suite", "team_mismatch":
            pick("Esta copia de \(appName) no lleva la firma de la suite, así que no puede activarlas. Instala la versión oficial.",
                 "This copy of \(appName) is not signed by the suite, so it cannot activate them. Install the official version.")
        default:
            pick("\(appName) no puede activarlas en esta Mac (\(reason)).", "\(appName) cannot activate them on this Mac (\(reason)).")
        }
    }

    public func failed(_ error: AgentCommandError) -> String {
        let why = switch error {
        case .notRunnable: pick("no se pudo abrir el servicio que trae \(appName)", "the service inside \(appName) could not be opened")
        case .timedOut: pick("está tardando demasiado; puede terminar solo en un momento", "it is taking too long; it may still finish on its own")
        case .badReply, .refused(""): pick("el instalador no dijo por qué", "the installer did not say why")
        case .refused(let words): words.hasSuffix(".") ? String(words.dropLast()) : words
        }
        return pick("No se pudieron activar: \(why).", "They could not be activated: \(why).")
    }
}
#endif
