import Accelerate
import Foundation
import Synchronization

// Port of `packages/lib/src/audio/engine/dsp.ts`. Noise, curves and impulses come from the
// same seeded generators, so they match the web sample by sample.

enum SoundDSP {
    static let sampleRate = 48_000.0
    static let tableSize = 4_096

    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(high, max(low, value))
    }

    static func dbToGain(_ db: Double) -> Double {
        pow(10, db / 20)
    }

    /// `Math.round`: halves go up, also for negatives.
    static func round(_ value: Double) -> Double {
        (value + 0.5).rounded(.down)
    }

    static func hash(_ value: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for unit in value.utf16 {
            hash ^= UInt32(unit)
            hash = hash &* 16_777_619
        }
        return hash
    }

    static func noteHz(_ name: String) -> Double {
        let offsets: [Character: Int] = ["C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2]
        var characters = Array(name)
        let octave = Int(String(characters.removeLast())) ?? 4
        let letter = offsets[characters[0]] ?? 0
        let accidental = characters.count > 1 ? (characters[1] == "#" ? 1 : -1) : 0
        return 440 * pow(2, Double(letter + accidental + (octave - 4) * 12) / 12)
    }
}

/// mulberry32: small, fast and the same generator as the web's.
final class SeededRandom {
    private var state: UInt32

    init(seed: UInt32) {
        state = seed
    }

    func next() -> Double {
        state = state &+ 0x6D2B_79F5
        var result = state
        result = (result ^ (result >> 15)) &* (result | 1)
        result ^= result &+ ((result ^ (result >> 7)) &* (result | 61))
        return Double(result ^ (result >> 14)) / 4_294_967_296
    }
}

// MARK: - Noise

enum NoiseColor: String, Sendable {
    case white, pink, brown, lfsr
}

enum SoundNoise {
    static let seconds = 2.0
    private static let cache = Mutex<[NoiseColor: [Float]]>([:])

    static func samples(_ color: NoiseColor) -> [Float] {
        if let cached = cache.withLock({ $0[color] }) { return cached }
        let built = build(color)
        cache.withLock { $0[color] = built }
        return built
    }

    private static func build(_ color: NoiseColor) -> [Float] {
        let length = Int(SoundDSP.sampleRate * seconds)
        var data = [Float](repeating: 0, count: length)
        let random = SeededRandom(seed: SoundDSP.hash("noise:\(color.rawValue)"))

        switch color {
        case .white:
            for index in 0..<length {
                data[index] = Float(random.next() * 2 - 1)
            }
        case .pink:
            // Paul Kellet's refined filter: -3 dB/oct, the colour of real air.
            var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0
            for index in 0..<length {
                let white = random.next() * 2 - 1
                b0 = 0.99886 * b0 + white * 0.0555179
                b1 = 0.99332 * b1 + white * 0.0750759
                b2 = 0.969 * b2 + white * 0.153852
                b3 = 0.8665 * b3 + white * 0.3104856
                b4 = 0.55 * b4 + white * 0.5329522
                b5 = -0.7616 * b5 - white * 0.016898
                let sum = b0 + b1 + b2 + b3 + b4 + b5 + b6
                data[index] = Float((sum + white * 0.5362) * 0.11)
                b6 = white * 0.115926
            }
        case .brown:
            var last = 0.0
            for index in 0..<length {
                last = (last + 0.02 * (random.next() * 2 - 1)) / 1.02
                data[index] = Float(last * 3.5)
            }
        case .lfsr:
            // 2A03-style short-mode LFSR: a 93-step metallic loop.
            var register = 1
            let hold = max(1, Int(SoundDSP.round(SoundDSP.sampleRate / 8_000)))
            var value: Float = 1
            for index in 0..<length {
                if index % hold == 0 {
                    let feedback = (register ^ (register >> 6)) & 1
                    register = (register >> 1) | (feedback << 14)
                    value = register & 1 == 1 ? 0.8 : -0.8
                }
                data[index] = value
            }
        }
        return data
    }

