#if os(macOS)
import Nu9veCommands
import NuMacShell
import Testing

@Suite("Modifier layer")
@MainActor
struct ModifierLayerTests {
    /// Waits until the layer says it, up to 5 s: a loaded machine is late, not wrong.
    private func wait(_ layer: ModifierLayer, for modifiers: KeyModifiers) async {
        for _ in 0..<500 where layer.held != modifiers { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(layer.held == modifiers)
    }

    @Test func aHeldModifierShowsAfterThePauseAndLeavesAtOnce() async {
        let layer = ModifierLayer(delay: .milliseconds(20))
        var seen: [KeyModifiers] = []
        layer.onChange = { seen.append($0) }
        layer.changed(.shift)
        #expect(layer.held.isEmpty)
        await wait(layer, for: .shift)
        layer.changed([.shift, .command])
        #expect(layer.held == .shift)
        await wait(layer, for: [.shift, .command])
        layer.changed([])
        #expect(layer.held.isEmpty)
        #expect(seen == [.shift, [.shift, .command], []])
    }

    @Test func aShortcutTypedInOneGoShowsNothing() async throws {
        let layer = ModifierLayer(delay: .milliseconds(20))
        layer.changed(.command)
        layer.typed()
        try await Task.sleep(for: .milliseconds(80))
        #expect(layer.held.isEmpty)
        // Caps Lock with it still down is not a new modifier.
        layer.changed(.command)
        try await Task.sleep(for: .milliseconds(80))
        #expect(layer.held.isEmpty)
        layer.changed([])
        layer.changed(.command)
        await wait(layer, for: .command)
    }

    @Test func releasedBeforeThePauseShowsNothing() async throws {
        let layer = ModifierLayer(delay: .milliseconds(20))
        layer.changed(.option)
        layer.changed([])
        try await Task.sleep(for: .milliseconds(80))
        #expect(layer.held.isEmpty)
    }
}
#endif
