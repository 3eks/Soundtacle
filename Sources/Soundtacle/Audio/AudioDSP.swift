import Foundation

enum AudioDSP {
    /// Level where the soft limiter starts to bend peaks.
    static let limiterKnee: Float = 0.85

    /// Passes everything below the knee and bends peaks above it toward 1.
    @inline(__always)
    static func softLimit(_ value: Float) -> Float {
        let knee = limiterKnee
        let magnitude = abs(value)
        guard magnitude > knee else { return value }
        let excess = (magnitude - knee) / (1 - knee)
        let limited = knee + (1 - knee) * tanhf(excess)
        return value < 0 ? -limited : limited
    }
}

/// Biquad coefficients in transposed direct form II.
struct BiquadCoefficients: Equatable {
    var b0: Float = 1
    var b1: Float = 0
    var b2: Float = 0
    var a1: Float = 0
    var a2: Float = 0

    static let identity = BiquadCoefficients()

    var isIdentity: Bool {
        b0 == 1 && b1 == 0 && b2 == 0 && a1 == 0 && a2 == 0
    }

    /// Peaking filter from the RBJ Audio EQ Cookbook.
    static func peaking(frequency: Double, sampleRate: Double, gainDB: Double, q: Double) -> BiquadCoefficients {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.49, abs(gainDB) > 0.01 else {
            return .identity
        }
        let a = pow(10, gainDB / 40)
        let omega = 2 * Double.pi * frequency / sampleRate
        let cosW = cos(omega)
        let alpha = sin(omega) / (2 * max(q, 0.1))
        let a0 = 1 + alpha / a
        return BiquadCoefficients(
            b0: Float((1 + alpha * a) / a0),
            b1: Float((-2 * cosW) / a0),
            b2: Float((1 - alpha * a) / a0),
            a1: Float((-2 * cosW) / a0),
            a2: Float((1 - alpha / a) / a0)
        )
    }

    @inline(__always)
    static func process(_ c: BiquadCoefficients, _ sample: Float, z1: inout Float, z2: inout Float) -> Float {
        let out = c.b0 * sample + z1
        z1 = c.b1 * sample - c.a1 * out + z2
        z2 = c.b2 * sample - c.a2 * out
        return out
    }

    /// Frequency response of the filter in dB.
    static func magnitudeDB(_ c: BiquadCoefficients, frequency: Double, sampleRate: Double) -> Double {
        guard sampleRate > 0, frequency > 0 else { return 0 }
        let omega = 2 * Double.pi * frequency / sampleRate
        let cos1 = cos(omega)
        let cos2 = cos(2 * omega)

        func power(_ g0: Float, _ g1: Float, _ g2: Float) -> Double {
            let b0 = Double(g0), b1 = Double(g1), b2 = Double(g2)
            return b0 * b0 + b1 * b1 + b2 * b2
                + 2 * b0 * b1 * cos1
                + 2 * b1 * b2 * cos1
                + 2 * b0 * b2 * cos2
        }

        let numerator = power(c.b0, c.b1, c.b2)
        let denominator = power(1, c.a1, c.a2)
        guard numerator > 0, denominator > 0 else { return 0 }
        return 10 * log10(numerator / denominator)
    }
}

/// The filters of all ten bands.
struct EQCurve {
    static let q: Double = 1.41

    var coefficients: [BiquadCoefficients]

    init(gains: [Double], sampleRate: Double) {
        var list: [BiquadCoefficients] = []
        list.reserveCapacity(EQSettings.bandCount)
        for band in 0..<EQSettings.bandCount {
            let gain = band < gains.count ? gains[band] : 0
            list.append(BiquadCoefficients.peaking(
                frequency: EQSettings.frequencies[band],
                sampleRate: sampleRate,
                gainDB: gain,
                q: Self.q
            ))
        }
        coefficients = list
    }

    /// The bands run in series, so their gains in dB add up.
    func responseDB(at frequencies: [Double], sampleRate: Double) -> [Double] {
        frequencies.map { frequency in
            coefficients.reduce(0) { $0 + BiquadCoefficients.magnitudeDB($1, frequency: frequency, sampleRate: sampleRate) }
        }
    }
}
