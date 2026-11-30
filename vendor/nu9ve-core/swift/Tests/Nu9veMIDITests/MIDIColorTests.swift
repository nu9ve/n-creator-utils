import Nu9veMIDI
import Testing

struct MIDIColorTests {
    @Test func theNearestNamedColorGoesByHue() {
        #expect([.blue, .cyan].contains(MIDIColor.nearest(MIDILight.RGB(0x3f, 0xa9, 0xf5))))
        #expect(MIDIColor.nearest(MIDILight.RGB(255, 0, 0)) == .red)
        #expect(MIDIColor.nearest(MIDILight.RGB(250, 0, 30)) == .red, "the hue wraps past 360")
        #expect(MIDIColor.nearest(MIDILight.RGB(0, 255, 255)) == .cyan)
        #expect(MIDIColor.nearest(MIDILight.RGB(255, 140, 0)) == .orange)
        #expect(MIDIColor.nearest(MIDILight.RGB(0, 200, 0)) == .green)
        #expect(MIDIColor.nearest(MIDILight.RGB(128, 0, 255)) == .purple)
        #expect(MIDIColor.nearest(MIDILight.RGB(200, 200, 200)) == .white)
        #expect(MIDIColor.nearest(MIDILight.RGB(0, 0, 0)) == .white)
    }
}
