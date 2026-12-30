import CoreAudio
import XCTest
@testable import Soundtacle

final class RenderCoreOutputTests: XCTestCase {
    private struct Stream {
        var channels: Int
        var samples: [Float]
    }

    private func constant(_ values: [Float], frames: Int) -> Stream {
        Stream(channels: values.count, samples: (0..<frames).flatMap { _ in values })
    }

    /// Outputs start with garbage, so a sample that is not written shows.
    private func render(_ core: RenderCore, inputs: [Stream], outputs: [(channels: Int, frames: Int)]) -> [[Float]] {
        func list(_ streams: [Stream]) -> UnsafeMutableAudioBufferListPointer {
            let list = AudioBufferList.allocate(maximumBuffers: max(streams.count, 1))
            for (index, stream) in streams.enumerated() {
                let data = UnsafeMutablePointer<Float>.allocate(capacity: max(stream.samples.count, 1))
                data.update(from: stream.samples, count: stream.samples.count)
                list[index] = AudioBuffer(mNumberChannels: UInt32(stream.channels), mDataByteSize: UInt32(stream.samples.count * 4), mData: data)
            }
            return list
        }
        let input = list(inputs)
        let output = list(outputs.map { Stream(channels: $0.channels, samples: [Float](repeating: 9, count: $0.channels * $0.frames)) })
        defer {
            for buffer in Array(input) + Array(output) { buffer.mData?.deallocate() }
            free(input.unsafeMutablePointer)
            free(output.unsafeMutablePointer)
        }
        core.process(input: UnsafePointer(input.unsafePointer), output: output.unsafeMutablePointer)
        return output.map { buffer in
            Array(UnsafeBufferPointer(start: buffer.mData!.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4))
        }
    }

    private func core(gain: Float = 1, stereo: (left: Int, right: Int) = (0, 1)) -> RenderCore {
        RenderCore(sampleRate: 48_000, initialGain: gain, eqEnabled: false, eqGains: [], stereoChannels: stereo)
    }

    func testEveryDeviceGetsFullStereo() {
        let result = render(core(), inputs: [constant([0.5, -0.25], frames: 512)], outputs: [(2, 512), (2, 512), (2, 512)])
        for device in result {
            for frame in [0, 100, 511] {
                XCTAssertEqual(device[frame * 2], 0.5, accuracy: 0.0001)
                XCTAssertEqual(device[frame * 2 + 1], -0.25, accuracy: 0.0001)
            }
        }
    }

    func testMonoStreamsPairUpAndALoneOneGetsTheMix() {
        let result = render(core(), inputs: [constant([0.5, -0.25], frames: 64)], outputs: [(1, 64), (1, 64), (1, 64)])
        XCTAssertEqual(result[0][10], 0.5, accuracy: 0.0001)
        XCTAssertEqual(result[1][10], -0.25, accuracy: 0.0001)
        XCTAssertEqual(result[2][10], 0.125, accuracy: 0.0001)
    }

