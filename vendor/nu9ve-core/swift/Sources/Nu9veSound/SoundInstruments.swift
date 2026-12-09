import Accelerate
import Foundation

// Port of `instruments.ts`. On the web each instrument is a small Web Audio graph; here it
// is the same signal path computed in order, over only the samples it sounds in. The seeded
// random draws happen in the same order, so a variant is the same object on both.

/// A stereo bus that grows as voices write into it.
final class SoundBus {
    private(set) var left: [Float] = []
    private(set) var right: [Float] = []

    var isEmpty: Bool { left.isEmpty }

    private func ensure(_ count: Int) {
        guard count > left.count else { return }
        left.append(contentsOf: [Float](repeating: 0, count: count - left.count))
        right.append(contentsOf: [Float](repeating: 0, count: count - right.count))
    }

    func add(_ signal: SoundSignal, gain: Float = 1) {
        ensure(signal.start + signal.count)
        let start = signal.start
        left.withUnsafeMutableBufferPointer { out in
            signal.left.withUnsafeBufferPointer { input in
                for index in input.indices { out[start + index] += input[index] * gain }
            }
        }
        let source = signal.right ?? signal.left
        right.withUnsafeMutableBufferPointer { out in
            source.withUnsafeBufferPointer { input in
                for index in input.indices { out[start + index] += input[index] * gain }
            }
        }
    }
}

/// Mono until something pans it, like a Web Audio connection.
struct SoundSignal {
    var start: Int
    var left: [Float]
    var right: [Float]?

    var count: Int { left.count }

    /// The law of a `StereoPannerNode`, which differs for mono and stereo input.
    func panned(_ pan: Double) -> SoundSignal {
        let pan = SoundDSP.clamp(pan, -1, 1)
        var result = self
        if let right {
            let x = (pan <= 0 ? pan + 1 : pan) * .pi / 2
            let cosine = Float(cos(x))
            let sine = Float(sin(x))
            if pan <= 0 {
                result.left = zip(left, right).map { $0 + $1 * cosine }
                result.right = right.map { $0 * sine }
            } else {
                result.left = left.map { $0 * cosine }
                result.right = zip(right, left).map { $0 + $1 * sine }
            }
        } else {
            let x = (pan + 1) / 2 * .pi / 2
            let cosine = Float(cos(x))
            let sine = Float(sin(x))
            result.left = left.map { $0 * cosine }
            result.right = left.map { $0 * sine }
        }
        return result
    }
}

enum SoundOutput {
    case main, clean
}

/// One gesture being written: the web's `Voice`.
final class SoundVoice {
    let id: ThemeSoundIdentity
    let action: SoundGesture
    let variant: Int
    let hint: SoundHint
    let velK: Double
    let brightK: Double
    let tailK: Double
    let spaceK: Double
    let pitch: Double
    private let random: SeededRandom

    let main = SoundBus()
    let clean = SoundBus()
    let verb = SoundBus()
    let echoMono = SoundBus()
    let echoStereo = SoundBus()
    private(set) var end = 0.05

    init(
        id: ThemeSoundIdentity,
        action: SoundGesture,
        variant: Int,
        hint: SoundHint,
        velK: Double,
        brightK: Double,
        tailK: Double,
        spaceK: Double,
        pitch: Double,
        seed: UInt32
    ) {
        self.id = id
        self.action = action
        self.variant = variant
        self.hint = hint
        self.velK = velK
        self.brightK = brightK
        self.tailK = tailK
        self.spaceK = spaceK
        self.pitch = pitch
        random = SeededRandom(seed: seed)
    }

    func rng() -> Double { random.next() }

    func hz(_ semi: Double) -> Double {
        id.root * pow(2, (semi + pitch) / 12)
    }

    func stopAt(_ time: Double) {
        end = max(end, time)
    }

    /// Tape wow (slow) and flutter (fast), in cents.
    func wow(start: Int, count: Int) -> [Float] {
        var output = [Float](repeating: 0, count: count)
        for (rate, cents) in [(0.55, 9.0), (6.3, 2.5)] {
            let step = 2 * Double.pi * rate / SoundDSP.sampleRate
            for index in 0..<count {
                output[index] += Float(cents * sin(step * Double(start + index)))
            }
        }
        return output
    }

