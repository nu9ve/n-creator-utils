import Foundation
import Testing
@testable import Nu9veCommands
#if canImport(SwiftUI)
import SwiftUI
#endif
#if os(macOS)
import AppKit
#endif

// The reader's side of the catalog: keys, search and menus. The cases of the two apps that wrote their own come first
// in each suite, then the round trips.

private func command(_ id: String, _ title: String, _ group: String, keys: String? = nil, short: String? = nil,
                     kind: CommandKind = .trigger, extra: [String: CommandValue] = [:]) -> Command {
    Command(id: id, title: title, group: group, kind: kind, level: .show, short: short, keys: keys, extra: extra)
}

private let catalog = CommandCatalog(commands: [
    command("app.settings", "Ajustes…", "App", keys: "⌘,"),
    command("app.quit", "Salir", "App", keys: "⌘Q"),
    command("file.open", "Abrir…", "Archivo", keys: "⌘O"),
    command("file.open_recent", "Abrir reciente", "Archivo"),
    command("file.clear_recent", "Borrar menú", "Archivo"),
    command("file.export", "Exportar…", "Archivo", keys: "⇧⌘E"),
    command("edit.undo", "Deshacer", "Edición", keys: "⌘Z"),
    command("edit.redo", "Rehacer", "Edición", keys: "⇧⌘Z"),
    command("edit.copy", "Copiar", "Edición", keys: "⌘C"),
    command("edit.copy_settings", "Copiar ajustes", "Edición", keys: "⇧⌘C"),
    command("photo.rate_3", "Tres estrellas", "Foto", keys: "3", short: "★3",
            extra: ["help": .string("Califica con tres estrellas")]),
    command("photo.pick", "Elegir", "Foto", keys: "P", extra: ["help": .string("Marca la foto como elegida")]),
    command("nav.zoom", "Zoom 100 %", "Navegar", keys: "Espacio"),
    command("nav.back", "Volver", "Navegar", keys: "Esc"),
    command("canvas.zoom", "Pellizcar para acercar", "Navegar", keys: "Pellizcar", kind: .gesture),
    command("help.shortcuts", "Atajos de teclado", "Ayuda", keys: "⌘/")
])

@Suite struct KeyShortcutTests {
    // One app's cases.
    @Test func modifiersAndOneKey() throws {
        let quit = try #require(KeyShortcut("⌘Q"))
        #expect(quit.modifiers == [.command] && quit.key == .character("q"))
        let all = try #require(KeyShortcut("⌃⌥⇧⌘F"))
        #expect(all.modifiers == [.control, .option, .shift, .command] && all.key == .character("f"))
        #expect(try #require(KeyShortcut("⌘,")).key == .character(","))
        #expect(try #require(KeyShortcut("↑")).key.isArrow)
        #expect(try #require(KeyShortcut("↑")).modifiers.isEmpty)
        #expect(!(try #require(KeyShortcut("⌘/")).key.isArrow))
    }

    @Test func anythingElseIsNoShortcut() {
        for text in ["", "⌘", "⌘QQ", "Cmd+Q", "⌘ Q", " ", "⌘⌘Q", "⌥⌥", "F0", "F36", "F01", "Pellizcar", "\u{7}"] {
            #expect(KeyShortcut(text) == nil, "\(text)")
        }
    }

    @Test func aShortcutIsWrittenAsTheCatalogWritesIt() {
        #expect(KeyShortcut(.character("z"), modifiers: [.command, .shift])?.text == "⇧⌘Z")
        #expect(KeyShortcut(.character("s"), modifiers: [.option])?.text == "⌥S")
        #expect(KeyShortcut(.character("↑"))?.text == "↑")
        #expect(KeyShortcut(.character(" "), modifiers: [.command])?.text == "⌘Espacio")
        #expect(KeyShortcut(.character("\u{8}")) == nil)
        #expect(KeyShortcut(.character("⌘")) == nil)
        #expect(KeyShortcut(.function(36)) == nil)
    }

