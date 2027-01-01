import SelphyCore
import SwiftUI

/// What was found out about the card that is looked at in the colour tab. Only for the eye: nothing here is printed.
@Observable
final class Findings {
    var analysis: PrintAnalysis?
    /// The original and the print, to read colours from.
    @ObservationIgnored var before: Dots?
    @ObservationIgnored var after: Dots?
    /// The mouse on the card, 0...1 in both directions.
    var point: CGPoint?

    struct Dots {
        private let data: Data, width: Int, height: Int
        init?(_ image: CGImage) { guard let data = image.dataProvider?.data as Data? else { return nil }; self.data = data; width = image.width; height = image.height }

        /// As the sRGB numbers everybody knows, 0...255.
        func colour(at point: CGPoint) -> [Int]? {
            let x = Int(point.x * Double(width)), y = Int(point.y * Double(height)), index = (y * width + x) * 4
            guard x >= 0, y >= 0, x < width, y < height, index + 2 < data.count,
                  let colour = CGColor(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, components: (0..<3).map { CGFloat(data[index + $0]) / 255 } + [1])?
                    .converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .relativeColorimetric, options: nil)?.components else { return nil }
            return colour.prefix(3).map { Int((min(max($0, 0), 1) * 255).rounded()) }
        }
    }
}

/// The two warnings, as they are remembered.
enum Warnings {
    static let dark = "marksDark", unprintable = "marksUnprintable", limit = "darkLimit"
    private static let last = "marksLast"

    /// The J key, as in Lightroom: off, and then the same ones again.
    static func toggle(hasProfile: Bool) {
        let own = UserDefaults.own, now = [dark, unprintable].filter(own.bool)
        if !now.isEmpty { own.set(now, forKey: last); now.forEach { own.set(false, forKey: $0) }; return }
        let wanted = own.stringArray(forKey: last) ?? [dark, unprintable]
        for key in hasProfile ? wanted : [dark] { own.set(true, forKey: key) }
    }
}

/// Follows the mouse over a page. Clicks and drags go through to what lies below.
struct ColourProbe: View {
    let findings: Findings
    @State private var size = CGSize.zero

    var body: some View {
        Color.clear.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .background(HoverReader { place in
                findings.point = place.flatMap { size.width > 0 && size.height > 0 ? CGPoint(x: $0.x / size.width, y: $0.y / size.height) : nil }
            })
            .allowsHitTesting(false)
    }
}

/// AppKit follows the mouse also where another view takes the clicks.
private struct HoverReader: NSViewRepresentable {
    let moved: (CGPoint?) -> Void

    final class Tracker: NSView {
        var moved: (CGPoint?) -> Void = { _ in }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with event: NSEvent) { moved(convert(event.locationInWindow, from: nil)) }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseExited(with event: NSEvent) { moved(nil) }
    }

    func makeNSView(context: Context) -> Tracker { let view = Tracker(); view.moved = moved; return view }
    func updateNSView(_ view: Tracker, context: Context) { view.moved = moved }
}

/// The marked spots, over the card.
struct MarkLayer: View {
    let findings: Findings
    @AppStorage(Warnings.dark, store: .own) private var showsDark = false
    @AppStorage(Warnings.unprintable, store: .own) private var showsUnprintable = false
    @AppStorage(Warnings.limit, store: .own) private var limit = PrintAnalysis.darkest

    var body: some View {
        if let marks = findings.analysis?.marks(darkBelow: showsDark ? limit : nil, unprintable: showsUnprintable) {
            Image(decorative: marks, scale: 1).resizable().interpolation(.none).allowsHitTesting(false)
        }
    }
}

struct AnalysisSection: View {
    let findings: Findings, hasProfile: Bool
    @AppStorage(Warnings.dark, store: .own) private var showsDark = false
    @AppStorage(Warnings.unprintable, store: .own) private var showsUnprintable = false
    @AppStorage(Warnings.limit, store: .own) private var limit = PrintAnalysis.darkest
    @AppStorage("showsHistogram", store: .own) private var showsHistogram = false
    @AppStorage("showsValues", store: .own) private var showsValues = false

    var body: some View {
        FoldSection("Analysis", value: showsDark || showsUnprintable ? "On" : "Off", info: info, source: .farbenwerk, key: "opensAnalysis") {
            Toggle(isOn: $showsDark) { label("Too Dark", PrintAnalysis.darkMark, showsDark ? findings.analysis?.darkShare(below: limit) : nil) }
            if showsDark {
                VStack(spacing: 4) {
                    LabeledContent("Darker than") {
                        HStack(spacing: 8) {
                            if limit != PrintAnalysis.darkest { Button("Reset") { limit = PrintAnalysis.darkest }.controlSize(.small) }
                            Text("L* \(Int(limit))").monospacedDigit()
                        }
                    }
                    Slider(value: $limit, in: 3...25, step: 1) { Text("Threshold") } minimumValueLabel: { Text("less") } maximumValueLabel: { Text("more") }.labelsHidden().font(.caption)
                }
            }
            Toggle(isOn: $showsUnprintable) { label("Unprintable Colors", PrintAnalysis.unprintableMark, showsUnprintable ? findings.analysis?.unprintableShare : nil) }.disabled(!hasProfile)
            Toggle("Histogram", isOn: $showsHistogram)
            if showsHistogram { HistogramView(histogram: findings.analysis?.histogram, dark: showsDark ? limit : nil).frame(height: 90) }
            Toggle("Color Values", isOn: $showsValues)
            if showsValues { ColourValues(findings: findings) }
        }
    }

