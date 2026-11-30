import AVFoundation
import MediaToolbox
import Observation
import Synchronization

nonisolated let eqFrequencies: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
nonisolated let eqBandCount = 10

// MARK: - Settings model (UI side)

@Observable
final class Equalizer {
    struct Preset: Identifiable, Hashable {
        let name: String
        let gains: [Float]
        var id: String { name }
    }

    static let presets: [Preset] = [
        Preset(name: String(localized: "Piatto"), gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(name: String(localized: "Bassi potenziati"), gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        Preset(name: String(localized: "Bassi ridotti"), gains: [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        Preset(name: String(localized: "Alti potenziati"), gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        Preset(name: String(localized: "Acustica"), gains: [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]),
        Preset(name: String(localized: "Classica"), gains: [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        Preset(name: String(localized: "Dance"), gains: [4, 6, 5, 0, 2, 3, 5, 4, 3, 0]),
        Preset(name: String(localized: "Elettronica"), gains: [5, 4, 1, 0, -2, 2, 1, 1, 4, 5]),
        Preset(name: String(localized: "Hip-Hop"), gains: [5, 4, 1, 3, -1, -1, 1, -1, 2, 3]),
        Preset(name: String(localized: "Jazz"), gains: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
        Preset(name: String(localized: "Loudness"), gains: [6, 4, 0, 0, -2, 0, -1, -5, 5, 1]),
        Preset(name: String(localized: "Pop"), gains: [-1, 0, 2, 4, 5, 4, 2, 0, -1, -1]),
        Preset(name: String(localized: "Rock"), gains: [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
        Preset(name: String(localized: "Voce"), gains: [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
    ]

    var enabled: Bool { didSet { push() } }
    var preamp: Float { didSet { push() } }
    var gains: [Float] { didSet { push() } }

    /// Name of the preset matching the current curve, or nil when customised.
    var currentPreset: Preset? { Self.presets.first { $0.gains == gains } }

    init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: "eq.enabled")
        preamp = d.object(forKey: "eq.preamp") as? Float ?? 0
        let saved = d.array(forKey: "eq.gains") as? [Float] ?? []
        gains = saved.count == eqBandCount ? saved : Array(repeating: 0, count: eqBandCount)
        push()
    }

    func apply(_ preset: Preset) {
        gains = preset.gains
        // Leave headroom so boosted curves don't clip.
        preamp = -min(max(preset.gains.max() ?? 0, 0), 12) / 2
    }

    func reset() {
        gains = Array(repeating: 0, count: eqBandCount)
        preamp = 0
    }

    private func push() {
        let d = UserDefaults.standard
        d.set(enabled, forKey: "eq.enabled")
        d.set(preamp, forKey: "eq.preamp")
        d.set(gains, forKey: "eq.gains")
        EQSharedParams.shared.set(enabled: enabled, preamp: preamp, gains: gains)
    }
}

// MARK: - Parameters shared with the audio thread

/// Lock-free parameter block read by every tap on the real-time audio thread.
nonisolated final class EQSharedParams: @unchecked Sendable {
    static let shared = EQSharedParams()

    /// [enabled (0/1), preamp dB, gain dB × 10]
    let values: UnsafeMutablePointer<Float>
    let version = Atomic<Int>(0)

    private init() {
        values = .allocate(capacity: 2 + eqBandCount)
        values.initialize(repeating: 0, count: 2 + eqBandCount)
    }

    func set(enabled: Bool, preamp: Float, gains: [Float]) {
        values[0] = enabled ? 1 : 0
        values[1] = preamp
        for i in 0..<eqBandCount { values[2 + i] = i < gains.count ? gains[i] : 0 }
        version.wrappingAdd(1, ordering: .releasing)
    }
}

// MARK: - Per-item DSP state

/// 10-band peaking EQ (RBJ biquads) applied in place on Float32 audio.
nonisolated final class EQTapContext {
    private static let maxChannels = 8
    private static let q = 1.41

    var sampleRate: Double = 44_100
    var isFloat32 = false
    private var seenVersion = -1
    private var enabled = false
    private var preampGain: Double = 1

    private let coeffs: UnsafeMutablePointer<Double>   // band × [b0, b1, b2, a1, a2]
    private let active: UnsafeMutablePointer<Bool>     // band
    private let state: UnsafeMutablePointer<Double>    // channel × band × [x1, x2, y1, y2]

    init() {
        coeffs = .allocate(capacity: eqBandCount * 5)
        coeffs.initialize(repeating: 0, count: eqBandCount * 5)
        active = .allocate(capacity: eqBandCount)
        active.initialize(repeating: false, count: eqBandCount)
        state = .allocate(capacity: Self.maxChannels * eqBandCount * 4)
        state.initialize(repeating: 0, count: Self.maxChannels * eqBandCount * 4)
    }

    deinit {
        coeffs.deallocate()
        active.deallocate()
        state.deallocate()
    }

    func prepare(format: AudioStreamBasicDescription) {
        sampleRate = format.mSampleRate
        isFloat32 = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        seenVersion = -1
        state.update(repeating: 0, count: Self.maxChannels * eqBandCount * 4)
    }

    private func refreshIfNeeded() {
        let shared = EQSharedParams.shared
        let v = shared.version.load(ordering: .acquiring)
        guard v != seenVersion else { return }
        seenVersion = v
        let p = shared.values
        enabled = p[0] > 0.5
        preampGain = pow(10, Double(p[1]) / 20)
        for b in 0..<eqBandCount {
            let gain = Double(p[2 + b])
            let f = eqFrequencies[b]
            guard abs(gain) > 0.01, f < sampleRate * 0.49 else { active[b] = false; continue }
            let A = pow(10, gain / 40)
            let w0 = 2 * Double.pi * f / sampleRate
            let alpha = sin(w0) / (2 * Self.q)
            let cosw = cos(w0)
            let a0 = 1 + alpha / A
            coeffs[b * 5 + 0] = (1 + alpha * A) / a0
            coeffs[b * 5 + 1] = (-2 * cosw) / a0
            coeffs[b * 5 + 2] = (1 - alpha * A) / a0
            coeffs[b * 5 + 3] = (-2 * cosw) / a0
            coeffs[b * 5 + 4] = (1 - alpha / A) / a0
            active[b] = true
        }
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        refreshIfNeeded()
        guard enabled, isFloat32 else { return }
        var channelBase = 0
        for buffer in UnsafeMutableAudioBufferListPointer(bufferList) {
            let nch = max(Int(buffer.mNumberChannels), 1)
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { channelBase += nch; continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (4 * nch))
            for c in 0..<nch {
                let ch = channelBase + c
                guard ch < Self.maxChannels else { break }
                for i in 0..<count {
                    let idx = i * nch + c
                    var x = Double(data[idx]) * preampGain
                    for b in 0..<eqBandCount where active[b] {
                        let k = b * 5
                        let s = (ch * eqBandCount + b) * 4
                        let y = coeffs[k] * x + coeffs[k + 1] * state[s] + coeffs[k + 2] * state[s + 1]
                              - coeffs[k + 3] * state[s + 2] - coeffs[k + 4] * state[s + 3]
                        state[s + 1] = state[s]
                        state[s] = x
                        state[s + 3] = state[s + 2]
                        state[s + 2] = y
                        x = y
                    }
                    data[idx] = Float(x)
                }
            }
            channelBase += nch
        }
    }
}

// MARK: - Attaching to AVPlayerItem

nonisolated enum EQTap {
    /// Builds an audio mix whose processing tap runs the equalizer on `track`.
    static func makeAudioMix(for track: AVAssetTrack) -> AVAudioMix? {
        let context = Unmanaged.passRetained(EQTapContext())
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: context.toOpaque(),
            init: { _, clientInfo, storageOut in
                storageOut.pointee = clientInfo
            },
            finalize: { tap in
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue().prepare(format: format.pointee)
            },
            unprepare: { _ in },
            process: { tap, frames, _, bufferList, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut) == noErr else { return }
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
                    .takeUnretainedValue().process(bufferList, frames: Int(framesOut.pointee))
            }
        )
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                         kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
              let tap else {
            context.release()
            return nil
        }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}