    func testMonoDevicesSideBySideEachGetTheMix() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 1, eqEnabled: false, eqGains: [], pairsMonoStreams: false)
        let result = render(core, inputs: [constant([0.5, -0.25], frames: 64)], outputs: [(1, 64), (1, 64)])
        XCTAssertEqual(result[0][10], 0.125, accuracy: 0.0001)
        XCTAssertEqual(result[1][10], 0.125, accuracy: 0.0001)
    }

    func testPreferredStereoPairOfAnInterface() {
        let result = render(core(stereo: (2, 3)), inputs: [constant([0.5, -0.25], frames: 64)], outputs: [(6, 64)])
        XCTAssertEqual(Array(result[0][0..<6]), [0, 0, 0.5, -0.25, 0, 0])
    }

    func testMicrophoneInFrontOfTheTapIsIgnored() {
        let microphone = constant([0.9, 0.9], frames: 64)
        let result = render(core(), inputs: [microphone, constant([0.1, 0.2], frames: 64)], outputs: [(2, 64)])
        XCTAssertEqual(result[0][0], 0.1, accuracy: 0.0001)
        XCTAssertEqual(result[0][1], 0.2, accuracy: 0.0001)
    }

    func testMissingInputIsSilenceAndNeverGarbage() {
        XCTAssertEqual(render(core(), inputs: [], outputs: [(2, 64)])[0], [Float](repeating: 0, count: 128))
        let short = render(core(), inputs: [constant([0.5, 0.5], frames: 32)], outputs: [(2, 64)])[0]
        XCTAssertEqual(short[62], 0.5, accuracy: 0.0001)
        XCTAssertEqual(Array(short[64...]), [Float](repeating: 0, count: 64))
        // More frames than the working memory holds.
        let huge = RenderCore.maxFrames + 100
        let long = render(core(), inputs: [constant([0.5, 0.5], frames: huge)], outputs: [(2, huge)])[0]
        XCTAssertEqual(long.last, 0)
    }

    func testBrokenSamplesDoNotPoisonTheEqualizer() {
        let core = RenderCore(sampleRate: 48_000, initialGain: 1, eqEnabled: true, eqGains: [Double](repeating: 6, count: 10))
        _ = render(core, inputs: [constant([.nan, .infinity], frames: 64)], outputs: [(2, 64)])
        let after = render(core, inputs: [constant([0.1, 0.1], frames: 64)], outputs: [(2, 64)])[0]
        XCTAssertTrue(after.allSatisfy(\.isFinite))
        XCTAssertTrue(after.contains { $0 != 0 })
    }

    func testNewTapFadesInWithoutAJump() {
        let core = core()
        core.restart()
        let result = render(core, inputs: [constant([0.8, 0.8], frames: 2_048)], outputs: [(2, 2_048)])[0]
        XCTAssertLessThan(result[0], 0.01)
        XCTAssertEqual(result[2_000 * 2], 0.8, accuracy: 0.001)
        for frame in 1..<2_048 {
            XCTAssertLessThan(abs(result[frame * 2] - result[(frame - 1) * 2]), 0.01)
        }
    }

    func testAfterAPauseNothingOldIsHeard() {
        let core = RenderCore(
            sampleRate: 48_000, initialGain: 1, eqEnabled: true,
            eqGains: [Double](repeating: 12, count: 10), stereoChannels: (0, 1)
        )
        _ = render(core, inputs: [constant([0.8, 0.8], frames: 2_048)], outputs: [(2, 2_048)])
        core.restart()
        XCTAssertEqual(core.meter.inputLevel, 0)
        XCTAssertEqual(core.meter.outputLevel, 0)

        let silence = render(core, inputs: [constant([0, 0], frames: 512)], outputs: [(2, 512)])[0]
        XCTAssertTrue(silence.allSatisfy { abs($0) < 1e-6 }, "The filters kept sound from before the pause")
    }

    func testVolumeChangedDuringAPauseAppliesFromTheFirstSample() {
        let core = core(gain: 1)
        _ = render(core, inputs: [constant([0.8, 0.8], frames: 512)], outputs: [(2, 512)])
        // Paused, then muted. No callback runs in between.
        core.restart()
        core.setGain(0)
        core.restart()
        let result = render(core, inputs: [constant([0.8, 0.8], frames: 512)], outputs: [(2, 512)])[0]
        XCTAssertTrue(result.allSatisfy { $0 == 0 }, "Sound at the old volume got through")
    }

    func testSoundThatIsNotBoostedPassesUntouched() {
        let core = core(gain: 1)
        let result = render(core, inputs: [constant([1, -0.95], frames: 1_024)], outputs: [(2, 1_024)])[0]
        XCTAssertEqual(result[1_000 * 2], 1, accuracy: 1e-6, "The limiter bent a peak that needed no limiting")
        XCTAssertEqual(result[1_000 * 2 + 1], -0.95, accuracy: 1e-6)
    }

    func testAHugeSampleStaysFiniteAndBelowFullScale() {
        let core = core(gain: 4)
        let result = render(core, inputs: [constant([.greatestFiniteMagnitude, -1e30], frames: 64)], outputs: [(2, 64)])[0]
        XCTAssertTrue(result.allSatisfy { $0.isFinite && abs($0) <= 1 })
    }

    func testAMutedAppSettlesAtExactlyZero() {
        let core = core(gain: 1)
        core.setGain(0)
        var last: [Float] = []
        for _ in 0..<40 {
            last = render(core, inputs: [constant([0.8, 0.8], frames: 1_024)], outputs: [(2, 1_024)])[0]
        }
        XCTAssertTrue(last.allSatisfy { $0 == 0 }, "The volume ramp never arrived")
    }

    func testMeterReportsInputAndOutput() {
        let core = core(gain: 0.5)
        _ = render(core, inputs: [constant([0.8, 0.1], frames: 512)], outputs: [(2, 512)])
        XCTAssertEqual(core.meter.inputLevel, 0.8, accuracy: 0.001)
        XCTAssertEqual(core.meter.outputLevel, 0.4, accuracy: 0.001)
        _ = render(core, inputs: [], outputs: [(2, 512)])
        XCTAssertEqual(core.meter.outputLevel, 0)
    }

    func testMailboxNeverDeliversATornBlock() {
        let mailbox = ParameterMailbox(floatCount: 64)
        let writer = Thread {
            for value in 1...200_000 {
                mailbox.write { block in for index in 0..<64 { block[index] = Float(value) } }
            }
        }
        writer.start()
        var last: Float = 0
        var torn = 0
        let deadline = Date().addingTimeInterval(20)
        while last < 200_000, Date() < deadline {
            let block = mailbox.read()
            let first = block[0]
            for index in 1..<64 where block[index] != first { torn += 1 }
            XCTAssertGreaterThanOrEqual(first, last)
            last = first
        }
        XCTAssertEqual(torn, 0)
        XCTAssertEqual(last, 200_000)
    }
}
