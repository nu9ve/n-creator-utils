// swift-tools-version: 6.2
import Foundation
import PackageDescription

// scripts/check-swift.sh turns warnings into errors. It cannot be permanent: Xcode builds
// local packages with -suppress-warnings, and the compiler rejects both flags together.
let warningSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["NU9VE_STRICT_WARNINGS"] == "1"
    ? [.treatAllWarnings(as: .error)]
    : []

let strictSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility")
] + warningSettings

// Nu9veScore renders thousands of samples per note in tight loops: without bounds and overflow checks it runs
// about twice as fast with the same samples (scripts/check-score.sh compares both). Only in Release.
let scoreSettings: [SwiftSetting] = strictSettings + [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))]

let package = Package(
    name: "nu9ve-swift",
    platforms: [
        .macOS(.v15),
        // Only Nu9veBench, Nu9veCommands, Nu9veDrawList, Nu9veSealed, Nu9veWords and Nu9veProjects are meant for iOS today; the rest is macOS code compiled empty elsewhere, or untried there.
        .iOS(.v18)
    ],
    products: [
        .library(name: "NuMacShell", targets: ["NuMacShell"]),
        .library(name: "Nu9vePeriod", targets: ["Nu9vePeriod"]),
        .library(name: "Nu9veTheme", targets: ["Nu9veTheme"]),
        .library(name: "Nu9veFormat", targets: ["Nu9veFormat"]),
        .library(name: "Nu9veJSON", targets: ["Nu9veJSON"]),
        .library(name: "Nu9veEngine", targets: ["Nu9veEngine"]),
        .library(name: "Nu9veVision", targets: ["Nu9veVision"]),
        .library(name: "Nu9veScore", targets: ["Nu9veScore"]),
        .library(name: "Nu9veAction", targets: ["Nu9veAction"]),
        .library(name: "Nu9veActionProgress", targets: ["Nu9veActionProgress"]),
        .library(name: "Nu9veMIDI", targets: ["Nu9veMIDI"]),
        .library(name: "Nu9veDrawList", targets: ["Nu9veDrawList"]),
        .library(name: "Nu9veRecording", targets: ["Nu9veRecording"]),
        .library(name: "Nu9veItems", targets: ["Nu9veItems"]),
        .library(name: "Nu9veSealed", targets: ["Nu9veSealed"]),
        .library(name: "Nu9veWords", targets: ["Nu9veWords"]),
        .library(name: "Nu9veProjects", targets: ["Nu9veProjects"]),
        .library(name: "Nu9veSettings", targets: ["Nu9veSettings"]),
        .library(name: "Nu9veTranscript", targets: ["Nu9veTranscript"]),
        .library(name: "Nu9veSpeech", targets: ["Nu9veSpeech"]),
        .library(name: "Nu9veSurface", targets: ["Nu9veSurface"]),
        .library(name: "Nu9veSurfaceTesting", targets: ["Nu9veSurfaceTesting"]),
        .library(name: "Nu9veLights", targets: ["Nu9veLights"]),
        .library(name: "Nu9veLightsTesting", targets: ["Nu9veLightsTesting"]),
        .library(name: "Nu9veAgentLink", targets: ["Nu9veAgentLink"]),
        .library(name: "Nu9veAgentLinkTesting", targets: ["Nu9veAgentLinkTesting"]),
        .library(name: "Nu9veAccount", targets: ["Nu9veAccount"]),
        .library(name: "Nu9veAccountTesting", targets: ["Nu9veAccountTesting"]),
        .library(name: "Nu9veAgentOffer", targets: ["Nu9veAgentOffer"]),
        .library(name: "Nu9veSound", targets: ["Nu9veSound"]),
        .library(name: "Nu9veSoundUI", targets: ["Nu9veSoundUI"]),
        .library(name: "Nu9veRegistry", targets: ["Nu9veRegistry"]),
        .library(name: "Nu9veProfiles", targets: ["Nu9veProfiles"]),
        .library(name: "Nu9veProfilesUI", targets: ["Nu9veProfilesUI"]),
        .library(name: "Nu9veBench", targets: ["Nu9veBench"]),
        .library(name: "Nu9veCommands", targets: ["Nu9veCommands"]),
        .library(name: "Nu9veNotify", targets: ["Nu9veNotify"]),
        .library(name: "Nu9veWorkspace", targets: ["Nu9veWorkspace"]),
        .library(name: "Nu9veWorkspaceUI", targets: ["Nu9veWorkspaceUI"])
    ],
    targets: [
        // macOS-only code, compiled empty elsewhere. Knows no app: each passes its own names.
        // Nu9veTheme gives the period bar the three commons and their measures; Nu9veCommands writes the menu's keys.
        .target(
            name: "NuMacShell",
            dependencies: ["Nu9veTheme", "Nu9vePeriod", "Nu9veCommands"],
            swiftSettings: strictSettings
        ),
        // Nu9veJSON reads and writes the saved Apariencia (AppearanceRecord), keeping the keys it does not know.
        .target(name: "Nu9veTheme", dependencies: ["Nu9veJSON"], swiftSettings: strictSettings),
        // The period skins' drawings (Windows 9x bevel, Macintosh pinstripes, Terminal scanlines) in SwiftUI, for macOS and iOS.
        .target(name: "Nu9vePeriod", dependencies: ["Nu9veTheme"], swiftSettings: strictSettings),
        // nu9ve-controls-v1: values, steps, readouts, time codes and instants. Foundation only, no UI.
        .target(name: "Nu9veFormat", swiftSettings: strictSettings),
        // nu9ve-json-v1: canonical JSON, digest, ids and the error envelope, byte for byte with the crate.
        // Foundation only; macOS and iOS.
        .target(name: "Nu9veJSON", swiftSettings: strictSettings),
        // The nu9ve-engine-v1 client: Foundation and Synchronization only.
        .target(name: "Nu9veEngine", swiftSettings: strictSettings),
        // Apple Vision on one image: faces, bodies, heads from pose, person masks. Vision, CoreVideo, CoreGraphics.
        .target(name: "Nu9veVision", swiftSettings: strictSettings),
        // The offline music engine: synths, drums, world percussion, FX, buses and mastering, with revisions.
        .target(name: "Nu9veScore", swiftSettings: scoreSettings),
        // nu9ve-action-v1: the record of a long action and what the view shows from its reads. Foundation only.
        .target(name: "Nu9veAction", swiftSettings: strictSettings),
        // The common view of a long action (nu9ve-interaction-v1 §7): screen, compact and indicator, drawn by the skin.
        .target(
            name: "Nu9veActionProgress",
            dependencies: ["Nu9veAction", "Nu9veFormat", "Nu9veTheme", "NuMacShell"],
            swiftSettings: strictSettings
        ),
        // nu9ve-midi in Swift (messages, profiles, detection) plus lights, maps, live reading and CoreMIDI.
        // The profiles of data/midi/ are embedded (scripts/embed-midi-profiles.py), like the crate's include_str!.
        .target(name: "Nu9veMIDI", swiftSettings: strictSettings),
        // nu9ve-draw-list-v1: a checked list and its two players, CoreGraphics and Metal. macOS and iOS.
        .target(name: "Nu9veDrawList", swiftSettings: strictSettings),
        // nu9ve-recording-v1: the reader, the producer and a watcher of the recording signal. Foundation, Darwin, os.
        .target(name: "Nu9veRecording", swiftSettings: strictSettings),
        // nu9ve-items-v1: validation, the writer of an app folder, reading folders and the views with annotations.
        .target(name: "Nu9veItems", dependencies: ["Nu9veJSON"], swiftSettings: strictSettings),
        // nu9ve-sealed-v1: seal and open an object with a keyring's key, with CryptoKit. macOS and iOS.
        .target(name: "Nu9veSealed", dependencies: ["Nu9veJSON"], swiftSettings: strictSettings),
        // nu9ve-words-v1: a key in 24 words and a fingerprint in six, with the Spanish BIP-39 list inside. macOS and iOS.
        .target(name: "Nu9veWords", swiftSettings: strictSettings),
        // nu9ve-projects-v1: the key of a remote, the problem of a snapshot and the snapshot in types. macOS and iOS.
        .target(name: "Nu9veProjects", dependencies: ["Nu9veJSON"], swiftSettings: strictSettings),
        // nu9ve-settings-v1: keys, the catalog, the layer files, resolving through the layers and writing one.
        .target(name: "Nu9veSettings", dependencies: ["Nu9veJSON"], swiftSettings: strictSettings),
        // nu9ve-transcript-v1: a document, its normal form and the lines of live captions.
        .target(name: "Nu9veTranscript", dependencies: ["Nu9veJSON"], swiftSettings: strictSettings),
        // Live speech to text: the session (captions and transcript), the engine protocol and Apple's SpeechAnalyzer
        // engine (macOS 26). Foundation, AVFAudio, Speech.
        .target(name: "Nu9veSpeech", dependencies: ["Nu9veTranscript", "Nu9veJSON"], swiftSettings: strictSettings),
        // nu9ve-surface-v1, the app side: the client of the agent's controller socket and the maps of every app.
        .target(name: "Nu9veSurface", dependencies: ["Nu9veMIDI"], swiftSettings: strictSettings),
        // A fake agent for the tests of the apps with a controller (surface): only for test targets. Foundation, Darwin.
        .target(name: "Nu9veSurfaceTesting", swiftSettings: strictSettings),
        // nu9ve-lights-v1, the app side: the client of the agent's suite engine for the suite's lights. Foundation, Darwin.
        .target(name: "Nu9veLights", swiftSettings: strictSettings),
        // A fake agent for the tests of the apps that show the suite's lights: only for test targets. Foundation, Darwin.
        .target(name: "Nu9veLightsTesting", swiftSettings: strictSettings),
        // The app's link to the agent's suite engine: its live registry record and one frame per call on its socket.
        // A client of one capability is built on it. Foundation, Darwin.
        .target(name: "Nu9veAgentLink", swiftSettings: strictSettings),
        // A fake suite agent for the tests of the clients built on Nu9veAgentLink: only for test targets.
        .target(name: "Nu9veAgentLinkTesting", swiftSettings: strictSettings),
        // nu9ve-agent-v1 §5.2 (cloud_v1), the app side: the suite account through the agent. Foundation.
        .target(name: "Nu9veAccount", dependencies: ["Nu9veAgentLink"], swiftSettings: strictSettings),
        // A fake account (cloud_v1 kept in memory) for the tests of an app's account screen: only for test targets.
        .target(name: "Nu9veAccountTesting", dependencies: ["Nu9veAgentLinkTesting"], swiftSettings: strictSettings),
        // nu9ve-agent-v1 §3.2: offering the agent on first use. The decision without interface, and the sheet and the
        // inline offer drawn by the skin (macOS).
        .target(name: "Nu9veAgentOffer", dependencies: ["Nu9vePeriod", "Nu9veRegistry", "Nu9veTheme"], swiftSettings: strictSettings),
        // The interface sounds of nu9ve-sound-v1: the web's engine v2 synthesized here (no audio files), its player,
        // and the settings, mix and silence rules every app shares.
        .target(name: "Nu9veSound", swiftSettings: strictSettings),
        // An app's interface sounds, attached (macOS): the settings in the Appearance record, the moment, the recording
        // signal, the app's playback, the first-sound line and the settings rows. Nu9veSound stays free of all of it.
        .target(
            name: "Nu9veSoundUI",
            dependencies: ["Nu9veSound", "Nu9veRecording", "Nu9veTheme", "Nu9veJSON", "Nu9vePeriod", "NuMacShell"],
            swiftSettings: strictSettings
        ),
        // nu9ve-registry-v1 §10: installed apps and the fixed command line of their engine. Foundation, Darwin, Security.
        .target(name: "Nu9veRegistry", dependencies: ["Nu9veEngine"], swiftSettings: strictSettings),
        // nu9ve-profile-v1, the native version of the crate nu9ve-profiles: the same rules, examples and lock.
        .target(name: "Nu9veProfiles", dependencies: ["Nu9veEngine"], swiftSettings: strictSettings),
        // The profile picker in SwiftUI over Nu9veProfiles: what it shows (pure) and the menu. The app acts.
        .target(name: "Nu9veProfilesUI", dependencies: ["Nu9veProfiles", "Nu9veEngine"], swiftSettings: strictSettings),
        // nu9ve-bench-v1 in Swift: validator, log with flock, in-process timing, soak and process samples.
        // macOS and iOS; Foundation, Darwin, Synchronization and CryptoKit, no other target.
        .target(name: "Nu9veBench", swiftSettings: strictSettings),
        // nu9ve-commands-v1: the command catalog as data, its validator and its faces, and the reader's side
        // (shortcuts, search, menu layout). macOS and iOS; Foundation and CryptoKit, SwiftUI and AppKit only for
        // the conversions, no other target.
        .target(name: "Nu9veCommands", swiftSettings: strictSettings),
        // nu9ve-notifications-v1: the queue of system notifications with its limits, the same rules as the crate
        // nu9ve-notify, and the UNUserNotificationCenter adapter. Foundation, Synchronization, UserNotifications.
        .target(name: "Nu9veNotify", swiftSettings: strictSettings),
        // nu9ve-workspace-v1: the mosaic of panels as a tree with pure operations, the layout record (canonical JSON,
        // unknown keys kept), the persistence protocol with a UserDefaults store, and the mosaic's commands.
        // Foundation, CoreGraphics, Nu9veJSON and Nu9veCommands; no view.
        .target(name: "Nu9veWorkspace", dependencies: ["Nu9veJSON", "Nu9veCommands"], swiftSettings: strictSettings),
        // The mosaic drawn in SwiftUI (macOS): the tree with its dividers, the panels' frame painted by the skin,
        // the app's registry of renderers, the side panes and a model that saves with a delay.
        .target(
            name: "Nu9veWorkspaceUI",
            dependencies: ["Nu9veWorkspace", "Nu9veTheme", "NuMacShell"],
            swiftSettings: strictSettings
        ),
        // A renderer the score tests and the comparison with the apps' engines use. Not a product.
        .executableTarget(name: "Nu9veScoreFixture", dependencies: ["Nu9veScore"], swiftSettings: strictSettings),
        // A test engine the client's tests launch. Not a product.
        .executableTarget(
            name: "Nu9veEngineFixture",
            dependencies: ["Nu9veEngine"],
            swiftSettings: strictSettings
        ),
        // A sample app with four screens in every theme: the screens catalog is proven end to end with it
        // (scripts/test-nu9ve-screens.py). Not a product.
        .executableTarget(name: "NuMacShellFixture", dependencies: ["NuMacShell", "Nu9veTheme", "Nu9veCommands"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veThemeTests", dependencies: ["Nu9veTheme", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veFormatTests", dependencies: ["Nu9veFormat"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9vePeriodTests", dependencies: ["Nu9vePeriod"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veJSONTests", dependencies: ["Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(
            name: "NuMacShellTests",
            dependencies: ["NuMacShell", "Nu9veTheme", "Nu9veCommands"],
            swiftSettings: strictSettings
        ),
        .testTarget(name: "Nu9veActionTests", dependencies: ["Nu9veAction"], swiftSettings: strictSettings),
        .testTarget(
            name: "Nu9veActionProgressTests",
            dependencies: ["Nu9veActionProgress", "Nu9veAction", "Nu9veTheme"],
            swiftSettings: strictSettings
        ),
        .testTarget(name: "Nu9veMIDITests", dependencies: ["Nu9veMIDI"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veDrawListTests", dependencies: ["Nu9veDrawList", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veRecordingTests", dependencies: ["Nu9veRecording"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veItemsTests", dependencies: ["Nu9veItems", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veSealedTests", dependencies: ["Nu9veSealed", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veWordsTests", dependencies: ["Nu9veWords", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veProjectsTests", dependencies: ["Nu9veProjects", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veSettingsTests", dependencies: ["Nu9veSettings", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veTranscriptTests", dependencies: ["Nu9veTranscript", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veSpeechTests", dependencies: ["Nu9veSpeech", "Nu9veTranscript", "Nu9veJSON"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veProfilesTests", dependencies: ["Nu9veProfiles", "Nu9veEngine"], swiftSettings: strictSettings),
        .testTarget(
            name: "Nu9veProfilesUITests",
            dependencies: ["Nu9veProfilesUI", "Nu9veProfiles", "Nu9veEngine"],
            swiftSettings: strictSettings
        ),
        .testTarget(name: "Nu9veRegistryTests", dependencies: ["Nu9veRegistry", "Nu9veEngine"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veSurfaceTests", dependencies: ["Nu9veSurface", "Nu9veSurfaceTesting", "Nu9veMIDI"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veBenchTests", dependencies: ["Nu9veBench"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veCommandsTests", dependencies: ["Nu9veCommands"], swiftSettings: strictSettings),
        .testTarget(
            name: "Nu9veWorkspaceTests",
            dependencies: ["Nu9veWorkspace", "Nu9veJSON", "Nu9veCommands"],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "Nu9veWorkspaceUITests",
            dependencies: ["Nu9veWorkspaceUI", "Nu9veWorkspace", "Nu9veTheme", "NuMacShell"],
            swiftSettings: strictSettings
        ),
        .testTarget(name: "Nu9veNotifyTests", dependencies: ["Nu9veNotify"], swiftSettings: strictSettings),
        .testTarget(
            name: "Nu9veAccountTests",
            dependencies: ["Nu9veAccount", "Nu9veAccountTesting", "Nu9veAgentLink", "Nu9veAgentLinkTesting"],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "Nu9veAgentOfferTests",
            dependencies: ["Nu9veAgentOffer", "Nu9vePeriod", "Nu9veTheme"],
            swiftSettings: strictSettings
        ),
        .testTarget(name: "Nu9veLightsTests", dependencies: ["Nu9veLights", "Nu9veLightsTesting"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veSoundTests", dependencies: ["Nu9veSound", "Nu9veTheme"], swiftSettings: strictSettings),
        .testTarget(
            name: "Nu9veSoundUITests",
            dependencies: ["Nu9veSoundUI", "Nu9veSound", "Nu9veRecording", "Nu9veTheme", "Nu9veJSON", "Nu9vePeriod", "NuMacShell"],
            swiftSettings: strictSettings
        ),
        .testTarget(name: "Nu9veVisionTests", dependencies: ["Nu9veVision"], swiftSettings: strictSettings),
        .testTarget(name: "Nu9veScoreTests", dependencies: ["Nu9veScore"], exclude: ["Fixtures"], swiftSettings: strictSettings),
        .testTarget(
            name: "Nu9veEngineTests",
            dependencies: ["Nu9veEngine", "Nu9veEngineFixture"],
            swiftSettings: strictSettings
        )
    ]
)
