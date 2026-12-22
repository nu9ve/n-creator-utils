import AppKit
import Foundation
@testable import Nu9veAgentOffer
import Nu9vePeriod
import Nu9veTheme
import Observation
import Synchronization
import SwiftUI
import Testing

/// Answers with what each call says, and keeps the arguments. Nothing runs.
private final class FakeAgent: Sendable {
    typealias Answer = Result<AgentRunner.Output, AgentCommandError>
    /// `state` nil: `agent state` says `absent` until something is installed, and `running` after.
    private let state: Mutex<(auto: Answer, install: Answer, state: String?, calls: [[String]])>

    init(auto: String, install: Answer = .success(FakeAgent.json(#"{"action":"install","version":"0.15.0","build":"public"}"#))) {
        state = Mutex((.success(Self.json(auto)), install, nil, []))
    }

    static func json(_ text: String) -> AgentRunner.Output { .init(stdout: Data(text.utf8)) }

    var calls: [[String]] { state.withLock { $0.calls } }
    func answer(auto: String) { state.withLock { $0.auto = .success(Self.json(auto)) } }
    func answer(state new: String?) { state.withLock { $0.state = new } }
    func answer(install: Answer) { state.withLock { $0.install = install } }

    var runner: AgentRunner {
        AgentRunner { arguments in
            try self.state.withLock { (value) -> Answer in
                value.calls.append(arguments)
                if arguments == ["agent", "state"] {
                    let auto = (try? value.auto.get()).map { String(decoding: $0.stdout, as: UTF8.self) } ?? ""
                    let there = auto.contains(#""auto":"keep""#) || auto.contains(#""installed":{"#)
                    return .success(Self.json(#"{"state":"\#(value.state ?? (there ? "running" : "absent"))"}"#))
                }
                return arguments.contains("--auto") ? value.auto : value.install
            }.get()
        }
    }
}

private func auto(_ reason: String, installed: String? = nil, bundled: String = "0.15.0", build: String = "public") -> String {
    let there = installed.map { #"{"version":"\#($0)","build":"public"}"# } ?? "null"
    return #"{"auto":"\#(reason)","action":"keep","installed":\#(there),"bundled":{"version":"\#(bundled)","build":"\#(build)"}}"#
}

private let words = AgentOfferText(appName: "Notas", enables: "Ajustes › Cuenta y Otras máquinas.", language: .es)

/// Preferences of its own, removed at the end.
private final class Preferences {
    // By path: a suite by name leaves its empty plist in ~/Library/Preferences.
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nu9ve-agent-offer-tests-\(UUID().uuidString)")
    var defaults: UserDefaults { UserDefaults(suiteName: folder.appendingPathComponent("suite").path)! }
    init() { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }
}

@MainActor @Observable private final class Condition { var allowed = false }

@MainActor @Suite struct AgentOfferTests {
    private let preferences = Preferences()

    private func offer(_ agent: FakeAgent, ownCheck: String? = "own_check_not_expected") -> AgentOffer {
        AgentOffer(app: "notes", runner: agent.runner, text: words, defaults: preferences.defaults) { ownCheck }
    }

    @Test func theSheetShowsOnceAndActivateInstalls() async {
        let agent = FakeAgent(auto: auto("ask_install"))
        let offer = offer(agent)
        await offer.start()
        #expect(offer.isPresented && offer.phase == .offered && offer.answer == nil)
        #expect(agent.calls == [["agent", "install", "--by", "notes", "--auto"]], "nothing is installed by itself")
        await offer.activate()
        #expect(agent.calls.last == ["agent", "install", "--by", "notes"])
        #expect(offer.phase == .activated && offer.isPresented && offer.answer == .accepted, "the result is in the same sheet")
        offer.close()
        #expect(!offer.isPresented)
        await offer.start()
        #expect(agent.calls.count == 2, "start runs once")
    }

    @Test func notNowIsRememberedAndTheOfferStaysInContext() async {
        let agent = FakeAgent(auto: auto("ask_install"))
        let first = offer(agent)
        await first.start()
        first.decline()
        #expect(!first.isPresented && first.answer == .declined)

        let next = offer(agent)
        await next.start()
        #expect(!next.isPresented && next.phase == .offered)
        #expect(await next.requireAgent() == false)
        #expect(next.isPresented, "asked for in context, also after «Ahora no»")
        await next.activate()
        #expect(next.phase == .activated)
    }

    @Test func closingWithoutAnsweringInstallsAndRemembersNothing() async {
        let agent = FakeAgent(auto: auto("ask_install"))
        let offer = offer(agent)
        await offer.start()
        offer.isPresented = false
        #expect(offer.answer == nil && agent.calls.count == 1)
    }

    @Test func noSheetWithAnAgentInQAOrOutsideApplications() async {
        for (reply, phase) in [
            (auto("keep", installed: "0.15.0"), AgentOffer.Phase.present),
            // An older agent that this copy may not update is still an agent.
            (auto("app_elsewhere", installed: "0.3.0"), .present),
            (auto("qa", installed: "0.15.0"), .present),
            (auto("qa"), .offered),
            (auto("app_elsewhere"), .unavailable("app_elsewhere")),
            (auto("unsupported"), .unavailable("unsupported")),
        ] {
            let offer = offer(FakeAgent(auto: reply))
            await offer.start()
            #expect(!offer.isPresented && offer.phase == phase, "\(reply)")
        }
    }

    @Test func anUpdateIsSaidOnce() async {
        let offer = offer(FakeAgent(auto: #"{"auto":"update","action":"update","version":"0.15.0","build":"public"}"#))
        await offer.start()
        #expect(offer.updatedVersion == "0.15.0" && offer.phase == .present && !offer.isPresented)
        #expect(words.updated(to: "0.15.0") == "Se actualizó el agente a 0.15.0")
    }

    @Test func anOlderAgentIsCheckedByTheApp() async {
        for (bundled, own, phase) in [
            ("0.14.0", "app_elsewhere", AgentOffer.Phase.unavailable("app_elsewhere")),
            ("0.14.0", nil, .offered),
            ("not a version", "unsigned", .unavailable("unsigned")),
            ("0.15.0", "app_elsewhere", .offered),
            ("1.0.0", "app_elsewhere", .offered),
        ] as [(String, String?, AgentOffer.Phase)] {
            let offer = offer(FakeAgent(auto: auto("ask_install", bundled: bundled)), ownCheck: own)
            await offer.start()
            #expect(offer.phase == phase && offer.isPresented == (phase == .offered), "\(bundled)")
        }
    }

    @Test func aCopyThatMayNotInstallExplainsAndNeverInstalls() async {
        let agent = FakeAgent(auto: auto("app_elsewhere"))
        let offer = offer(agent)
        #expect(await offer.requireAgent() == false)
        #expect(offer.isPresented)
        await offer.activate()
        #expect(offer.phase == .unavailable("app_elsewhere"))
        #expect(!agent.calls.contains(["agent", "install", "--by", "notes"]))
        #expect(words.unavailable("app_elsewhere").contains("Aplicaciones"))
    }

    @Test func aFailureSaysWhyAndCanBeTriedAgain() async {
        let agent = FakeAgent(auto: auto("ask_install"), install: .success(.init(status: 1, stderr: "nu9ve agent: disk full\n")))
        let offer = offer(agent)
        await offer.start()
        await offer.activate()
        #expect(offer.phase == .failed(.refused("disk full")) && offer.answer == nil && offer.isPresented)
        #expect(words.failed(.refused("disk full")) == "No se pudieron activar: disk full.")
        agent.answer(install: .success(FakeAgent.json(#"{"action":"keep"}"#)))
        await offer.activate()
        #expect(offer.phase == .activated, "another app installed it in the meantime")
    }

    @Test func aBinaryThatDoesNotAnswerIsSilentAtLaunchAndSaidInContext() async {
        let failing = AgentRunner { _ in throw AgentCommandError.notRunnable }
        let offer = AgentOffer(app: "notes", runner: failing, text: words, defaults: preferences.defaults) { nil }
        await offer.start()
        #expect(offer.phase == .unknown && !offer.isPresented)
        #expect(await offer.requireAgent() == false)
        #expect(offer.phase == .failed(.notRunnable) && offer.isPresented)
    }

    @Test func requireAgentLetsTheActionGoOnWithAnAgent() async {
        let offer = offer(FakeAgent(auto: auto("keep", installed: "0.15.0")))
        #expect(await offer.requireAgent())
        #expect(!offer.isPresented)
    }

    /// With the real binary, only in a QA folder: `NU9VE_AGENT_DIR=<empty folder> NU9VE_OFFER_BINARY=<nu9ve>
    /// swift test --filter theRealBinary`. In QA the agent writes nothing outside that folder and starts nothing.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_AGENT_DIR"]?.hasPrefix("/") == true
        && ProcessInfo.processInfo.environment["NU9VE_OFFER_BINARY"] != nil))
    func theRealBinaryInAQAFolder() async throws {
        let binary = try #require(ProcessInfo.processInfo.environment["NU9VE_OFFER_BINARY"])
        let offer = AgentOffer(app: "notes", binary: URL(fileURLWithPath: binary), text: words, defaults: preferences.defaults)
        await offer.start()
        #expect(offer.phase == .offered && !offer.isPresented)
        await offer.activate()
        #expect(offer.phase == .activated && offer.answer == .accepted)
        #expect(await offer.requireAgent())
        #expect(offer.phase == .activated)
    }

    // MARK: Looking, and when the sheet may open

    /// What a view does as it appears: an older agent stays as it is.
    @Test func lookingNeverUpdates() async {
        let agent = FakeAgent(auto: #"{"auto":"update","action":"update","version":"0.15.1","build":"public"}"#)
        agent.answer(state: "outdated")
        let offer = offer(agent)
        await offer.look()
        #expect(await offer.requireAgent())
        #expect(offer.phase == .present && offer.updatedVersion == nil)
        #expect(agent.calls == [["agent", "state"], ["agent", "state"]])
    }

    @Test func theResultStaysWhenTheViewAppearsAgain() async {
        let agent = FakeAgent(auto: auto("ask_install"))
        let offer = offer(agent)
        await offer.look()
        #expect(offer.phase == .offered)
        agent.answer(install: .success(.init(status: 1, stderr: "nu9ve agent: disk full")))
        await offer.activate()
        await offer.look()
        #expect(offer.phase == .failed(.refused("disk full")), "the reason stays too")
        agent.answer(install: .success(FakeAgent.json(#"{"action":"install"}"#)))
        await offer.activate()
        agent.answer(state: "running")
        agent.answer(auto: auto("keep", installed: "0.15.0"))
        await offer.look()
        await offer.refresh()
        #expect(offer.phase == .activated)
        agent.answer(state: "absent")
        agent.answer(auto: auto("ask_install"))
        await offer.look()
        #expect(offer.phase == .offered, "removed since")
    }

    @Test func aStaleOfferDoesNotOpenTheSheet() async {
        let agent = FakeAgent(auto: auto("ask_install"))
        let offer = offer(agent)
        await offer.start()
        #expect(await offer.maySheetOpen())
        agent.answer(state: "installed")
        #expect(await !offer.maySheetOpen(), "another app installed it since")
        #expect(offer.phase == .present && !offer.isPresented && offer.answer == nil)
    }

    @Test func noSheetOpensDuringAnInstallation() async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let runner = AgentRunner { arguments in
            if arguments == ["agent", "install", "--by", "notes"] {
                for await _ in gate { break }
                return FakeAgent.json(#"{"action":"install"}"#)
            }
            return FakeAgent.json(arguments == ["agent", "state"] ? #"{"state":"absent"}"# : auto("ask_install"))
        }
        let offer = AgentOffer(app: "notes", runner: runner, text: words, defaults: preferences.defaults) { nil }
        await offer.start()
        let installing = Task { await offer.activate() }
        while offer.phase != .installing { await Task.yield() }
        #expect(await !offer.maySheetOpen())
        offer.close()
        #expect(await !offer.requireAgent())
        #expect(!offer.isPresented)
        open.yield()
        await installing.value
        #expect(offer.phase == .activated)
    }

    /// The modifier on a real window, out of the screen: `when` holds the sheet, takes it away without an answer and
    /// gives it back.
    @Test func theSheetWaitsForItsCondition() async throws {
        struct Root: View {
            let offer: AgentOffer
            let condition: Condition
            var body: some View {
                Color.clear.frame(width: 600, height: 400).agentOfferSheet(offer, when: condition.allowed)
            }
        }
        let agent = FakeAgent(auto: auto("ask_install"))
        let offer = offer(agent), condition = Condition()
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 600, height: 400), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Root(offer: offer, condition: condition))
        window.orderFrontRegardless()
        defer { window.close() }
        func settles(_ shown: Bool) async -> Bool {
            for _ in 0..<500 {
                if (window.attachedSheet != nil) == shown { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return false
        }
        await offer.start()
        try await Task.sleep(for: .milliseconds(200))
        #expect(offer.isPresented && window.attachedSheet == nil, "wanted, but not yet")
        condition.allowed = true
        #expect(await settles(true))
        condition.allowed = false
        #expect(await settles(false))
        #expect(offer.isPresented && offer.answer == nil, "taken away, not answered")
        condition.allowed = true
        #expect(await settles(true))
        condition.allowed = false
        #expect(await settles(false))
        agent.answer(state: "running")
        condition.allowed = true
        for _ in 0..<500 where offer.isPresented { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!offer.isPresented && window.attachedSheet == nil && offer.phase == .present, "installed meanwhile")
    }

    // MARK: The keyboard and the drawing

    private func window(_ offer: AgentOffer, skin: ThemeSkin = .glass, dark: Bool = false) -> NSWindow {
        let roles = ThemeRoles(skin: skin, dark: dark, base: ThemeColor(0.2, 0.4, 0.9))
        let view = NSHostingView(rootView: AgentOfferSheet(offer: offer)
            .environment(\.skinControls, SkinControlColors(skin: skin, roles: roles)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.display()
        return window
    }

    private func press(_ characters: String, _ code: UInt16, in window: NSWindow) throws -> Bool {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, characters: characters,
                                                  charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        return window.performKeyEquivalent(with: event)
    }

    @Test func returnActivatesAndEscapeIsNotNow() async throws {
        let agent = FakeAgent(auto: auto("ask_install"))
        let declined = offer(agent)
        await declined.start()
        #expect(try press("\u{1b}", 53, in: window(declined)))
        #expect(declined.answer == .declined && !declined.isPresented)

        let accepted = offer(agent)
        #expect(await accepted.requireAgent() == false)
        #expect(try press("\r", 36, in: window(accepted)))
        for _ in 0..<200 where accepted.phase != .activated { try await Task.sleep(for: .milliseconds(10)) }
        #expect(accepted.phase == .activated)
    }

    /// With `NU9VE_OFFER_SHOTS=<folder>`, writes each one as PNG to look at.
    @Test func theSheetDrawsInEverySkinAndPhase() async throws {
        let folder = ProcessInfo.processInfo.environment["NU9VE_OFFER_SHOTS"].map { URL(fileURLWithPath: $0) }
        for skin in ThemeSkin.allCases {
            for phase in ["offered", "failed", "activated"] {
                let agent = FakeAgent(auto: auto("ask_install"))
                if phase == "failed" { agent.answer(install: .success(.init(status: 1, stderr: "nu9ve agent: disk full"))) }
                let offer = offer(agent)
                #expect(await offer.requireAgent() == false)
                if phase != "offered" { await offer.activate() }
                let dark = skin.forcedDark ?? (phase == "failed")
                let view = try #require(window(offer, skin: skin, dark: dark).contentView)
                #expect(view.bounds.width == 460 && view.bounds.height > 300 && view.bounds.height < 700, "\(skin) \(phase)")
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                if let folder {
                    try bitmap.representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent("\(skin.rawValue)-\(phase).png"))
                }
            }
        }
    }
}

@Suite struct AgentOfferRulesTests {
    private static let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data/agent-examples-v1.json")

    /// The app's own checks, for an older agent, against the contract's cases with no agent.
    @Test func ownChecksAgreeWithTheExamples() throws {
        let examples = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: Self.data)) as? [String: Any])
        #expect(examples["suite_teams"] as? [String] == AgentEligibility.suiteTeams)
        var seen = Set<String>()
        for item in try #require(examples["auto"] as? [[String: Any]]) where !(item["installed"] is [Any]) && item["qa"] as? Bool == false {
            let want = try #require(item["auto"] as? String)
            let got = AgentEligibility.problem(location: (item["location"] as? String).flatMap(AgentEligibility.Location.init),
                                               appTeam: item["app_team"] as? String, agentTeam: item["agent_team"] as? String)
            #expect((got ?? "ask_install") == want, "\(item["name"] ?? "")")
            seen.insert(want)
        }
        #expect(seen == ["ask_install", "not_in_app", "app_elsewhere", "unsigned", "team_not_suite", "team_mismatch"])
    }

    @Test func theOutermostAppAndItsFolder() {
        #expect(AgentEligibility.outerApp(of: "/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/nu9ve") == "/Applications/A.app")
        #expect(AgentEligibility.outerApp(of: "/usr/local/bin/nu9ve") == nil)
        #expect(AgentEligibility.location(of: "/Applications/A.app", home: "/Users/ana") == .applications)
        #expect(AgentEligibility.location(of: "/Applications/Folder/A.app", home: "/Users/ana") == .elsewhere)
        #expect(AgentEligibility.location(of: "/Volumes/A/A.app", home: "/Users/ana") == .elsewhere)
    }

    @Test func thisMachineSaysNoToADevelopmentBuild() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("offer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        func binary(_ folder: String) throws -> URL {
            let macos = home.appendingPathComponent(folder + "/A.app/Contents/MacOS")
            try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
            let url = macos.appendingPathComponent("nu9ve")
            try Data("not signed".utf8).write(to: url)
            return url
        }
        #expect(try AgentEligibility.problem(binary: binary("build"), home: home.path) == "app_elsewhere")
        #expect(try AgentEligibility.problem(binary: binary("Applications"), home: home.path) == "unsigned")
        #expect(AgentEligibility.problem(binary: home.appendingPathComponent("missing"), home: home.path) == "not_in_app")
    }

    @Test func theRunnerGivesTheOutputTheStatusAndItsTimeout() async throws {
        let shell = URL(fileURLWithPath: "/bin/sh")
        let output = try await AgentRunner.process(shell).run(["-c", "echo '{}'; echo no >&2; exit 3"])
        #expect(output == .init(status: 3, stdout: Data("{}\n".utf8), stderr: "no\n"))
        await #expect(throws: AgentCommandError.timedOut) {
            try await AgentRunner.process(shell, timeout: .milliseconds(100)).run(["-c", "sleep 1"])
        }
        await #expect(throws: AgentCommandError.notRunnable) {
            try await AgentRunner.process(URL(fileURLWithPath: "/nonexistent/nu9ve")).run([])
        }
    }

    @Test func theRunnerTakesAnEnvironment() async throws {
        let run = AgentRunner.process(URL(fileURLWithPath: "/bin/sh"), environment: ["NU9VE_AGENT_DIR": "/tmp/qa agent"]).run
        let output = try await run(["-c", "echo \"$NU9VE_AGENT_DIR|$HOME\""])
        #expect(output.stdout == Data("/tmp/qa agent|\n".utf8), "the whole environment, and nothing else")
    }

    @Test func theLanguageOfABundle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lang-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func bundle(_ languages: [String]) throws -> Bundle {
            let url = root.appendingPathComponent("\(languages.joined())x.bundle")
            let resources = url.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            for language in languages {
                try FileManager.default.createDirectory(at: resources.appendingPathComponent(language + ".lproj"), withIntermediateDirectories: true)
            }
            return try #require(Bundle(url: url))
        }
        #expect(try AgentOfferText.Language.of(bundle([])) == .es, "a build that is not packaged")
        #expect(try AgentOfferText.Language.of(bundle(["es"])) == .es)
        #expect(try AgentOfferText.Language.of(bundle(["en"])) == .en)
    }

    @Test func repliesThatAreNotOne() {
        #expect(throws: AgentCommandError.badReply) { try AgentReply(.init(stdout: Data("hola".utf8))) }
        #expect(throws: AgentCommandError.refused("busy")) { try AgentReply(.init(status: 1, stderr: "nu9ve agent: busy\n")) }
    }

    @Test func bothLanguagesSayEverything() {
        let es = words, en = AgentOfferText(appName: "Notes", enables: "Settings › Account.", language: .en)
        #expect(es.title == "Funciones de la suite" && es.activate == "Activar" && es.notNow == "Ahora no")
        #expect(es.done == "Listo: las funciones de la suite están activas en esta Mac.")
        #expect(es.here == "En Notas: Ajustes › Cuenta y Otras máquinas." && en.here == "In Notes: Settings › Account.")
        #expect(es.common(carriesAccount: false).count == 4 && en.common(carriesAccount: true).count == 4)
        #expect(es.common(carriesAccount: false)[0].contains("aparte") && !es.common(carriesAccount: true)[0].contains("aparte"))
        #expect(!es.installs.contains("cualquiera") && !en.installs.contains("in any of them"), "not every app can remove it")
        for path in [\AgentOfferText.title, \.enablesTitle, \.installsTitle, \.installs, \.permissionsTitle, \.permissions,
                     \.short, \.activate, \.notNow, \.close, \.installing, \.done] {
            #expect(!en[keyPath: path].isEmpty && es[keyPath: path] != en[keyPath: path])
        }
    }
}
