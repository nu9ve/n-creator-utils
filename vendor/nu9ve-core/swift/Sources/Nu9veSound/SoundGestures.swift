import Foundation

// Port of `gestures.ts`. The action is the verb, the kit is the material: a theme only
// overrides an action when its identity needs a different gesture.

struct SoundNote {
    var at: Double
    var semi: Double
    var dur: Double
    var vel: Double
    var pan: Double? = nil
    /// Start this many semitones away and settle on the note.
    var glide: Double? = nil
    var glideTime: Double? = nil
    var bright: Double? = nil
    var muted = false
}

struct SoundGrain {
    var at: Double
    var semi: Double
    var vel: Double
    var pan: Double
    /// Multiplier for the natural ring of the grain.
    var decay: Double
}

protocol ThemeKit: Sendable {
    /// Main melodic voice.
    func tone(_ v: SoundVoice, _ n: SoundNote)
    /// Sustained harmonic voice for blooms and portals.
    func pad(_ v: SoundVoice, _ n: SoundNote)
    /// Tactile transient of Select.
    func click(_ v: SoundVoice, at: Double, vel: Double)
    /// Breath, wind, scan or blade. `dir` 1 rises, -1 falls.
    func air(_ v: SoundVoice, at: Double, dur: Double, dir: Double, vel: Double)
    /// One crystal-family sparkle: glass ping, coin, chime, bubble, data bit…
    func grain(_ v: SoundVoice, _ g: SoundGrain)
    /// Physical weight: bloom, thump, press or thunder.
    func impact(_ v: SoundVoice, at: Double, vel: Double)
    /// Low body that travels between two semitones.
    func bass(_ v: SoundVoice, at: Double, dur: Double, from: Double, to: Double, vel: Double)
    /// A theme's rewrite of a whole action. Returns false to use the default grammar.
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool
}

extension ThemeKit {
    func override(_ action: SoundGesture, _ v: SoundVoice) -> Bool { false }
}

enum SparkleShape {
    case rise, fall, arc
}

enum SoundGestures {
    /// The source's signature: root → fifth → fourth → octave. It avoids the third, so it fits
    /// every theme's mode.
    static let motif: [Double] = [0, 7, 5, 12]

    static func degree(_ v: SoundVoice, _ step: Int) -> Double {
        let scale = [0, 2, v.id.third, 5, 7, v.id.sixth, v.id.seventh]
        let octave = Int((Double(step) / Double(scale.count)).rounded(.down))
        return scale[((step % scale.count) + scale.count) % scale.count] + Double(octave * 12)
    }

    static func clampSeconds(_ ms: Double?, _ fallback: Double, _ low: Double, _ high: Double) -> Double {
        min(high, max(low, (ms ?? fallback * 1_000) / 1_000))
    }

    static func snap(_ v: SoundVoice, _ at: Double) -> Double {
        guard let grid = v.id.grid else { return at }
        return SoundDSP.round(at / grid) * grid
    }

    static func scaleNote(_ v: SoundVoice, _ index: Int, fallback: Double = 24) -> Double {
        let scale = v.id.sparkleScale
        return index < scale.count ? scale[index] : fallback
    }

    /// A cloud of crystal grains, seeded per variant.
    static func sparkle(_ v: SoundVoice, _ kit: any ThemeKit, at: Double, dur: Double, count: Int, shape: SparkleShape, vel: Double) {
        let scale = v.id.sparkleScale
        let rotation = v.variant % scale.count
        for index in 0..<count {
            let progress = count == 1 ? 0 : Double(index) / Double(count - 1)
            let jitter = (v.rng() - 0.5) * (0.6 / Double(count))
            let timing: Double
            let step: Int
            let dynamics: Double
            switch shape {
            case .fall:
                timing = pow(progress, 1.5)
                step = count - 1 - index
                dynamics = 1 - progress * 0.55
            case .rise:
                timing = pow(progress, 0.75)
                step = index
                dynamics = 0.55 + progress * 0.45
            case .arc:
                timing = progress
                step = Double(index) <= Double(count) / 2 ? index * 2 : (count - index) * 2 - 1
                dynamics = 1 - abs(progress - 0.5)
            }
            let grainVel = vel * dynamics * (0.7 + v.rng() * 0.3)
            let grainPan = (v.rng() * 2 - 1) * 0.7
            kit.grain(v, SoundGrain(
                at: snap(v, at + max(0, timing + jitter) * dur),
                semi: scale[(step + rotation) % scale.count],
                vel: grainVel,
                pan: grainPan,
                decay: 1
            ))
        }
    }

