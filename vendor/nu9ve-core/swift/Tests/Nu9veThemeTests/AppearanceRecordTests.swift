import Foundation
import Testing
import Nu9veJSON
import Nu9veTheme

// nu9ve-theme-v1 §4 «Formato guardado»: the Apariencia record.

private struct AppearanceExamples: Decodable {
    struct Defaults: Decodable {
        let skin: String
        let base: String
        let app: [String: String]
    }

    struct Case: Decodable {
        let name: String
        let stored: String?
        let skins: [String]?
        let written: String
    }

    let contract: String
    let defaults: Defaults
    let catalog: [String]
    let cases: [Case]
}

private let defaults = AppearanceRecord(skin: "glass", base: ThemeColor(hex: "#3366CC")!, app: ["waveform": "bands"])
private let reading = AppearanceRecord.Reading(defaults: defaults)

private func record(_ text: String, _ reading: AppearanceRecord.Reading = reading) -> AppearanceRecord {
    AppearanceRecord(data: Data(text.utf8), reading: reading)
}

@Test func theExamplesReadAndWriteAsPinned() throws {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/theme-appearance-examples-v1.json")
    let examples = try JSONDecoder().decode(AppearanceExamples.self, from: Data(contentsOf: url))
    #expect(examples.contract == "nu9ve-theme-v1 §4")
    #expect(examples.catalog == ThemeSkin.allCases.map(\.rawValue))
    var app = JSONObject()
    for (key, value) in examples.defaults.app { app[key] = .string(value) }
    let defaults = AppearanceRecord(skin: examples.defaults.skin, base: try #require(ThemeColor(hex: examples.defaults.base)),
                                    app: app)
    #expect(!examples.cases.isEmpty)
    for example in examples.cases {
        let reading = example.skins.map { AppearanceRecord.Reading(defaults: defaults, skins: $0) }
            ?? AppearanceRecord.Reading(defaults: defaults)
        let read = AppearanceRecord(data: example.stored.map { Data($0.utf8) }, reading: reading)
        #expect(String(decoding: read.data, as: UTF8.self) == example.written, "\(example.name)")
        // What it writes reads back as the same record.
        #expect(AppearanceRecord(data: read.data, reading: reading) == read, "\(example.name)")
    }
}

@Test func nothingSavedGivesTheDefaultsOfThisContract() {
    let read = AppearanceRecord(data: nil, reading: reading)
    #expect(read == defaults)
    #expect(read.mode == .system && read.contrast == .neutral && read.texture == .auto && read.typography == .auto)
    #expect(read.era == .tinted)
    #expect(read.icon == .bender)
    #expect(read.unknown.isEmpty)
}

@Test func aBadFieldFallsBackWithoutTheRest() {
    let read = record(##"{"version":1,"skin":"win9x","base":"#d66154","mode":"sepia","era":"original"}"##)
    #expect(read.skin == "win9x")
    #expect(read.base.hex == "#D66154")
    #expect(read.mode == .system)
    #expect(read.era == .original)
}

@Test func unknownKeysSurviveAWrite() throws {
    var read = record(#"{"skin":"terminal","future":{"n":1.0},"sounds":true}"#)
    #expect(read.unknown["sounds"] == .bool(true))
    read.mode = .dark
    let written = try JSONValue(parsing: read.data)
    #expect(written["future"]?["n"] == JSONValue.double(1.0))
    #expect(written["sounds"] == .bool(true))
    #expect(written["mode"] == "dark")
    #expect(written["version"] == 1)
}

@Test func theSkinsTheAppOffersDecide() {
    let offered = AppearanceRecord.Reading(defaults: defaults, skins: [.glass] + ThemeSkin.commons)
    #expect(record(#"{"skin":"gothic"}"#, offered).skin == "glass")
    #expect(record(#"{"skin":"classicMac"}"#, offered).skin == "classicMac")
    let own = AppearanceRecord.Reading(defaults: AppearanceRecord(skin: "paper", base: .black),
                                       skins: ["paper"] + ThemeSkin.commons.map(\.rawValue))
    #expect(own.skins.contains("paper"))
    #expect(record(#"{"skin":"glass"}"#, own).skin == "paper")
    #expect(record(#"{"skin":"win9x"}"#, own).catalogSkin == .win9x)
}

@Test func resetKeepsOnlyTheUnknownKeys() {
    let read = record(#"{"skin":"terminal","mode":"dark","app":{"waveform":"lines"},"future":1}"#)
    let reset = read.reset(to: defaults)
    #expect(reset.skin == "glass" && reset.mode == .system)
    #expect(reset.app == defaults.app)
    #expect(reset.unknown == ["future": 1])
}

@Test func sistemaStartsATintedMacintoshLight() {
    var choice = defaults
    choice.skin = ThemeSkin.classicMac.rawValue
    choice.era = .tinted
    #expect(!choice.isDark(systemDark: true))
    #expect(!choice.followsSystem)
    choice.mode = .dark
    #expect(choice.isDark(systemDark: false))
    choice.era = .original
    #expect(!choice.isDark(systemDark: true), "the original era fixes light")
    choice.skin = ThemeSkin.win9x.rawValue
    choice.era = .tinted
    choice.mode = .system
    #expect(choice.isDark(systemDark: true))
    #expect(choice.followsSystem)
    choice.skin = ThemeSkin.terminal.rawValue
    #expect(choice.isDark(systemDark: false), "Terminal is always dark")
}

@Test func rolesComeFromTheCatalogWithTheEffectiveContrast() throws {
    var choice = defaults
    choice.contrast = .tonal
    let tonal = try #require(choice.roles(systemDark: false))
    #expect(tonal == ThemeRoles(skin: .glass, dark: false, base: defaults.base, era: .tinted, contrast: .tonal))
    #expect(choice.effectiveContrast(increaseContrast: true) == .high)
    #expect(choice.roles(systemDark: false, increaseContrast: true)
        == ThemeRoles(skin: .glass, dark: false, base: defaults.base, era: .tinted, contrast: .high))
    choice.skin = ThemeSkin.terminal.rawValue
    #expect(choice.effectiveContrast(increaseContrast: false) == .neutral, "Tonal is only Cristal's")
    #expect(choice.roles(systemDark: false) == ThemeRoles(skin: .terminal, dark: true, base: defaults.base, era: .tinted))
    choice.skin = "paper"
    #expect(choice.roles(systemDark: false) == nil)
    #expect(choice.effectiveContrast(increaseContrast: false) == .tonal)
}

@Test func codableNeedsTheAppsReading() throws {
    let read = record(#"{"skin":"win9x","future":[true]}"#)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let encoded = try encoder.encode(read)
    #expect(try JSONValue(parsing: encoded) == read.json)
    let decoder = JSONDecoder()
    #expect(throws: DecodingError.self) { try decoder.decode(AppearanceRecord.self, from: encoded) }
    decoder.userInfo[.appearanceReading] = reading
    #expect(try decoder.decode(AppearanceRecord.self, from: encoded) == read)
    #expect(try decoder.decode(AppearanceRecord.self, from: Data("[1]".utf8)) == defaults)
}

@Test func theOptionsHaveTheirNames() {
    #expect(AppearanceMode.allCases.map(\.title) == ["Claro", "Oscuro", "Sistema"])
    #expect(AppearanceTexture.allCases.map(\.title) == ["Automática", "Dither", "Suave", "Plana"])
    #expect(AppearanceTypography.allCases.map(\.title) == ["Automática", "Display", "Pixel", "Mono", "Sistema"])
    #expect(ThemeEra.allCases.map(\.title) == ["Original", "Con tu color"])
}