    func route(_ signal: SoundSignal, pan: Double? = nil, verb verbSend: Double? = nil, echo echoSend: Double? = nil, out: SoundOutput = .main) {
        var source = signal
        if let pan, pan != 0 {
            source = signal.panned(pan)
        }
        (out == .clean ? clean : main).add(source)
        if let verbSend, verbSend != 0, spaceK != 0 {
            verb.add(source, gain: Float(verbSend * spaceK))
        }
        if let echoSend, echoSend != 0, spaceK != 0 {
            (source.right == nil ? echoMono : echoStereo).add(source, gain: Float(echoSend * spaceK))
        }
    }
}

// MARK: - Shared pieces

private func frames(from start: Double, to end: Double) -> (start: Int, count: Int) {
    let first = Int((start * SoundDSP.sampleRate).rounded(.up))
    let last = Int((end * SoundDSP.sampleRate).rounded(.up))
    return (first, max(1, last - first))
}

private func safe(_ frequency: Double) -> Double {
    SoundDSP.clamp(frequency, 16, SoundDSP.sampleRate * 0.45)
}

private func multiply(_ samples: inout [Float], by other: [Float]) {
    vDSP_vmul(samples, 1, other, 1, &samples, 1, vDSP_Length(samples.count))
}

private func constant(_ value: Double, count: Int) -> [Float] {
    [Float](repeating: Float(value), count: count)
}

/// Linear attack, natural exponential decay. `t60` is the time to -60 dB.
@discardableResult
private func percussive(_ param: inout SoundAutomation, at: Double, peak: Double, attack: Double, t60: Double) -> Double {
    param.set(0, at: at)
    param.linear(to: peak, at: at + attack)
    param.target(0, at: at + attack, constant: max(0.001, t60 / 6.91))
    return at + attack + t60
}

/// Attack, hold, then a natural release. Returns the audible end.
@discardableResult
private func sustained(_ param: inout SoundAutomation, at: Double, peak: Double, attack: Double, hold: Double, release: Double) -> Double {
    let held = max(0, hold)
    param.set(0, at: at)
    param.linear(to: peak, at: at + attack)
    param.set(peak, at: at + attack + held)
    param.target(0, at: at + attack + held, constant: max(0.001, release / 6.91))
    return at + attack + held + release
}

private func gate(_ param: inout SoundAutomation, at: Double, peak: Double, attack: Double, hold: Double, release: Double) -> Double {
    param.set(0, at: at)
    param.linear(to: peak, at: at + attack)
    param.set(peak, at: at + attack + hold)
    param.linear(to: 0, at: at + attack + hold + release)
    return at + attack + hold + release
}

/// A sine LFO added to a parameter, starting at phase 0 when the node starts.
private func sineWave(_ frequency: Double, count: Int) -> [Float] {
    SoundOscillator.render(.sine, frequency: constant(frequency, count: count))
}

private func startNoise(_ v: SoundVoice, _ color: NoiseColor, start: Int, count: Int, rate: Double = 1) -> [Float] {
    SoundNoise.read(color, offsetSeconds: v.rng() * SoundNoise.seconds * 0.9, rate: rate, count: count)
}

// MARK: - Modal strike

struct ModalStrike {
    var level: Double
    var type: BiquadType = .bandpass
    var cutoff: Double
    var q: Double? = nil
    var t60: Double
    var color: NoiseColor = .white
}