    /// A looping read that starts at a seeded offset, so repeats do not phase-lock.
    static func read(_ color: NoiseColor, offsetSeconds: Double, rate: Double, count: Int) -> [Float] {
        let source = samples(color)
        var output = [Float](repeating: 0, count: count)
        let length = source.count
        var position = offsetSeconds * SoundDSP.sampleRate
        source.withUnsafeBufferPointer { input in
            output.withUnsafeMutableBufferPointer { out in
                for index in 0..<count {
                    let whole = Int(position)
                    let fraction = Float(position - Double(whole))
                    let first = input[whole % length]
                    let second = input[(whole + 1) % length]
                    out[index] = first + (second - first) * fraction
                    position += rate
                    if position >= Double(length) { position -= Double(length) }
                }
            }
        }
        return output
    }
}

// MARK: - Waves

enum Wave: String, Sendable {
    case sine, square, sawtooth, triangle
    case pulse12, pulse25, nesTriangle, organ, flute, reed
}

/// Band-limited wavetables, three per octave, normalized to a peak of 1 like a
/// `PeriodicWave`: an oscillator picks the table with the partials that fit its pitch.
struct SoundWavetable: Sendable {
    let partials: [Int]
    let tables: [[Float]]

    private static let cache = Mutex<[Wave: SoundWavetable]>([:])
    private nonisolated(unsafe) static let setup = vDSP_create_fftsetupD(12, FFTRadix(kFFTRadix2))

    static func table(for wave: Wave) -> SoundWavetable {
        if let cached = cache.withLock({ $0[wave] }) { return cached }
        let built = build(wave)
        cache.withLock { $0[wave] = built }
        return built
    }

    func index(for frequency: Float) -> Int {
        let allowed = SoundDSP.sampleRate / 2 / Double(max(abs(frequency), 1))
        for (index, count) in partials.enumerated() where Double(count) <= allowed {
            return index
        }
        return partials.count - 1
    }

    private static func coefficients(_ wave: Wave) -> (real: [Double], imag: [Double]) {
        let half = tableSize / 2
        switch wave {
        case .sine:
            return ([0, 0], [0, 1])
        case .square:
            var imag = [Double](repeating: 0, count: half)
            for harmonic in stride(from: 1, to: half, by: 2) {
                imag[harmonic] = 4 / (Double(harmonic) * .pi)
            }
            return ([Double](repeating: 0, count: half), imag)
        case .sawtooth:
            var imag = [Double](repeating: 0, count: half)
            for harmonic in 1..<half {
                imag[harmonic] = (harmonic % 2 == 1 ? 1 : -1) * 2 / (Double(harmonic) * .pi)
            }
            return ([Double](repeating: 0, count: half), imag)
        case .triangle:
            var imag = [Double](repeating: 0, count: half)
            for harmonic in stride(from: 1, to: half, by: 2) {
                let sign: Double = (harmonic - 1) / 2 % 2 == 0 ? 1 : -1
                imag[harmonic] = sign * 8 / pow(Double(harmonic) * .pi, 2)
            }
            return ([Double](repeating: 0, count: half), imag)
        case .pulse12, .pulse25:
            let duty = wave == .pulse12 ? 0.125 : 0.25
            var real = [Double](repeating: 0, count: 65)
            for harmonic in 1...64 {
                real[harmonic] = (2 / (Double(harmonic) * .pi)) * sin(Double(harmonic) * .pi * duty)
            }
            return (real, [Double](repeating: 0, count: 65))
        case .nesTriangle:
            // 32 quantised steps: the triangle channel's gritty staircase.
            let size = 512
            let samples: [Double] = (0..<size).map { index in
                let phase = Double(index) / Double(size)
                let triangle = phase < 0.5 ? phase * 4 - 1 : 3 - phase * 4
                return SoundDSP.round(((triangle + 1) / 2) * 15) / 7.5 - 1
            }
            var real = [Double](repeating: 0, count: 49)
            var imag = [Double](repeating: 0, count: 49)
            for harmonic in 1...48 {
                var cosine = 0.0
                var sine = 0.0
                for index in 0..<size {
                    let phase = 2 * Double.pi * Double(harmonic * index) / Double(size)
                    cosine += samples[index] * cos(phase)
                    sine += samples[index] * sin(phase)
                }
                real[harmonic] = 2 * cosine / Double(size)
                imag[harmonic] = 2 * sine / Double(size)
            }
            return (real, imag)
        case .organ, .flute, .reed:
            let list: [(Int, Double)]
            switch wave {
            // Fundamental = 16'. Drawbars 16' 8' 5⅓' 4' 2⅔' 2'.
            case .organ: list = [(1, 0.72), (2, 1), (3, 0.46), (4, 0.58), (6, 0.26), (8, 0.3)]
            case .flute: list = [(1, 1), (2, 0.21), (3, 0.075), (4, 0.028), (5, 0.012)]
            default: list = [(1, 1), (3, 0.42), (5, 0.2), (7, 0.1), (9, 0.05)]
            }
            let size = (list.map(\.0).max() ?? 1) + 1
            var imag = [Double](repeating: 0, count: size)
            for (harmonic, amplitude) in list {
                imag[harmonic] = amplitude
            }
            return ([Double](repeating: 0, count: size), imag)
        }
    }

