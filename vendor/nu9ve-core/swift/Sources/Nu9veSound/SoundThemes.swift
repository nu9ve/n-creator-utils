import Foundation

// Port of `themes.ts`: the material, register, harmony and space of each universe.

public enum SoundTheme: String, CaseIterable, Sendable {
    case light, dark, matrix, cyber, sangre, win99, pixel, bitcoin, y2k, nora94
}

struct MaterialSpec: Sendable {
    var highpass: Double? = nil
    var lowpass: Double? = nil
    var lowpassQ: Double? = nil
    var lowShelf: (frequency: Double, gain: Double)? = nil
    var highShelf: (frequency: Double, gain: Double)? = nil
    var peak: (frequency: Double, gain: Double, q: Double)? = nil
    var drive: Double? = nil
    var crush: (bits: Double, mix: Double)? = nil
}

struct EchoSpec: Sendable {
    let time: Double
    let feedback: Double
    let lowpass: Double
    let pingPong: Bool
    let `return`: Double
}

struct FanfareSpec: Sendable {
    var climb: [Double]? = nil
    var chord: [Double]? = nil
    var lift: (Double, Double)? = nil
    var finalHit = false
}

struct ThemeSoundIdentity: Sendable {
    let theme: SoundTheme
    let root: Double
    let third: Double
    let sixth: Double
    let seventh: Double
    let errorSteps: [Double]
    var errorRegister: Double? = nil
    let sparkleScale: [Double]
    var fanfare: FanfareSpec? = nil
    var grid: Double? = nil
    let material: MaterialSpec
    var reverb: ReverbSpec? = nil
    var echo: EchoSpec? = nil
}

// 432 Hz colours organic, crystal and atmospheric families; digital families stay at
// concert pitch; Cyber runs slightly sharp for tension.
private let t432 = 432.0 / 440
private let t444 = 444.0 / 440

private let coinRatios = [1, 2.76, 5.4, 8.93]
private let bladeRatios = [1, 1.59, 2.14, 2.83]
private let obsidianRatios = [barRatios[0], barRatios[1], barRatios[2], 0.5]

private func glideRatio(_ note: SoundNote) -> Double? {
    guard let glide = note.glide, glide != 0 else { return nil }
    return pow(2, glide / 12)
}

/// How long a strike should ring for a musical length.
private func ringFor(_ note: SoundNote, reference: Double = 0.3, min low: Double = 0.45, max high: Double = 2.4) -> Double {
    SoundDSP.clamp(note.dur / reference, low, high)
}

private func opposite(_ pan: Double?) -> Double? {
    pan.map { -$0 }
}

enum SoundThemes {
    static func identity(_ theme: SoundTheme) -> ThemeSoundIdentity {
        identities[theme] ?? identities[.dark]!
    }

    static func kit(_ theme: SoundTheme) -> any ThemeKit {
        switch theme {
        case .light: return LightKit()
        case .dark: return DarkKit()
        case .matrix: return MatrixKit()
        case .cyber: return CyberKit()
        case .sangre: return SangreKit()
        case .win99: return Win99Kit()
        case .pixel: return PixelKit()
        case .bitcoin: return BitcoinKit()
        case .y2k: return Y2KKit()
        case .nora94: return Nora94Kit()
        }
    }

    private static let identities: [SoundTheme: ThemeSoundIdentity] = [
        .light: ThemeSoundIdentity(
            theme: .light, root: SoundDSP.noteHz("D5") * t432, third: 4, sixth: 9, seventh: 11,
            errorSteps: [0, -2], sparkleScale: [24, 26, 28, 31, 33, 35],
            material: MaterialSpec(highpass: 150, highShelf: (9_000, 2.5)),
            reverb: ReverbSpec(seconds: 1.9, predelay: 0.014, brightness: 0.9, early: 0.35, return: 0.9)
        ),
        .dark: ThemeSoundIdentity(
            theme: .dark, root: SoundDSP.noteHz("A3") * t432, third: 3, sixth: 8, seventh: 10,
            errorSteps: [0, -7], errorRegister: 5, sparkleScale: [12, 15, 19, 22, 24, 27],
            material: MaterialSpec(highpass: 45, lowpass: 4_600, lowpassQ: 0.6, lowShelf: (160, 2), drive: 1.3),
            reverb: ReverbSpec(seconds: 2.7, predelay: 0.028, brightness: 0.22, early: 0.3, return: 1)
        ),
        .matrix: ThemeSoundIdentity(
            theme: .matrix, root: SoundDSP.noteHz("A4"), third: 3, sixth: 8, seventh: 10,
            errorSteps: [0, 1], sparkleScale: [12, 13, 19, 24, 25, 31], grid: 0.03,
            material: MaterialSpec(highpass: 190, lowpass: 6_200, drive: 1.5, crush: (6, 0.22)),
            reverb: ReverbSpec(seconds: 0.35, predelay: 0.004, brightness: 0.5, early: 0.9, return: 0.6),
            echo: EchoSpec(time: 0.145, feedback: 0.24, lowpass: 3_800, pingPong: true, return: 0.7)
        ),
        .cyber: ThemeSoundIdentity(
            theme: .cyber, root: SoundDSP.noteHz("E4") * t444, third: 4, sixth: 9, seventh: 10,
            errorSteps: [0, -3], sparkleScale: [24, 26, 30, 31, 34, 36],
            // The voicing that gave chills: added sixth and thirteenth.
            fanfare: FanfareSpec(climb: [4, 7, 9, 12, 14, 16, 19], chord: [0, 12, 16, 21, 24, 28], lift: (21, 28)),
            material: MaterialSpec(highpass: 70, lowpass: 11_000, lowpassQ: 1.1, drive: 3.2, crush: (8, 0.14)),
            reverb: ReverbSpec(seconds: 1.3, predelay: 0.01, brightness: 0.85, early: 0.5, return: 0.7),
            echo: EchoSpec(time: 0.12, feedback: 0.32, lowpass: 7_000, pingPong: true, return: 0.75)
        ),
        .sangre: ThemeSoundIdentity(
            theme: .sangre, root: SoundDSP.noteHz("D3") * t432, third: 3, sixth: 8, seventh: 10,
            errorSteps: [0, -6, -12], errorRegister: 12, sparkleScale: [24, 25, 28, 31, 36, 37],
            // Harmonic-minor climb into a minor bloom, then a second hit: conquest.
            fanfare: FanfareSpec(climb: [7, 8, 11, 12, 13, 15, 17, 19], chord: [0, 7, 12, 15, 19, 24], lift: (19, 24), finalHit: true),
            material: MaterialSpec(highpass: 42, lowpass: 6_800, lowShelf: (120, 2.5), drive: 4),
            reverb: ReverbSpec(seconds: 2.4, predelay: 0.036, brightness: 0.3, early: 0.45, return: 0.9)
        ),
        .win99: ThemeSoundIdentity(
            theme: .win99, root: SoundDSP.noteHz("F4") * t432, third: 4, sixth: 9, seventh: 11,
            errorSteps: [0, -1, -6], sparkleScale: [12, 16, 19, 23, 26, 28],
            material: MaterialSpec(highpass: 170, lowpass: 4_700, lowpassQ: 1.2, drive: 2),
            reverb: ReverbSpec(seconds: 1.6, predelay: 0.02, brightness: 0.45, early: 0.55, return: 0.7),
            echo: EchoSpec(time: 0.29, feedback: 0.38, lowpass: 2_400, pingPong: false, return: 0.8)
        ),
        .pixel: ThemeSoundIdentity(
            theme: .pixel, root: SoundDSP.noteHz("C5"), third: 4, sixth: 9, seventh: 11,
            errorSteps: [0, -7], sparkleScale: [24, 28, 31, 36, 40, 43], grid: 0.035,
            material: MaterialSpec(highpass: 60),
            echo: EchoSpec(time: 0.095, feedback: 0.28, lowpass: 9_000, pingPong: true, return: 0.6)
        ),
        .bitcoin: ThemeSoundIdentity(
            theme: .bitcoin, root: SoundDSP.noteHz("G4") * t432, third: 4, sixth: 9, seventh: 11,
            errorSteps: [0, -6], sparkleScale: [24, 28, 31, 35, 36],
            material: MaterialSpec(highpass: 90, peak: (3_200, 3, 0.8), drive: 1.4),
            reverb: ReverbSpec(seconds: 1.1, predelay: 0.008, brightness: 0.8, early: 0.7, return: 0.75)
        ),
        .y2k: ThemeSoundIdentity(
            theme: .y2k, root: SoundDSP.noteHz("C#5") * t432, third: 4, sixth: 9, seventh: 11,
            errorSteps: [0, -4], sparkleScale: [24, 26, 28, 31, 33, 35],
            material: MaterialSpec(highpass: 150, highShelf: (10_000, 3)),
            reverb: ReverbSpec(seconds: 2.2, predelay: 0.018, brightness: 0.95, early: 0.25, return: 0.85),
            echo: EchoSpec(time: 0.11, feedback: 0.34, lowpass: 8_000, pingPong: true, return: 0.55)
        ),
        .nora94: ThemeSoundIdentity(
            theme: .nora94, root: SoundDSP.noteHz("A4") * t432, third: 3, sixth: 9, seventh: 10,
            errorSteps: [0, -2, -7], sparkleScale: [12, 14, 15, 19, 21, 24],
            material: MaterialSpec(highpass: 75, lowpass: 8_200, drive: 1.6),
            reverb: ReverbSpec(seconds: 3, predelay: 0.03, brightness: 0.4, early: 0.05, return: 0.85),
            echo: EchoSpec(time: 0.36, feedback: 0.22, lowpass: 1_800, pingPong: false, return: 0.6)
        )
    ]
}