    // The other app's cases: keys by name, as its catalog's bindings write them, and what a menu item takes.
    @Test func namedKeysAndMenuEquivalents() throws {
        let export = try #require(KeyShortcut("⇧⌘E"))
        #expect(export.modifiers == [.shift, .command])
        #expect(export.key.menuKeyEquivalent == "e")
        #expect(try #require(KeyShortcut("⌫")).key.menuKeyEquivalent == "\u{8}")
        #expect(KeyShortcut.Key.return.menuKeyEquivalent == "\r")
        #expect(KeyShortcut.Key.escape.menuKeyEquivalent == "\u{1b}")
        let names = ["left", "right", "up", "down", "space", "return", "escape", "delete", "home", "tab", "q", "=", "f5"]
        for name in names {
            let key = try #require(KeyShortcut.Key(name: name), "\(name)")
            #expect(key.name == name)
        }
        #expect(KeyShortcut.Key(name: "nope") == nil)
        let glyphs = ["left": "←", "right": "→", "up": "↑", "down": "↓", "space": "Espacio", "return": "↩",
                      "escape": "⎋", "delete": "⌫", "home": "↖", "tab": "⇥", "q": "Q", "f5": "F5"]
        for (name, glyph) in glyphs { #expect(KeyShortcut.Key(name: name)?.text == glyph, "\(name)") }
        #expect(KeyModifiers(names: ["shift", "command", "hyper"]) == [.shift, .command])
        #expect(KeyModifiers([.shift, .command]).names == ["shift", "command"])
        #expect(KeyModifiers([.command, .shift]).text == "⇧⌘")
        #expect(KeyModifiers(glyph: "⌥") == .option)
    }

    @Test func otherSpellingsAndOrdersReadTheSame() {
        let pairs: [(String, String)] = [
            ("⌘⇧z", "⇧⌘Z"), ("⌘⌥←", "⌥⌘←"), ("Space", "Espacio"), ("space", "Espacio"), ("␣", "Espacio"),
            ("Esc", "⎋"), ("ESC", "⎋"), ("escape", "⎋"), ("Tab", "⇥"), ("⏎", "↩"), ("Return", "↩"), ("Intro", "↩"),
            ("⌘Backspace", "⌘⌫"), ("Inicio", "↖"), ("Fin", "↘"), ("page up", "⇞"), ("⌃f5", "⌃F5"), ("⇧⌥⌃⌘k", "⌃⌥⇧⌘K")
        ]
        for (text, canonical) in pairs { #expect(KeyShortcut.canonical(text) == canonical, "\(text)") }
    }

    @Test func textToShortcutToTextIsTheSame() throws {
        var texts = ["⇧⌘Z", "⌥⌘←", "Espacio", "⌘,", "⌘?", "⌘+", "⌥⇧⌘E", "⌃⌘F", "⇧↓", "⌘[", "⌘1", "⌘/", "⌫", "⌘\\",
                     "⇧⌘Espacio", "Ñ", "⌘É"]
        let modifierSets: [KeyModifiers] = [[], [.command], [.shift, .command], [.control, .option, .shift, .command]]
        for key in KeyShortcut.Key.allNamed {
            for modifiers in modifierSets { texts.append(modifiers.text + key.text) }
        }
        for text in texts {
            let shortcut = try #require(KeyShortcut(text), "\(text)")
            #expect(shortcut.text == text)
            #expect(KeyShortcut(shortcut.text) == shortcut)
            #expect(KeyShortcut(menuKeyEquivalent: shortcut.key.menuKeyEquivalent, modifiers: shortcut.modifiers)
                == shortcut, "\(text)")
            #expect(KeyShortcut.Key(name: shortcut.key.name) == shortcut.key, "\(text)")
        }
    }

    @Test func menuEquivalentsReadAsAppKitReadsThem() {
        #expect(KeyShortcut.menuText(keyEquivalent: "Z", modifiers: [.command]) == "⇧⌘Z")
        #expect(KeyShortcut.menuText(keyEquivalent: "\r", modifiers: [.command]) == "⌘↩")
        #expect(KeyShortcut.menuText(keyEquivalent: "\u{7F}", modifiers: [.command]) == "⌘⌫")
        #expect(KeyShortcut.menuText(keyEquivalent: "\u{3}", modifiers: []) == "↩")
        #expect(KeyShortcut.menuText(keyEquivalent: "\u{F708}", modifiers: [.control]) == "⌃F5")
        #expect(KeyShortcut.menuText(keyEquivalent: "", modifiers: [.command]) == "")
        #expect(KeyShortcut.menuText(keyEquivalent: " ", modifiers: [.command]) == "⌘Espacio")
    }

    @Test func everyKeyOfTheContractsExamplesIsAShortcutButAGesture() throws {
        var seen = 0
        for item in CommandExamples.list("valid") {
            let text = item["text"]?.stringValue ?? ""
            let read = try CommandCatalog(validating: Data(text.utf8))
            for command in read.commands where command.keys != nil {
                seen += 1
                #expect((command.shortcut != nil) == (command.kind != .gesture), "\(command.id): \(command.keys ?? "")")
            }
        }
        #expect(seen >= 4)
    }

    @Test func aCommandsKeysAreItsShortcut() {
        #expect(catalog.command("edit.redo")?.shortcut == KeyShortcut("⇧⌘Z"))
        #expect(catalog.command("nav.back")?.shortcut?.text == "⎋")
        #expect(catalog.command("file.open_recent")?.shortcut == nil)
        #expect(catalog.command("canvas.zoom")?.shortcut == nil)
    }

    #if canImport(SwiftUI)
    @Test func swiftUIShortcutsGoAndComeBack() throws {
        let redo = try #require(KeyShortcut("⇧⌘Z")).keyboardShortcut
        #expect(redo.key == KeyEquivalent("z") && redo.modifiers == [.shift, .command])
        #expect(try #require(KeyShortcut("⌥⌘←")).keyboardShortcut.key == .leftArrow)
        #expect(try #require(KeyShortcut("Espacio")).keyboardShortcut.key == .space)
        #expect(KeyShortcut(KeyboardShortcut("Z", modifiers: .command))?.text == "⇧⌘Z")
        #expect(KeyShortcut(KeyboardShortcut(.clear)) == nil)
        #expect(KeyModifiers(EventModifiers([.command, .capsLock, .numericPad])) == [.command])
        for key in KeyShortcut.Key.allNamed + [.character("q"), .character(","), .character("ñ")] {
            let shortcut = try #require(KeyShortcut(key, modifiers: [.option, .command]))
            #expect(KeyShortcut(shortcut.keyboardShortcut) == shortcut, "\(shortcut)")
            #expect(KeyShortcut.Key(key.keyEquivalent) == key, "\(shortcut)")
        }
    }
    #endif

    #if os(macOS)
    @Test func appKitMenusAndKeyPresses() throws {
        let redo = try #require(KeyShortcut("⇧⌘Z"))
        #expect(redo.menuKeyEquivalent == "z" && redo.modifierFlags == [.shift, .command])
        #expect(KeyShortcut(menuKeyEquivalent: "z", modifierMask: [.shift, .command, .function]) == redo)
        #expect(KeyModifiers(NSEvent.ModifierFlags([.option, .capsLock])) == [.option])
        let press = { (characters: String, code: UInt16, flags: NSEvent.ModifierFlags) in
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                             context: nil, characters: characters, charactersIgnoringModifiers: characters,
                             isARepeat: false, keyCode: code)
        }
        let left = try #require(press(String(Character(Unicode.Scalar(0xF702)!)), 123, [.option, .command]))
        #expect(KeyShortcut(event: left)?.text == "⌥⌘←")
        let space = try #require(press(" ", 49, []))
        #expect(KeyShortcut(event: space)?.text == "Espacio")
        let escape = try #require(press("\u{1b}", 53, []))
        #expect(KeyShortcut(event: escape)?.text == "⎋")
    }
    #endif
}

