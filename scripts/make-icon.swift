// Zeichnet das App-Icon in allen Größen. Das normale und das pinke der Beta.
// Aufruf aus dem Projektordner: swift scripts/make-icon.swift [Ordner der Assets]
// Braucht die Schrift Poppins Black auf dem Mac (frei lizenziert, OFL).
import AppKit
import CoreText

let ink = rgb(0x2B2A29), beige = rgb(0xD8CBA3), shade = rgb(0xC2B386), cream = rgb(0xFFF8DF), paper = rgb(0xFFFDF4)
let pink = rgb(0xFF2A74), green = rgb(0x9CC79B), passes = [rgb(0xFBD116), rgb(0xD93A86), rgb(0x00A9DC)] // yellow, magenta, cyan: the order in which the SELPHY prints
guard let poppins = NSFont(name: "Poppins-Black", size: 1000) as CTFont? else { fatalError("Poppins Black ist nicht installiert.") }

func rgb(_ hex: Int) -> CGColor { CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1) }

/// Origin at the top left, 1024 units wide.
struct Pen {
    let c: CGContext
    func shape(_ points: [(Double, Double)], round r: Double) -> CGPath {
        let p = CGMutablePath(), n = points.count, at = points.map { CGPoint(x: $0.0, y: $0.1) }
        p.move(to: CGPoint(x: (at[0].x + at[n - 1].x) / 2, y: (at[0].y + at[n - 1].y) / 2))
        for i in 0..<n { p.addArc(tangent1End: at[i], tangent2End: at[(i + 1) % n], radius: r) }
        p.closeSubpath()
        return p
    }
    func fill(_ path: CGPath, _ color: CGColor) { c.addPath(path); c.setFillColor(color); c.fillPath() }
    func outline(_ path: CGPath, _ width: Double) { c.addPath(path); c.setStrokeColor(ink); c.setLineWidth(width); c.setLineJoin(.round); c.setLineCap(.round); c.strokePath() }
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2, h / 2), cornerHeight: min(r, w / 2, h / 2), transform: nil) }
    func line(_ a: (Double, Double), _ b: (Double, Double), _ width: Double) { let p = CGMutablePath(); p.move(to: CGPoint(x: a.0, y: a.1)); p.addLine(to: CGPoint(x: b.0, y: b.1)); outline(p, width) }
    func inside(_ path: CGPath, _ body: () -> Void) { c.saveGState(); c.addPath(path); c.clip(); body(); c.restoreGState() }
}

