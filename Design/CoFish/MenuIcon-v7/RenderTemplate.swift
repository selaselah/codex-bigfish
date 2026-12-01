import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct Shape: Decodable { var name: String; var path: String; var ink: Bool; var strokeWidth: Double? }
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let shapes = try JSONDecoder().decode([Shape].self, from: Data(contentsOf: root.appendingPathComponent("Shapes.json")))

func svgPath(_ string: String) throws -> CGPath {
    let regex = try NSRegularExpression(pattern: "[A-Za-z]|[-+]?(?:[0-9]*\\.[0-9]+|[0-9]+\\.?[0-9]*)(?:[eE][-+]?[0-9]+)?")
    let range = NSRange(string.startIndex..<string.endIndex, in: string)
    let tokens = regex.matches(in: string, range: range).map { String(string[Range($0.range, in: string)!]) }
    let p = CGMutablePath()
    var i = 0, cmd = "", current = CGPoint.zero
    func number() throws -> CGFloat {
        guard i < tokens.count, let n = Double(tokens[i]) else { throw NSError(domain: "SVGNumber", code: i) }
        i += 1; return CGFloat(n)
    }
    while i < tokens.count {
        if tokens[i].rangeOfCharacter(from: .letters) != nil && Double(tokens[i]) == nil { cmd = tokens[i]; i += 1 }
        switch cmd {
        case "M": current = CGPoint(x: try number(), y: try number()); p.move(to: current); cmd = "L"
        case "L": current = CGPoint(x: try number(), y: try number()); p.addLine(to: current)
        case "H": current.x = try number(); p.addLine(to: current)
        case "V": current.y = try number(); p.addLine(to: current)
        case "C":
            let a = CGPoint(x: try number(), y: try number()), b = CGPoint(x: try number(), y: try number())
            current = CGPoint(x: try number(), y: try number()); p.addCurve(to: current, control1: a, control2: b)
        case "Z", "z": p.closeSubpath(); cmd = ""
        default: throw NSError(domain: "UnsupportedSVGCommand:\(cmd)", code: i)
        }
    }
    return p
}
let paths = try shapes.map { try svgPath($0.path) }
var inkPath: CGPath = CGMutablePath()
for (shape, path) in zip(shapes, paths) {
    let geometry = shape.strokeWidth.map { path.copy(strokingWithWidth: CGFloat($0), lineCap: .round, lineJoin: .round, miterLimit: 2) } ?? path
    inkPath = shape.ink ? inkPath.union(geometry) : inkPath.subtracting(geometry)
}
// Require complete source geometry before any drawing clip. This catches
// lost hair tips instead of silently cropping them to fit the frame.
let sourceFrame = CGRect(x: 0, y: 0, width: 1024, height: 1024)
let sourceBounds = inkPath.boundingBoxOfPath
guard sourceFrame.contains(sourceBounds) else { throw NSError(domain: "SourceInkOutsideFrame: \(sourceBounds)", code: 0) }
let boundsData = try JSONSerialization.data(withJSONObject: ["x": sourceBounds.minX, "y": sourceBounds.minY, "width": sourceBounds.width, "height": sourceBounds.height], options: [.prettyPrinted, .sortedKeys])
try boundsData.write(to: root.appendingPathComponent("Source-Bounds.json"))

func draw(_ c: CGContext, side: CGFloat, white: Bool = false) {
    c.saveGState()
    c.translateBy(x: 0, y: side)
    c.scaleBy(x: side / 1152, y: -side / 1152)
    c.translateBy(x: 64, y: 64)
    c.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    c.setFillColor((white ? NSColor.white : NSColor.black).cgColor)
    c.addPath(inkPath); c.fillPath()
    c.restoreGState()
}

func bitmap(side: Int, white: Bool = false) throws -> CGImage {
    guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw NSError(domain: "Bitmap", code: 0) }
    draw(c, side: CGFloat(side), white: white)
    guard let image = c.makeImage() else { throw NSError(domain: "Image", code: 0) }; return image
}
func savePNG(_ image: CGImage, _ url: URL, dpi: Int) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw NSError(domain: "PNGDestination", code: 0) }
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "PNGFinalize", code: 0) }
}
for (scale, suffix) in [(1, ""), (2, "@2x"), (3, "@3x")] {
    try savePNG(try bitmap(side: 18 * scale), root.appendingPathComponent("CoFish-Menu\(suffix).png"), dpi: 72 * scale)
}
try savePNG(try bitmap(side: 144), root.appendingPathComponent("CoFish-Menu-Large.png"), dpi: 72)
var media = CGRect(x: 0, y: 0, width: 18, height: 18)
let pdfURL = root.appendingPathComponent("CoFish-Menu.pdf")
guard let pdf = CGContext(pdfURL as CFURL, mediaBox: &media, nil) else { throw NSError(domain: "PDF", code: 0) }
pdf.beginPDFPage(nil); draw(pdf, side: 18); pdf.endPDFPage(); pdf.closePDF()

// A review sheet shows both system tint appearances and the actual 18px size.
let w = 360, h = 128
let board = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
board.setFillColor(NSColor.white.cgColor); board.fill(CGRect(x: 0, y: 0, width: 180, height: h))
board.setFillColor(NSColor(calibratedWhite: 0.10, alpha: 1).cgColor); board.fill(CGRect(x: 180, y: 0, width: 180, height: h))
for (x, white) in [(CGFloat(18), false), (CGFloat(198), true)] {
    board.draw(try bitmap(side: 76, white: white), in: CGRect(x: x, y: 26, width: 76, height: 76))
    board.draw(try bitmap(side: 18, white: white), in: CGRect(x: x + 116, y: 55, width: 18, height: 18))
}
try savePNG(board.makeImage()!, root.appendingPathComponent("CoFish-Menu-Preview.png"), dpi: 72)

let report = try [1,2,3].map { scale -> [String: Any] in
    let image = try bitmap(side: 18 * scale)
    let data = image.dataProvider!.data! as Data
    var maxRGB: UInt8 = 0, nonzeroAlpha = 0, edgeAlpha = 0
    for y in 0..<image.height { for x in 0..<image.width {
        let i = y * image.bytesPerRow + x * 4
        maxRGB = max(maxRGB, data[i], data[i+1], data[i+2])
        if data[i+3] > 0 { nonzeroAlpha += 1; if x == 0 || y == 0 || x == image.width-1 || y == image.height-1 { edgeAlpha += 1 } }
    } }
    guard maxRGB == 0 && nonzeroAlpha > 0 && edgeAlpha == 0 else { throw NSError(domain: "TemplateInkOrGutter", code: scale) }
    return ["scale": scale, "pixels": image.width, "maxRGB": maxRGB, "nonzeroAlpha": nonzeroAlpha, "edgeAlpha": edgeAlpha]
}
let reportData = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
try reportData.write(to: root.appendingPathComponent("Template-Validation.json"))
print("PASS: black-only alpha templates @1x/@2x/@3x, transparent border, vector PDF, light/dark and18px review")
