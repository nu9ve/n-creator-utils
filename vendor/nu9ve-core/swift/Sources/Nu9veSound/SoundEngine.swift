import Accelerate
import Foundation

/// The gestures of the web's sound engine v2, by the names it uses.
public enum SoundGesture: String, CaseIterable, Sendable {
    case hover, focus, select, tab, nav, toggleOn, toggleOff, expand, collapse
    case popupOpen, popupClose, drop, send, open, close, enter, back, undo
    case warning, success, error, discovery, shift, portal, achievement, startup
}

/// How an interaction performs a gesture: `direction` follows the movement, `pan` places
/// the source and `durationMs` lets it last as long as its animation.
public struct SoundHint: Hashable, Sendable {
    public var direction: Int
    public var pan: Double?
    public var durationMs: Double?

    public init(direction: Int = 0, pan: Double? = nil, durationMs: Double? = nil) {
        self.direction = direction
        self.pan = pan
        self.durationMs = durationMs
    }
}

public struct SoundControls: Hashable, Sendable {
    /// 0...1: strike force, noise and velocity.
    public var intensity: Double
    /// 0...1: filter openness and upper partials.
    public var brightness: Double
    /// 0...1: decay length and space send.
    public var tail: Double
    /// Semitones, -12...12.
    public var pitch: Double

    public init(intensity: Double = 0.72, brightness: Double = 0.62, tail: Double = 0.38, pitch: Double = 0) {
        self.intensity = intensity
        self.brightness = brightness
        self.tail = tail
        self.pitch = pitch
    }
}

/// A finished voice at 48 kHz.
public struct RenderedSound: Sendable {
    public let left: [Float]
    public let right: [Float]

    public init(left: [Float], right: [Float]) {
        self.left = left
        self.right = right
    }

    public var frames: Int { left.count }
    public var seconds: Double { Double(left.count) / SoundEngine.sampleRate }
}

/// Native port of the web's sound engine v2 (`packages/lib/src/audio/engine`).
///
/// On the web a voice is a Web Audio graph feeding a reverb and an echo shared by the
/// theme. Both spaces are linear, so giving each voice its own tail sums to the same
/// result; rendering ahead of time is what lets a click start with no perceptible delay.
public enum SoundEngine {
    public static let sampleRate = SoundDSP.sampleRate
    public static let recipeVersion = SoundLevels.recipeVersion

    /// The loudness and true-peak ceiling this gesture is calibrated to.
    public static func target(for action: SoundGesture) -> (loudness: Double, truePeakMax: Double) {
        SoundLevels.targets[action] ?? (loudness: -30, truePeakMax: -14)
    }

    /// Seeded micro-detune per variant, in cents: repeats breathe without leaving the tuning.
    private static let variantDetune: [Double] = [0, 5, -4, 3, -6]

    public static func render(
        _ action: SoundGesture,
        theme: SoundTheme,
        variant: Int = 0,
        controls: SoundControls = SoundControls(),
        hint: SoundHint = SoundHint(),
        normalized: Bool = true
    ) -> RenderedSound {
        let id = SoundThemes.identity(theme)
        let tail = SoundDSP.clamp(controls.tail, 0, 1)
        // The web has five variants. Native ones go on: past those five each has its own
        // seed and its own detune inside the same range.
        let detune = variant < variantDetune.count
            ? variantDetune[variant]
            : SeededRandom(seed: SoundDSP.hash("detune:\(variant)")).next() * 12 - 6
        let pitch = SoundDSP.clamp(controls.pitch, -12, 12) + detune / 100

        let voice = SoundVoice(
            id: id,
            action: action,
            variant: variant,
            hint: hint,
            velK: 0.45 + SoundDSP.clamp(controls.intensity, 0, 1) * 0.76,
            brightK: 0.55 + SoundDSP.clamp(controls.brightness, 0, 1) * 0.725,
            tailK: 0.6 + tail * 1.05,
            spaceK: (0.55 + tail * 1.2) * (spaceScale[action] ?? 0),
            pitch: pitch,
            seed: SoundDSP.hash("\(theme.rawValue):\(action.rawValue):v\(variant)")
        )
        SoundGestures.perform(action, voice, SoundThemes.kit(theme))

        let level = normalized ? SoundLevels.table[theme]?[action] ?? 0 : 0
        return mix(voice, gain: Float(SoundDSP.dbToGain(level)), id: id, action: action)
    }

    /// Fills what a theme's first sounds would otherwise build while the user waits.
    public static func prepare(theme: SoundTheme) {
        let id = SoundThemes.identity(theme)
        if let reverb = id.reverb {
            SoundConvolution.prepare(spec: reverb, seedKey: "ir:\(theme.rawValue)")
        }
        _ = SoundNoise.samples(.white)
        _ = SoundNoise.samples(.pink)
        _ = SoundNoise.samples(.brown)
    }