/// Inharmonic partials with independent decays: this is what makes glass, chimes, coins
/// and blades read as physical objects.
func modal(
    _ v: SoundVoice,
    at: Double,
    freq: Double,
    vel: Double,
    ratios: [Double],
    gains: [Double],
    decays: [Double],
    attack: Double? = nil,
    beat: Double? = nil,
    bend: Double? = nil,
    bendTime: Double? = nil,
    strike: ModalStrike? = nil,
    pan: Double? = nil,
    verb: Double? = nil,
    echo: Double? = nil,
    out: SoundOutput = .main,
    tilt: Double? = nil
) {
    let start = Int((at * SoundDSP.sampleRate).rounded(.up))
    var parts: [(start: Int, samples: [Float])] = []
    var end = at + 0.05
    let tiltValue = tilt ?? 1

    // Small objects ring shorter: the fundamental sets a pitch-dependent decay.
    let pitchDecay = SoundDSP.clamp(pow(500 / max(20, freq), 0.25), 0.7, 1.35)
    for (index, ratio) in ratios.enumerated() {
        let frequency = freq * ratio * (index == 0 ? 1 : 1 + (v.rng() - 0.5) * 0.004)
        if frequency > SoundDSP.sampleRate * 0.45 { continue }

        let gain = (index < gains.count ? gains[index] : 0)
            * (index == 0 ? 1 : pow(v.brightK, tiltValue * Double(min(index, 3))))
        if gain < 0.003 { continue }

        let decay = index < decays.count ? decays[index] : (decays.last ?? 0.3)
        let t60 = decay * v.tailK * pitchDecay
        var partials = [(frequency, gain)]
        if let beat, beat != 0, index == 0 {
            partials = [(frequency, gain * 0.62), (frequency + beat, gain * 0.38)]
        }

        for (partialFrequency, partialGain) in partials {
            var pitch = SoundAutomation()
            pitch.set(safe(partialFrequency * (bend ?? 1)), at: at)
            if let bend, bend != 1 {
                pitch.target(safe(partialFrequency), at: at, constant: (bendTime ?? 0.03) / 3)
            }
            var amplitude = SoundAutomation()
            let partialEnd = percussive(&amplitude, at: at, peak: partialGain, attack: attack ?? 0.0012, t60: t60)
            let range = frames(from: at, to: partialEnd + 0.05)
            var samples = SoundOscillator.render(.sine, frequency: pitch.render(start: range.start, count: range.count))
            multiply(&samples, by: amplitude.render(start: range.start, count: range.count))
            parts.append((range.start, samples))
            end = max(end, partialEnd)
        }
    }

    if let strike {
        let strikeEnd = at + strike.t60
        let range = frames(from: at, to: strikeEnd + 0.05)
        var samples = startNoise(v, strike.color, start: range.start, count: range.count)
        var filter = SoundBiquad(
            strike.type,
            frequency: safe(strike.cutoff * (0.8 + v.brightK * 0.2)),
            q: strike.q ?? 0.9
        )
        filter.process(&samples)
        var amplitude = SoundAutomation()
        percussive(&amplitude, at: at, peak: strike.level, attack: 0.0006, t60: strike.t60)
        multiply(&samples, by: amplitude.render(start: range.start, count: range.count))
        parts.append((range.start, samples))
    }

    let length = parts.map { $0.start - start + $0.samples.count }.max() ?? 0
    guard length > 0 else {
        v.stopAt(end)
        return
    }
    var bus = [Float](repeating: 0, count: length)
    let busGain = Float(vel * v.velK)
    for part in parts {
        let offset = part.start - start
        for index in part.samples.indices {
            bus[offset + index] += part.samples[index] * busGain
        }
    }
    v.route(SoundSignal(start: start, left: bus), pan: pan, verb: verb, echo: echo, out: out)
    v.stopAt(end)
}

// MARK: - FM

struct SoundGlide {
    var fromRatio: Double
    var time: Double
}

