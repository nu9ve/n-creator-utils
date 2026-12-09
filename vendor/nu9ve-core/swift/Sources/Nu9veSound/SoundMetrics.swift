import Accelerate
import Foundation

/// Port of the part of `analysis.ts` the port is held to: the same measurements on the
/// same audio should read the same on both engines.
public struct SoundMetrics: Sendable {
    /// Max K-weighted momentary loudness over 100 ms windows (LUFS).
    public let loudness: Double
    public let truePeak: Double
    public let durationMs: Double
    public let centroid: Double
    public let correlation: Double
    /// Energy share below 150 Hz, 150–2k, 2k–6k and above 6 kHz.
    public let bands: [Double]

    /// Pads or cuts to `seconds` first, because the web measures fixed render windows.
    public static func measure(_ sound: RenderedSound, seconds: Double? = nil) -> SoundMetrics {
        var left = sound.left
        var right = sound.right
        let rate = SoundDSP.sampleRate
        if let seconds {
            let count = Int((seconds * rate).rounded(.up))
            if left.count < count {
                left += [Float](repeating: 0, count: count - left.count)
                right += [Float](repeating: 0, count: count - right.count)
            } else {
                left = Array(left[0..<count])
                right = Array(right[0..<count])
            }
        }
        let length = left.count

        let prefix = weightedPrefix(left, right)
        let loudnessPower = windowPowers(prefix, window: Int(rate * 0.1), hop: Int(rate * 0.01)).max() ?? 0
        let loudness = loudnessPower > 1e-12 ? -0.691 + 10 * log10(loudnessPower) : -120

        var mono = [Double](repeating: 0, count: length)
        for index in 0..<length {
            mono[index] = (Double(left[index]) + Double(right[index])) / 2
        }
        var raw = [Double](repeating: 0, count: length + 1)
        for index in 0..<length {
            raw[index + 1] = raw[index] + mono[index] * mono[index]
        }
        let hop = Int(rate * 0.005)
        let envelope = windowPowers(raw, window: Int(rate * 0.01), hop: hop).map { 10 * log10($0 + 1e-14) }
        let top = envelope.max() ?? -140
        let startIndex = envelope.firstIndex { $0 >= top - 40 }
        let floor = max(top - 45, -70)
        var endIndex = envelope.count - 1
        while endIndex > 0, envelope[endIndex] < floor {
            endIndex -= 1
        }
        let durationMs = startIndex.map { Double(endIndex - $0 + 2) * Double(hop) / rate * 1_000 } ?? 0

        let (centroid, bands) = spectrum(mono)

        var cross = 0.0
        var leftEnergy = 0.0
        var rightEnergy = 0.0
        for index in 0..<length {
            cross += Double(left[index]) * Double(right[index])
            leftEnergy += Double(left[index]) * Double(left[index])
            rightEnergy += Double(right[index]) * Double(right[index])
        }

        return SoundMetrics(
            loudness: loudness,
            truePeak: truePeak([left, right]),
            durationMs: durationMs,
            centroid: centroid,
            correlation: leftEnergy > 0 && rightEnergy > 0 ? cross / sqrt(leftEnergy * rightEnergy) : 1,
            bands: bands
        )
    }