    // MARK: - The chain after the instruments

    private static func mix(_ voice: SoundVoice, gain: Float, id: ThemeSoundIdentity, action: SoundGesture) -> RenderedSound {
        var (left, right) = material(voice, spec: id.material, drive: (id.material.drive ?? 0) * (driveScale[action] ?? 1))
        scale(&left, gain)
        scale(&right, gain)

        var verbLeft = voice.verb.left
        var verbRight = voice.verb.right
        scale(&verbLeft, gain)
        scale(&verbRight, gain)

        if let echo = id.echo {
            var echoLeft: [Float] = []
            var echoRight: [Float] = []
            if !voice.echoMono.isEmpty {
                let (wetLeft, wetRight) = echoMono(voice.echoMono.left, spec: echo, gain: gain)
                add(wetLeft, to: &echoLeft)
                add(wetRight, to: &echoRight)
            }
            if !voice.echoStereo.isEmpty {
                let (wetLeft, wetRight) = echoStereo(voice.echoStereo.left, voice.echoStereo.right, spec: echo, gain: gain)
                add(wetLeft, to: &echoLeft)
                add(wetRight, to: &echoRight)
            }
            if !echoLeft.isEmpty {
                add(echoLeft, to: &left)
                add(echoRight, to: &right)
                // A little of the echo feeds the reverb so repeats sit inside the room.
                if id.reverb != nil {
                    scale(&echoLeft, 0.25)
                    scale(&echoRight, 0.25)
                    add(echoLeft, to: &verbLeft)
                    add(echoRight, to: &verbRight)
                }
            }
        }

        if let reverb = id.reverb, !verbLeft.isEmpty {
            var clean = SoundBiquad(.highpass, frequency: 180)
            clean.process(&verbLeft)
            clean = SoundBiquad(.highpass, frequency: 180)
            clean.process(&verbRight)
            var (wetLeft, wetRight) = SoundConvolution.reverb(left: verbLeft, right: verbRight, spec: reverb, seedKey: "ir:\(id.theme.rawValue)")
            scale(&wetLeft, Float(reverb.return))
            scale(&wetRight, Float(reverb.return))
            add(wetLeft, to: &left)
            add(wetRight, to: &right)
        }

        // The master's subsonic filter. Its limiter acts on overlaps, so it lives in the mixer.
        var subsonicLeft = SoundBiquad(.highpass, frequency: 26, q: 0.6)
        subsonicLeft.process(&left)
        var subsonicRight = SoundBiquad(.highpass, frequency: 26, q: 0.6)
        subsonicRight.process(&right)
        return trimmed(left, right)
    }

    private static func material(_ voice: SoundVoice, spec: MaterialSpec, drive: Double) -> ([Float], [Float]) {
        var mainLeft = voice.main.left
        var mainRight = voice.main.right
        if !mainLeft.isEmpty {
            if drive > 1.05 {
                let oversample = drive >= 3 ? 4 : 2
                mainLeft = SoundShaper.drive(mainLeft, amount: drive, oversample: oversample)
                mainRight = SoundShaper.drive(mainRight, amount: drive, oversample: oversample)
            }
            if let crush = spec.crush, crush.mix > 0 {
                mainLeft = SoundShaper.crush(mainLeft, bits: crush.bits, mix: crush.mix)
                mainRight = SoundShaper.crush(mainRight, bits: crush.bits, mix: crush.mix)
            }
        }
        var left = mainLeft
        var right = mainRight
        add(voice.clean.left, to: &left)
        add(voice.clean.right, to: &right)
        for channel in 0..<2 {
            var samples = channel == 0 ? left : right
            if let highpass = spec.highpass {
                var filter = SoundBiquad(.highpass, frequency: highpass, q: 0.6)
                filter.process(&samples)
            }
            if let shelf = spec.lowShelf {
                var filter = SoundBiquad(.lowshelf, frequency: shelf.frequency, q: 0.7, gain: shelf.gain)
                filter.process(&samples)
            }
            if let peak = spec.peak {
                var filter = SoundBiquad(.peaking, frequency: peak.frequency, q: peak.q, gain: peak.gain)
                filter.process(&samples)
            }
            if let shelf = spec.highShelf {
                var filter = SoundBiquad(.highshelf, frequency: shelf.frequency, q: 0.7, gain: shelf.gain)
                filter.process(&samples)
            }
            if let lowpass = spec.lowpass {
                var filter = SoundBiquad(.lowpass, frequency: lowpass, q: spec.lowpassQ ?? 0.7)
                filter.process(&samples)
            }
            if channel == 0 { left = samples } else { right = samples }
        }
        return (left, right)
    }

    // MARK: - Echo