    /// Seconds the sent bubble travels before it settles: follows the layout animation.
    static func sendFlight(_ v: SoundVoice) -> Double {
        clampSeconds(v.hint.durationMs, 0.28, 0.16, 0.5)
    }

    /// The settle of Send: a tight cluster of grains that bursts where the bubble stops.
    static func sendBurst(_ v: SoundVoice, _ kit: any ThemeKit, at: Double, pan: Double, vel: Double = 0.4) {
        let scale = v.id.sparkleScale
        for (index, offset) in [0, 2, 4].enumerated() {
            kit.grain(v, SoundGrain(
                at: snap(v, at + Double(index) * 0.022),
                semi: scale[(v.variant + offset) % scale.count],
                vel: vel * (1 - Double(index) * 0.28),
                pan: pan + (Double(index) - 1) * 0.3,
                decay: 0.45 - Double(index) * 0.08
            ))
        }
    }

    static func perform(_ action: SoundGesture, _ v: SoundVoice, _ kit: any ThemeKit) {
        if kit.override(action, v) { return }
        standard(action, v, kit)
    }

    static func standard(_ action: SoundGesture, _ v: SoundVoice, _ kit: any ThemeKit) {
        switch action {
        case .hover:
            kit.air(v, at: 0, dur: 0.085, dir: 1, vel: 0.5)
            let semi = scaleNote(v, v.variant % v.id.sparkleScale.count)
            kit.grain(v, SoundGrain(at: 0.004, semi: semi, vel: 0.22, pan: (v.rng() - 0.5) * 0.4, decay: 0.28))

        // The note settles upward while a quiet unison twin converges on it: the beating
        // slows down and the signal "locks".
        case .focus:
            kit.air(v, at: 0, dur: 0.2, dir: 1, vel: 0.36)
            kit.tone(v, SoundNote(at: 0.02, semi: 0, dur: 0.2, vel: 0.44, glide: -2, glideTime: 0.12))
            kit.tone(v, SoundNote(at: 0.03, semi: 0, dur: 0.16, vel: 0.16, pan: 0.3, glide: 0.45, glideTime: 0.16))

        case .select:
            kit.click(v, at: 0, vel: 1)

        case .open:
            kit.air(v, at: 0, dur: 0.26, dir: 1, vel: 0.46)
            for (index, semi) in [0.0, 7, 12].enumerated() {
                let i = Double(index)
                kit.tone(v, SoundNote(
                    at: snap(v, 0.02 + i * 0.055),
                    semi: semi,
                    dur: 0.1 + i * 0.06,
                    vel: 0.42 + i * 0.12,
                    pan: (i - 1) * 0.25,
                    bright: i / 2
                ))
            }

        // Mirror of Open that lands on the root: it resolves instead of failing.
        case .close:
            kit.air(v, at: 0, dur: 0.2, dir: -1, vel: 0.4)
            for (index, semi) in [12.0, 7, 0].enumerated() {
                let i = Double(index)
                kit.tone(v, SoundNote(
                    at: snap(v, 0.012 + i * 0.05),
                    semi: semi,
                    dur: 0.08 + i * 0.05,
                    vel: 0.54 - i * 0.07,
                    pan: (1 - i) * 0.25,
                    bright: 1 - i / 2
                ))
            }

        // The tail of the motif: fourth → octave, coloured by the theme's third.
        case .success:
            kit.tone(v, SoundNote(at: 0, semi: 5, dur: 0.07, vel: 0.52))
            kit.tone(v, SoundNote(at: snap(v, 0.09), semi: 12, dur: 0.32, vel: 0.8, bright: 0.6))
            kit.tone(v, SoundNote(at: snap(v, 0.1), semi: 12 + v.id.third, dur: 0.26, vel: 0.26, pan: 0.3))
            sparkle(v, kit, at: 0.12, dur: 0.28, count: 3, shape: .fall, vel: 0.42)

        case .error:
            let register = v.id.errorRegister ?? -5
            let steps = v.id.errorSteps
            for (index, semi) in steps.enumerated() {
                kit.tone(v, SoundNote(
                    at: snap(v, Double(index) * 0.1),
                    semi: semi + register,
                    dur: index == steps.count - 1 ? 0.12 : 0.055,
                    vel: 0.62 - Double(index) * 0.05,
                    muted: true
                ))
            }

        // The head of the motif opens on a suspended ninth; the found thing answers back
        // an octave up in crystal.
        case .discovery:
            kit.air(v, at: 0, dur: 0.2, dir: 1, vel: 0.34)
            kit.tone(v, SoundNote(at: snap(v, 0.14), semi: 0, dur: 0.08, vel: 0.46))
            kit.tone(v, SoundNote(at: snap(v, 0.24), semi: 7, dur: 0.1, vel: 0.56))
            kit.tone(v, SoundNote(at: snap(v, 0.35), semi: 14, dur: 0.46, vel: 0.72, bright: 0.7))
            sparkle(v, kit, at: 0.33, dur: 0.5, count: 5, shape: .arc, vel: 0.5)
            for (index, semi) in [19.0, 26].enumerated() {
                kit.grain(v, SoundGrain(
                    at: snap(v, 0.78 + Double(index) * 0.075),
                    semi: semi,
                    vel: 0.5 - Double(index) * 0.08,
                    pan: index == 0 ? -0.45 : 0.45,
                    decay: 1.3
                ))
            }

        // Long portal: a change of space or world.
        case .portal:
            kit.impact(v, at: 0, vel: 0.45)
            kit.bass(v, at: 0, dur: 1.1, from: -24, to: -12, vel: 0.45)
            kit.air(v, at: 0.02, dur: 0.95, dir: 1, vel: 0.56)
            for (index, semi) in [0.0, 5, 7, 12].enumerated() {
                let i = Double(index)
                kit.pad(v, SoundNote(at: 0.1 + i * 0.09, semi: semi, dur: 0.78 - i * 0.08, vel: 0.44, pan: (i - 1.5) * 0.3))
            }
            sparkle(v, kit, at: 0.5, dur: 0.4, count: 2, shape: .fall, vel: 0.34)
            kit.tone(v, SoundNote(at: snap(v, 0.86), semi: 12, dur: 0.5, vel: 0.34))

        // Medium portal: another dashboard space.
        case .shift:
            kit.impact(v, at: 0, vel: 0.28)
            kit.bass(v, at: 0, dur: 0.7, from: -19, to: -12, vel: 0.36)
            kit.air(v, at: 0.01, dur: 0.55, dir: 1, vel: 0.48)
            for (index, semi) in [0.0, 7, 12].enumerated() {
                let i = Double(index)
                kit.pad(v, SoundNote(at: 0.07 + i * 0.07, semi: semi, dur: 0.5 - i * 0.06, vel: 0.36, pan: (i - 1) * 0.3))
            }
            kit.tone(v, SoundNote(at: snap(v, 0.5), semi: 12, dur: 0.3, vel: 0.36, bright: 0.3))
            kit.grain(v, SoundGrain(at: snap(v, 0.56), semi: scaleNote(v, v.variant % v.id.sparkleScale.count), vel: 0.3, pan: 0.25, decay: 1))

        // Short portal: entering a detail from a card or a map preview.
        case .enter:
            kit.bass(v, at: 0, dur: 0.5, from: -12, to: -7, vel: 0.32)
            kit.air(v, at: 0, dur: 0.34, dir: 1, vel: 0.42)
            kit.pad(v, SoundNote(at: 0.05, semi: 0, dur: 0.32, vel: 0.3, pan: -0.2))
            kit.pad(v, SoundNote(at: 0.11, semi: 7, dur: 0.28, vel: 0.26, pan: 0.2))
            kit.tone(v, SoundNote(at: snap(v, 0.27), semi: 12, dur: 0.22, vel: 0.4, bright: 0.4))

        // Return portal: the mirror of Enter.
        case .back:
            kit.bass(v, at: 0, dur: 0.42, from: -7, to: -12, vel: 0.26)
            kit.air(v, at: 0, dur: 0.3, dir: -1, vel: 0.38)
            kit.pad(v, SoundNote(at: 0.03, semi: 7, dur: 0.24, vel: 0.22, pan: 0.2))
            kit.tone(v, SoundNote(at: snap(v, 0.04), semi: 7, dur: 0.07, vel: 0.28))
            kit.tone(v, SoundNote(at: snap(v, 0.15), semi: 0, dur: 0.2, vel: 0.34, bright: 0.1))

        // Lateral step: the destination tab sits to the right (rises and pans right) or
        // to the left (falls and pans left).
        case .tab:
            let direction = v.hint.direction
            kit.click(v, at: 0, vel: 0.5)
            kit.tone(v, SoundNote(
                at: 0.008,
                semi: degree(v, 4 + direction),
                dur: 0.05,
                vel: 0.3,
                pan: Double(direction) * 0.25,
                glide: direction == 0 ? nil : -Double(direction) * 1.5,
                glideTime: 0.035,
                bright: 0.25
            ))

        // The most frequent gesture of the app: a soft tick with a dark body and no tail.
        case .nav:
            kit.click(v, at: 0, vel: 0.42)
            kit.tone(v, SoundNote(at: 0.006, semi: 0, dur: 0.04, vel: 0.16, bright: 0))

        // The direction of the change is audible: on rises, off falls and darkens.
        case .toggleOn:
            kit.click(v, at: 0, vel: 0.45)
            kit.tone(v, SoundNote(at: 0.004, semi: 0, dur: 0.035, vel: 0.24))
            kit.tone(v, SoundNote(at: snap(v, 0.05), semi: 7, dur: 0.06, vel: 0.34, bright: 0.5))
        case .toggleOff:
            kit.click(v, at: 0, vel: 0.4)
            kit.tone(v, SoundNote(at: 0.004, semi: 7, dur: 0.035, vel: 0.22, bright: 0))
            kit.tone(v, SoundNote(at: snap(v, 0.045), semi: 0, dur: 0.05, vel: 0.26, bright: 0))

        // A panel unfolds: the air follows the animation upward and a two-note glow bends
        // up. Collapse is the mirror, quieter and a little shorter.
        case .expand:
            let seconds = clampSeconds(v.hint.durationMs, 0.22, 0.12, 0.4)
            let pan = v.hint.pan ?? 0
            kit.air(v, at: 0, dur: seconds, dir: 1, vel: 0.4)
            kit.tone(v, SoundNote(at: 0.01, semi: 0, dur: seconds * 0.45, vel: 0.22, pan: pan, glide: -1, glideTime: seconds * 0.6))
            kit.tone(v, SoundNote(at: 0.03, semi: 7, dur: seconds * 0.55, vel: 0.2, pan: pan * 0.6, glide: -1, glideTime: seconds * 0.6, bright: 0.3))
        case .collapse:
            let seconds = clampSeconds(v.hint.durationMs, 0.2, 0.1, 0.35) * 0.85
            let pan = v.hint.pan ?? 0
            kit.air(v, at: 0, dur: seconds, dir: -1, vel: 0.34)
            kit.tone(v, SoundNote(at: 0.008, semi: 7, dur: seconds * 0.4, vel: 0.2, pan: pan, glide: 1, glideTime: seconds * 0.6, bright: 0))
            kit.tone(v, SoundNote(at: 0.03, semi: 0, dur: seconds * 0.5, vel: 0.18, pan: pan * 0.6, glide: 1, glideTime: seconds * 0.6, bright: 0))

        // Menus, popovers and map previews: shorter than a modal and without a tail.
        case .popupOpen:
            kit.air(v, at: 0, dur: 0.09, dir: 1, vel: 0.28)
            kit.grain(v, SoundGrain(at: 0.006, semi: scaleNote(v, v.variant % v.id.sparkleScale.count), vel: 0.36, pan: v.hint.pan ?? 0, decay: 0.4))
        case .popupClose:
            kit.air(v, at: 0, dur: 0.07, dir: -1, vel: 0.2)
            kit.grain(v, SoundGrain(at: 0.004, semi: scaleNote(v, v.variant % v.id.sparkleScale.count) - 12, vel: 0.24, pan: v.hint.pan ?? 0, decay: 0.3))

        // Settle: a double latch over a short muted body.
        case .drop:
            kit.click(v, at: 0, vel: 0.55)
            kit.click(v, at: 0.011, vel: 0.32)
            kit.tone(v, SoundNote(at: 0.004, semi: -12, dur: 0.05, vel: 0.22, bright: 0))

        // The composed bubble lets go, floats to its place and settles with a small burst.
        // The flight follows the layout animation.
        case .send:
            let flight = sendFlight(v)
            let pan = v.hint.pan ?? 0.2
            kit.click(v, at: 0, vel: 0.26)
            kit.air(v, at: 0, dur: flight, dir: 1, vel: 0.32)
            kit.tone(v, SoundNote(at: 0.012, semi: 7, dur: flight * 0.55, vel: 0.3, pan: pan * 0.4, glide: -5, glideTime: flight * 0.7, bright: 0.2))
            let land = snap(v, flight)
            kit.tone(v, SoundNote(at: land, semi: 12, dur: 0.07, vel: 0.24, pan: pan, bright: 0.4))
            sendBurst(v, kit, at: land, pan: pan)

        // Attention, not failure: two equal pulses on a neutral fourth.
        case .warning:
            kit.tone(v, SoundNote(at: 0, semi: 5, dur: 0.07, vel: 0.46, bright: 0.2))
            kit.tone(v, SoundNote(at: snap(v, 0.15), semi: 5, dur: 0.11, vel: 0.42, bright: 0.1))

        // Rewind: the line bends down like tape and steps back to the root.
        case .undo:
            kit.air(v, at: 0, dur: 0.22, dir: -1, vel: 0.28)
            kit.tone(v, SoundNote(at: 0, semi: 7, dur: 0.05, vel: 0.28, glide: 3, glideTime: 0.06))
            kit.tone(v, SoundNote(at: snap(v, 0.09), semi: 5, dur: 0.05, vel: 0.28))
            kit.tone(v, SoundNote(at: snap(v, 0.18), semi: 0, dur: 0.16, vel: 0.36, bright: 0.2))

        case .achievement:
            achievement(v, kit)

        case .startup:
            kit.air(v, at: 0, dur: 0.3, dir: 1, vel: 0.34)
            for (index, semi) in motif.enumerated() {
                let i = Double(index)
                kit.tone(v, SoundNote(
                    at: snap(v, 0.04 + i * 0.085),
                    semi: semi,
                    dur: index == 3 ? 0.28 : 0.06,
                    vel: 0.48 + i * 0.08,
                    bright: i / 3
                ))
            }
        }
    }