// MARK: - Light: prism glass

private struct LightKit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let ring = ringFor(n) * (n.muted ? 0.45 : 1)
        let upper = n.muted ? 0.3 : 1
        modal(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.3 * n.vel, ratios: glassRatios,
            gains: [1, 0.36 * upper, 0.14 * upper, 0.05 * upper],
            decays: [1 * ring, 0.46 * ring, 0.2 * ring, 0.09 * ring],
            beat: 0.7 + v.rng() * 0.6, bend: glideRatio(n), bendTime: n.glideTime,
            strike: ModalStrike(level: n.muted ? 0.02 : 0.07 + (n.bright ?? 0) * 0.05, type: .highpass, cutoff: 5_200, t60: 0.01),
            pan: n.pan, verb: 0.32, out: .clean, tilt: 1.2
        )
        if !n.muted {
            // Refraction: a faint FM glint an octave up, mirrored in the stereo field.
            fm(
                v, at: n.at, freq: v.hz(n.semi + 12), vel: 0.045 * n.vel * (1 + (n.bright ?? 0)),
                ratio: 3.5, index: 0.8, t60: 0.22 * ring, pan: -(n.pan ?? 0), verb: 0.5, out: .clean
            )
        }
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        fm(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.12 * n.vel, ratio: 1, index: 0.35,
            attack: 0.06, hold: n.dur * 0.5, t60: n.dur, indexT60: n.dur, pan: n.pan, verb: 0.55, out: .clean
        )
        modal(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.11 * n.vel, ratios: Array(glassRatios[0..<3]),
            gains: [1, 0.3, 0.1], decays: [n.dur * 1.4, n.dur * 0.6, 0.3], beat: 1.1,
            pan: -(n.pan ?? 0) * 0.5, verb: 0.5, out: .clean
        )
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        modal(
            v, at: at, freq: v.hz(24), vel: 0.34 * vel, ratios: [1, 2.76, 5.4], gains: [1, 0.32, 0.1],
            decays: [0.075, 0.04, 0.02],
            strike: ModalStrike(level: 0.16, type: .highpass, cutoff: 7_000, t60: 0.006), out: .clean
        )
        modal(
            v, at: at, freq: v.hz(12), vel: 0.12 * vel, ratios: glassRatios, gains: [1, 0.3, 0.1, 0.04],
            decays: [0.12, 0.06, 0.03, 0.02], out: .clean
        )
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: dur, vel: 0.1 * vel, color: .pink, shape: .swell, attack: dur * (dir > 0 ? 0.55 : 0.2),
            filter: SoundNoiseFilter(type: .highpass, from: dir > 0 ? 2_400 : 7_000, to: dir > 0 ? 8_000 : 2_600, q: 0.5),
            verb: 0.3, out: .clean
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        modal(
            v, at: g.at, freq: v.hz(g.semi), vel: 0.13 * g.vel, ratios: Array(glassRatios[0..<3]),
            gains: [1, 0.3, 0.1], decays: [0.5 * g.decay, 0.2 * g.decay, 0.08], beat: 1.3,
            strike: ModalStrike(level: 0.04, type: .highpass, cutoff: 8_000, t60: 0.004),
            pan: g.pan, verb: 0.6, echo: 0.15, out: .clean
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        thump(v, at: at, from: v.hz(-24) * 1.6, to: v.hz(-24), t60: 0.7, vel: 0.22 * vel, verb: 0.4, out: .clean)
        noise(
            v, at: at, dur: 0.5, vel: 0.06 * vel, color: .pink, shape: .swell, attack: 0.08,
            filter: SoundNoiseFilter(type: .highpass, from: 3_000, q: 0.5), verb: 0.6, out: .clean
        )
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.8),
            vel: 0.2 * vel, wave: .sine, attack: dur * 0.25, dur: dur * 0.4, release: dur * 0.5, verb: 0.3, out: .clean
        )
    }

    // Keep the prism airy, but with a lower glass partial and a slower attack, so hover
    // cannot read as Select.
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        guard action == .hover else { return false }
        air(v, at: 0, dur: 0.095, dir: 1, vel: 0.42)
        modal(
            v, at: 0.012, freq: v.hz(-5), vel: 0.055, ratios: Array(glassRatios[0..<3]),
            gains: [1, 0.24, 0.07], decays: [0.11, 0.05, 0.025], attack: 0.012,
            pan: (v.rng() - 0.5) * 0.28, verb: 0.28, out: .clean, tilt: 0.8
        )
        return true
    }
}

