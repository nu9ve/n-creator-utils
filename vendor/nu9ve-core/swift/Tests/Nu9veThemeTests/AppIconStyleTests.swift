import Testing
import Nu9veTheme

// nu9ve-icon-v1 §5: the icon preference.

@Test func benderIsTheDefault() {
    #expect(AppIconStyle.default == .bender)
    #expect(AppIconStyle(id: nil) == .bender)
}

@Test func anUnknownIdFallsBackToBender() {
    for id in ["", "Bender", "retro", "ORIGINAL", " original"] {
        #expect(AppIconStyle(id: id) == .bender)
    }
}

@Test func theIdsRoundTrip() {
    #expect(AppIconStyle.allCases.map(\.id) == ["bender", "original"])
    for style in AppIconStyle.allCases {
        #expect(AppIconStyle(id: style.id) == style)
    }
    #expect(AppIconStyle.allCases.map(\.title) == ["Bender", "Original"])
}
