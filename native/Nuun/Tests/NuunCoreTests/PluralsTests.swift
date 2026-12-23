import Foundation
import Testing

/// The tables with a singular (`Localizable.stringsdict`), read from the repo as the bundle carries them.
private let tables = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Localization")

private func text(_ language: String, _ key: String, _ arguments: CVarArg...) throws -> String {
    let bundle = try #require(Bundle(url: tables.appendingPathComponent(language + ".lproj")))
    return String(format: bundle.localizedString(forKey: key, value: nil, table: nil), locale: Locale(identifier: language), arguments: arguments)
}

@Test func oneIsSingular() throws {
    #expect(try text("es", "%lld conflictos en este aparato", 1) == "1 conflicto en este aparato")
    #expect(try text("es", "%lld conflictos en este aparato", 2) == "2 conflictos en este aparato")
    #expect(try text("en", "%lld conflictos en este aparato", 1) == "1 conflict on this device")
    #expect(try text("es", "%lld se preparan solos", 1) == "1 se prepara solo")
    #expect(try text("en", "%lld grabaciones", 1) == "1 recording" && text("en", "%lld grabaciones", 2) == "2 recordings")
    #expect(try text("en", "Traer %lld de %@", 2, "M4") == "Get 2 from M4")
}

/// The counted argument is not always the first one, and the singular may leave it out.
@Test func pluralsWithMoreArguments() throws {
    #expect(try text("es", "Usar «%@» en las %lld sin proyecto", "taller", 1) == "Usar «taller» en la que no tiene proyecto")
    #expect(try text("es", "Usar «%@» en las %lld sin proyecto", "taller", 3) == "Usar «taller» en las 3 sin proyecto")
    #expect(try text("es", "%@ en %lld hallazgos", "12 GB", 1) == "12 GB en 1 hallazgo")
    #expect(try text("es", "Plan revisable · %lld archivos · %@", 1, "2 GB") == "Plan revisable · 1 archivo · 2 GB")
    #expect(try text("en", "Plan revisable · %lld archivos · %@", 24, "36 GB") == "Reviewable plan · 24 files · 36 GB")
}

@Test func bothLanguagesHaveTheSamePlurals() throws {
    func keys(_ language: String) throws -> Set<String> {
        let data = try Data(contentsOf: tables.appendingPathComponent(language + ".lproj/Localizable.stringsdict"))
        return Set(try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]).keys)
    }
    #expect(try keys("es") == keys("en"))
}
