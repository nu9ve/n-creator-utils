import Foundation
import Nu9veCommands
import NuunCore
import XCTest

// nu9ve-commands-v1 in nüün: the catalog is valid as §1 and §2 say, the menu bar shows every command once in its
// group, the keys are the ones the menu had before the catalog, every title has its English, and when each command
// can run. Pure: no window, no engine.
final class CommandsTests: XCTestCase {
    func testCatalogIsValidAgainstTheContract() throws {
        let catalog = NuunCommands.catalog
        XCTAssertNil(catalog.problem)
        // The bytes a `commands` reply would carry go through the same check, and read back equal.
        let data = try catalog.encoded()
        XCTAssertNil(CommandCatalog.problem(data))
        XCTAssertEqual(try CommandCatalog(validating: data), catalog)
        XCTAssertEqual(catalog.revision, CommandCatalog.revision(of: NuunCommands.commands))
        for command in catalog.commands {
            XCTAssertEqual(command.kind, .trigger, command.id)
            XCTAssertNil(command.run, "\(command.id): an interface command has no run")
            XCTAssertFalse(command.offersMCP, "\(command.id): not served outside the process yet")
            XCTAssertFalse(command.isIrreversible, command.id)
        }
        XCTAssertTrue(catalog.mcpTools.isEmpty)
        XCTAssertTrue(catalog.flowNodes.isEmpty)
    }

    func testIdsAreStable() {
        // An id never changes nor is reused (§1): this list only grows.
        XCTAssertEqual(NuunCommands.commands.map(\.id), [
            "app.about", "app.settings", "app.toggle_sounds", "app.hide", "app.quit",
            "file.new_ingest", "file.choose_source", "file.quick_importer", "file.eject_sd", "file.close_window",
            "edit.undo", "edit.redo", "edit.cut", "edit.copy", "edit.paste", "edit.select_all",
            "view.home", "view.ingest", "view.files", "view.activity", "view.disks", "view.flows",
            "view.toggle_compact", "view.fullscreen",
            "ingest.previous_step", "ingest.next_step", "ingest.review_plan", "ingest.apply_plan", "ingest.cancel",
            "window.minimize", "window.reset_compact_frame",
        ])
    }

    func testMenuShowsEveryCommandOnceInItsGroup() {
        let catalog = NuunCommands.catalog
        XCTAssertEqual(NuunCommands.menuLayout.problems(in: catalog, everyCommand: true, sameGroup: true), [])
        XCTAssertEqual(NuunCommands.menuLayout.commandIDs, catalog.commands.map(\.id))
        XCTAssertEqual(NuunCommands.menuLayout.menus.map(\.title), catalog.groups.map(\.name))
    }

    func testKeysAreTheMenusKeysAndNeverRepeat() throws {
        var seen: [KeyShortcut: String] = [:]
        var keys: [String: String] = [:]
        for command in NuunCommands.commands {
            guard let text = command.keys else { continue }
            let shortcut = try XCTUnwrap(command.shortcut, "\(command.id): \(text)")
            XCTAssertEqual(shortcut.text, text, "\(command.id): keys are written canonically")
            XCTAssertNil(seen[shortcut], "\(text) is \(seen[shortcut] ?? "") and \(command.id)")
            seen[shortcut] = command.id
            keys[command.id] = text
        }
        // What the hand-written menu had: the person sees the same bar.
        XCTAssertEqual(keys, [
            "app.settings": "⌘,", "app.toggle_sounds": "⌥⌘S", "app.hide": "⌘H", "app.quit": "⌘Q",
            "file.new_ingest": "⌘N", "file.choose_source": "⌘O", "file.quick_importer": "⌘I", "file.eject_sd": "⌘E",
            "file.close_window": "⌘W",
            "edit.undo": "⌘Z", "edit.redo": "⇧⌘Z", "edit.cut": "⌘X", "edit.copy": "⌘C", "edit.paste": "⌘V",
            "edit.select_all": "⌘A",
            "view.home": "⌘1", "view.ingest": "⌘2", "view.files": "⌘3", "view.activity": "⌘4", "view.disks": "⌘5",
            "view.flows": "⌘6", "view.toggle_compact": "⌘\\", "view.fullscreen": "⌃⌘F",
            "ingest.previous_step": "⌘[", "ingest.next_step": "⌘]", "ingest.review_plan": "⌘R",
            "ingest.apply_plan": "⌘↩", "ingest.cancel": "⌘.", "window.minimize": "⌘M",
        ])
        // The key equivalents AppKit receives for the named and shifted ones.
        let apply = try XCTUnwrap(NuunCommands.catalog.command("ingest.apply_plan")?.shortcut)
        XCTAssertEqual(apply.key.menuKeyEquivalent, "\r")
        let sounds = try XCTUnwrap(NuunCommands.catalog.command("app.toggle_sounds")?.shortcut)
        XCTAssertEqual(sounds.key.menuKeyEquivalent, "s")
        XCTAssertEqual(sounds.modifiers, [.option, .command])
        XCTAssertEqual(NuunCommands.catalog.command("edit.redo")?.shortcut?.modifiers, [.shift, .command])
    }

