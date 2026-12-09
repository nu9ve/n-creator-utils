import AVFoundation
import os
import Foundation
import Synchronization

/// Mixes finished voices on the audio thread. A voice can start from any thread, a stolen
/// one fades instead of clicking, and each keeps its own gain and place in the stereo field.
final class SoundMixer: @unchecked Sendable {
    private struct Slot {
        var samples: UnsafeMutablePointer<Float>?
        var frames = 0
        var position = 0
        var left: Float = 1
        var right: Float = 1
        var fade: Float = 1
        var fadeStep: Float = 0
        var action: SoundGesture?
        var startedAt = 0
    }

    private static let capacity = 24
    /// 12 ms, like the web's release of a stolen voice.
    private static let fadeFrames: Float = 576

    private let lock = Mutex(())
    private let slots = UnsafeMutablePointer<Slot>.allocate(capacity: SoundMixer.capacity)
    private var clock = 0

    init() {
        slots.initialize(repeating: Slot(), count: Self.capacity)
    }

    deinit {
        for index in 0..<Self.capacity {
            slots[index].samples?.deallocate()
        }
        slots.deallocate()
    }

    func start(_ sound: RenderedSound, action: SoundGesture, gain: Float, placement: Double, cap: Int) {
        // Copied here, because the audio thread can never release an array.
        let storage = UnsafeMutablePointer<Float>.allocate(capacity: sound.frames * 2)
        sound.left.withUnsafeBufferPointer { storage.update(from: $0.baseAddress!, count: sound.frames) }
        sound.right.withUnsafeBufferPointer { (storage + sound.frames).update(from: $0.baseAddress!, count: sound.frames) }

        // Equal power, normalized so the center keeps its calibrated level.
        let angle = (SoundDSP.clamp(placement, -1, 1) + 1) * .pi / 4
        let left = Float(cos(angle) * 2.0.squareRoot()) * gain
        let right = Float(sin(angle) * 2.0.squareRoot()) * gain

        var finished: [UnsafeMutablePointer<Float>] = []
        lock.withLock { _ in
            clock += 1
            var free: Int?
            var sameAction: [Int] = []
            var oldest = 0
            for index in 0..<Self.capacity {
                if slots[index].samples != nil, slots[index].position >= slots[index].frames {
                    if let samples = slots[index].samples { finished.append(samples) }
                    slots[index] = Slot()
                }
                if slots[index].samples == nil {
                    if free == nil { free = index }
                    continue
                }
                if slots[index].action == action, slots[index].fadeStep == 0 { sameAction.append(index) }
                if slots[index].startedAt < slots[oldest].startedAt { oldest = index }
            }
            if sameAction.count >= cap, let steal = sameAction.min(by: { slots[$0].startedAt < slots[$1].startedAt }) {
                slots[steal].fadeStep = 1 / Self.fadeFrames
            }
            guard let target = free else {
                // Every slot busy: the new voice replaces the oldest at once.
                if let samples = slots[oldest].samples { finished.append(samples) }
                slots[oldest] = voice(storage, sound.frames, left, right, action)
                return
            }
            slots[target] = voice(storage, sound.frames, left, right, action)
        }
        for samples in finished {
            samples.deallocate()
        }
    }

    private func voice(_ storage: UnsafeMutablePointer<Float>, _ frames: Int, _ left: Float, _ right: Float, _ action: SoundGesture) -> Slot {
        Slot(samples: storage, frames: frames, left: left, right: right, action: action, startedAt: clock)
    }

    /// A node for the audio thread, built outside any actor so its block is not isolated.
    func makeNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { [self] _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard buffers.count >= 2,
                  let outLeft = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let outRight = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let count = Int(frameCount)
            outLeft.update(repeating: 0, count: count)
            outRight.update(repeating: 0, count: count)
            render(outLeft, outRight, count)
            return noErr
        }
    }

    private func render(_ outLeft: UnsafeMutablePointer<Float>, _ outRight: UnsafeMutablePointer<Float>, _ count: Int) {
        lock.withLock { _ in
            for index in 0..<Self.capacity {
                guard let samples = slots[index].samples else { continue }
                var slot = slots[index]
                let frames = slot.frames
                let left = samples
                let right = samples + frames
                var frame = 0
                while frame < count, slot.position < frames {
                    if slot.fadeStep != 0 {
                        slot.fade -= slot.fadeStep
                        if slot.fade <= 0 {
                            slot.position = frames
                            break
                        }
                    }
                    outLeft[frame] += left[slot.position] * slot.left * slot.fade
                    outRight[frame] += right[slot.position] * slot.right * slot.fade
                    slot.position += 1
                    frame += 1
                }
                slots[index] = slot
            }
        }
    }
}

