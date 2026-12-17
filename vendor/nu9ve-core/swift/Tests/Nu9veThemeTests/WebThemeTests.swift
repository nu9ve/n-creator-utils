import Foundation
import Testing
import Nu9veTheme

// nu9ve-theme-v1 on the web: brand/web/theme.css carries the roles of §2 as CSS variables for each brand of
// brand/web/brands.json, in light and dark after the system (§4 «Sistema») and at Alto when the system asks for
// more contrast (§5). This recipe writes it, so the web takes its colors from here and never by hand:
//
//   NU9VE_WRITE_WEB_THEME=1 swift test --package-path swift --filter WebTheme

private struct WebBrands: Decodable {
    struct Brand: Decodable {
        let key: String
        let light: String
        let dark: String
    }

    let skin: String
    let brands: [Brand]
}

private let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

private func kebab(_ name: String) -> String {
    name.unicodeScalars.map { CharacterSet.uppercaseLetters.contains($0) ? "-" + String($0).lowercased() : String($0) }.joined()
}

private func variables(_ roles: ThemeRoles) -> String {
    let pairs: [(String, ThemeColor)] = [
        ("canvas", roles.canvas), ("surface", roles.surface), ("raised", roles.raised), ("line", roles.line),
        ("ink", roles.ink), ("muted", roles.muted), ("accent", roles.accent), ("onAccent", roles.onAccent),
        ("accentText", roles.accentText), ("accentSoft", roles.accentSoft), ("danger", roles.danger),
        ("warning", roles.warning), ("success", roles.success), ("info", roles.info),
        ("dangerSoft", roles.dangerSoft), ("warningSoft", roles.warningSoft), ("infoSoft", roles.infoSoft),
        ("successSoft", roles.successSoft),
    ]
    return pairs.map { "--\(kebab($0.0)):\($0.1.hex)" }.joined(separator: ";")
}

private func webTheme(_ input: WebBrands) throws -> String {
    let skin = try #require(ThemeSkin(rawValue: input.skin))
    func px(_ value: Double) -> String { "\(Int(value))px" }
    var css = """
    /* nu9ve-theme-v1 en la web: los roles del skin \(skin.rawValue) de cada marca de brands.json, en claro y oscuro según el
       sistema y en Alto si el sistema pide más contraste. Lo escribe swift/Tests/Nu9veThemeTests/WebThemeTests.swift
       (NU9VE_WRITE_WEB_THEME=1): no se edita a mano. Una página pone data-brand="<clave>" en <html>. */
    :root{color-scheme:light dark;--radius-control:\(px(skin.controlRadius));--radius-panel:\(px(skin.panelRadius));--radius-pill:\(px(skin.pillRadius))}

    """
    let modes: [(String?, Bool, ThemeContrast)] = [
        (nil, false, .neutral),
        ("(prefers-color-scheme:dark)", true, .neutral),
        ("(prefers-contrast:more)", false, .high),
        ("(prefers-color-scheme:dark) and (prefers-contrast:more)", true, .high),
    ]
    for (query, dark, contrast) in modes {
        var rules: [String] = []
        for (index, brand) in input.brands.enumerated() {
            let base = try #require(ThemeColor(hex: dark ? brand.dark : brand.light), "\(brand.key)")
            let roles = ThemeRoles(skin: skin, dark: dark, base: base, contrast: contrast)
            let selector = (index == 0 ? ":root," : "") + "[data-brand=\"\(brand.key)\"]"
            rules.append("\(selector){\(variables(roles))}")
        }
        css += query.map { "@media \($0){\n\(rules.joined(separator: "\n"))\n}\n" } ?? rules.joined(separator: "\n") + "\n"
    }
    return css
}

@Test func theWebThemeIsTheRecipe() throws {
    let folder = root.appendingPathComponent("brand/web")
    let input = try JSONDecoder().decode(WebBrands.self, from: Data(contentsOf: folder.appendingPathComponent("brands.json")))
    #expect(!input.brands.isEmpty)
    #expect(Set(input.brands.map(\.key)).count == input.brands.count, "each brand once")
    let css = try webTheme(input)
    let file = folder.appendingPathComponent("theme.css")
    if ProcessInfo.processInfo.environment["NU9VE_WRITE_WEB_THEME"] == "1" {
        try Data(css.utf8).write(to: file)
    }
    let pinned = try String(contentsOf: file, encoding: .utf8)
    #expect(pinned == css, "brand/web/theme.css is stale: NU9VE_WRITE_WEB_THEME=1 swift test --package-path swift --filter WebTheme")
}

/// Every brand of the theme has its icon and its logo, written by brand/scripts/make-web.py, in the color of the text.
@Test func everyWebBrandHasItsLogos() throws {
    let folder = root.appendingPathComponent("brand/web")
    let input = try JSONDecoder().decode(WebBrands.self, from: Data(contentsOf: folder.appendingPathComponent("brands.json")))
    for brand in input.brands {
        for name in ["mark.svg", "logo.svg"] {
            let svg = try String(contentsOf: folder.appendingPathComponent("\(brand.key)/\(name)"), encoding: .utf8)
            #expect(svg.hasPrefix("<svg ") && svg.contains("currentColor"), "\(brand.key)/\(name)")
        }
    }
}