    private static var tableSize: Int { SoundDSP.tableSize }

    private static func build(_ wave: Wave) -> SoundWavetable {
        let (real, imag) = coefficients(wave)
        let top = real.count - 1
        var counts: [Int] = []
        var exact = Double(top)
        while exact >= 1 {
            let count = Int(exact.rounded())
            if counts.last != count { counts.append(count) }
            exact /= pow(2, 1.0 / 3)
        }
        if counts.last != 1 { counts.append(1) }

        var scale = 1.0
        var tables: [[Float]] = []
        for (position, count) in counts.enumerated() {
            let samples = synthesize(real: real, imag: imag, partials: count)
            if position == 0 {
                let peak = samples.reduce(0) { max($0, abs($1)) }
                scale = peak > 0 ? 1 / peak : 1
            }
            tables.append(samples.map { Float($0 * scale) })
        }
        return SoundWavetable(partials: counts, tables: tables)
    }

    /// x[n] = Σ real·cos + imag·sin, through an inverse FFT.
    private static func synthesize(real: [Double], imag: [Double], partials: Int) -> [Double] {
        let size = tableSize
        var re = [Double](repeating: 0, count: size)
        var im = [Double](repeating: 0, count: size)
        for harmonic in 1...partials where harmonic < size / 2 {
            re[harmonic] = real[harmonic]
            im[harmonic] = -imag[harmonic]
        }
        guard let setup else { return re }
        re.withUnsafeMutableBufferPointer { rePointer in
            im.withUnsafeMutableBufferPointer { imPointer in
                guard let reBase = rePointer.baseAddress, let imBase = imPointer.baseAddress else { return }
                var split = DSPDoubleSplitComplex(realp: reBase, imagp: imBase)
                vDSP_fft_zipD(setup, &split, 1, 12, FFTDirection(FFT_INVERSE))
            }
        }
        return re
    }
}

enum SoundOscillator {
    /// Renders a wave from a per-sample frequency, starting at phase 0 like an `OscillatorNode`.
    static func render(_ wave: Wave, frequency: [Float]) -> [Float] {
        let set = SoundWavetable.table(for: wave)
        let count = frequency.count
        var output = [Float](repeating: 0, count: count)
        guard count > 0 else { return output }
        let size = SoundDSP.tableSize
        let mask = size - 1
        var phase = 0.0
        var table = set.tables[set.index(for: frequency[0])]
        frequency.withUnsafeBufferPointer { frequencies in
            output.withUnsafeMutableBufferPointer { out in
                for index in 0..<count {
                    if index & 31 == 0, wave != .sine {
                        table = set.tables[set.index(for: frequencies[index])]
                    }
                    let position = phase * Double(size)
                    let whole = Int(position)
                    let fraction = Float(position - Double(whole))
                    let first = table[whole & mask]
                    let second = table[(whole + 1) & mask]
                    out[index] = first + (second - first) * fraction
                    phase += Double(frequencies[index]) / SoundDSP.sampleRate
                    phase -= phase.rounded(.down)
                }
            }
        }
        return output
    }
}

// MARK: - Automation

/// An `AudioParam` timeline: the same events and the same curves, rendered to samples.
struct SoundAutomation {
    private enum Kind {
        case set, linear, exponential
        case target(constant: Double)
    }

    private struct Event {
        let time: Double
        let value: Double
        let kind: Kind
    }

    private var events: [Event] = []
    private let initial: Double

    init(_ initial: Double = 0) {
        self.initial = initial
    }

    /// Later events at the same time win, as on the web.
    private mutating func insert(_ event: Event) {
        let index = events.firstIndex { $0.time > event.time } ?? events.count
        events.insert(event, at: index)
    }

    mutating func set(_ value: Double, at time: Double) {
        insert(Event(time: time, value: value, kind: .set))
    }

    mutating func linear(to value: Double, at time: Double) {
        insert(Event(time: time, value: value, kind: .linear))
    }