@Suite struct CommandSearchTests {
    // One app's cases.
    @Test func titlesKeysAndEmpty() {
        #expect(catalog.matching("abrir").contains { $0.id == "file.open" })
        #expect(catalog.matching("⌘Q").map(\.id) == ["app.quit"])
        #expect(catalog.matching("").count == catalog.commands.count)
        #expect(catalog.matching("   ").map(\.id) == catalog.commands.map(\.id))
    }

    // The other app's: the help line is searched too, by name or by key label.
    @Test func helpLinesAreSearchedWhenTheAppGivesThem() {
        let help = { (command: Command) in [command.extra["help"]?.stringValue].compactMap { $0 } }
        #expect(catalog.matching("califica").isEmpty)
        #expect(catalog.matching("califica", also: help).map(\.id) == ["photo.rate_3"])
        #expect(catalog.matching("elegida", also: help).map(\.id) == ["photo.pick"])
    }

    @Test func accentsAndCaseDoNotMatter() {
        #expect(catalog.matching("EDICION").map(\.id) == ["edit.undo", "edit.redo", "edit.copy", "edit.copy_settings"])
        #expect(catalog.matching("menu").map(\.id) == ["file.clear_recent"])
        #expect(catalog.matching("atajos teclado").map(\.id) == ["help.shortcuts"])
        #expect(catalog.matching("teclado atajos").map(\.id) == ["help.shortcuts"])
        #expect(CommandSearch.fold("Ａño Édición") == "ano edicion")
    }

