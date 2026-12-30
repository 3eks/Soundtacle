import CoreAudio
import XCTest
@testable import Soundtacle

final class AudioDSPTests: XCTestCase {
    // MARK: - Soft limiter

    func testSoftLimiterPassesQuietSignalsUnchanged() {
        for value: Float in [-0.85, -0.4, 0, 0.2, 0.85] {
            XCTAssertEqual(AudioDSP.softLimit(value), value, accuracy: 0.00001)
        }
    }

    func testSoftLimiterNeverLeavesFullScale() {
        for value: Float in [0.86, 0.95, 1.0, 2.0, 4.0, 50.0] {
            let positive = AudioDSP.softLimit(value)
            let negative = AudioDSP.softLimit(-value)
            XCTAssertLessThanOrEqual(abs(positive), 1.0)
            XCTAssertGreaterThan(positive, 0.85)
            XCTAssertEqual(negative, -positive, accuracy: 0.00001)
        }
        XCTAssertLessThan(AudioDSP.softLimit(1.0), AudioDSP.softLimit(2.0))
        XCTAssertLessThan(AudioDSP.softLimit(2.0), AudioDSP.softLimit(4.0))
    }

    // MARK: - Biquad peaking filter

    private func sine(frequency: Double, sampleRate: Double, frames: Int, amplitude: Float = 0.25) -> [Float] {
        (0..<frames).map { frame in
            amplitude * Float(sin(2 * Double.pi * frequency * Double(frame) / sampleRate))
        }
    }