/// Two-operator FM: the index decays faster than the carrier, so the attack is bright and
/// the body mellows.
func fm(
    _ v: SoundVoice,
    at: Double,
    freq: Double,
    detune: Double? = nil,
    vel: Double,
    ratio: Double,
    index: Double,
    attack: Double? = nil,
    hold: Double? = nil,
    t60 baseT60: Double,
    indexT60: Double? = nil,
    glide: SoundGlide? = nil,
    wow: Bool = false,
    pan: Double? = nil,
    verb: Double? = nil,
    echo: Double? = nil,
    out: SoundOutput = .main
) {
    let t60 = baseT60 * v.tailK
    let depthIndex = index * (0.65 + 0.35 * v.brightK) * (0.8 + 0.2 * v.velK)

    var carrierPitch = SoundAutomation()
    carrierPitch.set(safe(freq * (glide?.fromRatio ?? 1)), at: at)
    var modulatorPitch = SoundAutomation()
    modulatorPitch.set(safe(freq * ratio), at: at)
    if let glide {
        carrierPitch.target(safe(freq), at: at, constant: glide.time / 3)
        modulatorPitch.set(safe(freq * ratio * glide.fromRatio), at: at)
        modulatorPitch.target(safe(freq * ratio), at: at, constant: glide.time / 3)
    }

    var amplitude = SoundAutomation()
    let end: Double
    if let hold, hold != 0 {
        end = sustained(&amplitude, at: at, peak: vel * v.velK, attack: attack ?? 0.002, hold: hold, release: t60)
    } else {
        end = percussive(&amplitude, at: at, peak: vel * v.velK, attack: attack ?? 0.0015, t60: t60)
    }
    var depth = SoundAutomation()
    percussive(
        &depth,
        at: at,
        peak: depthIndex * freq * ratio,
        attack: attack ?? 0.0015,
        t60: (indexT60 ?? baseT60 * 0.4) * v.tailK
    )

    let range = frames(from: at, to: end + 0.05)
    var modulatorFrequency = modulatorPitch.render(start: range.start, count: range.count)
    var carrierFrequency = carrierPitch.render(start: range.start, count: range.count)
    let wowCents = wow ? v.wow(start: range.start, count: range.count) : nil
    if let wowCents {
        for sample in 0..<range.count {
            modulatorFrequency[sample] *= pow(2, wowCents[sample] / 1_200)
        }
    }
    var modulation = SoundOscillator.render(.sine, frequency: modulatorFrequency)
    multiply(&modulation, by: depth.render(start: range.start, count: range.count))
    let detuneCents = Float(detune ?? 0)
    for sample in 0..<range.count {
        let cents = detuneCents + (wowCents?[sample] ?? 0)
        let scale: Float = cents == 0 ? 1 : pow(2, cents / 1_200)
        carrierFrequency[sample] = (carrierFrequency[sample] + modulation[sample]) * scale
    }
    var samples = SoundOscillator.render(.sine, frequency: carrierFrequency)
    multiply(&samples, by: amplitude.render(start: range.start, count: range.count))
    v.route(SoundSignal(start: range.start, left: samples), pan: pan, verb: verb, echo: echo, out: out)
    v.stopAt(end)
}

// MARK: - Subtractive

struct SoundUnison {
    var count: Int
    var cents: Double
    var spread: Double = 0
}

struct SoundFilterLFO {
    var rate: Double
    var rateTo: Double? = nil
    var depth: Double
}

struct SoundToneFilter {
    var type: BiquadType = .lowpass
    var from: Double
    var to: Double? = nil
    var q: Double? = nil
    var time: Double? = nil
    var lfo: SoundFilterLFO? = nil
    /// 24 dB/oct: two cascaded biquads, with resonance only on the second.
    var slope: Int = 12
}

struct SoundVibrato {
    var rate: Double
    var cents: Double
    var delay: Double? = nil
}