func at(_ x: Double, _ y: Double) -> CGPoint { .init(x: x, y: y) }
func digit(_ s: String) -> CGPath { var u = Array(s.utf16), g: [CGGlyph] = [0]; CTFontGetGlyphsForCharacters(poppins, &u, &g, 1); return CTFontCreatePathForGlyph(poppins, g[0], nil)! }
/// Poppins Black draws its 5 almost closed. Same weight, but an open bowl and a wider gap, shaped like the 0 beside it.
let five: CGPath = {
    let p = CGMutablePath(); func c(_ a: Double, _ b: Double, _ d: Double, _ e: Double, _ x: Double, _ y: Double) { p.addCurve(to: at(x, y), control1: at(a, b), control2: at(d, e)) }
    p.move(to: at(600, 731)); p.addLine(to: at(80, 731)); p.addLine(to: at(80, 318)); p.addLine(to: at(292, 318))
    c(302, 338, 322, 348, 346, 348); c(388, 348, 412, 312, 412, 258); c(412, 204, 388, 168, 346, 168); c(312, 168, 292, 188, 286, 222)
    p.addLine(to: at(66, 222)); c(74, 84, 176, -12, 344, -12); c(524, -12, 634, 96, 634, 260); c(634, 412, 548, 510, 414, 510); c(364, 510, 322, 496, 292, 470)
    p.addLine(to: at(292, 546)); p.addLine(to: at(600, 546)); p.closeSubpath(); return p
}()
/// 10 over 15, tight, both lines equally wide, filling 0...1 across; y down. Returns the path and its height.
func number(_ last: CGPath) -> (CGPath, Double) {
    let all = CGMutablePath(); var top = 0.0
    for two in [digit("0"), last] {
        let one = digit("1"), a = one.boundingBoxOfPath, b = two.boundingBoxOfPath, line = CGMutablePath()
        line.addPath(one, transform: .init(translationX: -a.minX, y: 0)); line.addPath(two, transform: .init(translationX: a.width + 24 - b.minX, y: 0))
        let k = 1 / line.boundingBoxOfPath.width
        all.addPath(line, transform: CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: 0, ty: top + 731 * k)); top += 731 * k + 38 * k
    }
    return (all, all.boundingBoxOfPath.maxY)
}
extension CGPath {
    /// Every point through any mapping: this is how the lettering lies on the sheet.
    func mapped(_ f: (CGPoint) -> CGPoint) -> CGPath {
        let p = CGMutablePath(); var last = CGPoint.zero
        func line(_ b: CGPoint) { let a = last; for i in 1...12 { let t = Double(i) / 12; p.addLine(to: f(at(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))) }; last = b }
        applyWithBlock { e in let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: last = q[0]; p.move(to: f(last))
            case .addLineToPoint: line(q[0])
            case .addQuadCurveToPoint: let a = last, c = q[0], b = q[1]; for i in 1...24 { let t = Double(i) / 24, u = 1 - t; p.addLine(to: f(at(u * u * a.x + 2 * u * t * c.x + t * t * b.x, u * u * a.y + 2 * u * t * c.y + t * t * b.y))) }; last = b
            case .addCurveToPoint: let a = last, c = q[0], d = q[1], b = q[2]; for i in 1...24 { let t = Double(i) / 24, u = 1 - t, (k0, k1, k2, k3) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t); p.addLine(to: f(at(k0 * a.x + k1 * c.x + k2 * d.x + k3 * b.x, k0 * a.y + k1 * c.y + k2 * d.y + k3 * b.y))) }; last = b
            default: p.closeSubpath() } }
        return p
    }
}
/// The printer. The sheet leans exactly as the front does, and so does the lettering.
func draw(_ p: Pen, sheet: CGColor, lettering: CGColor) {
    let w = 30.0
    let body = p.shape([(196, 346), (404, 250), (790, 250), (828, 610), (196, 610)], round: 62)
    p.c.saveGState(); p.c.translateBy(x: 0, y: 14); p.outline(body, w * 2); p.fill(body, ink); p.c.restoreGState()
    p.outline(body, w * 2); p.fill(body, ink)
    p.fill(p.shape([(196, 346), (396, 254), (424, 610), (196, 610)], round: 50), shade)
    p.fill(p.shape([(424, 250), (790, 250), (828, 610), (454, 610)], round: 50), beige)
    for i in 0..<3 { p.line((250, 448 + Double(i) * 44), (358, 448 + Double(i) * 44), 16) }
    // Display and buttons.
    p.fill(p.shape([(468, 288), (622, 288), (632, 392), (478, 392)], round: 24), ink)
    p.fill(p.shape([(485, 304), (605, 304), (613, 376), (493, 376)], round: 12), green)
    for (i, color) in passes.enumerated() { let dot = p.box(661 + Double(i) * 40, 318, 25, 44, 12.5); p.fill(dot, color); p.outline(dot, 11) }
    // The slot, and the print in front of it.
    p.fill(p.shape([(478, 432), (776, 432), (782, 488), (484, 488)], round: 27), ink)
    // 0.1 to the side for every step down, like the front.
    let lean = 0.1, x = 517.0, y = 440.0, width = 226.0, end = 856.0
    let card = p.shape([(x, y), (x + width, y), (x + width + (end - y) * lean, end), (x + (end - y) * lean, end)], round: 26)
    p.inside(CGPath(rect: CGRect(x: 0, y: 462, width: 1024, height: 562), transform: nil)) { p.outline(card, w * 1.9); p.fill(card, sheet) }
    let (path, h) = number(five), k = 188.0, top = 462 + (end - 462 - h * k) / 2
    p.fill(path.mapped { let v = top + $0.y * k; return at(x + (width - k) / 2 + $0.x * k + (v - y) * lean, v) }, lettering)
}

let assets = URL(filePath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "SelphyPrints/Assets.xcassets")
for (name, tile, sheet, lettering) in [("AppIcon", cream, pink, paper), ("AppIconBeta", pink, paper, pink)] {
    let folder = assets.appending(path: "\(name).appiconset")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for size in [16, 32, 64, 128, 256, 512, 1024] {
        let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: Double(size)); c.scaleBy(x: Double(size) / 1024, y: -Double(size) / 1024)
        let p = Pen(c: c)
        // The tile of macOS: 824 units with a border of 100.
        p.fill(p.box(100, 100, 824, 824, 186), tile)
        let scale = 0.94
        c.translateBy(x: 512 * (1 - scale), y: 512 * (1 - scale) - 38); c.scaleBy(x: scale, y: scale)
        draw(p, sheet: sheet, lettering: lettering)
        try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: folder.appending(path: "icon-\(size).png"))
    }
}