    private var info: [InfoNote] {
        [InfoNote(nil, "Shows where the print will differ from your photo. Only to look at, nothing is changed. Press J to turn the two warnings off and on."),
         InfoNote("Too Dark", "Blue spots are darker than the deepest black the SELPHY can print, about L* \(Int(PrintAnalysis.darkest)). Detail is lost there. L* is lightness, from 0 for black to 100 for white."),
         InfoNote("Unprintable Colors", "Pink spots have colors the SELPHY cannot reach. They come out visibly different, mostly duller."),
         InfoNote("Histogram", "How often each tone occurs, dark on the left, bright on the right."),
         InfoNote("Color Values", "Red, green and blue under the mouse, from 0 to 255: in your photo and as expected in print."),
         InfoNote("Where This Comes From", "Histogram and original values are read from your photo. Everything about the print is calculated with a color profile measured on a CP1500 by farbenwerk. Your printer may differ a little.")]
    }

    private func label(_ title: String, _ mark: [UInt8], _ share: Double?) -> some View {
        HStack(spacing: 7) {
            Circle().fill(Color(.sRGB, red: Double(mark[0]) / 255, green: Double(mark[1]) / 255, blue: Double(mark[2]) / 255)).frame(width: 9, height: 9)
            Text(title).lineLimit(1).fixedSize()
            Spacer(minLength: 2)
            if let share { Text(share > 0 && share < 0.01 ? "< 1 %" : share.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary) }
        }
    }
}

/// How often each tone occurs in the photos of the card, dark on the left.
private struct HistogramView: View {
    let histogram: PrintAnalysis.Histogram?
    let dark: Double?

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(.sRGB, white: 0.1)))
            if let dark {
                let mark = PrintAnalysis.darkMark, x = Double(PrintAnalysis.grey(ofLightness: Float(dark))) / 255 * size.width
                context.fill(Path(CGRect(x: 0, y: 0, width: x, height: size.height)), with: .color(Color(.sRGB, red: Double(mark[0]) / 255, green: Double(mark[1]) / 255, blue: Double(mark[2]) / 255, opacity: 0.35)))
            }
            guard let histogram else { return }
            func curve(_ row: [Double], isClosed: Bool) -> Path {
                Path { path in
                    let points = row.enumerated().map { CGPoint(x: Double($0) / 255 * size.width, y: size.height - $1 * (size.height - 4)) }
                    if isClosed { path.move(to: CGPoint(x: 0, y: size.height)); points.forEach { path.addLine(to: $0) }; path.addLine(to: CGPoint(x: size.width, y: size.height)); path.closeSubpath() } else { path.addLines(points) }
                }
            }
            context.drawLayer { layer in
                layer.blendMode = .screen
                for (row, colour) in [(histogram.red, Color(.sRGB, red: 0.75, green: 0.12, blue: 0.12)), (histogram.green, Color(.sRGB, red: 0.1, green: 0.62, blue: 0.15)), (histogram.blue, Color(.sRGB, red: 0.15, green: 0.3, blue: 0.85))] { layer.fill(curve(row, isClosed: true), with: .color(colour)) }
            }
            context.stroke(curve(histogram.light, isClosed: false), with: .color(.white.opacity(0.85)), lineWidth: 1)
        }
        .clipShape(.rect(cornerRadius: 6)).accessibilityLabel("Histogram")
    }
}

/// The colour under the mouse, in the original and on paper.
private struct ColourValues: View {
    let findings: Findings

    var body: some View {
        let point = findings.point
        VStack(spacing: 5) {
            row("Original", point.flatMap { findings.before?.colour(at: $0) })
            row("In print", point.flatMap { findings.after?.colour(at: $0) })
        }
        .help("Red, green and blue from 0 to 255, in sRGB")
    }

    private func row(_ title: String, _ colour: [Int]?) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 4)
            if let colour {
                ForEach(Array(zip(["R", "G", "B"], colour)), id: \.0) { name, value in Text("\(name) \(value)").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing) }
                RoundedRectangle(cornerRadius: 3).fill(Color(.sRGB, red: Double(colour[0]) / 255, green: Double(colour[1]) / 255, blue: Double(colour[2]) / 255)).strokeBorder(.primary.opacity(0.3)).frame(width: 16, height: 16)
            } else { Text("Point at the photo").foregroundStyle(.secondary) }
        }
        .frame(height: 18)
    }
}