/// The takes rendered ahead, shared with the rendering queue.
private final class TakeShelf: Sendable {
    let takes = Mutex<[SoundPlayer.TakeKey: RenderedSound]>([:])
}

/// Plays the native engine with the web's realtime rules, and with what a live synth adds:
/// variants never run out, each take is a slightly different performance, repeats soften,
/// and a sound comes from where it happened.
///
/// The next take of each gesture is rendered ahead of time, so a click starts at once.
@MainActor
public final class SoundPlayer {
    /// One interaction. All of it is optional: a bare `play` is the web's default.
    public struct Expression: Sendable {
        public var hint: SoundHint
        /// Where it happened: -1 is the far left of the window and 1 the far right.
        public var placement: Double
        /// 0...1 over the default strength, for gestures that come with a real force.
        public var intensity: Double?
        /// The gain over the calibrated level: the settings' volume and mix (nu9ve-sound-v1 §7). 1 plays as calibrated.
        public var level: Float

        public init(hint: SoundHint = SoundHint(), placement: Double = 0, intensity: Double? = nil, level: Float = 1) {
            self.hint = hint
            self.placement = placement
            self.intensity = intensity
            self.level = level
        }
    }

    fileprivate struct TakeKey: Hashable, Sendable {
        let theme: SoundTheme
        let action: SoundGesture
        let direction: Int
    }

    /// Milliseconds, from `MIN_RETRIGGER_MS` in the web engine.
    private static let minimumRetrigger: [SoundGesture: Double] = [
        .hover: 32, .focus: 55, .select: 18, .tab: 18, .nav: 18,
        .toggleOn: 18, .toggleOff: 18, .popupOpen: 30, .popupClose: 30, .send: 40
    ]
    /// From `MAX_VOICES_PER_ACTION`; anything else allows three.
    private static let maximumVoices: [SoundGesture: Int] = [
        .hover: 3, .focus: 2, .select: 4, .tab: 3, .nav: 3, .toggleOn: 2, .toggleOff: 2,
        .expand: 2, .collapse: 2, .popupOpen: 2, .popupClose: 2, .send: 2
    ]
    /// How long a run of repeats softens: a pointer sweeping a list should not hammer.
    private static let streakWindow = 0.28
    private static let streakFloor: Float = 0.62
    /// The engine sleeps when idle, so a quiet app does not keep the audio hardware awake.
    private static let idleSeconds: Duration = .seconds(20)

    public var volume: Float = 1 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    private let engine = AVAudioEngine()
    private let mixer = SoundMixer()
    private let queue = DispatchQueue(label: "xyz.nu9ve.sound", qos: .userInteractive)
    private let shelf = TakeShelf()
    private var isConnected = false
    private var lastTrigger: [SoundGesture: Date] = [:]
    private var streak: [SoundGesture: Int] = [:]
    private var variants: [TakeKey: Int] = [:]
    private var idleTask: Task<Void, Never>?
    private var preparedTheme: SoundTheme?

    public init() {}

    /// Renders ahead what will play often, so the first click is not late either.
    public func prepare(theme: SoundTheme, actions: [SoundGesture]) {
        guard preparedTheme != theme else { return }
        preparedTheme = theme
        shelf.takes.withLock { $0.removeAll() }
        queue.async { SoundEngine.prepare(theme: theme) }
        for action in actions {
            renderNext(TakeKey(theme: theme, action: action, direction: 0))
        }
    }

