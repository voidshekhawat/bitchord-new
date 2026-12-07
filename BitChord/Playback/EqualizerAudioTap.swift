import AVFoundation
import Foundation
import MediaToolbox

final class EqualizerAudioTap {
    private struct Biquad {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var z1L: Float = 0, z2L: Float = 0
        var z1R: Float = 0, z2R: Float = 0

        mutating func configure(kind: FilterKind, freq: Float, q: Float, gainDb: Float, sampleRate: Float) {
            guard abs(gainDb) > 0.05, sampleRate > 0 else {
                b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0
                return
            }
            let A = powf(10, gainDb / 40.0)
            let w0 = 2.0 * Float.pi * freq / sampleRate
            let cosW = cosf(w0)
            let sinW = sinf(w0)
            let alpha = sinW / (2.0 * max(0.2, q))
            let a0: Float

            switch kind {
            case .bell:
                b0 = 1 + alpha * A
                b1 = -2 * cosW
                b2 = 1 - alpha * A
                a0 = 1 + alpha / A
                a1 = -2 * cosW
                a2 = 1 - alpha / A
            case .lowShelf:
                let sqrtA2 = 2 * sqrtf(A) * alpha
                b0 = A * ((A + 1) - (A - 1) * cosW + sqrtA2)
                b1 = 2 * A * ((A - 1) - (A + 1) * cosW)
                b2 = A * ((A + 1) - (A - 1) * cosW - sqrtA2)
                a0 = (A + 1) + (A - 1) * cosW + sqrtA2
                a1 = -2 * ((A - 1) + (A + 1) * cosW)
                a2 = (A + 1) + (A - 1) * cosW - sqrtA2
            case .highShelf:
                let sqrtA2 = 2 * sqrtf(A) * alpha
                b0 = A * ((A + 1) + (A - 1) * cosW + sqrtA2)
                b1 = -2 * A * ((A - 1) + (A + 1) * cosW)
                b2 = A * ((A + 1) + (A - 1) * cosW - sqrtA2)
                a0 = (A + 1) - (A - 1) * cosW + sqrtA2
                a1 = 2 * ((A - 1) - (A + 1) * cosW)
                a2 = (A + 1) - (A - 1) * cosW - sqrtA2
            }
            b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
        }

        mutating func processSample(_ x: Float, channel: Int) -> Float {
            if channel == 0 {
                let y = b0 * x + z1L
                z1L = b1 * x - a1 * y + z2L
                z2L = b2 * x - a2 * y
                return y
            } else {
                let y = b0 * x + z1R
                z1R = b1 * x - a1 * y + z2R
                z2R = b2 * x - a2 * y
                return y
            }
        }
    }

    private final class Context {
        var sampleRate: Float = 44100
        var filters: [Biquad] = Array(repeating: Biquad(), count: 7)
        var lastEnabled = false
        var lastBands: [Float] = []
        var preampGain: Float = 1.0
    }

    static func makeAudioMix(for asset: AVAsset) async -> AVAudioMix? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = tracks.first else { return nil }

        let context = Context()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(context).toOpaque(),
            init: { tap, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<Context>.fromOpaque(storage).release()
            },
            prepare: { tap, _, processingFormat in
                let ctx = Unmanaged<Context>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                ctx.sampleRate = Float(processingFormat.pointee.mSampleRate)
            },
            unprepare: nil,
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
                guard status == noErr else { return }

                let ctx = Unmanaged<Context>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let enabled = UserDefaults.standard.bool(forKey: "eq_enabled")
                guard enabled else { return }

                let bands = (UserDefaults.standard.array(forKey: "eq_bands") as? [Float]) ?? EqualizerPreset.flat.bandsDb
                if !ctx.lastEnabled || ctx.lastBands != bands {
                    ctx.lastEnabled = true
                    ctx.lastBands = bands
                    let maxBoost = max(0, bands.max() ?? 0)
                    ctx.preampGain = powf(10, -(maxBoost * 0.5) / 20.0)
                    for i in 0..<min(7, bands.count) {
                        let slot = EqLayout.slots[i]
                        ctx.filters[i].configure(
                            kind: slot.kind,
                            freq: slot.frequencyHz,
                            q: EqLayout.manualQ,
                            gainDb: bands[i],
                            sampleRate: ctx.sampleRate
                        )
                    }
                }

                let bufList = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                let frameCount = Int(numberFramesOut.pointee)
                for chIdx in 0..<bufList.count {
                    guard let mData = bufList[chIdx].mData else { continue }
                    let samples = mData.assumingMemoryBound(to: Float.self)
                    let channel = min(chIdx, 1)
                    for n in 0..<frameCount {
                        var s = samples[n] * ctx.preampGain
                        for fIdx in 0..<ctx.filters.count {
                            s = ctx.filters[fIdx].processSample(s, channel: channel)
                        }
                        samples[n] = max(-0.985, min(0.985, s))
                    }
                }
            }
        )

        var tapOut: Unmanaged<MTAudioProcessingTap>?
        let err = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut)
        guard err == noErr, let tap = tapOut?.takeRetainedValue() else { return nil }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}