/// A subtractive note with optional unison, glide, vibrato, filter envelope, filter LFO,
/// tape wow and chip-style pitch steps.
func tone(
    _ v: SoundVoice,
    at: Double,
    freq: Double,
    glide: SoundGlide? = nil,
    vel: Double,
    wave: Wave = .sine,
    unison: SoundUnison? = nil,
    attack attackValue: Double? = nil,
    dur: Double,
    release: Double,
    gated: Bool = false,
    filter: SoundToneFilter? = nil,
    vibrato: SoundVibrato? = nil,
    wow: Bool = false,
    steps: [(at: Double, ratio: Double)]? = nil,
    pan: Double? = nil,
    verb: Double? = nil,
    echo: Double? = nil,
    out: SoundOutput = .main
) {
    let attack = attackValue ?? 0.004
    var amplitude = SoundAutomation()
    let end = gated
        ? gate(&amplitude, at: at, peak: vel * v.velK, attack: attack, hold: dur, release: release)
        : sustained(&amplitude, at: at, peak: vel * v.velK, attack: attack, hold: dur, release: release)
    let range = frames(from: at, to: end + 0.05)

    // Filter cutoff, with its LFO, shared by every stage.
    var cutoff: [Float]?
    if let filter {
        var automation = SoundAutomation()
        automation.set(safe(filter.from * v.brightK), at: at)
        if let to = filter.to, to != 0 {
            automation.target(safe(to * v.brightK), at: at, constant: (filter.time ?? dur + attack) / 3)
        }
        var values = automation.render(start: range.start, count: range.count)
        if let lfo = filter.lfo {
            var rate = SoundAutomation()
            rate.set(lfo.rate, at: at)
            if let rateTo = lfo.rateTo, rateTo != 0 {
                rate.linear(to: rateTo, at: end)
            }
            let wave = SoundOscillator.render(.sine, frequency: rate.render(start: range.start, count: range.count))
            let depth = Float(lfo.depth * v.brightK)
            for index in 0..<range.count {
                values[index] += wave[index] * depth
            }
        }
        cutoff = values
    }

    var vibratoCents: [Float]?
    if let vibrato {
        let vibratoStart = at + (vibrato.delay ?? 0.08)
        let wave = sineWave(vibrato.rate * (0.96 + v.rng() * 0.08), count: range.count)
        var depth = SoundAutomation()
        depth.set(0, at: at)
        depth.set(0, at: vibratoStart)
        depth.linear(to: vibrato.cents, at: vibratoStart + 0.18)
        var values = wave
        multiply(&values, by: depth.render(start: range.start, count: range.count))
        vibratoCents = values
    }
    let wowCents = wow ? v.wow(start: range.start, count: range.count) : nil

    var pitch = SoundAutomation()
    pitch.set(safe(freq * (glide?.fromRatio ?? 1)), at: at)
    if let glide {
        pitch.target(safe(freq), at: at, constant: glide.time / 3)
    }
    for step in steps ?? [] {
        pitch.set(safe(freq * step.ratio), at: at + step.at)
    }
    let basePitch = pitch.render(start: range.start, count: range.count)

    let count = max(1, unison?.count ?? 1)
    let spread = unison?.spread ?? 0
    let isSpread = count > 1 && spread > 0
    let voiceGain = Float(1 / Double(count).squareRoot())
    var left = [Float](repeating: 0, count: range.count)
    var right = [Float](repeating: 0, count: isSpread ? range.count : 0)

    // Panned unison voices keep their sides; `StereoPannerNode` gives mono its own law.
    let sideX = (spread + 1) / 2 * .pi / 2
    let farGain = Float(cos(sideX))
    let nearGain = Float(sin(sideX))

    for index in 0..<count {
        let offset = count == 1 ? 0 : (Double(index) / Double(count - 1)) * 2 - 1
        let baseCents = Float(offset * (unison?.cents ?? 0))
        var frequency = basePitch
        if baseCents != 0 || vibratoCents != nil || wowCents != nil {
            for sample in 0..<range.count {
                let cents = baseCents + (vibratoCents?[sample] ?? 0) + (wowCents?[sample] ?? 0)
                if cents != 0 { frequency[sample] *= pow(2, cents / 1_200) }
            }
        }
        let samples = SoundOscillator.render(wave, frequency: frequency)
        if isSpread {
            let isLeftVoice = index % 2 == 0
            let toLeft = (isLeftVoice ? nearGain : farGain) * voiceGain
            let toRight = (isLeftVoice ? farGain : nearGain) * voiceGain
            for sample in 0..<range.count {
                left[sample] += samples[sample] * toLeft
                right[sample] += samples[sample] * toRight
            }
        } else {
            for sample in 0..<range.count {
                left[sample] += samples[sample] * voiceGain
            }
        }
    }

    if let filter, let cutoff {
        let stages = filter.slope == 24 ? 2 : 1
        for stage in 0..<stages {
            // The web builds the chain from the amplifier back: the resonant stage comes first.
            let q = stage == 0 ? filter.q ?? 0.7 : 0.6
            var leftFilter = SoundBiquad(filter.type, frequency: Double(cutoff[0]), q: q)
            leftFilter.process(&left, frequency: cutoff)
            if isSpread {
                var rightFilter = SoundBiquad(filter.type, frequency: Double(cutoff[0]), q: q)
                rightFilter.process(&right, frequency: cutoff)
            }
        }
    }

    let envelope = amplitude.render(start: range.start, count: range.count)
    multiply(&left, by: envelope)
    if isSpread { multiply(&right, by: envelope) }

    v.route(
        SoundSignal(start: range.start, left: left, right: isSpread ? right : nil),
        pan: pan,
        verb: verb,
        echo: echo,
        out: out
    )
    v.stopAt(end)
}

// MARK: - Noise