    public func play(_ action: SoundGesture, theme: SoundTheme, expression: Expression = Expression(), now: Date = Date()) {
        if let minimum = Self.minimumRetrigger[action],
           let last = lastTrigger[action],
           now.timeIntervalSince(last) * 1_000 < minimum {
            return
        }
        let gain = streakGain(action, now: now) * max(0, expression.level)
        lastTrigger[action] = now
        guard prepareEngine() else { return }

        let cap = Self.maximumVoices[action, default: 3]
        let key = TakeKey(theme: theme, action: action, direction: expression.hint.direction)
        let isPlain = expression.hint.durationMs == nil && expression.hint.pan == nil && expression.intensity == nil
        if isPlain, let take = shelf.takes.withLock({ $0.removeValue(forKey: key) }) {
            mixer.start(take, action: action, gain: gain, placement: expression.placement, cap: cap)
            renderNext(key)
            return
        }

        // A performance nobody could render ahead: its length or force is only known now.
        let variant = nextVariant(key)
        let controls = takeControls(key, variant: variant, intensity: expression.intensity)
        let mixer = mixer
        let placement = expression.placement
        let hint = expression.hint
        queue.async {
            let take = SoundEngine.render(action, theme: theme, variant: variant, controls: controls, hint: hint)
            mixer.start(take, action: action, gain: gain, placement: placement, cap: cap)
        }
        if isPlain { renderNext(key) }
    }

    private func renderNext(_ key: TakeKey) {
        let variant = nextVariant(key)
        let controls = takeControls(key, variant: variant, intensity: nil)
        queue.async { [shelf] in
            let take = SoundEngine.render(
                key.action,
                theme: key.theme,
                variant: variant,
                controls: controls,
                hint: SoundHint(direction: key.direction)
            )
            shelf.takes.withLock { $0[key] = take }
        }
    }

    private func nextVariant(_ key: TakeKey) -> Int {
        let variant = variants[key, default: -1] + 1
        variants[key] = variant
        return variant
    }

    /// No two takes are played with the exact same hand: seeded, so a variant stays the
    /// same object, and small enough to stay inside the level the gesture was calibrated to.
    private func takeControls(_ key: TakeKey, variant: Int, intensity: Double?) -> SoundControls {
        let random = SeededRandom(seed: SoundDSP.hash("\(key.action.rawValue):take:\(variant)"))
        var controls = SoundControls()
        controls.intensity += (random.next() - 0.5) * 0.08
        controls.brightness += (random.next() - 0.5) * 0.14
        controls.tail += (random.next() - 0.5) * 0.06
        if let intensity {
            controls.intensity = 0.45 + SoundDSP.clamp(intensity, 0, 1) * 0.55
        }
        return controls
    }

    private func streakGain(_ action: SoundGesture, now: Date) -> Float {
        guard Self.minimumRetrigger[action] != nil else { return 1 }
        let isRepeat = lastTrigger[action].map { now.timeIntervalSince($0) < Self.streakWindow } ?? false
        let count = isRepeat ? streak[action, default: 0] + 1 : 0
        streak[action] = count
        return max(Self.streakFloor, pow(0.94, Float(count)))
    }

    private func prepareEngine() -> Bool {
        if !isConnected {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: SoundEngine.sampleRate, channels: 2) else {
                return false
            }
            // Safety only: every voice is normalized well below it, so it acts on overlaps
            // and never sets a voice's level or color.
            let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
                componentType: kAudioUnitType_Effect,
                componentSubType: kAudioUnitSubType_PeakLimiter,
                componentManufacturer: kAudioUnitManufacturer_Apple,
                componentFlags: 0,
                componentFlagsMask: 0
            ))
            let source = mixer.makeNode(format: format)
            engine.attach(source)
            engine.attach(limiter)
            engine.connect(source, to: limiter, format: format)
            engine.connect(limiter, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = volume
            isConnected = true
        }
        scheduleSleep()
        guard !engine.isRunning else { return true }
        do {
            try engine.start()
            return true
        } catch {
            Logger(subsystem: "xyz.nu9ve.sound", category: "player").debug("Sound engine did not start: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func scheduleSleep() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.idleSeconds)
            guard !Task.isCancelled else { return }
            self?.engine.pause()
        }
    }
}