    private func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sum / Float(samples.count)).squareRoot()
    }

    func testFlatCurveIsIdentity() {
        let flat = EQCurve(gains: EQSettings.flatGains, sampleRate: 48_000)
        XCTAssertEqual(flat.coefficients, Array(repeating: .identity, count: 10))
    }

    /// Runs one biquad over a sine and returns the level change in dB.
    private func bandGain(coefficients: BiquadCoefficients, frequency: Double, sampleRate: Double = 48_000) -> Double {
        let frames = 16_000
        let input = sine(frequency: frequency, sampleRate: sampleRate, frames: frames)
        var output = [Float](repeating: 0, count: frames)
        var z1: Float = 0
        var z2: Float = 0
        for frame in 0..<frames {
            output[frame] = BiquadCoefficients.process(coefficients, input[frame], z1: &z1, z2: &z2)
        }
        return 20 * log10(Double(rms(output[8_000...]) / rms(input[8_000...])))
    }

    func testPeakingBandBoostsItsCenterFrequency() {
        // Band index 5 is 1 kHz, index 0 is 32 Hz.
        let curve = EQCurve(gains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0], sampleRate: 48_000)
        let change = bandGain(coefficients: curve.coefficients[5], frequency: 1_000)
        XCTAssertEqual(change, 6.0, accuracy: 0.5)
    }

    func testPeakingBandLeavesDistantFrequenciesAlone() {
        let curve = EQCurve(gains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0], sampleRate: 48_000)
        let change = bandGain(coefficients: curve.coefficients[5], frequency: 8_000)
        XCTAssertEqual(change, 0, accuracy: 0.3)
    }

    func testPeakingBandCutsWhenGainIsNegative() {
        let curve = EQCurve(gains: [-6, 0, 0, 0, 0, 0, 0, 0, 0, 0], sampleRate: 48_000)
        let change = bandGain(coefficients: curve.coefficients[0], frequency: 32)
        XCTAssertEqual(change, -6.0, accuracy: 0.8)
    }

    // MARK: - Render core

    private func render(
        core: RenderCore,
        left: [Float],
        right: [Float]? = nil,
        inChannels: Int = 2,
        outChannels: Int = 2
    ) -> (left: [Float], right: [Float]) {
        let frames = left.count
        var input = [Float](repeating: 0, count: frames * inChannels)
        for frame in 0..<frames {
            input[frame * inChannels] = left[frame]
            if inChannels >= 2 {
                input[frame * inChannels + 1] = right?[frame] ?? left[frame]
            }
        }
        var output = [Float](repeating: 0, count: frames * outChannels)
        input.withUnsafeMutableBytes { inputRaw in
            output.withUnsafeMutableBytes { outputRaw in
                var inputList = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: UInt32(inChannels),
                        mDataByteSize: UInt32(inputRaw.count),
                        mData: inputRaw.baseAddress
                    )
                )
                var outputList = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: UInt32(outChannels),
                        mDataByteSize: UInt32(outputRaw.count),
                        mData: outputRaw.baseAddress
                    )
                )
                core.process(input: &inputList, output: &outputList)
            }
        }
        var outL = [Float](repeating: 0, count: frames)
        var outR = [Float](repeating: 0, count: frames)
        for frame in 0..<frames {
            outL[frame] = output[frame * outChannels]
            outR[frame] = output[frame * outChannels + min(1, outChannels - 1)]
        }
        return (outL, outR)
    }

    func testRenderCoreAppliesGainAndKeepsStereoLayout() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 0.5, eqEnabled: false, eqGains: [])
        let frames = 4_096
        let left = [Float](repeating: 0.25, count: frames)
        let right = [Float](repeating: -0.5, count: frames)
        let out = render(core: core, left: left, right: right)
        XCTAssertEqual(out.left[0], 0.125, accuracy: 0.0001)
        XCTAssertEqual(out.right[0], -0.25, accuracy: 0.0001)
        XCTAssertEqual(core.meter.heartbeat, 1)
    }

    func testRenderCoreSmoothsGainChanges() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 1.0, eqEnabled: false, eqGains: [])
        core.setGain(0.25)
        let frames = 16_000
        let out = render(core: core, left: [Float](repeating: 0.4, count: frames))
        XCTAssertGreaterThan(out.left[0], 0.3)
        XCTAssertEqual(out.left[frames - 1], 0.1, accuracy: 0.002)
    }

    func testRenderCoreBoostIsLimitedToFullScale() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 4.0, eqEnabled: false, eqGains: [])
        let out = render(core: core, left: [Float](repeating: 0.5, count: 2_048), right: [Float](repeating: -0.5, count: 2_048))
        XCTAssertLessThanOrEqual(out.left.map(abs).max() ?? 0, 1.0)
        XCTAssertLessThanOrEqual(out.right.map(abs).max() ?? 0, 1.0)
        XCTAssertGreaterThan(out.left[100], 0.95)
        XCTAssertLessThan(out.left[100], 1.0)
        XCTAssertEqual(out.right[100], -out.left[100], accuracy: 0.00001)
        let quiet = render(core: RenderCore(sampleRate: 48_000, initialGain: 4.0, eqEnabled: false, eqGains: []), left: [Float](repeating: 0.1, count: 256))
        XCTAssertEqual(quiet.left[0], 0.4, accuracy: 0.0001)
    }

    func testLinkedLimiterKeepsTheChannelRatio() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 4.0, eqEnabled: false, eqGains: [])
        // Only the right channel would clip.
        let out = render(
            core: core,
            left: [Float](repeating: 0.1, count: 1_024),
            right: [Float](repeating: -0.9, count: 1_024)
        )
        XCTAssertLessThanOrEqual(abs(out.right[500]), 1.0)
        XCTAssertGreaterThan(abs(out.right[500]), 0.9)
        XCTAssertEqual(out.left[500] / out.right[500], 0.1 / -0.9, accuracy: 0.0001)
    }

    func testBalanceAttenuatesOnlyOneChannel() {
        let left = Float(Balance.leftGain(for: -0.5))
        let right = Float(Balance.rightGain(for: -0.5))
        XCTAssertEqual(left, 1, accuracy: 0.0001)
        XCTAssertEqual(right, 0.5, accuracy: 0.0001)
        let core = RenderCore(sampleRate: 48_000, initialGain: 1.0, eqEnabled: false, eqGains: [], balance: -0.5)
        let out = render(core: core, left: [Float](repeating: 0.4, count: 256), right: [Float](repeating: 0.4, count: 256))
        XCTAssertEqual(out.left[0], 0.4, accuracy: 0.0001)
        XCTAssertEqual(out.right[0], 0.2, accuracy: 0.0001)
    }

    func testBalanceChangeRampsLikeGain() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 1.0, eqEnabled: false, eqGains: [])
        core.setBalance(1)
        let frames = 16_000
        let out = render(core: core, left: [Float](repeating: 0.4, count: frames), right: [Float](repeating: 0.4, count: frames))
        XCTAssertGreaterThan(out.left[0], 0.3)
        XCTAssertEqual(out.right[frames - 1], 0.4, accuracy: 0.0001)
        XCTAssertLessThan(abs(out.left[frames - 1]), 0.01)
    }

    func testEQCurveResponseMatchesTheBandGain() {
        let sampleRate = 48_000.0
        let frequencies = [250.0, 1_000.0, 8_000.0]
        let flat = EQCurve(gains: EQSettings.flatGains, sampleRate: sampleRate)
        XCTAssertEqual(flat.responseDB(at: frequencies, sampleRate: sampleRate), [0, 0, 0])

        let boost = EQCurve(gains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0], sampleRate: sampleRate)
        let response = boost.responseDB(at: frequencies, sampleRate: sampleRate)
        XCTAssertEqual(response[1], 6.0, accuracy: 0.01)
        XCTAssertLessThan(abs(response[0]), 0.5)
        XCTAssertLessThan(abs(response[2]), 0.5)

        let bass = EQCurve(gains: EQPreset.builtIn.first { $0.id == "bass-boost" }!.gains, sampleRate: sampleRate)
        XCTAssertGreaterThan(bass.responseDB(at: [40], sampleRate: sampleRate)[0], 5)
    }

    func testRenderCoreAppliesEQ() {
        // Band index 5 is 1 kHz.
        let core = RenderCore(sampleRate: 48_000, initialGain: 1.0, eqEnabled: true, eqGains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0])
        let frames = 16_000
        let tone = sine(frequency: 1_000, sampleRate: 48_000, frames: frames, amplitude: 0.15)
        let out = render(core: core, left: tone)
        let change = 20 * log10(Double(rms(out.left[8_000...]) / rms(tone[8_000...])))
        XCTAssertEqual(change, 6.0, accuracy: 0.5)
    }

    func testRenderCoreEQCanBeSwitchedOffAgain() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 1.0, eqEnabled: true, eqGains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0])
        core.setEQ(enabled: false, gains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0])
        let frames = 4_096
        let tone = sine(frequency: 1_000, sampleRate: 48_000, frames: frames, amplitude: 0.15)
        let out = render(core: core, left: tone)
        let change = 20 * log10(Double(rms(out.left[2_048...]) / rms(tone[2_048...])))
        XCTAssertEqual(change, 0, accuracy: 0.2)
    }

    func testRenderCoreSilenceStaysSilent() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 3.0, eqEnabled: true, eqGains: [6, 6, 6, 6, 6, 6, 6, 6, 6, 6])
        let out = render(core: core, left: [Float](repeating: 0, count: 1_024))
        XCTAssertEqual(out.left.map(abs).max() ?? 0, 0)
    }

    func testRenderCoreMonoOutputDownmixes() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 1.0, eqEnabled: false, eqGains: [])
        let out = render(core: core, left: [Float](repeating: 0.4, count: 256), right: [Float](repeating: 0.0, count: 256), outChannels: 1)
        XCTAssertEqual(out.left[0], 0.2, accuracy: 0.0001)
    }

    func testRenderCoreHandlesMonoInput() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 0.5, eqEnabled: false, eqGains: [])
        let out = render(core: core, left: [Float](repeating: 0.3, count: 256), inChannels: 1)
        XCTAssertEqual(out.left[0], 0.15, accuracy: 0.0001)
        XCTAssertEqual(out.right[0], 0.15, accuracy: 0.0001)
    }
}