    @Test func theBestMatchGoesFirst() {
        // The title itself, then a title that starts with it, then one that only contains it.
        #expect(catalog.matching("copiar").map(\.id) == ["edit.copy", "edit.copy_settings"])
        #expect(catalog.matching("ajustes").map(\.id) == ["app.settings", "edit.copy_settings"])
        #expect(CommandSearch("copiar").rank(catalog.command("edit.copy")!) == .title)
        #expect(CommandSearch("cop").rank(catalog.command("edit.copy")!) == .titlePrefix)
        #expect(CommandSearch("export").rank(catalog.command("file.export")!) == .titlePrefix)
        #expect(CommandSearch("★").rank(catalog.command("photo.rate_3")!) == .shortOrID)
        #expect(CommandSearch("settings").rank(catalog.command("edit.copy_settings")!) == .shortOrID)
        #expect(CommandSearch("ellas").rank(catalog.command("photo.rate_3")!) == .contains)
        #expect(CommandSearch("archivo").rank(catalog.command("file.export")!) == .elsewhere)
    }

    @Test func aKeyIsFoundByItsKeys() {
        // With modifiers, only the exact keys; a plain key goes first and the words still count.
        #expect(catalog.matching("⇧⌘z").map(\.id) == ["edit.redo"])
        #expect(catalog.matching("⌘⇧Z").map(\.id) == ["edit.redo"])
        #expect(catalog.matching("space").map(\.id) == ["nav.zoom"])
        #expect(catalog.matching("p").first?.id == "photo.pick")
        #expect(catalog.matching("p").count > 1)
        #expect(catalog.matching("⇧⌘").map(\.id) == ["file.export", "edit.redo", "edit.copy_settings"])
    }
}

@Suite struct MenuLayoutTests {
    let layout = MenuLayout([
        .init("App", ["app.settings", .separator, .system("services"), .separator, "app.quit"]),
        .init("Archivo", ["file.open", .commandMenu("file.open_recent", ["file.clear_recent"]), .separator,
                          "file.export"]),
        .init("Edición", ["edit.undo", "edit.redo", .separator, "edit.copy", "edit.copy_settings"]),
        .init("Foto", [.submenu("Calificación", ["photo.rate_3"]), "photo.pick", "nav.zoom", "nav.back"]),
        .init("Ayuda", ["help.shortcuts"])
    ])

    // One app's cases: the menu bar is the catalog, nothing twice, each menu holds its own group.
    @Test func theMenuBarIsTheCatalog() {
        #expect(layout.commandIDs.first == "app.settings")
        #expect(layout.commandIDs.contains("file.clear_recent"))
        #expect(!layout.commandIDs.contains("services"))
        #expect(layout.problems(in: catalog) == [.missing("canvas.zoom")])
        #expect(layout.problems(in: catalog, everyCommand: false).isEmpty)
        #expect(layout.problems(in: catalog, everyCommand: false, sameGroup: true)
            == [.outsideGroup("nav.zoom", menu: "Foto"), .outsideGroup("nav.back", menu: "Foto")])
    }

    @Test func unknownAndRepeatedIdsAreProblems() {
        let broken = MenuLayout([.init("Edición", ["edit.undo", "edit.undo", "edit.nope"])])
        #expect(broken.problems(in: catalog, everyCommand: false) == [.repeated("edit.undo"), .unknown("edit.nope")])
        #expect(MenuProblem.unknown("edit.nope").description == "edit.nope is in the menu but not in the catalog")
    }

    @Test func groupsInCatalogOrderMakeAMenuBar() {
        #expect(catalog.groups.map(\.name) == ["App", "Archivo", "Edición", "Foto", "Navegar", "Ayuda"])
        let byGroup = MenuLayout(groupsOf: catalog)
        #expect(byGroup.menus.map(\.title) == catalog.groups.map(\.name))
        #expect(byGroup.menus[3].items == ["photo.rate_3", "photo.pick"])
        #expect(byGroup.menus[4].items == ["nav.zoom", "nav.back", .separator, "canvas.zoom"])
        #expect(byGroup.problems(in: catalog, sameGroup: true).isEmpty)
    }
}