// MARK: - Dark: obsidian mallet and a deep room

private struct DarkKit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let ring = ringFor(n, reference: 0.3, min: 0.5, max: 2.6) * (n.muted ? 0.55 : 1)
        modal(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.34 * n.vel, ratios: obsidianRatios,
            gains: [1, n.muted ? 0.08 : 0.22, n.muted ? 0.01 : 0.05, n.muted ? 0.08 : 0.3],
            decays: [0.9 * ring, 0.22 * ring, 0.07, 1.1 * ring],
            beat: 0.5, bend: glideRatio(n), bendTime: n.glideTime,
            strike: ModalStrike(level: 0.05, type: .lowpass, cutoff: 1_400, t60: 0.018, color: .brown),
            pan: n.pan, verb: 0.35, tilt: 0.8
        )
        fm(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.07 * n.vel, ratio: 1, index: n.muted ? 0.5 : 1.4,
            t60: 0.35 * ring, indexT60: 0.12, pan: opposite(n.pan), verb: 0.3
        )
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        Nu9veSound.tone(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.18 * n.vel, wave: .triangle,
            unison: SoundUnison(count: 2, cents: 7, spread: 0.5), attack: 0.14, dur: n.dur * 0.7, release: n.dur * 0.8,
            filter: SoundToneFilter(type: .lowpass, from: 380, to: 1_500, q: 0.9, time: n.dur), pan: n.pan, verb: 0.55
        )
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        // Felt "tok": a low body, with the definition in the 400 Hz–2 kHz band so it
        // survives a small speaker.
        thump(v, at: at, from: 260, to: 170, t60: 0.05, vel: 0.32 * vel)
        noise(v, at: at, dur: 0.022, vel: 0.2 * vel, color: .pink, filter: SoundNoiseFilter(type: .bandpass, from: 1_500, q: 0.9))
        modal(
            v, at: at, freq: v.hz(12), vel: 0.22 * vel, ratios: [obsidianRatios[0], obsidianRatios[1]],
            gains: [1, 0.2], decays: [0.09, 0.03]
        )
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: dur, vel: 0.3 * vel, color: .brown, shape: .swell, attack: dur * (dir > 0 ? 0.5 : 0.2),
            filter: SoundNoiseFilter(type: .bandpass, from: dir > 0 ? 240 : 950, to: dir > 0 ? 950 : 240, q: 0.9), verb: 0.35
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        fm(
            v, at: g.at, freq: v.hz(g.semi), vel: 0.06 * g.vel, ratio: 3.5, index: 1.3,
            t60: 0.7 * g.decay, indexT60: 0.08, pan: g.pan, verb: 0.7
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        thump(v, at: at, from: 95, to: 46, t60: 0.6, vel: 0.24 * vel, verb: 0.3)
        noise(
            v, at: at, dur: 0.6, vel: 0.16 * vel, color: .brown, shape: .swell, attack: 0.1,
            filter: SoundNoiseFilter(type: .lowpass, from: 320, q: 0.6), verb: 0.4
        )
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.8),
            vel: 0.16 * vel, wave: .triangle, attack: dur * 0.3, dur: dur * 0.35, release: dur * 0.6,
            filter: SoundToneFilter(type: .lowpass, from: 260, to: 520), verb: 0.25
        )
    }
}

// MARK: - Matrix: covert protocol on a 30 ms clock

private struct MatrixKit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let at = SoundGestures.snap(v, n.at)
        let frequency = v.hz(n.semi)
        let ratio = glideRatio(n)
        Nu9veSound.tone(
            v, at: at, freq: frequency, glide: ratio.map { SoundGlide(fromRatio: $0, time: n.glideTime ?? 0.06) },
            vel: 0.2 * n.vel, wave: .pulse25, attack: 0.002, dur: min(n.dur, 0.075), release: 0.025, gated: true,
            filter: SoundToneFilter(type: .bandpass, from: min(6_000, frequency * (n.muted ? 1.4 : 2.6)), q: 2.4),
            pan: n.pan, echo: 0.18
        )
        if n.dur > 0.12, !n.muted {
            // A long protocol note resolves into a pure narrow-band confirmation.
            Nu9veSound.tone(
                v, at: at + 0.03, freq: frequency, vel: 0.1 * n.vel, wave: .triangle, attack: 0.01,
                dur: n.dur * 0.7, release: 0.14, filter: SoundToneFilter(type: .bandpass, from: frequency * 1.3, q: 2),
                pan: -(n.pan ?? 0), echo: 0.3
            )
        }
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        Nu9veSound.tone(
            v, at: SoundGestures.snap(v, n.at), freq: v.hz(n.semi), vel: 0.12 * n.vel, wave: .triangle,
            attack: 0.04, dur: n.dur * 0.7, release: n.dur * 0.4,
            filter: SoundToneFilter(type: .bandpass, from: v.hz(n.semi) * 1.5, q: 1.6),
            vibrato: SoundVibrato(rate: 6.2, cents: 3, delay: 0.1), pan: n.pan, verb: 0.2, echo: 0.4
        )
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        noise(v, at: at, dur: 0.006, vel: 0.5 * vel, filter: SoundNoiseFilter(type: .bandpass, from: 3_200, q: 7))
        noise(v, at: at + 0.011, dur: 0.004, vel: 0.2 * vel, filter: SoundNoiseFilter(type: .bandpass, from: 2_600, q: 6))
        Nu9veSound.tone(
            v, at: at, freq: 1_760, vel: 0.12 * vel, wave: .square, attack: 0.0008, dur: 0.01, release: 0.004,
            gated: true, filter: SoundToneFilter(type: .bandpass, from: 2_600, q: 3)
        )
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: dur, vel: 0.2 * vel, shape: .swell, attack: dur * 0.5,
            filter: SoundNoiseFilter(type: .bandpass, from: dir > 0 ? 700 : 4_300, to: dir > 0 ? 4_300 : 700, q: 5)
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        Nu9veSound.tone(
            v, at: SoundGestures.snap(v, g.at), freq: v.hz(g.semi), vel: 0.09 * g.vel, wave: .pulse12,
            attack: 0.001, dur: 0.022, release: 0.008, gated: true, pan: g.pan, echo: 0.35
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        thump(v, at: at, from: 180, to: 70, t60: 0.16, vel: 0.35 * vel)
        noise(v, at: at, dur: 0.05, vel: 0.12 * vel, color: .lfsr, rate: 0.5, filter: SoundNoiseFilter(type: .lowpass, from: 1_800))
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.5),
            vel: 0.2 * vel, wave: .triangle, attack: 0.02, dur: dur * 0.6, release: dur * 0.35,
            filter: SoundToneFilter(type: .lowpass, from: 400, to: 900)
        )
    }

    // A packet leaves on the clock: four data bits climb the grid, then the receiver
    // answers with a two-pulse ACK where the message lands.
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        guard action == .send else { return false }
        let flight = SoundGestures.sendFlight(v)
        let pan = v.hint.pan ?? 0.2
        click(v, at: 0, vel: 0.3)
        air(v, at: 0, dur: flight, dir: 1, vel: 0.2)
        for (index, step) in [0.0, 3, 7, 10].enumerated() {
            let i = Double(index)
            grain(v, SoundGrain(at: 0.03 + i * 0.03, semi: 12 + step, vel: 0.5 + i * 0.1, pan: (pan * i) / 3, decay: 0.6))
        }
        let land = SoundGestures.snap(v, flight)
        tone(v, SoundNote(at: land, semi: 12, dur: 0.03, vel: 0.36, pan: pan))
        tone(v, SoundNote(at: land + 0.06, semi: 19, dur: 0.04, vel: 0.3, pan: pan))
        return true
    }
}

