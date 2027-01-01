// Its names are constants, only not marked as such.
@preconcurrency import ColorSync
import CoreGraphics
import Foundation

/// How a photo is prepared for the printer. Never a filter: it only makes up for what the printer does to colours.
public enum PrintProfile: String, Codable, CaseIterable, Sendable {
    /// Converted to sRGB, nothing else.
    case neutral
    /// Bright tones and skin corrected, shadows almost left alone.
    case brightTones
    /// Every tone corrected by the measured profile.
    case full
}

/// The measured colours of the printer, from a file that the user chooses. It is not part of the app and must not be.
///
/// Used for two things that have nothing to do with each other: preparing a photo, and showing how a finished sheet
/// will look. All of it goes through ColorSync itself: drawing with Core Graphics quietly adds black point
/// compensation, and the darkest black would look like L* 3 instead of the 13 the printer reaches.
public final class PrinterProfile: Equatable, @unchecked Sendable {
    public enum ProfileError: LocalizedError {
        case unsuitable
        public var errorDescription: String? { "This is not a printer profile for RGB data." }
    }

    public let url: URL, name: String
    private let data: Data
    private let profile: ColorSyncProfile

    public init(url: URL) throws {
        let data = try Data(contentsOf: url)
        func text(_ from: Int) -> String { data.count > from + 4 ? String(decoding: data[(data.startIndex + from)..<(data.startIndex + from + 4)], as: UTF8.self) : "" }
        guard text(12) == "prtr", text(16) == "RGB ", let profile = ColorSyncProfileCreate(data as CFData, nil)?.takeRetainedValue(),
              ["A2B1", "B2A0"].allSatisfy({ ColorSyncProfileContainsTag(profile, $0 as CFString) }) else { throw ProfileError.unsuitable }
        self.url = url; self.data = data; self.profile = profile
        name = url.deletingPathExtension().lastPathComponent
    }

    public static func == (a: PrinterProfile, b: PrinterProfile) -> Bool { a === b || a.data == b.data }

    /// A profile for this printer that is already installed on the Mac.
    public static func installed(in folders: [URL] = [URL.libraryDirectory, URL(filePath: "/Library")].map { $0.appending(path: "ColorSync/Profiles") }) -> URL? {
        folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .first { ["icc", "icm"].contains($0.pathExtension.lowercased()) && $0.lastPathComponent.localizedCaseInsensitiveContains("CP1500") && (try? PrinterProfile(url: $0)) != nil }
    }

    // MARK: Preparing

    /// The numbers for the printer. They count as sRGB from now on and are never converted again, or the correction would cancel itself out.
    /// Rounded to 8 bits only once, at the very end.
    static func prepare(_ dots: CGImage, as setting: PrintSetting, for printer: PrinterProfile?) throws -> Bitmap {
        try finish(numbers(of: dots, as: setting.profile, for: printer), dots.width, dots.height, with: setting.adjustment)
    }

    /// The slow part, without the changes by hand.
    static func numbers(of dots: CGImage, as profile: PrintProfile, for printer: PrinterProfile?) throws -> [UInt16] {
        if profile == .neutral { return try numbers(of: dots, in: Bitmap.Space.sRGB.cgSpace) }
        guard let printer else { throw ImagingError.noPrinterProfile }
        return try printer.corrected(dots, as: profile)
    }

    /// The quick part: the changes by hand, and down to 8 bits.
    static func finish(_ numbers: [UInt16], _ width: Int, _ height: Int, with adjustment: PrintAdjustment) throws -> Bitmap {
        var result = Bitmap(white: width, height), failure: (any Error)?
        result.write { target in
            nonisolated(unsafe) let target = target
            do { try inBands(height) { rows in
                let from = rows.lowerBound * width * 4
                var band = Array(numbers[from..<(rows.upperBound * width * 4)])
                adjustment.apply(to: &band)
                for i in band.indices where i % 4 != 3 { target[from + i] = UInt8((UInt32(band[i]) * 255 + 32767) / 65535) }
            } } catch { failure = error }
        }
        if let failure { throw failure }
        return result
    }

