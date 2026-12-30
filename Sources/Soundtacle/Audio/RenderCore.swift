import CoreAudio
import Foundation
import Synchronization

/// Lock-free triple buffer that hands a block of floats to the audio thread.
/// One writer and one reader only.
final class ParameterMailbox: @unchecked Sendable {
    private static let slotMask: UInt32 = 0b011
    private static let freshBit: UInt32 = 0b100

    private let floatCount: Int
    private let storage: UnsafeMutablePointer<Float>
    /// Index of the shared slot, plus `freshBit` while it holds unread data.
    private let shared = Atomic<UInt32>(2)
    private var writerSlot: UInt32 = 0
    private let readerSlot: UnsafeMutablePointer<UInt32>

    init(floatCount: Int) {
        self.floatCount = floatCount
        storage = .allocate(capacity: floatCount * 3)
        storage.initialize(repeating: 0, count: floatCount * 3)
        readerSlot = .allocate(capacity: 1)
        readerSlot.initialize(to: 1)
    }

    deinit {
        storage.deallocate()
        readerSlot.deallocate()
    }

    func write(_ fill: (UnsafeMutablePointer<Float>) -> Void) {
        fill(storage + Int(writerSlot) * floatCount)
        let previous = shared.exchange(writerSlot | Self.freshBit, ordering: .acquiringAndReleasing)
        writerSlot = previous & Self.slotMask
    }

    /// The newest complete block. Valid until the next call.
    func read() -> UnsafePointer<Float> {
        if shared.load(ordering: .relaxed) & Self.freshBit != 0 {
            let previous = shared.exchange(readerSlot.pointee, ordering: .acquiringAndReleasing)
            readerSlot.pointee = previous & Self.slotMask
        }
        return UnsafePointer(storage + Int(readerSlot.pointee) * floatCount)
    }
}

/// Levels and heartbeat of one callback. Safe to read from any thread.
final class SignalMeter: Sendable {
    private let inputBits = Atomic<UInt32>(0)
    private let outputBits = Atomic<UInt32>(0)
    private let callbackCount = Atomic<UInt64>(0)

    /// Peak envelope before any processing.
    var inputLevel: Float { Float(bitPattern: inputBits.load(ordering: .relaxed)) }
    /// Peak envelope of what reaches the output device.
    var outputLevel: Float { Float(bitPattern: outputBits.load(ordering: .relaxed)) }
    /// Number of callbacks so far.
    var heartbeat: UInt64 { callbackCount.load(ordering: .relaxed) }

    fileprivate func beat() {
        callbackCount.wrappingAdd(1, ordering: .relaxed)
    }

    fileprivate func store(input: Float, output: Float) {
        inputBits.store(input.bitPattern, ordering: .relaxed)
        outputBits.store(output.bitPattern, ordering: .relaxed)
    }
}

/// Real-time processing for one app: gain, balance, EQ and limiter.
///
/// `process` runs on the audio thread: no allocation, locks or Objective-C.
final class RenderCore {
    static let maxFrames = 16_384
    /// Clamp for broken samples. Stays finite at 400%.
    private static let ceiling: Float = 8

    /// Positions inside one parameter block.
    private enum Slot {
        static let gain = 0
        static let eqOn = 1
        static let leftFactor = 2
        static let rightFactor = 3
        /// A new number starts a fade-in.
        static let restart = 4
        static let bandActive = 5
        static let coefficients = bandActive + bandCount
        static let count = coefficients + bandCount * 5
    }

    /// Positions inside the audio thread's private memory.
    private enum Live {
        static let left = 0
        static let right = 1
        static let fadeIn = 2
        static let inputEnvelope = 3
        static let outputEnvelope = 4
        static let eqWasOn = 5
        static let restart = 6
        static let count = 7
    }

    private static let bandCount = EQSettings.bandCount

    let sampleRate: Double
    let meter = SignalMeter()

    private let mailbox = ParameterMailbox(floatCount: Slot.count)