    /// One channel of the loop. Ping-pong: L → R → L, damped in the loop. Tape: one damped
    /// loop, plus a half-time offset tap for width.
    private static func echoChannel(_ input: [Float], spec: EchoSpec, gain: Float) -> (first: [Float], second: [Float]) {
        let rate = SoundDSP.sampleRate
        let firstDelay = Int((spec.time * rate).rounded())
        let secondDelay = Int(((spec.pingPong ? spec.time : spec.time * 0.5) * rate).rounded())
        let feedbackA = spec.pingPong ? spec.feedback : 0.55
        let feedbackB = spec.feedback
        let loopGain = spec.pingPong ? feedbackA * feedbackB : feedbackB
        let loopSeconds = spec.pingPong ? spec.time * 2 : spec.time
        // Until the repeats fall 70 dB under what went in.
        let repeats = max(1, log(0.0003) / log(max(loopGain, 0.01)))
        let length = input.count + Int(repeats * loopSeconds * rate) + firstDelay + secondDelay

        var first = [Float](repeating: 0, count: length)
        var second = [Float](repeating: 0, count: length)
        var firstLine = [Float](repeating: 0, count: firstDelay)
        var secondLine = [Float](repeating: 0, count: secondDelay)
        var damping = SoundBiquad(.lowpass, frequency: spec.lowpass)
        var firstIndex = 0
        var secondIndex = 0

        for index in 0..<length {
            let tapFirst = firstLine[firstIndex]
            let tapSecond = secondLine[secondIndex]
            first[index] = tapFirst
            second[index] = tapSecond
            let damped = damping.process(Double(spec.pingPong ? tapSecond : tapFirst))
            let dry = index < input.count ? input[index] * gain : 0
            firstLine[firstIndex] = dry + Float(damped * feedbackB)
            secondLine[secondIndex] = tapFirst * Float(feedbackA)
            firstIndex = (firstIndex + 1) % firstDelay
            secondIndex = (secondIndex + 1) % secondDelay
        }
        return (first, second)
    }

    private static func echoMono(_ input: [Float], spec: EchoSpec, gain: Float) -> ([Float], [Float]) {
        let (first, second) = echoChannel(input, spec: spec, gain: gain)
        let leftPan = spec.pingPong ? -0.7 : -0.2
        let rightPan = spec.pingPong ? 0.7 : 0.35
        let a = SoundSignal(start: 0, left: first).panned(leftPan)
        let b = SoundSignal(start: 0, left: second).panned(rightPan)
        let output = Float(spec.return)
        var left = [Float](repeating: 0, count: first.count)
        var right = [Float](repeating: 0, count: first.count)
        let aRight = a.right ?? a.left
        let bRight = b.right ?? b.left
        for index in left.indices {
            left[index] = (a.left[index] + b.left[index]) * output
            right[index] = (aRight[index] + bRight[index]) * output
        }
        return (left, right)
    }

    private static func echoStereo(_ inputLeft: [Float], _ inputRight: [Float], spec: EchoSpec, gain: Float) -> ([Float], [Float]) {
        let leftChannel = echoChannel(inputLeft, spec: spec, gain: gain)
        let rightChannel = echoChannel(inputRight, spec: spec, gain: gain)
        let leftPan = spec.pingPong ? -0.7 : -0.2
        let rightPan = spec.pingPong ? 0.7 : 0.35
        let a = SoundSignal(start: 0, left: leftChannel.first, right: rightChannel.first).panned(leftPan)
        let b = SoundSignal(start: 0, left: leftChannel.second, right: rightChannel.second).panned(rightPan)
        let output = Float(spec.return)
        var left = [Float](repeating: 0, count: a.count)
        var right = [Float](repeating: 0, count: a.count)
        let aRight = a.right ?? a.left
        let bRight = b.right ?? b.left
        for index in left.indices {
            left[index] = (a.left[index] + b.left[index]) * output
            right[index] = (aRight[index] + bRight[index]) * output
        }
        return (left, right)
    }

    // MARK: - Helpers

    private static func scale(_ samples: inout [Float], _ gain: Float) {
        guard !samples.isEmpty else { return }
        var factor = gain
        vDSP_vsmul(samples, 1, &factor, &samples, 1, vDSP_Length(samples.count))
    }

    private static func add(_ source: [Float], to target: inout [Float]) {
        guard !source.isEmpty else { return }
        if source.count > target.count {
            target.append(contentsOf: [Float](repeating: 0, count: source.count - target.count))
        }
        source.withUnsafeBufferPointer { input in
            target.withUnsafeMutableBufferPointer { out in
                for index in input.indices { out[index] += input[index] }
            }
        }
    }