    mutating func exponential(to value: Double, at time: Double) {
        insert(Event(time: time, value: value, kind: .exponential))
    }

    mutating func target(_ value: Double, at time: Double, constant: Double) {
        insert(Event(time: time, value: value, kind: .target(constant: constant)))
    }

    var isConstant: Bool { events.isEmpty }

    func render(start: Int, count: Int) -> [Float] {
        var output = [Float](repeating: Float(initial), count: count)
        guard !events.isEmpty, count > 0 else { return output }
        let rate = SoundDSP.sampleRate
        let end = start + count
        var current = initial

        output.withUnsafeMutableBufferPointer { out in
            for (position, event) in events.enumerated() {
                let next = position + 1 < events.count ? events[position + 1] : nil
                let from = Int((event.time * rate).rounded(.up))
                let until = next.map { Int(($0.time * rate).rounded(.up)) } ?? Int.max
                let first = max(from, start)
                let last = min(until, end)

                if case .target = event.kind {} else { current = event.value }
                let origin = current

                switch (event.kind, next?.kind) {
                case (.target(let constant), _):
                    let step = exp(-1 / (constant * rate))
                    var distance = (origin - event.value) * exp(-(Double(first) / rate - event.time) / constant)
                    if first < last {
                        for frame in first..<last {
                            out[frame - start] = Float(event.value + distance)
                            distance *= step
                        }
                    }
                    if let next {
                        current = event.value + (origin - event.value) * exp(-(next.time - event.time) / constant)
                    }
                case (_, .linear):
                    guard let next else { break }
                    let span = next.time - event.time
                    if first < last {
                        for frame in first..<last {
                            let progress = (Double(frame) / rate - event.time) / max(span, 1e-9)
                            out[frame - start] = Float(origin + (next.value - origin) * progress)
                        }
                    }
                case (_, .exponential):
                    guard let next else { break }
                    let span = next.time - event.time
                    let ratio = next.value / origin
                    if first < last {
                        for frame in first..<last {
                            let progress = (Double(frame) / rate - event.time) / max(span, 1e-9)
                            out[frame - start] = Float(origin * pow(ratio, progress))
                        }
                    }
                default:
                    if first < last {
                        for frame in first..<last {
                            out[frame - start] = Float(origin)
                        }
                    }
                }
            }
        }
        return output
    }
}

// MARK: - Biquads

enum BiquadType: Sendable {
    case lowpass, highpass, bandpass, lowshelf, highshelf, peaking
}

/// The Web Audio formulas. Q is in dB for low and high pass, linear for the rest.
struct SoundBiquad {
    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    private let type: BiquadType
    private let q: Double
    private let gain: Double

    init(_ type: BiquadType, frequency: Double, q: Double = 1, gain: Double = 0) {
        self.type = type
        self.q = q
        self.gain = gain
        update(frequency: frequency)
    }

    mutating func update(frequency: Double) {
        let omega = 2 * Double.pi * SoundDSP.clamp(frequency, 1, 23_900) / SoundDSP.sampleRate
        let sine = sin(omega)
        let cosine = cos(omega)
        let a = pow(10, gain / 40)
        var n0 = 1.0, n1 = 0.0, n2 = 0.0, d0 = 1.0, d1 = 0.0, d2 = 0.0

        switch type {
        case .lowpass:
            let alpha = sine / (2 * pow(10, q / 20))
            n0 = (1 - cosine) / 2; n1 = 1 - cosine; n2 = n0
            d0 = 1 + alpha; d1 = -2 * cosine; d2 = 1 - alpha
        case .highpass:
            let alpha = sine / (2 * pow(10, q / 20))
            n0 = (1 + cosine) / 2; n1 = -(1 + cosine); n2 = n0
            d0 = 1 + alpha; d1 = -2 * cosine; d2 = 1 - alpha
        case .bandpass:
            let alpha = sine / (2 * q)
            n0 = alpha; n1 = 0; n2 = -alpha
            d0 = 1 + alpha; d1 = -2 * cosine; d2 = 1 - alpha
        case .peaking:
            let alpha = sine / (2 * q)
            n0 = 1 + alpha * a; n1 = -2 * cosine; n2 = 1 - alpha * a
            d0 = 1 + alpha / a; d1 = -2 * cosine; d2 = 1 - alpha / a
        case .lowshelf:
            let shelf = 2 * sqrt(a) * sine / 2 * 2.0.squareRoot()
            n0 = a * ((a + 1) - (a - 1) * cosine + shelf)
            n1 = 2 * a * ((a - 1) - (a + 1) * cosine)
            n2 = a * ((a + 1) - (a - 1) * cosine - shelf)
            d0 = (a + 1) + (a - 1) * cosine + shelf
            d1 = -2 * ((a - 1) + (a + 1) * cosine)
            d2 = (a + 1) + (a - 1) * cosine - shelf
        case .highshelf:
            let shelf = 2 * sqrt(a) * sine / 2 * 2.0.squareRoot()
            n0 = a * ((a + 1) + (a - 1) * cosine + shelf)
            n1 = -2 * a * ((a - 1) + (a + 1) * cosine)
            n2 = a * ((a + 1) + (a - 1) * cosine - shelf)
            d0 = (a + 1) - (a - 1) * cosine + shelf
            d1 = 2 * ((a - 1) - (a + 1) * cosine)
            d2 = (a + 1) - (a - 1) * cosine - shelf
        }
        b0 = n0 / d0; b1 = n1 / d0; b2 = n2 / d0
        a1 = d1 / d0; a2 = d2 / d0
    }

