import Nu9veSound
import Foundation
import Testing

private struct WebReference: Decodable {
    struct Cell: Decodable {
        let theme: String
        let action: String
        let variant: Int
        let loudness: Double
        let truePeak: Double
        let duration: Double
        let centroid: Double
        let correlation: Double
        let bands: [Double]
    }

    let recipeVersion: Int
    let cells: [Cell]

    static func load() throws -> WebReference {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("data/sound/web-reference-v3.json")
        return try JSONDecoder().decode(WebReference.self, from: Data(contentsOf: url))
    }
}

/// The render windows of the web's analysis, in seconds.
private let renderSeconds: [SoundGesture: Double] = [
    .hover: 1.6, .focus: 2, .select: 1.2, .tab: 1.2, .nav: 1.2, .toggleOn: 1.3, .toggleOff: 1.3,
    .expand: 1.6, .collapse: 1.6, .popupOpen: 1.3, .popupClose: 1.2, .drop: 1.2, .send: 1.8,
    .open: 2.2, .close: 2.2, .enter: 2.6, .back: 2.4, .undo: 2, .warning: 2, .error: 2,
    .startup: 2.8, .success: 2.8, .discovery: 3.4, .shift: 3.4, .portal: 4.4, .achievement: 7
]

@Suite("Native sound engine v2")
struct SoundEngineTests {
    @Test func theReferenceMatchesThePortedRecipe() throws {
        #expect(try WebReference.load().recipeVersion == SoundEngine.recipeVersion)
    }

    @Test func everyThemePlaysEveryGesture() {
        for theme in SoundTheme.allCases {
            for action in [SoundGesture.hover, .select, .tab, .send] {
                let sound = SoundEngine.render(action, theme: theme)
                #expect(sound.frames > 0, "\(theme) \(action)")
                #expect(sound.left.contains { $0 != 0 }, "\(theme) \(action)")
            }
        }
    }

    /// The same seed is the same object: no state leaks between renders.
    @Test func aVariantIsDeterministic() {
        let first = SoundEngine.render(.select, theme: .bitcoin, variant: 2)
        let second = SoundEngine.render(.select, theme: .bitcoin, variant: 2)
        #expect(first.left == second.left)
    }

    @Test func variantsKeepGoingPastTheWebsFive() {
        let fifth = SoundEngine.render(.select, theme: .bitcoin, variant: 5)
        let sixth = SoundEngine.render(.select, theme: .bitcoin, variant: 6)
        #expect(fifth.left != sixth.left)
    }

    /// What the web cannot get from fixed files: the movement is audible.
    @Test func aTabMovesTowardItsDestination() {
        func balance(_ direction: Int) -> Float {
            let sound = SoundEngine.render(.tab, theme: .y2k, hint: SoundHint(direction: direction))
            let left = sound.left.reduce(0) { $0 + $1 * $1 }
            let right = sound.right.reduce(0) { $0 + $1 * $1 }
            return right - left
        }
        #expect(balance(1) > balance(0))
        #expect(balance(-1) < balance(0))
    }

    @Test func aPanelLastsAsLongAsItsAnimation() {
        func duration(_ ms: Double) -> Double {
            SoundMetrics.measure(
                SoundEngine.render(.expand, theme: .dark, hint: SoundHint(durationMs: ms))
            ).durationMs
        }
        #expect(duration(400) > duration(120))
    }