    private var gain: Float
    private var balance: Double
    private var eqEnabled: Bool
    private var eqGains: [Double]
    private var restarts: Float = 0

    // Audio thread only.
    private let live: UnsafeMutablePointer<Float>
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    /// Two delay values per band and channel.
    private let eqState: UnsafeMutablePointer<Float>

    private let gainSmoothing: Float
    private let fadeStep: Float
    private let envelopeDecayPerFrame: Float
    /// Preferred stereo pair of a multichannel device, zero-based.
    private let stereoChannels: (left: Int, right: Int)
    /// With several devices, two mono streams are not left and right.
    private let pairsMonoStreams: Bool

    init(
        sampleRate: Double,
        initialGain: Float,
        eqEnabled: Bool,
        eqGains: [Double],
        balance: Double = 0,
        stereoChannels: (left: Int, right: Int) = (0, 1),
        pairsMonoStreams: Bool = true
    ) {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        self.sampleRate = rate
        self.gain = initialGain
        self.balance = balance
        self.eqEnabled = eqEnabled
        self.eqGains = Self.normalized(eqGains)
        self.stereoChannels = stereoChannels
        self.pairsMonoStreams = pairsMonoStreams

        // A slider move settles in about 60 ms.
        gainSmoothing = Self.smoothing(seconds: 0.020, sampleRate: rate)
        fadeStep = Float(1 / (0.020 * rate))
        envelopeDecayPerFrame = Float(-1 / (0.180 * rate))

        live = .allocate(capacity: Live.count)
        live.initialize(repeating: 0, count: Live.count)
        live[Live.left] = initialGain * Float(Balance.leftGain(for: balance))
        live[Live.right] = initialGain * Float(Balance.rightGain(for: balance))
        live[Live.fadeIn] = 1

        left = .allocate(capacity: Self.maxFrames)
        left.initialize(repeating: 0, count: Self.maxFrames)
        right = .allocate(capacity: Self.maxFrames)
        right.initialize(repeating: 0, count: Self.maxFrames)
        eqState = .allocate(capacity: Self.bandCount * 4)
        eqState.initialize(repeating: 0, count: Self.bandCount * 4)

        publish()
    }

    deinit {
        live.deallocate()
        left.deallocate()
        right.deallocate()
        eqState.deallocate()
    }

    // MARK: - Control side

    func setGain(_ gain: Float) {
        self.gain = gain
        publish()
    }

    func setBalance(_ balance: Double) {
        self.balance = balance
        publish()
    }

    func setEQ(enabled: Bool, gains: [Double]) {
        eqEnabled = enabled
        eqGains = Self.normalized(gains)
        publish()
    }

    /// Call before the callback resumes. Fades in and clears the filters.
    func restart() {
        restarts += 1
        meter.store(input: 0, output: 0)
        publish()
    }

    private static func smoothing(seconds: Double, sampleRate: Double) -> Float {
        Float(1 - exp(-1 / (seconds * sampleRate)))
    }

    private static func normalized(_ gains: [Double]) -> [Double] {
        var fixed = Array(gains.prefix(bandCount))
        while fixed.count < bandCount { fixed.append(0) }
        return fixed.map { min(max($0, EQSettings.gainRange.lowerBound), EQSettings.gainRange.upperBound) }
    }

    private func publish() {
        let curve = EQCurve(gains: eqGains, sampleRate: sampleRate)
        mailbox.write { block in
            block[Slot.gain] = gain
            block[Slot.eqOn] = eqEnabled ? 1 : 0
            block[Slot.leftFactor] = Float(Balance.leftGain(for: balance))
            block[Slot.rightFactor] = Float(Balance.rightGain(for: balance))
            block[Slot.restart] = restarts
            for (band, c) in curve.coefficients.enumerated() {
                block[Slot.bandActive + band] = c.isIdentity ? 0 : 1
                let target = block + Slot.coefficients + band * 5
                target[0] = c.b0
                target[1] = c.b1
                target[2] = c.b2
                target[3] = c.a1
                target[4] = c.a2
            }
        }
    }