    private func corrected(_ dots: CGImage, as kind: PrintProfile) throws -> [UInt16] {
        let width = dots.width, height = dots.height
        // Wide enough for everything a camera delivers.
        let wide = try Self.numbers(of: dots, in: CGColorSpace(name: CGColorSpace.rommrgb)!)
        var corrected = try Self.convert(wide, width, height, from: Self.named(kColorSyncROMMRGBProfile), to: profile, intent: kColorSyncRenderingIntentPerceptual)
        guard kind == .brightTones else { return corrected }
        let plain = try Self.numbers(of: dots, in: Bitmap.Space.sRGB.cgSpace)
        let linear = (0...65535).map { value -> Float in let v = Float(value) / 65535; return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
        corrected.withUnsafeMutableBufferPointer { target in
            for i in stride(from: 0, to: width * height * 4, by: 4) {
                let y = 0.2126 * linear[Int(plain[i])] + 0.7152 * linear[Int(plain[i + 1])] + 0.0722 * linear[Int(plain[i + 2])]
                let w = Self.correction(atLightness: y > 0.008856 ? 116 * cbrtf(y) - 16 : 903.3 * y)
                for c in i..<(i + 3) { target[c] = UInt16((Float(plain[c]) * (1 - w) + Float(target[c]) * w).rounded()) }
            }
        }
        return corrected
    }

    /// How much of the correction a tone gets, by its lightness L*: a fifth in the shadows, all of it from 60 on.
    static func correction(atLightness lightness: Float) -> Float {
        let x = min(max((lightness - 15) / 45, 0), 1)
        return 0.2 + 0.8 * x * x * (3 - 2 * x)
    }

    // MARK: Simulating

    /// How much of what the profile says is shown. It was measured on another printer, and beside real prints it is
    /// far too strong: the shadows too blue, the contrast too low.
    public static let usualStrength = 0.2

    /// How the sheet will look on paper, for the screen. Takes the very numbers the printer gets, whatever prepared them.
    /// `strength` 1: exactly what the profile says, without black point compensation; 0: the plain numbers.
    public func simulation(of sheet: Bitmap, strength: Double = usualStrength) throws -> CGImage {
        let share = UInt32((min(max(strength, 0), 1) * 256).rounded()), width = sheet.width
        var result = Bitmap(white: width, sheet.height, space: .displayP3), failure: (any Error)?
        result.write { target in
            nonisolated(unsafe) let target = target
            do { try inBands(sheet.height) { rows in
                // ColorSync's objects stay within one band.
                let from = rows.lowerBound * width * 4, numbers = sheet.pixels[from..<(rows.upperBound * width * 4)].map { UInt16($0) * 257 }, screen = Self.named(kColorSyncDisplayP3Profile)
                let measured = try Self.convert(numbers, width, rows.count, from: self.profile, to: screen, intent: kColorSyncRenderingIntentRelative)
                let plain = share == 256 ? measured : try Self.convert(numbers, width, rows.count, from: Self.named(kColorSyncSRGBProfile), to: screen, intent: kColorSyncRenderingIntentRelative)
                for i in measured.indices where i % 4 != 3 {
                    let seen = (UInt32(measured[i]) * share + UInt32(plain[i]) * (256 - share)) / 256
                    target[from + i] = UInt8((seen * 255 + 32767) / 65535)
                }
            } } catch { failure = error }
        }
        if let failure { throw failure }
        return try result.cgImage()
    }

    /// What the printer makes of colours when it tries to hit each as closely as it can (16 bit Display P3 in, Lab out).
    func closest(to colours: [UInt16], _ width: Int, _ height: Int) throws -> [UInt16] {
        let ink = try Self.convert(colours, width, height, from: Self.named(kColorSyncDisplayP3Profile), to: profile, intent: kColorSyncRenderingIntentRelative)
        return try Self.convert(ink, width, height, from: profile, to: Self.named(kColorSyncGenericLabProfile), intent: kColorSyncRenderingIntentRelative)
    }

    // MARK: ColorSync

    static func named(_ name: Unmanaged<CFString>) -> ColorSyncProfile { ColorSyncProfileCreateWithName(name.takeUnretainedValue())!.takeUnretainedValue() }

    /// 16 bits per channel, four channels, the last one unused.
    private static func numbers(of image: CGImage, in space: CGColorSpace) throws -> [UInt16] {
        var numbers = [UInt16](repeating: 0, count: image.width * image.height * 4)
        try numbers.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 16, bytesPerRow: image.width * 8, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue) else { throw ImagingError.outOfMemory }
            context.interpolationQuality = .none
            context.setRenderingIntent(.relativeColorimetric)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return numbers
    }

    static func convert(_ numbers: [UInt16], _ width: Int, _ height: Int, from: ColorSyncProfile, to: ColorSyncProfile, intent: Unmanaged<CFString>) throws -> [UInt16] {
        func step(_ profile: ColorSyncProfile, _ tag: Unmanaged<CFString>) -> [CFString: Any] {
            [kColorSyncProfile.takeUnretainedValue(): profile, kColorSyncRenderingIntent.takeUnretainedValue(): intent.takeUnretainedValue(),
             kColorSyncTransformTag.takeUnretainedValue(): tag.takeUnretainedValue(), kColorSyncBlackPointCompensation.takeUnretainedValue(): false]
        }
        guard let transform = ColorSyncTransformCreate([step(from, kColorSyncTransformDeviceToPCS), step(to, kColorSyncTransformPCSToDevice)] as CFArray, nil)?.takeRetainedValue() else { throw ImagingError.unreadable }
        var result = [UInt16](repeating: 0, count: numbers.count)
        let layout = ColorSyncDataLayout(Int(kColorSyncAlphaNoneSkipLast.rawValue) | Int(kColorSyncByteOrder16Little))
        let isDone = numbers.withUnsafeBytes { source in result.withUnsafeMutableBytes { target in
            ColorSyncTransformConvert(transform, width, height, target.baseAddress!, kColorSync16BitInteger, layout, width * 8, source.baseAddress!, kColorSync16BitInteger, layout, width * 8, nil)
        } }
        guard isDone else { throw ImagingError.unreadable }
        return result
    }
}