    /// Each theme against the web's own analyzer, before normalization.
    /// `NU9VE_SOUND_PARITY=all` runs every cell: use it with `-c release` after changing a recipe.
    @Test func cellsMatchTheWebEngine() throws {
        let environment = ProcessInfo.processInfo.environment
        let everything = environment["NU9VE_SOUND_PARITY"] == "all"
        let sample: Set<String> = ["select", "tab", "success"]
        let cells = try WebReference.load().cells.filter { everything || (sample.contains($0.action) && $0.variant == 0) }
        var rows: [String] = []

        for cell in cells {
            let theme = try #require(SoundTheme(rawValue: cell.theme))
            let action = try #require(SoundGesture(rawValue: cell.action))
            let clock = ContinuousClock()
            var sound = RenderedSound(left: [], right: [])
            let elapsed = clock.measure {
                sound = SoundEngine.render(action, theme: theme, variant: cell.variant, normalized: false)
            }
            let measured = SoundMetrics.measure(sound, seconds: renderSeconds[action])
            let label = "\(cell.theme).\(cell.action).\(cell.variant)"
            if let dump = environment["NU9VE_SOUND_DUMP"] {
                let data = zip(sound.left, sound.right).flatMap { [$0, $1] }.withUnsafeBufferPointer { Data(buffer: $0) }
                try data.write(to: URL(fileURLWithPath: "\(dump)/\(label).f32"))
            }
            var residual = 0.0
            if let folder = environment["NU9VE_SOUND_WAVS"] {
                residual = nullDepth(sound, wav: "\(folder)/\(cell.theme)/\(cell.action).\(cell.variant).wav")
            }
            rows.append(String(
                format: "%@ dL %.2f dP %.2f dur %.0f/%.0f cen %.0f/%.0f cor %.2f/%.2f null %.1f ms %.1f",
                label, measured.loudness - cell.loudness, measured.truePeak - cell.truePeak,
                measured.durationMs, cell.duration, measured.centroid, cell.centroid,
                measured.correlation, cell.correlation, residual,
                Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1_000
            ))
            #expect(abs(measured.loudness - cell.loudness) < 2.5, "\(label) loudness \(measured.loudness) vs \(cell.loudness)")
            #expect(abs(measured.correlation - cell.correlation) < 0.1, "\(label) stereo \(measured.correlation) vs \(cell.correlation)")
        }
        if let path = environment["NU9VE_SOUND_REPORT"] {
            try rows.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// Through the real audio hardware, at volume 0: voices start, get stolen and finish on
    /// the audio thread. Needs an output device, so it only runs when asked.
    @MainActor
    @Test func theLivePlayerSurvivesASweep() async throws {
        guard ProcessInfo.processInfo.environment["NU9VE_SOUND_LIVE"] == "1" else { return }
        let player = SoundPlayer()
        player.volume = 0
        player.prepare(theme: .y2k, actions: [.hover, .select, .tab])
        try await Task.sleep(for: .milliseconds(200))
        for step in 0..<60 {
            player.play(.hover, theme: .y2k, expression: .init(placement: Double(step) / 30 - 1))
            if step % 4 == 0 { player.play(.select, theme: .y2k) }
            if step % 9 == 0 { player.play(.tab, theme: .y2k, expression: .init(hint: SoundHint(direction: 1))) }
            if step == 30 { player.play(.expand, theme: .y2k, expression: .init(hint: SoundHint(durationMs: 300))) }
            try await Task.sleep(for: .milliseconds(40))
        }
        player.play(.achievement, theme: .y2k)
        try await Task.sleep(for: .milliseconds(600))
    }

    /// Writes the gains of `SoundLevels.table`, the way the web's `measureCell` derives them.
    @Test func calibration() throws {
        guard let path = ProcessInfo.processInfo.environment["NU9VE_SOUND_CALIBRATE"] else { return }
        var rows: [String] = []
        for theme in SoundTheme.allCases {
            var cells: [String] = []
            for action in SoundGesture.allCases {
                let metrics = (0..<5).map { variant in
                    SoundMetrics.measure(SoundEngine.render(action, theme: theme, variant: variant, normalized: false))
                }
                let meanPower = metrics.reduce(0) { $0 + pow(10, $1.loudness / 10) } / Double(metrics.count)
                let target = SoundEngine.target(for: action)
                let peak = metrics.map(\.truePeak).max() ?? 0
                let level = min(target.loudness - 10 * log10(meanPower), target.truePeakMax - peak)
                cells.append(".\(action.rawValue): \((level * 100).rounded() / 100)")
            }
            rows.append("        .\(theme.rawValue): [\(cells.joined(separator: ", "))]")
        }
        try rows.joined(separator: ",\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// The hierarchy the sound design asks for: each cell lands on its target, or under it
    /// when its true-peak ceiling comes first.
    @Test func normalizedCellsLandOnTheirTargets() {
        let everything = ProcessInfo.processInfo.environment["NU9VE_SOUND_PARITY"] == "all"
        let actions: [SoundGesture] = everything ? SoundGesture.allCases : [.hover, .select, .success]
        for theme in SoundTheme.allCases {
            for action in actions {
                let metrics = SoundMetrics.measure(SoundEngine.render(action, theme: theme))
                let target = SoundEngine.target(for: action)
                #expect(metrics.loudness < target.loudness + 1.5, "\(theme) \(action) \(metrics.loudness)")
                #expect(metrics.truePeak < target.truePeakMax + 1.5, "\(theme) \(action) \(metrics.truePeak)")
            }
        }
    }

    /// dB of what remains after subtracting the web's render; the web starts 10 ms in.
    private func nullDepth(_ sound: RenderedSound, wav path: String) -> Double {
        guard let data = FileManager.default.contents(atPath: path) else { return 0 }
        let header = 44
        let frames = (data.count - header) / 4
        var difference = 0.0
        var energy = 0.0
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for frame in 480..<frames {
                let native = frame - 480
                for channel in 0..<2 {
                    let raw = bytes.loadUnaligned(fromByteOffset: header + frame * 4 + channel * 2, as: Int16.self)
                    let web = Double(raw) / 32_768
                    let source = channel == 0 ? sound.left : sound.right
                    let value = native < source.count ? Double(source[native]) : 0
                    difference += (value - web) * (value - web)
                    energy += web * web
                }
            }
        }
        return energy > 0 ? 10 * log10(max(difference, 1e-12) / energy) : 0
    }
}