    /// The fractal fanfare: call, answer at double speed, an accelerating climb, the
    /// summit, and a lift that ends the phrase rising in crystal.
    private static func achievement(_ v: SoundVoice, _ kit: any ThemeKit) {
        let id = v.id
        let fanfare = id.fanfare
        let climb = fanfare?.climb ?? [7, id.sixth, id.seventh, 12, 14, 12 + id.third, 17, 19]
        let chord = fanfare?.chord ?? [0, 7, 12, 12 + id.third, 19, 24]
        let lift = fanfare?.lift ?? (19, 24)

        let call = [0, 0.14, 0.27, 0.42]
        for (index, semi) in motif.enumerated() {
            let i = Double(index)
            kit.tone(v, SoundNote(
                at: snap(v, call[index]),
                semi: semi,
                dur: index == 3 ? 0.26 : 0.1,
                vel: 0.5 + i * 0.08,
                bright: i / 3
            ))
        }

        kit.air(v, at: 0.6, dur: 0.8, dir: 1, vel: 0.42)
        for (index, semi) in motif.enumerated() {
            let i = Double(index)
            kit.tone(v, SoundNote(
                at: snap(v, 0.66 + i * 0.07),
                semi: semi + 12,
                dur: index == 3 ? 0.14 : 0.055,
                vel: 0.4 + i * 0.06,
                pan: (i - 1.5) * 0.2,
                bright: 0.8
            ))
        }

        for (index, semi) in climb.enumerated() {
            let progress = Double(index) / Double(climb.count)
            kit.tone(v, SoundNote(
                at: snap(v, 0.97 + 0.4 * (1 - pow(1 - progress, 0.7))),
                semi: semi,
                dur: 0.05,
                vel: 0.36 + progress * 0.3,
                pan: (progress - 0.5) * 0.5,
                bright: progress
            ))
        }

        let summit = 1.42
        kit.impact(v, at: summit, vel: 0.5)
        kit.air(v, at: summit - 0.01, dur: 1, dir: -1, vel: 0.46)
        for (index, semi) in chord.enumerated() {
            kit.pad(v, SoundNote(
                at: summit + Double(index) * 0.012,
                semi: semi,
                dur: 1.7,
                vel: 0.3,
                pan: (Double(index) / Double(max(1, chord.count - 1)) - 0.5) * 0.8
            ))
        }
        for (index, semi) in motif.enumerated() {
            let i = Double(index)
            kit.grain(v, SoundGrain(
                at: snap(v, summit + 0.03 + i * 0.035),
                semi: semi + 24,
                vel: 0.6,
                pan: (i - 1.5) * 0.4,
                decay: 1.2
            ))
        }

        kit.tone(v, SoundNote(at: summit, semi: lift.0, dur: 0.34, vel: 0.72, bright: 1))
        let liftAt = summit + 0.38
        kit.tone(v, SoundNote(at: snap(v, liftAt), semi: lift.1, dur: 1.05, vel: 0.82, bright: 1))
        if fanfare?.finalHit == true {
            kit.impact(v, at: liftAt, vel: 0.55)
        }
        sparkle(v, kit, at: liftAt + 0.1, dur: 0.75, count: 7, shape: .rise, vel: 0.44)
        for (index, semi) in [lift.1 + 7, lift.1 + 12].enumerated() {
            let i = Double(index)
            kit.grain(v, SoundGrain(
                at: snap(v, liftAt + 0.92 + i * 0.12),
                semi: semi,
                vel: 0.52 + i * 0.1,
                pan: index == 0 ? -0.35 : 0.35,
                decay: 1.6
            ))
        }
    }
}