// MARK: - Cyber: neon supersaw, resonant filter and pulse-locked glitches

private struct CyberKit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let ratio = glideRatio(n)
        // Held notes become a singing lead: the filter opens and a delayed vibrato arrives.
        let held = n.dur >= 0.45 && !n.muted
        let filter: SoundToneFilter
        if n.muted {
            filter = SoundToneFilter(type: .lowpass, from: 1_300, to: 480, q: 3, time: 0.1)
        } else if held {
            filter = SoundToneFilter(type: .lowpass, from: 1_800, to: 7_800, q: 3.2, time: n.dur * 0.7)
        } else {
            filter = SoundToneFilter(type: .lowpass, from: 6_200 + (n.bright ?? 0) * 2_000, to: 1_700, q: 4.5, time: 0.14)
        }
        let glide: SoundGlide?
        if let ratio {
            glide = SoundGlide(fromRatio: ratio, time: n.glideTime ?? 0.05)
        } else {
            glide = held ? SoundGlide(fromRatio: 0.97, time: 0.06) : nil
        }
        Nu9veSound.tone(
            v, at: n.at, freq: v.hz(n.semi), glide: glide, vel: (held ? 0.2 : 0.17) * n.vel, wave: .sawtooth,
            unison: held ? SoundUnison(count: 5, cents: 18, spread: 0.7) : SoundUnison(count: 3, cents: 14, spread: 0.55),
            attack: held ? 0.012 : 0.003, dur: n.dur * (held ? 0.8 : 0.6), release: 0.1 + n.dur * 0.3,
            filter: filter, vibrato: held ? SoundVibrato(rate: 5.6, cents: 14, delay: 0.2) : nil,
            pan: n.pan, verb: held ? 0.3 : 0.15, echo: held ? 0.34 : 0.22
        )
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        // Long blooms open wide, like a synthwave pad swelling under the lead.
        Nu9veSound.tone(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.12 * n.vel, wave: .sawtooth,
            unison: SoundUnison(count: 5, cents: 20, spread: 0.75), attack: 0.06, dur: n.dur * 0.7, release: n.dur * 0.6,
            filter: SoundToneFilter(type: .lowpass, from: 700, to: n.dur > 1 ? 5_600 : 3_600, q: n.dur > 1 ? 3 : 2.2, time: n.dur * 0.8, slope: 24),
            pan: n.pan, verb: 0.35, echo: 0.2
        )
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: 1_500, glide: SoundGlide(fromRatio: 2.6, time: 0.025), vel: 0.2 * vel, wave: .sawtooth,
            attack: 0.0008, dur: 0.02, release: 0.02, filter: SoundToneFilter(type: .bandpass, from: 3_600, q: 5)
        )
        noise(v, at: at, dur: 0.012, vel: 0.25 * vel, filter: SoundNoiseFilter(type: .highpass, from: 5_500, q: 0.7))
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: dur, vel: 0.16 * vel, shape: .swell, attack: dur * 0.45,
            filter: SoundNoiseFilter(type: .bandpass, from: dir > 0 ? 2_400 : 9_500, to: dir > 0 ? 9_500 : 2_400, q: 2.8), echo: 0.2
        )
        if dur > 0.15 {
            noise(
                v, at: at + dur * 0.55, dur: 0.05, vel: 0.1 * vel, pattern: [0, 0.03], patternLength: 0.012,
                filter: SoundNoiseFilter(type: .bandpass, from: 5_000, q: 3)
            )
        }
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        Nu9veSound.tone(
            v, at: g.at, freq: v.hz(g.semi), vel: 0.07 * g.vel, wave: .square, attack: 0.001, dur: 0.025,
            release: 0.03 * g.decay, filter: SoundToneFilter(type: .bandpass, from: min(9_000, v.hz(g.semi) * 2), q: 3),
            pan: g.pan, verb: 0.2, echo: 0.45
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        thump(v, at: at, from: 150, to: 44, t60: 0.38, vel: 0.5 * vel)
        noise(v, at: at, dur: 0.08, vel: 0.2 * vel, filter: SoundNoiseFilter(type: .highpass, from: 4_000))
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.7),
            vel: 0.22 * vel, wave: .sawtooth, attack: 0.02, dur: dur * 0.6, release: dur * 0.4,
            filter: SoundToneFilter(type: .lowpass, from: 300, to: 1_400, q: 6, time: dur, slope: 24), echo: 0.1
        )
    }

    // A neon shot: the saw zaps up an octave and the bubble lands as a glitch burst.
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        guard action == .send else { return false }
        let flight = SoundGestures.sendFlight(v)
        let pan = v.hint.pan ?? 0.2
        click(v, at: 0, vel: 0.3)
        air(v, at: 0, dur: flight, dir: 1, vel: 0.28)
        tone(v, SoundNote(at: 0.01, semi: 12, dur: flight * 0.5, vel: 0.28, pan: pan * 0.4, glide: -12, glideTime: flight * 0.6, bright: 0.3))
        SoundGestures.sendBurst(v, self, at: flight, pan: pan, vel: 0.46)
        return true
    }
}

// MARK: - Sangre: gothic organ, blade metal and a wobbling sub

private func bladeGlint(_ v: SoundVoice, at: Double, freq: Double, vel: Double, decay: Double = 1, pan: Double = 0) {
    modal(
        v, at: at, freq: freq, vel: vel, ratios: bladeRatios, gains: [1, 0.5, 0.35, 0.2],
        decays: [0.45 * decay, 0.3 * decay, 0.18, 0.1],
        strike: ModalStrike(level: 0.05, type: .highpass, cutoff: 5_000, t60: 0.004), pan: pan, verb: 0.5
    )
}

