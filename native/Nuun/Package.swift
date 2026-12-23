// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Nuun", platforms: [.macOS(.v15)],
    products: [.executable(name: "Nuun", targets: ["Nuun"])],
    dependencies: [.package(path: "../../vendor/nu9ve-core/swift")],
    targets: [
        // Nu9veSurface and Nu9veMIDI (nu9ve/core): the controller maps of the suite, read only, for «Controladores».
        .target(name: "NuunCore", dependencies: [.product(name: "Nu9veTheme", package: "swift"),
                                                 .product(name: "Nu9veSurface", package: "swift"),
                                                 .product(name: "Nu9veMIDI", package: "swift"),
                                                 // Nu9veLights (nu9ve/core): the suite's lights through the agent, for Inicio.
                                                 .product(name: "Nu9veLights", package: "swift"),
                                                 // Nu9veWorkspace (nu9ve/core): Inicio's two columns as a saved layout.
                                                 .product(name: "Nu9veWorkspace", package: "swift"),
                                                 // Nu9veAccount (nu9ve/core): the suite account through the agent (cloud_v1), for Ajustes.
                                                 .product(name: "Nu9veAccount", package: "swift"),
                                                 // Nu9veAgentLink (nu9ve/core): the paired Macs through the agent (link_v1), for Inicio › Equipos.
                                                 .product(name: "Nu9veAgentLink", package: "swift"),
                                                 // Nu9veAgentOffer (nu9ve/core): offering the suite agent at first use.
                                                 .product(name: "Nu9veAgentOffer", package: "swift"),
                                                 .product(name: "Nu9veJSON", package: "swift"),
                                                 // Nu9veCommands (nu9ve/core): nüün's catalog (nu9ve-commands-v1), menu and keys.
                                                 .product(name: "Nu9veCommands", package: "swift")]),
        // NuMacShell (nu9ve/core): the square window, the bar of the three commons, About and the app's identity.
        // Nu9veAction and Nu9veActionProgress (nu9ve/core): the record of a long action and its common view.
        .executableTarget(name: "Nuun", dependencies: ["NuunCore", .product(name: "Nu9veTheme", package: "swift"),
                                                       .product(name: "NuMacShell", package: "swift"),
                                                       .product(name: "Nu9veAction", package: "swift"),
                                                       .product(name: "Nu9veActionProgress", package: "swift"),
                                                       // Nu9veRegistry (nu9ve/core): installed/nuun.json at launch (registry §10).
                                                       .product(name: "Nu9veRegistry", package: "swift"),
                                                       // Nu9veRecording (nu9ve/core): who records now, for who wins a zone.
                                                       .product(name: "Nu9veRecording", package: "swift"),
                                                       .product(name: "Nu9veSurface", package: "swift"),
                                                       .product(name: "Nu9veMIDI", package: "swift"),
                                                       .product(name: "Nu9veLights", package: "swift"),
                                                       // Nu9veNotify (nu9ve/core): the queue of system notifications.
                                                       .product(name: "Nu9veNotify", package: "swift"),
                                                       // Nu9veWorkspace(UI) (nu9ve/core): Inicio's layout and its saving.
                                                       .product(name: "Nu9veWorkspace", package: "swift"),
                                                       .product(name: "Nu9veWorkspaceUI", package: "swift"),
                                                       .product(name: "Nu9veAccount", package: "swift"),
                                                       .product(name: "Nu9veAgentOffer", package: "swift"),
                                                       // Nu9veSound and Nu9veSoundUI (nu9ve/core): interface sounds (nu9ve-sound-v1).
                                                       .product(name: "Nu9veSound", package: "swift"),
                                                       .product(name: "Nu9veSoundUI", package: "swift"),
                                                       .product(name: "Nu9veCommands", package: "swift")]),
        .testTarget(name: "NuunCoreTests", dependencies: ["NuunCore", .product(name: "Nu9veTheme", package: "swift"),
                                                          .product(name: "NuMacShell", package: "swift"),
                                                          .product(name: "Nu9veAction", package: "swift"),
                                                          .product(name: "Nu9veSurface", package: "swift"),
                                                          .product(name: "Nu9veMIDI", package: "swift"),
                                                          // The fake agent of the controller tests (core 946bd30).
                                                          .product(name: "Nu9veSurfaceTesting", package: "swift"),
                                                          .product(name: "Nu9veLights", package: "swift"),
                                                          .product(name: "Nu9veWorkspace", package: "swift"),
                                                          // The account and its fake agent (core b0128d3), for Ajustes › Cuenta.
                                                          .product(name: "Nu9veAccount", package: "swift"),
                                                          .product(name: "Nu9veAccountTesting", package: "swift"),
                                                          .product(name: "Nu9veAgentLink", package: "swift"),
                                                          .product(name: "Nu9veAgentLinkTesting", package: "swift"),
                                                          .product(name: "Nu9veAgentOffer", package: "swift"),
                                                          .product(name: "Nu9veCommands", package: "swift")],
                    exclude: ["Fixtures"])
    ]
)