    @inline(__always)
    mutating func process(_ input: Double) -> Double {
        let output = b0 * input + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = input
        y2 = y1; y1 = output
        return output
    }

    mutating func process(_ samples: inout [Float]) {
        samples.withUnsafeMutableBufferPointer { buffer in
            for index in buffer.indices {
                buffer[index] = Float(process(Double(buffer[index])))
            }
        }
    }

    /// With a moving cutoff the coefficients follow it every few samples.
    mutating func process(_ samples: inout [Float], frequency: [Float]) {
        samples.withUnsafeMutableBufferPointer { buffer in
            frequency.withUnsafeBufferPointer { frequencies in
                for index in buffer.indices {
                    if index & 7 == 0 { update(frequency: Double(frequencies[index])) }
                    buffer[index] = Float(process(Double(buffer[index])))
                }
            }
        }
    }
}

// MARK: - Impulse responses and convolution

struct ReverbSpec: Sendable {
    let seconds: Double
    let predelay: Double
    let brightness: Double
    let early: Double
    let `return`: Double
}

enum SoundConvolution {
    private nonisolated(unsafe) static let setup = vDSP_create_fftsetup(21, FFTRadix(kFFTRadix2))
    private static let impulses = Mutex<[String: (left: [Float], right: [Float])]>([:])
    private static let spectra = Mutex<[String: (real: [Float], imag: [Float])]>([:])

    /// Decorrelated stereo noise whose highs die first, sparse early reflections and a
    /// pre-delay, normalized as a `ConvolverNode` does.
    private static func impulse(_ spec: ReverbSpec, seedKey: String) -> (left: [Float], right: [Float]) {
        if let cached = impulses.withLock({ $0[seedKey] }) { return cached }
        let rate = SoundDSP.sampleRate
        let length = Int(rate * (spec.seconds + spec.predelay))
        let predelay = Int(spec.predelay * rate)
        let decay = log(1_000) / (spec.seconds * rate)
        let startCutoff = 3_500 + spec.brightness * 12_500
        let endCutoff = 500 + spec.brightness * 3_500

        func channel(_ index: Int) -> [Float] {
            var data = [Float](repeating: 0, count: length)
            let random = SeededRandom(seed: SoundDSP.hash("\(seedKey):\(index)"))
            var lowpassed = 0.0
            for sample in predelay..<length {
                let progress = Double(sample - predelay) / Double(max(1, length - predelay))
                let cutoff = startCutoff * pow(endCutoff / startCutoff, progress)
                let coefficient = 1 - exp(-2 * Double.pi * cutoff / rate)
                lowpassed += coefficient * ((random.next() * 2 - 1) - lowpassed)
                let onset = min(1, Double(sample - predelay) / (0.012 * rate))
                data[sample] = Float(lowpassed * exp(-decay * Double(sample - predelay)) * onset)
            }
            let reflections = Int(SoundDSP.round(2 + spec.early * 10))
            for reflection in 0..<reflections {
                let time = spec.predelay * 0.4 + random.next() * (0.012 + spec.early * 0.05)
                let position = Int(time * rate)
                if position < length {
                    let sign: Double = random.next() < 0.5 ? -1 : 1
                    data[position] += Float(sign * (0.5 + spec.early * 0.6) * (1 - Double(reflection) / Double(reflections + 2)))
                }
            }
            return data
        }

        var left = channel(0)
        var right = channel(1)
        var scale = normalization(left: left, right: right)
        vDSP_vsmul(left, 1, &scale, &left, 1, vDSP_Length(length))
        vDSP_vsmul(right, 1, &scale, &right, 1, vDSP_Length(length))
        let result = (left: left, right: right)
        impulses.withLock { $0[seedKey] = result }
        return result
    }

