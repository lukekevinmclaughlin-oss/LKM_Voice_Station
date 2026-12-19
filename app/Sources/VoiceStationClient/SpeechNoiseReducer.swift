import Accelerate
import Foundation

/// Streaming spectral attenuation for a steady room or fan. The 24 kHz
/// overlap-add filter delays audio by 512 samples (21.3 ms). Each instance
/// belongs to one input tap. No calibration audio leaves this object.
package final class SpeechNoiseReducer {
    private static let n = 512
    private static let hop = n / 2
    private static let window = (0..<n).map { sin(Float.pi * Float($0) / Float(n)) }
    private let setup: FFTSetup
    private var input = [Float](repeating: 0, count: n)
    private var output = [Float](repeating: 0, count: hop)
    private var overlap = [Float](repeating: 0, count: hop)
    private var real = [Float](repeating: 0, count: n)
    private var imag = [Float](repeating: 0, count: n)
    private var mean = [Float](repeating: 0, count: hop + 1)
    private var minimum = [Float](repeating: .infinity, count: hop + 1)
    private var previous = [Float](repeating: .infinity, count: hop + 1)
    private var gain = [Float](repeating: 1, count: hop + 1)
    private var position = 0
    private var hops = 0

    package init?() {
        guard let plan = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2)) else { return nil }
        setup = plan
        _ = Self.window
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    package func process(_ samples: inout [Int16]) {
        for i in samples.indices {
            input[Self.hop + position] = Float(samples[i]) / 32768
            samples[i] = Int16(clamping: Int((output[position] * 32768).rounded()))
            position += 1
            if position == Self.hop {
                render()
                position = 0
            }
        }
    }

    private func transform(_ direction: Int32) {
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { im in
                var spectrum = DSPSplitComplex(realp: r.baseAddress!, imagp: im.baseAddress!)
                vDSP_fft_zip(setup, &spectrum, 1, 9, direction)
            }
        }
    }

    private func render() {
        let n = Self.n, hop = Self.hop, window = Self.window
        for i in 0..<n {
            real[i] = input[i] * window[i]
            imag[i] = 0
        }
        transform(Int32(FFT_FORWARD))
        hops += 1
        for i in 0...hop {
            let power = real[i] * real[i] + imag[i] * imag[i]
            mean[i] += (power - mean[i]) * (hops <= 2 ? 1 : 0.28)
            if hops > 2 { minimum[i] = min(minimum[i], mean[i]) }
            // Two overlapping estimates retain a quiet baseline through a
            // syllable. Suppress bins with persistent energy. A new voice
            // peak opens immediately, then decays over several hops.
            let floor = min(previous[i], minimum[i])
            let target: Float
            if hops < 18 || floor < 0.00015 {
                target = 1
            } else {
                target = max(0.14, 1 - 2.4 * floor / max(mean[i], 1e-10))
            }
            gain[i] += (target - gain[i]) * (target > gain[i] ? 0.9 : 0.29)
            if hops % 64 == 0 {
                previous[i] = minimum[i]
                minimum[i] = .infinity
            }
        }
        for i in 0...hop {
            let g = 0.25 * gain[max(0, i - 1)] + 0.5 * gain[i] + 0.25 * gain[min(hop, i + 1)]
            real[i] *= g
            imag[i] *= g
            if i > 0 && i < hop {
                real[n - i] *= g
                imag[n - i] *= g
            }
        }
        transform(Int32(FFT_INVERSE))
        for i in 0..<hop {
            output[i] = overlap[i] + real[i] * window[i] / Float(n)
            overlap[i] = real[i + hop] * window[i + hop] / Float(n)
            input[i] = input[i + hop]
        }
    }
}