enum SoundNoiseShape {
    case perc, swell, reverse, flat
}

struct SoundNoiseFilter {
    var type: BiquadType = .bandpass
    var from: Double
    var to: Double? = nil
    var q: Double? = nil
}

/// Filtered noise with a few envelope shapes. `reverse` rises exponentially and cuts.
func noise(
    _ v: SoundVoice,
    at: Double,
    dur: Double,
    vel: Double,
    color: NoiseColor = .white,
    shape: SoundNoiseShape = .perc,
    attack: Double? = nil,
    rate: Double = 1,
    pattern: [Double]? = nil,
    patternLength: Double? = nil,
    filter: SoundNoiseFilter? = nil,
    pan: Double? = nil,
    verb: Double? = nil,
    echo: Double? = nil,
    out: SoundOutput = .main
) {
    var amplitude = SoundAutomation()
    let peak = vel * v.velK
    let end: Double

    if let pattern, !pattern.isEmpty {
        let length = patternLength ?? 0.02
        amplitude.set(0, at: at)
        for (index, offset) in pattern.enumerated() {
            let start = at + offset
            let level = peak / (1 + Double(index) * 0.3).squareRoot()
            amplitude.set(0, at: start)
            amplitude.linear(to: level, at: start + 0.0015)
            amplitude.target(0, at: start + 0.0015, constant: length / 4)
        }
        end = at + (pattern.max() ?? 0) + length * 1.6
    } else if shape == .reverse {
        amplitude.set(0.0001, at: at)
        amplitude.exponential(to: max(0.0002, peak), at: at + dur)
        amplitude.linear(to: 0, at: at + dur + 0.014)
        end = at + dur + 0.014
    } else if shape == .swell {
        let rise = attack ?? dur * 0.4
        end = sustained(&amplitude, at: at, peak: peak, attack: rise, hold: 0, release: max(0.02, dur - rise) * 1.4)
    } else if shape == .flat {
        end = sustained(&amplitude, at: at, peak: peak, attack: attack ?? 0.01, hold: dur, release: 0.08)
    } else {
        end = percussive(&amplitude, at: at, peak: peak, attack: attack ?? 0.0008, t60: dur)
    }

    let range = frames(from: at, to: end + 0.05)
    var samples = startNoise(v, color, start: range.start, count: range.count, rate: rate)
    if let filter {
        var cutoff = SoundAutomation()
        let from = safe(filter.from * v.brightK)
        cutoff.set(from, at: at)
        var biquad = SoundBiquad(filter.type, frequency: from, q: filter.q ?? 0.8)
        if let to = filter.to, to != 0 {
            cutoff.exponential(to: safe(to * v.brightK), at: max(at + 0.005, end - (shape == .reverse ? 0.014 : 0)))
            biquad.process(&samples, frequency: cutoff.render(start: range.start, count: range.count))
        } else {
            biquad.process(&samples)
        }
    }
    multiply(&samples, by: amplitude.render(start: range.start, count: range.count))
    v.route(SoundSignal(start: range.start, left: samples), pan: pan, verb: verb, echo: echo, out: out)
    v.stopAt(end)
}

// MARK: - Wind