private struct SangreKit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let ratio = glideRatio(n)
        Nu9veSound.tone(
            v, at: n.at, freq: v.hz(n.semi), glide: ratio.map { SoundGlide(fromRatio: $0, time: n.glideTime ?? 0.06) },
            vel: 0.2 * n.vel, wave: .organ, unison: SoundUnison(count: 2, cents: 6), attack: 0.01,
            dur: n.dur * 0.7, release: 0.15 + n.dur * 0.35,
            filter: SoundToneFilter(type: .lowpass, from: n.muted ? 900 : 2_200 + (n.bright ?? 0) * 1_800, q: 1.1),
            pan: n.pan, verb: 0.28
        )
        if !n.muted {
            bladeGlint(v, at: n.at, freq: v.hz(n.semi) * 4.02, vel: 0.05 * n.vel, decay: 0.8, pan: -(n.pan ?? 0))
        }
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        // Leslie-like pulse on long chords: the distorted organ breathes.
        let filter = n.dur > 1
            ? SoundToneFilter(type: .lowpass, from: 1_600, to: 3_200, time: n.dur, lfo: SoundFilterLFO(rate: 6.8, rateTo: 5.2, depth: 700))
            : SoundToneFilter(type: .lowpass, from: 1_400, to: 2_600, time: n.dur)
        Nu9veSound.tone(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.15 * n.vel, wave: .organ,
            unison: SoundUnison(count: 3, cents: 8, spread: 0.4), attack: 0.05, dur: n.dur * 0.7, release: n.dur * 0.6,
            filter: filter, pan: n.pan, verb: 0.45
        )
        if n.semi <= 0 {
            Nu9veSound.tone(
                v, at: n.at, freq: v.hz(n.semi - 12), vel: 0.05 * n.vel, wave: .sawtooth, attack: 0.04,
                dur: n.dur * 0.6, release: n.dur * 0.4,
                filter: SoundToneFilter(type: .lowpass, from: 260, q: 5, lfo: SoundFilterLFO(rate: 5.5, rateTo: 9, depth: 180))
            )
        }
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        // The cut reads first; the weight is a short low-mid knock rather than sub.
        noise(v, at: at, dur: 0.035, vel: 0.34 * vel, filter: SoundNoiseFilter(type: .highpass, from: 3_200, to: 9_000, q: 0.8))
        modal(v, at: at, freq: 1_150, vel: 0.18 * vel, ratios: [1, 2.76, 5.4], gains: [1, 0.45, 0.2], decays: [0.14, 0.07, 0.035])
        thump(v, at: at, from: 190, to: 95, t60: 0.06, vel: 0.2 * vel)
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: dur, vel: 0.22 * vel, shape: .swell, attack: dur * 0.4,
            filter: SoundNoiseFilter(type: .bandpass, from: dir > 0 ? 520 : 2_800, to: dir > 0 ? 2_800 : 520, q: 2.2), verb: 0.2
        )
        bladeGlint(v, at: at + dur * 0.35, freq: 1_850, vel: 0.03 * vel, decay: 0.7)
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        bladeGlint(v, at: g.at, freq: v.hz(g.semi), vel: 0.07 * g.vel, decay: g.decay, pan: g.pan)
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        thump(v, at: at, from: 88, to: 38, t60: 0.5, vel: 0.36 * vel)
        noise(v, at: at, dur: 0.35, vel: 0.3 * vel, color: .brown, filter: SoundNoiseFilter(type: .lowpass, from: 450))
        noise(v, at: at, dur: 0.06, vel: 0.18 * vel, filter: SoundNoiseFilter(type: .bandpass, from: 2_400, q: 1))
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.8),
            vel: 0.13 * vel, wave: .sawtooth, attack: 0.03, dur: dur * 0.6, release: dur * 0.4,
            filter: SoundToneFilter(type: .lowpass, from: 220, to: 900, q: 6, time: dur, lfo: SoundFilterLFO(rate: 4, rateTo: 13, depth: 260), slope: 24),
            verb: 0.15
        )
    }

    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        switch action {
        // A thrown dagger: the blade cuts the air and sinks into wood with a short knock.
        case .send:
            let flight = SoundGestures.sendFlight(v)
            let pan = v.hint.pan ?? 0.2
            noise(
                v, at: 0, dur: flight, vel: 0.16, shape: .swell, attack: flight * 0.7,
                filter: SoundNoiseFilter(type: .bandpass, from: 600, to: 3_200, q: 2.4)
            )
            tone(v, SoundNote(at: 0.015, semi: 7, dur: flight * 0.5, vel: 0.26, pan: pan * 0.4, glide: -5, glideTime: flight * 0.7))
            thump(v, at: flight, from: 210, to: 110, t60: 0.07, vel: 0.26)
            bladeGlint(v, at: flight, freq: v.hz(24), vel: 0.06, decay: 0.7, pan: pan)
            bladeGlint(v, at: flight + 0.02, freq: v.hz(31), vel: 0.035, decay: 0.5, pan: -pan * 0.5)
            return true
        // A short blade brush: latent threat, never a full hit.
        case .hover:
            noise(
                v, at: 0, dur: 0.1, vel: 0.12, shape: .swell, attack: 0.03,
                filter: SoundNoiseFilter(type: .bandpass, from: 700, to: 2_300, q: 2)
            )
            bladeGlint(v, at: 0.02, freq: v.hz(SoundGestures.scaleNote(v, v.variant % 6)), vel: 0.022, decay: 0.3)
            return true
        // The blade is drawn and the dark centre fixes the target.
        case .focus:
            air(v, at: 0, dur: 0.28, dir: 1, vel: 0.42)
            tone(v, SoundNote(at: 0.03, semi: 0, dur: 0.18, vel: 0.36, glide: -3, glideTime: 0.14))
            bladeGlint(v, at: 0.1, freq: 1_700, vel: 0.05, decay: 0.9, pan: 0.3)
            return true
        default:
            return false
        }
    }
}

// MARK: - Win99: FM piano with tape wow, old speaker, dub echo

private func win99Glitch(_ v: SoundVoice, at: Double, vel: Double) {
    noise(
        v, at: at, dur: 0.12, vel: 0.13 * vel, pattern: [0, 0.028, 0.041, 0.083], patternLength: 0.014,
        filter: SoundNoiseFilter(type: .bandpass, from: 1_500, q: 5.5), echo: 0.2
    )
}