    /// `ConvolverNode.normalize`, from the Web Audio specification.
    private static func normalization(left: [Float], right: [Float]) -> Float {
        var power = 0.0
        for sample in left { power += Double(sample) * Double(sample) }
        for sample in right { power += Double(sample) * Double(sample) }
        power = sqrt(power / Double(2 * left.count))
        if !power.isFinite || power < 0.000125 { power = 0.000125 }
        return Float((1 / power) * 0.00125 * (44_100 / SoundDSP.sampleRate))
    }

    private static func withSplit(
        _ real: inout [Float],
        _ imag: inout [Float],
        _ body: (inout DSPSplitComplex) -> Void
    ) {
        real.withUnsafeMutableBufferPointer { realPointer in
            imag.withUnsafeMutableBufferPointer { imagPointer in
                guard let realBase = realPointer.baseAddress, let imagBase = imagPointer.baseAddress else { return }
                var split = DSPSplitComplex(realp: realBase, imagp: imagBase)
                body(&split)
            }
        }
    }

    private static func forward(_ samples: [Float], log2Size: Int) -> (real: [Float], imag: [Float]) {
        let size = 1 << log2Size
        var real = [Float](repeating: 0, count: size / 2)
        var imag = [Float](repeating: 0, count: size / 2)
        guard let setup else { return (real, imag) }
        for index in 0..<min(samples.count, size) {
            if index % 2 == 0 { real[index / 2] = samples[index] } else { imag[index / 2] = samples[index] }
        }
        withSplit(&real, &imag) { split in
            vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2Size), FFTDirection(FFT_FORWARD))
        }
        return (real, imag)
    }

    private static func spectrum(_ samples: [Float], key: String, log2Size: Int) -> (real: [Float], imag: [Float]) {
        let cacheKey = "\(key):\(log2Size)"
        if let cached = spectra.withLock({ $0[cacheKey] }) { return cached }
        let result = forward(samples, log2Size: log2Size)
        spectra.withLock { $0[cacheKey] = result }
        return result
    }

    private static func convolve(_ input: [Float], impulse: [Float], key: String) -> [Float] {
        guard let setup else { return [] }
        let total = input.count + impulse.count
        let log2Size = Int(ceil(log2(Double(total))))
        let size = 1 << log2Size
        let halfSize = size / 2
        var (real, imag) = forward(input, log2Size: log2Size)
        let response = spectrum(impulse, key: key, log2Size: log2Size)

        // Element 0 packs DC and Nyquist, which multiply on their own.
        let dc = real[0] * response.real[0]
        let nyquist = imag[0] * response.imag[0]
        for index in 1..<halfSize {
            let re = real[index] * response.real[index] - imag[index] * response.imag[index]
            let im = real[index] * response.imag[index] + imag[index] * response.real[index]
            real[index] = re
            imag[index] = im
        }
        real[0] = dc
        imag[0] = nyquist

        withSplit(&real, &imag) { split in
            vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2Size), FFTDirection(FFT_INVERSE))
        }
        let scale = 1 / Float(4 * size)
        var output = [Float](repeating: 0, count: total)
        for index in 0..<total {
            let value = index % 2 == 0 ? real[index / 2] : imag[index / 2]
            output[index] = value * scale
        }
        return output
    }

    static func reverb(left: [Float], right: [Float], spec: ReverbSpec, seedKey: String) -> (left: [Float], right: [Float]) {
        let response = impulse(spec, seedKey: seedKey)
        return (
            convolve(left, impulse: response.left, key: "\(seedKey):L"),
            convolve(right, impulse: response.right, key: "\(seedKey):R")
        )
    }

    /// Builds the theme's caches, so its first sound with a tail is not late.
    static func prepare(spec: ReverbSpec, seedKey: String) {
        _ = impulse(spec, seedKey: seedKey)
    }
}
