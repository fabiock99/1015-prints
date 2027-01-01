import Foundation

/// Small corrections by hand on top of a print profile, for what one's own printer does differently. Each from -1 to 1.
/// Meant for the print only: like the profiles they never touch the original, a saved picture or the layout tab.
public struct PrintAdjustment: Codable, Equatable, Hashable, Sendable {
    /// Above 0: warmer, away from blue.
    public var shadowWarmth = 0.0, lightWarmth = 0.0
    /// Above 0: lighter.
    public var shadowBrightness = 0.0, lightBrightness = 0.0
    public init(shadowWarmth: Double = 0, shadowBrightness: Double = 0, lightWarmth: Double = 0, lightBrightness: Double = 0) {
        self.shadowWarmth = shadowWarmth; self.shadowBrightness = shadowBrightness; self.lightWarmth = lightWarmth; self.lightBrightness = lightBrightness
    }
    public var isNone: Bool { self == PrintAdjustment() }

    /// The most that a slider does, in L*a*b*: b* for warmth, L* for brightness. The full correction moves the darkest black by b* 9.
    static let mostWarmth: Float = 15, mostBrightness: Float = 10

    /// How much a tone belongs to the shadows and to the lights, by its lightness L*. Both fade out in the mid tones.
    /// Brightness leaves black black, and nothing colours or darkens plain white: that is paper without ink.
    static func shares(atLightness l: Float) -> (shadowWarmth: Float, shadowBrightness: Float, lights: Float) {
        func rise(_ from: Float, _ to: Float) -> Float { let x = min(max((l - from) / (to - from), 0), 1); return x * x * (3 - 2 * x) }
        let shadows = 1 - rise(20, 60)
        return (shadows, shadows * rise(0, 20), rise(40, 80) * (1 - rise(80, 100)))
    }

    private static let linear: [Float] = (0...65535).map { let v = Float($0) / 65535; return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
    private static let coded: [UInt16] = (0...65535).map { let v = Float($0) / 65535; return UInt16(((v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055) * 65535).rounded()) }

    /// Changes finished numbers for the printer, 16 bits per channel, four channels, the last one unused.
    func apply(to numbers: inout [UInt16]) { numbers.withUnsafeMutableBufferPointer { apply(to: $0) } }

    func apply(to dots: UnsafeMutableBufferPointer<UInt16>) {
        guard !isNone else { return }
        let warmth = (Float(shadowWarmth) * Self.mostWarmth, Float(lightWarmth) * Self.mostWarmth), brightness = (Float(shadowBrightness) * Self.mostBrightness, Float(lightBrightness) * Self.mostBrightness)
        // L* in 1024 steps is fine enough for something this gentle.
        let shifts = (0...1024).map { step -> (l: Float, b: Float) in
            let share = Self.shares(atLightness: Float(step) * 100 / 1024)
            return (share.shadowBrightness * brightness.0 + share.lights * brightness.1, share.shadowWarmth * warmth.0 + share.lights * warmth.1)
        }
        func root(_ t: Float) -> Float { t > 0.008856 ? cbrtf(t) : 7.787 * t + 16 / 116 }
        func cube(_ t: Float) -> Float { t > 0.206893 ? t * t * t : (t - 16 / 116) / 7.787 }
        Self.linear.withUnsafeBufferPointer { linear in Self.coded.withUnsafeBufferPointer { coded in
            func store(_ value: Float) -> UInt16 { coded[Int(min(max(value, 0), 1) * 65535 + 0.5)] }
            for i in stride(from: 0, to: dots.count, by: 4) {
                let r = linear[Int(dots[i])], g = linear[Int(dots[i + 1])], b = linear[Int(dots[i + 2])]
                var fy = root(0.212639 * r + 0.715169 * g + 0.072192 * b)
                let l = 116 * fy - 16, shift = shifts[min(max(Int(l * 10.24 + 0.5), 0), 1024)]
                guard shift.l != 0 || shift.b != 0 else { continue }
                var fx = root((0.412391 * r + 0.357584 * g + 0.180481 * b) / 0.950456), fz = root((0.019331 * r + 0.119195 * g + 0.950532 * b) / 1.089058)
                let up = shift.l / 116
                fy += up; fx += up; fz += up - shift.b / 200
                let x = cube(fx) * 0.950456, y = cube(fy), z = cube(fz) * 1.089058
                dots[i] = store(3.240970 * x - 1.537383 * y - 0.498611 * z)
                dots[i + 1] = store(-0.969244 * x + 1.875968 * y + 0.041555 * z)
                dots[i + 2] = store(0.055630 * x - 0.203977 * y + 1.056972 * z)
            }
        } }
    }
}

/// Everything that prepares a photo for the printer: a print profile, and what was changed on top of it by hand.
public struct PrintSetting: Codable, Equatable, Hashable, Sendable {
    public var profile: PrintProfile, adjustment: PrintAdjustment
    public init(_ profile: PrintProfile = .neutral, _ adjustment: PrintAdjustment = .init()) { self.profile = profile; self.adjustment = adjustment }
    /// Converted to sRGB, nothing else.
    public static let plain = PrintSetting()
}