/// Pink or brown noise through two slowly wandering band-passes plus gusts. A narrow
/// whistle band can ride on top for desert or high-altitude air.
func wind(
    _ v: SoundVoice,
    at: Double,
    dur: Double,
    vel: Double,
    center: Double,
    sweep: Double? = nil,
    q: Double? = nil,
    gust: Double? = nil,
    whistle: Double? = nil,
    color: NoiseColor = .pink,
    pan: Double? = nil,
    verb: Double? = nil,
    echo: Double? = nil,
    out: SoundOutput = .main
) {
    let end = at + dur
    let bands: [(ratio: Double, pan: Double)] = [(0.78, -0.45), (1.28, 0.45)]

    for (index, band) in bands.enumerated() {
        let range = frames(from: at, to: end + dur * 0.6 + 0.05)
        var samples = startNoise(v, color, start: range.start, count: range.count)
        let lfoRate = 0.35 + v.rng() * 0.9 + Double(index) * 0.23
        let gustRate = 1.1 + v.rng() * 1.6
        let bandCenter = center * band.ratio

        var cutoff = SoundAutomation()
        cutoff.set(safe(bandCenter), at: at)
        cutoff.exponential(to: safe(bandCenter * (sweep ?? 1)), at: end)
        var frequency = cutoff.render(start: range.start, count: range.count)
        let lfo = sineWave(lfoRate, count: range.count)
        let lfoDepth = Float(bandCenter * 0.22)
        for sample in 0..<range.count {
            frequency[sample] += lfo[sample] * lfoDepth
        }
        var filter = SoundBiquad(.bandpass, frequency: Double(frequency[0]), q: q ?? 1.4)
        filter.process(&samples, frequency: frequency)

        var amplitude = SoundAutomation()
        sustained(
            &amplitude,
            at: at,
            peak: vel * v.velK / Double(bands.count).squareRoot(),
            attack: dur * 0.38,
            hold: dur * 0.12,
            release: dur * 0.9
        )
        multiply(&samples, by: amplitude.render(start: range.start, count: range.count))

        // Gusts multiply the envelope (1 ± depth) so they never outlive it.
        let gusts = sineWave(gustRate, count: range.count)
        let gustDepth = Float(gust ?? 0.35)
        for sample in 0..<range.count {
            samples[sample] *= 1 + gusts[sample] * gustDepth
        }
        v.route(SoundSignal(start: range.start, left: samples), pan: (pan ?? 0) + band.pan, verb: verb, echo: echo, out: out)
    }

    if let whistle, whistle != 0 {
        var amplitude = SoundAutomation()
        let whistleEnd = sustained(&amplitude, at: at, peak: whistle * v.velK, attack: dur * 0.5, hold: 0, release: dur * 0.7)
        let range = frames(from: at, to: max(end + 0.05, whistleEnd))
        var samples = startNoise(v, .white, start: range.start, count: range.count)
        let lfo = sineWave(0.6 + v.rng() * 0.5, count: range.count)
        var cutoff = SoundAutomation()
        cutoff.set(safe(center * 2.6), at: at)
        cutoff.exponential(to: safe(center * 2.6 * (sweep ?? 1)), at: end)
        var frequency = cutoff.render(start: range.start, count: range.count)
        let lfoDepth = Float(center * 0.18)
        for sample in 0..<range.count {
            frequency[sample] += lfo[sample] * lfoDepth
        }
        var filter = SoundBiquad(.bandpass, frequency: Double(frequency[0]), q: 22)
        filter.process(&samples, frequency: frequency)
        multiply(&samples, by: amplitude.render(start: range.start, count: range.count))
        v.route(SoundSignal(start: range.start, left: samples), pan: pan, verb: verb, echo: echo, out: out)
    }

    v.stopAt(end + dur * 0.6)
}

// MARK: - Flute