private struct Win99Kit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        fm(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.2 * n.vel, ratio: 1, index: n.muted ? 0.6 : 1.6,
            t60: 0.28 + n.dur * 1.8, indexT60: 0.3,
            glide: SoundGlide(fromRatio: glideRatio(n) ?? 0.985, time: n.glideTime ?? 0.05), wow: true,
            pan: n.pan, verb: 0.15, echo: 0.28
        )
        if !n.muted {
            fm(v, at: n.at, freq: v.hz(n.semi), vel: 0.025 * n.vel, ratio: 14, index: 0.5, t60: 0.07, wow: true)
        }
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        Nu9veSound.tone(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.1 * n.vel, wave: .sawtooth,
            unison: SoundUnison(count: 2, cents: 10, spread: 0.5), attack: 0.16, dur: n.dur * 0.6, release: n.dur * 0.9,
            filter: SoundToneFilter(type: .lowpass, from: 800, to: 1_700, q: 1), wow: true, pan: n.pan, verb: 0.4, echo: 0.25
        )
        fm(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.07 * n.vel, ratio: 1, index: 0.8, t60: n.dur * 1.4,
            wow: true, pan: -(n.pan ?? 0), echo: 0.2
        )
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: 540, glide: SoundGlide(fromRatio: 1.35, time: 0.014), vel: 0.24 * vel, wave: .square,
            attack: 0.001, dur: 0.016, release: 0.02, filter: SoundToneFilter(type: .lowpass, from: 1_900, q: 1.2)
        )
        noise(v, at: at, dur: 0.014, vel: 0.14 * vel, color: .pink, filter: SoundNoiseFilter(type: .bandpass, from: 1_500, q: 1.8))
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: dur * 1.2, vel: 0.2 * vel, color: .pink, shape: .swell, attack: dur * 0.6,
            filter: SoundNoiseFilter(type: .lowpass, from: dir > 0 ? 420 : 2_400, to: dir > 0 ? 2_400 : 420, q: 1.6), echo: 0.2
        )
        Nu9veSound.tone(
            v, at: at, freq: v.hz(-12), glide: SoundGlide(fromRatio: dir > 0 ? 0.84 : 1.12, time: dur), vel: 0.05 * vel,
            wave: .triangle, attack: dur * 0.4, dur: dur * 0.3, release: dur * 0.5, wow: true
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        fm(
            v, at: g.at, freq: v.hz(g.semi), vel: 0.06 * g.vel, ratio: 3.5, index: 1.1, t60: 0.8 * g.decay,
            indexT60: 0.12, wow: true, pan: g.pan, verb: 0.3, echo: 0.45
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        thump(v, at: at, from: 110, to: 52, t60: 0.45, vel: 0.36 * vel)
        noise(v, at: at, dur: 0.3, vel: 0.1 * vel, color: .pink, filter: SoundNoiseFilter(type: .lowpass, from: 700))
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.8),
            vel: 0.18 * vel, wave: .triangle, attack: dur * 0.3, dur: dur * 0.4, release: dur * 0.5,
            filter: SoundToneFilter(type: .lowpass, from: 500), wow: true
        )
    }

    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        switch action {
        // Late wake-up: a short, slightly blurred low sweep before the grain.
        case .hover:
            Nu9veSound.tone(
                v, at: 0, freq: v.hz(0), glide: SoundGlide(fromRatio: 0.82, time: 0.07), vel: 0.08, wave: .triangle,
                attack: 0.02, dur: 0.04, release: 0.07, filter: SoundToneFilter(type: .lowpass, from: 1_300), wow: true
            )
            grain(v, SoundGrain(at: 0.03, semi: 12, vel: 0.2, pan: 0, decay: 0.3))
            return true
        // A frozen system: chromatic fall plus a data stutter.
        case .error:
            SoundGestures.standard(.error, v, self)
            win99Glitch(v, at: 0.22, vel: 1)
            return true
        case .discovery:
            SoundGestures.standard(.discovery, v, self)
            win99Glitch(v, at: 0.1, vel: 0.8)
            return true
        case .portal:
            SoundGestures.standard(.portal, v, self)
            win99Glitch(v, at: 0.3, vel: 0.9)
            win99Glitch(v, at: 0.62, vel: 0.7)
            return true
        default:
            return false
        }
    }
}

// MARK: - Pixel: pulse channels, 4-bit triangle and LFSR noise

private struct PixelKit: ThemeKit {
    private func scaled(_ pan: Double?) -> Double? {
        guard let pan, pan != 0 else { return nil }
        return pan * 0.4
    }

    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let ratio = glideRatio(n)
        Nu9veSound.tone(
            v, at: SoundGestures.snap(v, n.at), freq: v.hz(n.semi), glide: ratio.map { SoundGlide(fromRatio: $0, time: n.glideTime ?? 0.03) },
            vel: 0.15 * n.vel, wave: n.muted ? .square : .pulse25, attack: 0.001, dur: max(0.03, n.dur * 0.8),
            release: 0.02, gated: true, pan: scaled(n.pan), echo: 0.12
        )
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        Nu9veSound.tone(
            v, at: SoundGestures.snap(v, n.at), freq: v.hz(n.semi), vel: 0.1 * n.vel, wave: .square, attack: 0.001,
            dur: n.dur * 0.8, release: 0.05, gated: true, pan: scaled(n.pan), echo: 0.2
        )
        if n.semi == 0 {
            Nu9veSound.tone(
                v, at: SoundGestures.snap(v, n.at), freq: v.hz(-12), vel: 0.14 * n.vel, wave: .nesTriangle, attack: 0.001,
                dur: n.dur * 0.8, release: 0.04, gated: true
            )
        }
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: SoundDSP.noteHz("E6"), vel: 0.15 * vel, wave: .square, attack: 0.0008, dur: 0.028,
            release: 0.006, gated: true, steps: [(at: 0.009, ratio: 1.335)]
        )
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: min(dur, 0.06), vel: 0.1 * vel, color: .lfsr, rate: dir > 0 ? 1.6 : 0.9,
            filter: SoundNoiseFilter(type: .highpass, from: 3_000)
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        Nu9veSound.tone(
            v, at: SoundGestures.snap(v, g.at), freq: v.hz(g.semi), vel: 0.07 * g.vel, wave: .pulse12, attack: 0.001,
            dur: 0.03, release: 0.01, gated: true, pan: g.pan * 0.5, echo: 0.3
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(-24), glide: SoundGlide(fromRatio: 2, time: 0.06), vel: 0.35 * vel, wave: .nesTriangle,
            attack: 0.001, dur: 0.12, release: 0.04, gated: true
        )
        noise(v, at: at, dur: 0.08, vel: 0.12 * vel, color: .lfsr, rate: 0.4)
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.4),
            vel: 0.28 * vel, wave: .nesTriangle, attack: 0.002, dur: dur * 0.8, release: 0.05, gated: true
        )
    }

    // Jump and collect: the sprite leaps, holds its note while it floats, lands on its
    // slot and scores a two-note coin.
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        guard action == .send else { return false }
        let flight = SoundGestures.sendFlight(v)
        let land = SoundGestures.snap(v, flight)
        Nu9veSound.tone(
            v, at: 0, freq: v.hz(0), glide: SoundGlide(fromRatio: 0.5, time: 0.09), vel: 0.07, wave: .pulse25,
            attack: 0.004, dur: land - 0.01, release: 0.01, gated: true, vibrato: SoundVibrato(rate: 9, cents: 18, delay: 0.1)
        )
        tone(v, SoundNote(at: land, semi: 19, dur: 0.06, vel: 0.4))
        tone(v, SoundNote(at: SoundGestures.snap(v, land + 0.07), semi: 24, dur: 0.16, vel: 0.44))
        return true
    }
}

// MARK: - Bitcoin: minted gold, coin bars, FM bell and a mechanical press