    // MARK: - Audio thread

    func process(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        meter.beat()
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        var outFrames = 0
        for buffer in outputs {
            guard let data = buffer.mData else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
            outFrames = max(outFrames, Self.frameCount(buffer))
        }

        let block = mailbox.read()
        if block[Slot.restart] != live[Live.restart] {
            live[Live.restart] = block[Slot.restart]
            live[Live.fadeIn] = 0
            live[Live.eqWasOn] = 0
            // The volume may have changed during the pause.
            settle(to: block)
        }
        let frames = min(readInput(input), outFrames, Self.maxFrames)
        guard frames > 0 else {
            settle(to: block)
            return
        }
        applyGain(block, frames: frames)
        applyEQ(block, frames: frames)
        // Without boost the limiter would only bend peaks of the source.
        let boosts = block[Slot.eqOn] > 0.5 || max(live[Live.left], live[Live.right]) > 1.001
        finish(frames: frames, limits: boosts)
        write(to: outputs, frames: frames)
    }

    private static func frameCount(_ buffer: AudioBuffer) -> Int {
        Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * max(Int(buffer.mNumberChannels), 1))
    }

    /// The tap is the last input stream of the aggregate device. Streams in
    /// front of it can be a microphone and are ignored.
    private func readInput(_ input: UnsafePointer<AudioBufferList>) -> Int {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var last = inputs.count - 1
        while last >= 0, inputs[last].mData == nil || inputs[last].mDataByteSize == 0 { last -= 1 }
        guard last >= 0, let data = inputs[last].mData else { return 0 }

        let source = data.assumingMemoryBound(to: Float.self)
        let channels = max(Int(inputs[last].mNumberChannels), 1)
        var frames = min(Self.frameCount(inputs[last]), Self.maxFrames)

        if channels >= 2 {
            for frame in 0..<frames {
                left[frame] = source[frame * channels]
                right[frame] = source[frame * channels + 1]
            }
        } else if last >= 1, inputs[last - 1].mNumberChannels == 1, let first = inputs[last - 1].mData {
            // Planar stereo: one buffer per channel.
            frames = min(frames, Self.frameCount(inputs[last - 1]))
            left.update(from: first.assumingMemoryBound(to: Float.self), count: frames)
            right.update(from: source, count: frames)
        } else {
            left.update(from: source, count: frames)
            right.update(from: source, count: frames)
        }
        return frames
    }

    /// Jumps to the target levels without a ramp.
    private func settle(to block: UnsafePointer<Float>) {
        live[Live.left] = block[Slot.gain] * block[Slot.leftFactor]
        live[Live.right] = block[Slot.gain] * block[Slot.rightFactor]
        live[Live.inputEnvelope] = 0
        live[Live.outputEnvelope] = 0
        meter.store(input: 0, output: 0)
    }

    private func applyGain(_ block: UnsafePointer<Float>, frames: Int) {
        let targetLeft = block[Slot.gain] * block[Slot.leftFactor]
        let targetRight = block[Slot.gain] * block[Slot.rightFactor]
        var gainLeft = live[Live.left]
        var gainRight = live[Live.right]
        var peak: Float = 0
        for frame in 0..<frames {
            var l = left[frame]
            var r = right[frame]
            // NaN or infinity would stay in the filter memory.
            l = l.isFinite ? min(max(l, -Self.ceiling), Self.ceiling) : 0
            r = r.isFinite ? min(max(r, -Self.ceiling), Self.ceiling) : 0
            peak = max(peak, abs(l), abs(r))
            gainLeft += (targetLeft - gainLeft) * gainSmoothing
            gainRight += (targetRight - gainRight) * gainSmoothing
            left[frame] = l * gainLeft
            right[frame] = r * gainRight
        }
        // Avoids denormals, which are slow on Intel.
        live[Live.left] = abs(targetLeft - gainLeft) < 1e-6 ? targetLeft : gainLeft
        live[Live.right] = abs(targetRight - gainRight) < 1e-6 ? targetRight : gainRight
        live[Live.inputEnvelope] = max(peak, live[Live.inputEnvelope] * expf(envelopeDecayPerFrame * Float(frames)))
    }

    private func applyEQ(_ block: UnsafePointer<Float>, frames: Int) {
        guard block[Slot.eqOn] > 0.5 else {
            live[Live.eqWasOn] = 0
            return
        }
        if live[Live.eqWasOn] < 0.5 {
            // Old filter memory would click.
            eqState.update(repeating: 0, count: Self.bandCount * 4)
            live[Live.eqWasOn] = 1
        }
        for band in 0..<Self.bandCount where block[Slot.bandActive + band] > 0.5 {
            let c = block + Slot.coefficients + band * 5
            let coefficients = BiquadCoefficients(b0: c[0], b1: c[1], b2: c[2], a1: c[3], a2: c[4])
            let memory = eqState + band * 4
            Self.filter(coefficients, samples: left, frames: frames, memory: memory)
            Self.filter(coefficients, samples: right, frames: frames, memory: memory + 2)
        }
    }

    private static func filter(
        _ coefficients: BiquadCoefficients,
        samples: UnsafeMutablePointer<Float>,
        frames: Int,
        memory: UnsafeMutablePointer<Float>
    ) {
        var z1 = memory[0]
        var z2 = memory[1]
        for frame in 0..<frames {
            samples[frame] = BiquadCoefficients.process(coefficients, samples[frame], z1: &z1, z2: &z2)
        }
        // Denormals again.
        if abs(z1) < 1e-20 { z1 = 0 }
        if abs(z2) < 1e-20 { z2 = 0 }
        memory[0] = z1
        memory[1] = z2
    }

    /// Limiter and fade-in. Both channels get the reduction of the louder one.
    private func finish(frames: Int, limits: Bool) {
        var fade = live[Live.fadeIn]
        var peak: Float = 0
        for frame in 0..<frames {
            var l = left[frame]
            var r = right[frame]
            let level = max(abs(l), abs(r))
            var scale: Float = 1
            if limits, level > AudioDSP.limiterKnee {
                scale = AudioDSP.softLimit(level) / level
            }
            if fade < 1 { fade = min(1, fade + fadeStep) }
            scale *= fade
            l *= scale
            r *= scale
            left[frame] = l
            right[frame] = r
            peak = max(peak, abs(l), abs(r))
        }
        live[Live.fadeIn] = fade
        let output = max(peak, live[Live.outputEnvelope] * expf(envelopeDecayPerFrame * Float(frames)))
        live[Live.outputEnvelope] = output
        meter.store(input: live[Live.inputEnvelope], output: output)
    }

    /// Every stream gets full stereo. Two mono streams of one device form a
    /// pair, any other gets the mix.
    private func write(to outputs: UnsafeMutableAudioBufferListPointer, frames: Int) {
        var index = 0
        while index < outputs.count {
            let buffer = outputs[index]
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else {
                index += 1
                continue
            }
            let channels = max(Int(buffer.mNumberChannels), 1)
            let count = min(frames, Self.frameCount(buffer))

            if channels >= 2 {
                let usesPreferred = outputs.count == 1
                    && stereoChannels.left < channels && stereoChannels.right < channels
                let l = usesPreferred ? stereoChannels.left : 0
                let r = usesPreferred ? stereoChannels.right : 1
                for frame in 0..<count {
                    data[frame * channels + l] = left[frame]
                    data[frame * channels + r] = right[frame]
                }
                index += 1
            } else if pairsMonoStreams, index + 1 < outputs.count, outputs[index + 1].mNumberChannels == 1,
                      let partner = outputs[index + 1].mData?.assumingMemoryBound(to: Float.self) {
                data.update(from: left, count: count)
                partner.update(from: right, count: min(frames, Self.frameCount(outputs[index + 1])))
                index += 2
            } else {
                for frame in 0..<count {
                    data[frame] = (left[frame] + right[frame]) * 0.5
                }
                index += 1
            }
        }
    }
}
