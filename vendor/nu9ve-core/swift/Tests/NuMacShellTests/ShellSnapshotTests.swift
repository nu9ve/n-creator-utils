#if os(macOS)
import AppKit
import Foundation
import Nu9veTheme
import NuMacShell
import SwiftUI
import Testing

@Suite("Window snapshots for QA")
@MainActor
struct ShellSnapshotTests {
    private func temporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nu9ve-snapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func png(at url: URL) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
    }

    @Test func aSwiftUIViewRendersOffscreenAtItsSize() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("view.png")
        try ShellSnapshot.render(Color.red, size: CGSize(width: 120, height: 80),
                                 appearance: NSAppearance(named: .aqua), to: url)
        let image = try png(at: url)
        let scale = image.pixelsWide / 120
        #expect(scale >= 1)
        #expect(image.pixelsWide == 120 * scale)
        #expect(image.pixelsHigh == 80 * scale)
        let center = try #require(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        #expect(center.redComponent > 0.8)
        #expect(center.greenComponent < 0.3)
    }

    /// A transparent view captured on the window's background takes that color instead of alpha.
    @Test func compositingFillsTheTransparencyWithTheBackground() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 30), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .blue
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 30))
        let image = try ShellSnapshot.bitmap(of: window, compositeOnBackground: true)
        let pixel = try #require(image.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        #expect(pixel.alphaComponent > 0.99)
        #expect(pixel.blueComponent > 0.8)
    }

    @Test func theReportLineCarriesTheWindowNumberAndFrame() {
        let window = NSWindow(contentRect: NSRect(x: 10, y: 20, width: 300, height: 200), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let line = ShellSnapshot.reportLine("main", window)
        #expect(line.hasPrefix("main #\(window.windowNumber) x=10 y=20 w=300 h=200 scale="))
        #expect(line.hasSuffix("visible=false key=false"))
    }

    @Test func theMenuBarReadsAsIndentedTextWithShortcuts() {
        let bar = NSMenu()
        let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Undo", action: nil, keyEquivalent: "z")
        let redo = menu.addItem(withTitle: "Redo", action: nil, keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        let hidden = menu.addItem(withTitle: "Hidden", action: nil, keyEquivalent: "h")
        hidden.isHidden = true
        let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let findMenu = NSMenu(title: "Find")
        let next = findMenu.addItem(withTitle: "Next", action: nil, keyEquivalent: "G")
        next.keyEquivalentModifierMask = [.command, .option]
        find.submenu = findMenu
        menu.addItem(find)
        edit.submenu = menu
        bar.addItem(edit)

        #expect(ShellSnapshot.menuText(bar) == """
        Edit
          Undo  ⌘Z
          Redo  ⇧⌘Z
          ---
          Find
            Next  ⌥⇧⌘G
        """)
    }

    @Test func specialKeysUseTheirGlyphs() {
        #expect(ShellSnapshot.shortcut(key: "\r", modifiers: .command) == "⌘↩")
        #expect(ShellSnapshot.shortcut(key: String(UnicodeScalar(UInt8(0x7F))), modifiers: .command) == "⌘⌫")
        #expect(ShellSnapshot.shortcut(key: ",", modifiers: .command) == "⌘,")
        #expect(ShellSnapshot.shortcut(key: "", modifiers: .command) == "")
        let f5 = String(Character(UnicodeScalar(UInt32(NSF5FunctionKey))!))
        #expect(ShellSnapshot.shortcut(key: f5, modifiers: [.control]) == "⌃F5")
    }

    @Test func skinVariantsCrossEachSkinWithBothModes() {
        let variants = ShellSnapshot.skinVariants(ThemeSkin.commons)
        #expect(variants.map(\.name) == [
            "classicMac-light", "classicMac-dark", "win9x-light", "win9x-dark", "terminal-light", "terminal-dark"
        ])
    }

    @Test func runVariantsCapturesEachShotOfEachVariant() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 40), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 40))
        var applied: [String] = []

        let report = try await ShellSnapshot.runVariants(
            ShellSnapshot.skinVariants([.terminal]),
            name: \.name,
            apply: { variant in
                applied.append(variant.name)
                window.appearance = variant.appearance
            },
            settle: .zero,
            shots: [.init("main") { window }, .init("settings") { nil }],
            to: dir.appendingPathComponent("shots")
        )

        #expect(applied == ["terminal-light", "terminal-dark"])
        #expect(report.written.map(\.lastPathComponent) == ["terminal-light-main.png", "terminal-dark-main.png"])
        #expect(report.missing == ["terminal-light-settings", "terminal-dark-settings"])
        for url in report.written { #expect(FileManager.default.fileExists(atPath: url.path)) }
    }
}
#endif