private struct BitcoinKit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let ring = ringFor(n) * (n.muted ? 0.4 : 1)
        modal(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.24 * n.vel, ratios: coinRatios,
            gains: [1, n.muted ? 0.15 : 0.48, n.muted ? 0.05 : 0.24, 0.1],
            decays: [0.8 * ring, 0.42 * ring, 0.2 * ring, 0.1], beat: 1.4, bend: glideRatio(n), bendTime: n.glideTime,
            strike: ModalStrike(level: 0.09, type: .bandpass, cutoff: 5_200, q: 1.2, t60: 0.005), pan: n.pan, verb: 0.25
        )
        fm(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.07 * n.vel, ratio: 1.4, index: n.muted ? 0.8 : 2.2,
            t60: 0.5 * ring, indexT60: 0.1, pan: opposite(n.pan), verb: 0.2
        )
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        fm(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.12 * n.vel, ratio: 3.5, index: 1.2, attack: 0.004,
            t60: n.dur * 1.6, indexT60: 0.6, pan: n.pan, verb: 0.45
        )
        modal(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.06 * n.vel, ratios: [0.5, 1], gains: [0.6, 1],
            decays: [n.dur * 1.8, n.dur * 1.2], beat: 0.9, pan: opposite(n.pan), verb: 0.4
        )
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        modal(
            v, at: at, freq: 2_640, vel: 0.2 * vel, ratios: [1, 1.47, 2.76, 4.1], gains: [1, 0.6, 0.35, 0.15],
            decays: [0.07, 0.05, 0.03, 0.02], strike: ModalStrike(level: 0.14, type: .bandpass, cutoff: 6_000, t60: 0.003)
        )
        thump(v, at: at, from: 180, to: 120, t60: 0.04, vel: 0.2 * vel)
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        let from: Double = dir > 0 ? 1_600 : 6_200
        let to: Double = dir > 0 ? 6_200 : 1_600
        noise(
            v, at: at, dur: dur, vel: 0.12 * vel, shape: .swell, attack: dur * 0.5,
            filter: SoundNoiseFilter(type: .bandpass, from: from, to: to, q: 9), verb: 0.3
        )
        noise(
            v, at: at, dur: dur, vel: 0.07 * vel, shape: .swell, attack: dur * 0.5,
            filter: SoundNoiseFilter(type: .bandpass, from: from * 1.38, to: to * 1.38, q: 12), verb: 0.3
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        modal(
            v, at: g.at, freq: v.hz(g.semi), vel: 0.075 * g.vel, ratios: coinRatios, gains: [1, 0.5, 0.25, 0.1],
            decays: [0.55 * g.decay, 0.3 * g.decay, 0.14, 0.07],
            strike: ModalStrike(level: 0.06, type: .highpass, cutoff: 6_000, t60: 0.003), pan: g.pan, verb: 0.4
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        thump(v, at: at, from: 150, to: 72, t60: 0.25, vel: 0.4 * vel)
        modal(
            v, at: at, freq: v.hz(-12), vel: 0.18 * vel, ratios: coinRatios, gains: [1, 0.45, 0.2, 0.08],
            decays: [1.4, 0.8, 0.4, 0.2], strike: ModalStrike(level: 0.1, type: .lowpass, cutoff: 2_500, t60: 0.01), verb: 0.35
        )
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.7),
            vel: 0.2 * vel, wave: .triangle, attack: dur * 0.2, dur: dur * 0.5, release: dur * 0.5,
            filter: SoundToneFilter(type: .lowpass, from: 600)
        )
    }

    // A flicked coin: it spins up, lands on the ledger and bounces twice before it rests.
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        guard action == .send else { return false }
        let flight = SoundGestures.sendFlight(v)
        let pan = v.hint.pan ?? 0.2
        let scale = v.id.sparkleScale
        click(v, at: 0, vel: 0.3)
        air(v, at: 0, dur: flight, dir: 1, vel: 0.2)
        for index in 0..<3 {
            let i = Double(index)
            grain(v, SoundGrain(at: 0.03 + i * 0.06, semi: scale[(v.variant + index) % scale.count], vel: 0.3 + i * 0.06, pan: (pan * i) / 2, decay: 0.4))
        }
        tone(v, SoundNote(at: flight, semi: 12, dur: 0.1, vel: 0.34, pan: pan))
        thump(v, at: flight, from: 180, to: 110, t60: 0.04, vel: 0.14)
        grain(v, SoundGrain(at: flight + 0.07, semi: 24, vel: 0.28, pan: pan, decay: 0.5))
        grain(v, SoundGrain(at: flight + 0.11, semi: 24, vel: 0.16, pan: pan, decay: 0.35))
        return true
    }
}

// MARK: - Y2K: liquid chrome, chorused FM tine, bubbles and reversed swells

private struct Y2KKit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        let ring = ringFor(n) * (n.muted ? 0.5 : 1)
        for side in [-1.0, 1] {
            fm(
                v, at: n.at, freq: v.hz(n.semi), detune: side * 6, vel: 0.1 * n.vel, ratio: 1, index: n.muted ? 0.3 : 0.9,
                t60: (0.35 + n.dur) * ring, indexT60: 0.25 * ring,
                glide: SoundGlide(fromRatio: glideRatio(n) ?? 0.93, time: n.glideTime ?? 0.04),
                pan: side * 0.45 + (n.pan ?? 0) * 0.5, verb: 0.35, echo: 0.22
            )
        }
        if !n.muted {
            fm(v, at: n.at, freq: v.hz(n.semi), vel: 0.03 * n.vel, ratio: 7, index: 0.6, t60: 0.07, verb: 0.3)
        }
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        Nu9veSound.tone(
            v, at: n.at, freq: v.hz(n.semi), vel: 0.1 * n.vel, wave: .sine,
            unison: SoundUnison(count: 3, cents: 11, spread: 0.7), attack: 0.12, dur: n.dur * 0.6, release: n.dur * 0.9,
            pan: n.pan, verb: 0.5, echo: 0.2
        )
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: 1_500, glide: SoundGlide(fromRatio: 0.45, time: 0.02), vel: 0.2 * vel, wave: .sine,
            attack: 0.001, dur: 0.012, release: 0.03
        )
        noise(v, at: at, dur: 0.006, vel: 0.05 * vel, filter: SoundNoiseFilter(type: .highpass, from: 8_000))
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        noise(
            v, at: at, dur: dur, vel: 0.15 * vel, color: .pink, shape: dir > 0 ? .reverse : .swell, attack: dur * 0.2,
            filter: SoundNoiseFilter(type: .bandpass, from: dir > 0 ? 700 : 7_600, to: dir > 0 ? 7_600 : 700, q: 0.9), verb: 0.4
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        Nu9veSound.tone(
            v, at: g.at, freq: v.hz(g.semi), glide: SoundGlide(fromRatio: 0.72, time: 0.025), vel: 0.08 * g.vel, wave: .sine,
            attack: 0.002, dur: 0.03, release: 0.16 * g.decay, pan: g.pan, verb: 0.4, echo: 0.35
        )
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        Nu9veSound.tone(v, at: at, freq: 55, vel: 0.3 * vel, wave: .sine, attack: 0.03, dur: 0.2, release: 0.6)
        noise(v, at: at, dur: 0.25, vel: 0.08 * vel, shape: .reverse, filter: SoundNoiseFilter(type: .highpass, from: 5_000))
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.8),
            vel: 0.2 * vel, wave: .sine, attack: dur * 0.3, dur: dur * 0.4, release: dur * 0.6, verb: 0.2
        )
    }

    // A literal chrome bubble: a sine bloop floats up while the reversed swell builds
    // into it, then it pops and sprays droplets.
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        guard action == .send else { return false }
        let flight = SoundGestures.sendFlight(v)
        let pan = v.hint.pan ?? 0.2
        Nu9veSound.tone(
            v, at: 0, freq: v.hz(7), glide: SoundGlide(fromRatio: 0.55, time: flight * 0.8), vel: 0.22, wave: .sine,
            attack: 0.02, dur: flight * 0.8, release: flight * 0.4, pan: pan * 0.4, verb: 0.3, echo: 0.2
        )
        air(v, at: 0, dur: flight, dir: 1, vel: 0.26)
        Nu9veSound.tone(
            v, at: flight, freq: v.hz(24), glide: SoundGlide(fromRatio: 1.6, time: 0.02), vel: 0.05, wave: .sine,
            attack: 0.003, dur: 0.012, release: 0.08, pan: pan, verb: 0.3
        )
        noise(v, at: flight, dur: 0.008, vel: 0.025, filter: SoundNoiseFilter(type: .highpass, from: 7_000))
        SoundGestures.sendBurst(v, self, at: flight + 0.015, pan: pan, vel: 0.3)
        return true
    }
}