    /// Cuts what nobody can hear: below -90 dBFS the voice is over.
    private static func trimmed(_ left: [Float], _ right: [Float]) -> RenderedSound {
        let count = max(left.count, right.count)
        let threshold: Float = 0.00003
        var last = 0
        for index in stride(from: count - 1, through: 0, by: -1) {
            let l = index < left.count ? abs(left[index]) : 0
            let r = index < right.count ? abs(right[index]) : 0
            if l > threshold || r > threshold {
                last = index
                break
            }
        }
        let end = min(count, last + 480)
        var outLeft = [Float](repeating: 0, count: end)
        var outRight = [Float](repeating: 0, count: end)
        for index in 0..<end {
            if index < left.count { outLeft[index] = left[index] }
            if index < right.count { outRight[index] = right[index] }
        }
        return RenderedSound(left: outLeft, right: outRight)
    }

    // Dense rewards keep the material's colour with less drive, so chords stay articulate.
    private static let driveScale: [SoundGesture: Double] = [
        .expand: 0.9, .collapse: 0.9, .send: 0.9, .open: 0.85, .close: 0.85, .enter: 0.8, .back: 0.8,
        .undo: 0.85, .warning: 0.9, .startup: 0.8, .success: 0.55, .discovery: 0.7, .shift: 0.75,
        .portal: 0.8, .achievement: 0.55
    ]

    // Frequent gestures stay nearly dry so a pointer moving across a list never builds a
    // wash; milestones open the room.
    private static let spaceScale: [SoundGesture: Double] = [
        .hover: 0.06, .focus: 0.2, .select: 0, .tab: 0.04, .nav: 0, .toggleOn: 0.05, .toggleOff: 0.04,
        .expand: 0.15, .collapse: 0.12, .popupOpen: 0.08, .popupClose: 0.05, .drop: 0.05, .send: 0.22,
        .open: 0.35, .close: 0.3, .enter: 0.55, .back: 0.45, .undo: 0.25, .warning: 0.2, .error: 0.2,
        .startup: 0.5, .success: 0.5, .discovery: 0.75, .shift: 0.7, .portal: 0.9, .achievement: 1.25
    ]
}

/// The two waveshapers of the material chain.
enum SoundShaper {
    private static func kernel(factor: Int) -> [Float] {
        let taps = 16 * factor - 1
        let center = Double(taps - 1) / 2
        return (0..<taps).map { index in
            let x = (Double(index) - center) / Double(factor)
            let sinc = x == 0 ? 1 : sin(.pi * x) / (.pi * x)
            let window = 0.42 - 0.5 * cos(2 * .pi * Double(index) / Double(taps - 1))
                + 0.08 * cos(4 * .pi * Double(index) / Double(taps - 1))
            return Float(sinc * window)
        }
    }

    /// tanh drive with 6 dB of input headroom and unity small-signal gain: it adds
    /// harmonics to the loud parts only. Oversampled so they do not alias back.
    static func drive(_ input: [Float], amount: Double, oversample factor: Int) -> [Float] {
        let key = SoundDSP.round(SoundDSP.clamp(amount, 1, 24) * 10) / 10
        let post = tanh(amount) / amount
        let normalizer = tanh(key)
        let filter = kernel(factor: factor)
        let half = filter.count / 2

        // Upsample by stuffing zeros, filter, shape, filter again, and decimate.
        var stuffed = [Float](repeating: 0, count: input.count * factor + filter.count)
        for index in input.indices {
            stuffed[half + index * factor] = input[index]
        }
        var up = [Float](repeating: 0, count: input.count * factor)
        vDSP_conv(stuffed, 1, filter, 1, &up, 1, vDSP_Length(up.count), vDSP_Length(filter.count))

        let key32 = Float(key)
        let gain = Float(post / normalizer)
        var shaped = [Float](repeating: 0, count: up.count + filter.count)
        for index in up.indices {
            // The curve covers ±2 of input (after its 0.5 pre-gain) and clamps beyond.
            let y = max(-2, min(2, up[index]))
            shaped[index + half] = tanhf(y * key32) * gain
        }
        var down = [Float](repeating: 0, count: up.count)
        vDSP_conv(shaped, 1, filter, 1, &down, 1, vDSP_Length(down.count), vDSP_Length(filter.count))

        var output = [Float](repeating: 0, count: input.count)
        let normal = 1 / Float(factor)
        for index in output.indices {
            output[index] = down[index * factor] * normal
        }
        return output
    }

    /// Amplitude quantiser: the audible part of a bit-crusher.
    static func crush(_ input: [Float], bits: Double, mix: Double) -> [Float] {
        let levels = pow(2, SoundDSP.round(SoundDSP.clamp(bits, 2, 12)) - 1)
        let wet = Float(mix)
        let dry = 1 - wet
        return input.map { sample in
            let clamped = max(-1, min(1, Double(sample)))
            return sample * dry + Float(SoundDSP.round(clamped * levels) / levels) * wet
        }
    }
}