    private static func weightedPrefix(_ left: [Float], _ right: [Float]) -> [Double] {
        let rate = SoundDSP.sampleRate
        var k = tan(.pi * 1_681.974450955533 / rate)
        let vh = pow(10, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        let shelfQ = 0.7071752369554196
        var a0 = 1 + k / shelfQ + k * k
        let shelf = (
            (vh + vb * k / shelfQ + k * k) / a0,
            2 * (k * k - vh) / a0,
            (vh - vb * k / shelfQ + k * k) / a0,
            2 * (k * k - 1) / a0,
            (1 - k / shelfQ + k * k) / a0
        )
        k = tan(.pi * 38.13547087602444 / rate)
        let highQ = 0.5003270373238773
        a0 = 1 + k / highQ + k * k
        let high = (1.0, -2.0, 1.0, 2 * (k * k - 1) / a0, (1 - k / highQ + k * k) / a0)

        var prefix = [Double](repeating: 0, count: left.count + 1)
        var power = [Double](repeating: 0, count: left.count)
        for channel in [left, right] {
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0, u1 = 0.0, u2 = 0.0, w1 = 0.0, w2 = 0.0
            for index in channel.indices {
                let x = Double(channel[index])
                let y = shelf.0 * x + shelf.1 * x1 + shelf.2 * x2 - shelf.3 * y1 - shelf.4 * y2
                x2 = x1; x1 = x; y2 = y1; y1 = y
                let w = high.0 * y + high.1 * u1 + high.2 * u2 - high.3 * w1 - high.4 * w2
                u2 = u1; u1 = y; w2 = w1; w1 = w
                power[index] += w * w
            }
        }
        for index in power.indices {
            prefix[index + 1] = prefix[index] + power[index]
        }
        return prefix
    }

    private static func windowPowers(_ prefix: [Double], window: Int, hop: Int) -> [Double] {
        let length = prefix.count - 1
        let size = min(window, max(1, length))
        var powers: [Double] = []
        var start = 0
        while start + size <= length {
            powers.append((prefix[start + size] - prefix[start]) / Double(size))
            start += hop
        }
        return powers.isEmpty ? [0] : powers
    }

    private static func truePeak(_ channels: [[Float]]) -> Double {
        let oversample = 4
        let tapsPerPhase = 12
        let taps = oversample * tapsPerPhase
        let center = Double(taps - 1) / 2
        let coefficients: [Double] = (0..<taps).map { index in
            let x = (Double(index) - center) / Double(oversample)
            let sinc = x == 0 ? 1 : sin(.pi * x) / (.pi * x)
            return sinc * (0.42 - 0.5 * cos(2 * .pi * Double(index) / Double(taps - 1)) + 0.08 * cos(4 * .pi * Double(index) / Double(taps - 1)))
        }
        var peak = 0.0
        for channel in channels {
            let samplePeak = Double(channel.reduce(0) { max($0, abs($1)) })
            peak = max(peak, samplePeak)
            let threshold = Float(samplePeak * 0.5)
            guard channel.count > tapsPerPhase else { continue }
            for index in tapsPerPhase..<channel.count {
                if abs(channel[index]) < threshold, abs(channel[index - 1]) < threshold { continue }
                for phase in 0..<oversample {
                    var sum = 0.0
                    for tap in 0..<tapsPerPhase {
                        sum += Double(channel[index - tap]) * coefficients[tap * oversample + phase]
                    }
                    peak = max(peak, abs(sum))
                }
            }
        }
        return peak > 1e-10 ? 20 * log10(peak) : -120
    }

    private static func spectrum(_ mono: [Double]) -> (Double, [Double]) {
        let frameSize = 2_048
        let log2Size = vDSP_Length(11)
        guard let setup = vDSP_create_fftsetupD(log2Size, FFTRadix(kFFTRadix2)) else { return (0, [0, 0, 0, 0]) }
        defer { vDSP_destroy_fftsetupD(setup) }
        let window: [Double] = (0..<frameSize).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(frameSize)) }
        var energy = [Double](repeating: 0, count: frameSize / 2)
        var start = 0
        while start + frameSize <= max(mono.count, frameSize) {
            var real = [Double](repeating: 0, count: frameSize)
            var imag = [Double](repeating: 0, count: frameSize)
            for index in 0..<frameSize where start + index < mono.count {
                real[index] = mono[start + index] * window[index]
            }
            real.withUnsafeMutableBufferPointer { realPointer in
                imag.withUnsafeMutableBufferPointer { imagPointer in
                    guard let realBase = realPointer.baseAddress, let imagBase = imagPointer.baseAddress else { return }
                    var split = DSPDoubleSplitComplex(realp: realBase, imagp: imagBase)
                    vDSP_fft_zipD(setup, &split, 1, log2Size, FFTDirection(FFT_FORWARD))
                }
            }
            for bin in 0..<(frameSize / 2) {
                energy[bin] += real[bin] * real[bin] + imag[bin] * imag[bin]
            }
            start += frameSize / 2
        }
        let binHz = SoundDSP.sampleRate / Double(frameSize)
        var total = 0.0
        var weighted = 0.0
        var bands = [0.0, 0.0, 0.0, 0.0]
        for bin in 1..<energy.count {
            let frequency = Double(bin) * binHz
            total += energy[bin]
            weighted += energy[bin] * frequency
            bands[frequency < 150 ? 0 : frequency < 2_000 ? 1 : frequency < 6_000 ? 2 : 3] += energy[bin]
        }
        return (total > 0 ? weighted / total : 0, bands.map { total > 0 ? $0 / total : 0 })
    }
}