// MARK: - Nora94: wind, dust, a recorder voice and distant chimes

private func noraDischarge(_ v: SoundVoice, at: Double, freq: Double, vel: Double, dur: Double) {
    noise(v, at: at, dur: 0.07, vel: 0.25 * vel, color: .brown, filter: SoundNoiseFilter(type: .bandpass, from: freq * 2, q: 2.5))
    Nu9veSound.tone(
        v, at: at, freq: freq, glide: SoundGlide(fromRatio: 1.06, time: 0.05), vel: 0.1 * vel, wave: .sawtooth,
        attack: 0.004, dur: dur * 0.6, release: 0.08, filter: SoundToneFilter(type: .bandpass, from: freq * 2.2, q: 3)
    )
}

private struct Nora94Kit: ThemeKit {
    func tone(_ v: SoundVoice, _ n: SoundNote) {
        if n.muted {
            noraDischarge(v, at: n.at, freq: v.hz(n.semi), vel: n.vel, dur: n.dur)
            return
        }
        var scoop = 22.0
        if let glide = n.glide, glide != 0 { scoop = abs(glide) * 100 }
        flute(
            v, at: n.at, freq: v.hz(n.semi), dur: n.dur, vel: 0.22 * n.vel, vibrato: 11, breath: 0.45,
            chiff: 0.35 + (n.bright ?? 0) * 0.3, scoop: scoop, scoopTime: n.glideTime,
            pan: n.pan, verb: 0.32, echo: 0.14
        )
    }

    func pad(_ v: SoundVoice, _ n: SoundNote) {
        flute(
            v, at: n.at, freq: v.hz(n.semi), dur: n.dur * 0.8, vel: 0.12 * n.vel, vibrato: 9, breath: 0.55, chiff: 0.15,
            pan: n.pan, verb: 0.5, echo: 0.2
        )
        if n.semi == 0 {
            Nu9veSound.tone(
                v, at: n.at, freq: v.hz(-12), vel: 0.05 * n.vel, wave: .triangle, attack: 0.3, dur: n.dur * 0.6,
                release: n.dur * 0.6, filter: SoundToneFilter(type: .lowpass, from: 500), verb: 0.3
            )
        }
    }

    func click(_ v: SoundVoice, at: Double, vel: Double) {
        noise(v, at: at, dur: 0.012, vel: 0.4 * vel, color: .brown, filter: SoundNoiseFilter(type: .bandpass, from: 1_700, q: 1))
        noise(v, at: at + 0.003, dur: 0.005, vel: 0.2 * vel, filter: SoundNoiseFilter(type: .highpass, from: 3_200))
        modal(
            v, at: at, freq: 1_180, vel: 0.08 * vel, ratios: [1, 2.9, 5.7], gains: [1, 0.4, 0.15],
            decays: [0.06, 0.035, 0.02], out: .clean
        )
    }

    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double) {
        wind(
            v, at: at, dur: max(dur, 0.09), vel: 0.34 * vel, center: dir > 0 ? 700 : 1_300, sweep: dir > 0 ? 1.7 : 0.6,
            q: 1.3, gust: 0.4, whistle: dur > 0.3 ? 0.02 * vel : 0, verb: 0.25
        )
    }

    func grain(_ v: SoundVoice, _ g: SoundGrain) {
        chime(v, at: g.at, freq: v.hz(g.semi), vel: 0.06 * g.vel, pan: g.pan, decay: 2.2 * g.decay, verb: 0.7)
    }

    func impact(_ v: SoundVoice, at: Double, vel: Double) {
        noise(
            v, at: at, dur: 0.9, vel: 0.35 * vel, color: .brown, shape: .swell, attack: 0.18,
            filter: SoundNoiseFilter(type: .lowpass, from: 190, q: 0.7), verb: 0.3
        )
        thump(v, at: at, from: 80, to: 42, t60: 0.6, vel: 0.22 * vel)
    }

    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double) {
        Nu9veSound.tone(
            v, at: at, freq: v.hz(to), glide: SoundGlide(fromRatio: pow(2, (from - to) / 12), time: dur * 0.8),
            vel: 0.14 * vel, wave: .triangle, attack: dur * 0.35, dur: dur * 0.4, release: dur * 0.6,
            filter: SoundToneFilter(type: .lowpass, from: 480), verb: 0.2
        )
    }

    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool {
        switch action {
        // A short gust lifts sand; a low flute harmonic peeks through.
        case .hover:
            wind(v, at: 0, dur: 0.11, vel: 0.26, center: 1_100, sweep: 1.4, q: 1.1, gust: 0.3)
            flute(v, at: 0.015, freq: v.hz(-5), dur: 0.03, vel: 0.05, breath: 0.8, chiff: 0.1, pan: -0.2)
            return true
        // A storm on the horizon and a long flute call root–second–root.
        case .portal:
            impact(v, at: 0, vel: 0.5)
            bass(v, at: 0, dur: 1.2, from: -24, to: -12, vel: 0.5)
            wind(v, at: 0.02, dur: 1.15, vel: 0.46, center: 520, sweep: 1.8, q: 1.2, gust: 0.5, whistle: 0.028, verb: 0.3)
            for (index, semi) in [0.0, 2, 0].enumerated() {
                let i = Double(index)
                tone(v, SoundNote(at: 0.18 + i * 0.28, semi: semi - 5, dur: 0.24 + i * 0.06, vel: 0.6))
            }
            SoundGestures.sparkle(v, self, at: 0.55, dur: 0.5, count: 2, shape: .fall, vel: 0.32)
            return true
        default:
            return false
        }
    }
}