/// Recorder-like: soft periodic core, pitch scoop, delayed human vibrato, breath through a
/// band-pass that tracks the note and a short chiff.
func flute(
    _ v: SoundVoice,
    at: Double,
    freq: Double,
    dur: Double,
    vel: Double,
    vibrato: Double? = nil,
    breath: Double? = nil,
    chiff: Double? = nil,
    scoop: Double? = nil,
    scoopTime: Double? = nil,
    pan: Double? = nil,
    verb: Double? = nil,
    echo: Double? = nil,
    out: SoundOutput = .clean
) {
    let attack = 0.045 + v.rng() * 0.02
    var amplitude = SoundAutomation()
    let end = sustained(&amplitude, at: at, peak: vel * v.velK, attack: attack, hold: dur, release: 0.14 + v.tailK * 0.06)
    let range = frames(from: at, to: end + 0.05)

    var detune = SoundAutomation()
    detune.set(-(scoop ?? 22), at: at)
    detune.target(0, at: at, constant: (scoopTime ?? 0.075) / 3)
    var cents = detune.render(start: range.start, count: range.count)
    if let vibrato, vibrato != 0 {
        let wave = sineWave(4.9 + v.rng() * 0.6, count: range.count)
        var depth = SoundAutomation()
        let vibratoStart = at + min(0.16, dur * 0.45)
        depth.set(0, at: at)
        depth.set(0, at: vibratoStart)
        depth.linear(to: vibrato, at: vibratoStart + 0.22)
        let depths = depth.render(start: range.start, count: range.count)
        for sample in 0..<range.count {
            cents[sample] += wave[sample] * depths[sample]
        }
    }
    let base = Float(safe(freq))
    let frequency = cents.map { base * pow(2, $0 / 1_200) }
    var bus = SoundOscillator.render(.flute, frequency: frequency)
    multiply(&bus, by: amplitude.render(start: range.start, count: range.count))

    func mix(_ samples: [Float], from start: Int) {
        let offset = start - range.start
        for index in samples.indices where offset + index < bus.count {
            bus[offset + index] += samples[index]
        }
    }

    let breathLevel = (breath ?? 0.4) * vel
    if breathLevel > 0.001 {
        let part = frames(from: at, to: end + 0.05)
        var samples = startNoise(v, .pink, start: part.start, count: part.count)
        var filter = SoundBiquad(.bandpass, frequency: safe(freq * 2), q: 1.6)
        filter.process(&samples)
        var envelope = SoundAutomation()
        sustained(&envelope, at: at, peak: breathLevel * v.velK, attack: attack * 0.7, hold: dur * 0.6, release: 0.18)
        multiply(&samples, by: envelope.render(start: part.start, count: part.count))
        mix(samples, from: part.start)
    }

    let chiffLevel = (chiff ?? 0.4) * vel
    if chiffLevel > 0.001 {
        let part = frames(from: at, to: at + 0.06 + 0.05)
        var samples = startNoise(v, .white, start: part.start, count: part.count)
        var filter = SoundBiquad(.bandpass, frequency: safe(freq * 3.1), q: 2.2)
        filter.process(&samples)
        // Starts at 1, a `GainNode`'s default: the noise passes untouched until the envelope
        // begins 4 ms later. That burst is the web's chiff, so it stays.
        var envelope = SoundAutomation(1)
        percussive(&envelope, at: at + 0.004, peak: chiffLevel * v.velK, attack: 0.003, t60: 0.05)
        multiply(&samples, by: envelope.render(start: part.start, count: part.count))
        mix(samples, from: part.start)
    }

    v.route(SoundSignal(start: range.start, left: bus), pan: pan, verb: verb, echo: echo, out: out)
    v.stopAt(end)
}

// MARK: - Chimes and weight

let tubeRatios = [1, 2.756, 5.404, 8.933]
let glassRatios = [1, 2.32, 4.25, 6.63]
let barRatios = [1, 3.93, 9.24]

/// Aluminium tubes follow the free-free bar series: seeded strikes with a soft clapper,
/// long tails and wide placement.
func chime(_ v: SoundVoice, at: Double, freq: Double, vel: Double, pan: Double, decay: Double = 2.2, verb: Double = 0.7) {
    modal(
        v,
        at: at,
        freq: freq,
        vel: vel,
        ratios: tubeRatios,
        gains: [1, 0.46, 0.2, 0.08],
        decays: [decay, decay * 0.52, decay * 0.26, decay * 0.13],
        beat: 0.6 + v.rng() * 0.8,
        strike: ModalStrike(level: 0.22, type: .lowpass, cutoff: 2_600, t60: 0.006, color: .white),
        pan: pan,
        verb: verb,
        out: .clean
    )
}

/// A kick-like pitch drop for weight and impacts.
func thump(
    _ v: SoundVoice,
    at: Double,
    from: Double,
    to: Double,
    t60: Double,
    vel: Double,
    wave: Wave = .sine,
    pan: Double? = nil,
    verb: Double? = nil,
    echo: Double? = nil,
    out: SoundOutput = .main
) {
    var pitch = SoundAutomation()
    pitch.set(safe(from), at: at)
    pitch.target(safe(to), at: at, constant: max(0.006, t60 * 0.12))
    var amplitude = SoundAutomation()
    let end = percussive(&amplitude, at: at, peak: vel * v.velK, attack: 0.0015, t60: t60 * v.tailK)
    let range = frames(from: at, to: end + 0.05)
    var samples = SoundOscillator.render(wave, frequency: pitch.render(start: range.start, count: range.count))
    multiply(&samples, by: amplitude.render(start: range.start, count: range.count))
    v.route(SoundSignal(start: range.start, left: samples), pan: pan, verb: verb, echo: echo, out: out)
    v.stopAt(end)
}