    func testLevelsFollowTheContract() {
        let levels = Dictionary(uniqueKeysWithValues: NuunCommands.commands.map { ($0.id, $0.level) })
        // A preference the same command reverts is `show` (§1, minor version of 2026-12-07).
        XCTAssertEqual(levels["app.toggle_sounds"], .show)
        for id in NuunCommands.routeIDs { XCTAssertEqual(levels[id], .show, id) }
        XCTAssertEqual(levels["ingest.review_plan"], .read)
        XCTAssertEqual(levels["ingest.apply_plan"], .act)
        XCTAssertEqual(levels["edit.undo"], .edit)
    }

    func testEveryTitleAndGroupHasItsEnglish() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Localization/en.lproj/Localizable.strings")
        let english = try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: String])
        let catalog = NuunCommands.catalog
        for text in Set(catalog.commands.map(\.title) + catalog.groups.map(\.name)) where text != NuunCommands.appGroup {
            XCTAssertNotNil(english[text], "«\(text)» has no English")
        }
    }

    func testWhenEachCommandCanRun() {
        typealias State = NuunCommands.State
        let idle = State()
        XCTAssertTrue(NuunCommands.enabled("ingest.review_plan", in: idle))
        XCTAssertFalse(NuunCommands.enabled("ingest.review_plan", in: State(planBlocked: true)))
        XCTAssertFalse(NuunCommands.enabled("ingest.review_plan", in: State(busy: true)))
        XCTAssertFalse(NuunCommands.enabled("ingest.apply_plan", in: idle))
        XCTAssertTrue(NuunCommands.enabled("ingest.apply_plan", in: State(hasPlan: true)))
        XCTAssertFalse(NuunCommands.enabled("ingest.apply_plan", in: State(busy: true, hasPlan: true)))
        XCTAssertFalse(NuunCommands.enabled("file.eject_sd", in: idle))
        XCTAssertTrue(NuunCommands.enabled("file.eject_sd", in: State(hasSelectedCard: true)))
        XCTAssertFalse(NuunCommands.enabled("ingest.cancel", in: idle))
        XCTAssertTrue(NuunCommands.enabled("ingest.cancel", in: State(busy: true)))
        for id in ["ingest.previous_step", "ingest.next_step"] {
            XCTAssertFalse(NuunCommands.enabled(id, in: idle), id)
            XCTAssertTrue(NuunCommands.enabled(id, in: State(onIngest: true)), id)
            XCTAssertFalse(NuunCommands.enabled(id, in: State(onIngest: true, ingestLocked: true)), id)
        }
        for id in ["file.choose_source", "file.new_ingest"] {
            XCTAssertTrue(NuunCommands.enabled(id, in: idle), id)
            XCTAssertFalse(NuunCommands.enabled(id, in: State(ingestLocked: true)), id)
        }
        let unconditioned = Set(NuunCommands.commands.map(\.id)).subtracting([
            "ingest.review_plan", "ingest.apply_plan", "file.eject_sd", "ingest.cancel", "ingest.previous_step",
            "ingest.next_step", "file.choose_source", "file.new_ingest"])
        for id in unconditioned {
            XCTAssertTrue(NuunCommands.enabled(id, in: State(busy: true, ingestLocked: true)), id)
        }
    }
}
