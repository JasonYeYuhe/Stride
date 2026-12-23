// The App Store's captioned frames (RELEASE-1.5.2.md S2): a real capture under a short caption.
// Compiled by hand or by a script with `xcrun swiftc -O`, never part of a build.
//
//   caption_frames <captions.json> <locale> <raw dir> <out dir> <width>x<height> [frame ...]
//
// captions.json: { "<frame>": { "<locale>": "caption", … }, … }; "\n" is a line break. <raw dir>
// holds <frame>.png, a capture whose pixels are used as they are: scaled evenly, corners rounded,
// never retouched. The output is an opaque PNG of exactly <width>x<height>. A capture shorter than
// it is wide (the cropped widget) is centred in the space under the caption instead of running off
// the bottom edge. A frame can also be cards cut out of captures: <frame>.1.png, <frame>.2.png, …
// are stacked, centred, in that order.
//
//   caption_frames --crop-card <capture> <out.png> <n>
//
// cuts the n-th card of a light-mode capture (1 = the top one, -1 = the last): a full-width run of
// the app's card colour, #F2F2F7, at 7 % of the width.
//
// Exit 1 when a capture or a caption is missing, or a caption does not fit two lines at the
// smallest size: nothing is cut or ellipsized silently.
import AppKit
import CoreText

func fail(_ message: String) -> Never { FileHandle.standardError.write(Data("✗ \(message)\n".utf8)); exit(1) }

let args = Array(CommandLine.arguments.dropFirst())

func load(_ path: String) -> CGImage? {
    CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

func write(_ image: CGImage?, _ path: String) {
    guard let image, let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)
    else { fail("cannot write \(path)") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("cannot write \(path)") }
}

if args.first == "--crop-card" {
    guard args.count == 4, let n = Int(args[3]), n != 0, let shot = load(args[1]) else { fail("--crop-card <capture> <out.png> <n>") }
    let (w, h) = (shot.width, shot.height)
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    pixels.withUnsafeMutableBytes { buffer in
        CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
            .draw(shot, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    func isCard(_ x: Int, _ y: Int) -> Bool {
        let i = (y * w + x) * 4
        return abs(Int(pixels[i]) - 242) <= 1 && abs(Int(pixels[i + 1]) - 242) <= 1 && abs(Int(pixels[i + 2]) - 247) <= 1
    }
    // The card's padding is empty at both sides, so its colour runs unbroken from top to bottom there.
    let (left, right) = (w * 7 / 100, w - 1 - w * 7 / 100)
    var cards: [(top: Int, bottom: Int)] = [], start: Int?
    for y in 0...h {
        if y < h, isCard(left, y), isCard(right, y) { start = start ?? y } else if let top = start {
            if y - top > h * 4 / 100 { cards.append((top, y)) }
            start = nil
        }
    }
    let index = n > 0 ? n - 1 : cards.count + n
    guard cards.indices.contains(index) else { fail("\(args[1]): \(cards.count) card(s), no number \(n)") }
    let card = cards[index], middle = (card.top + card.bottom) / 2
    var (x0, x1) = (left, right)
    while x0 > 0, isCard(x0 - 1, middle) { x0 -= 1 }
    while x1 < w - 1, isCard(x1 + 1, middle) { x1 += 1 }
    write(shot.cropping(to: CGRect(x: x0, y: card.top, width: x1 - x0 + 1, height: card.bottom - card.top)), args[2])
    print("ok card \(n) of \(cards.count), \(x1 - x0 + 1)x\(card.bottom - card.top)")
    exit(0)
}

guard args.count >= 5 else { fail("caption_frames <captions.json> <locale> <raw dir> <out dir> <width>x<height> [frame ...]") }
let size = args[4].split(separator: "x").compactMap { Int($0) }
guard size.count == 2, let json = FileManager.default.contents(atPath: args[0]),
      let captions = try? JSONDecoder().decode([String: [String: String]].self, from: json) else { fail("bad size or captions file") }
let (locale, raw, out) = (args[1], args[2], args[3])
let frames = args.count > 5 ? Array(args[5...]) : captions.keys.sorted()
let W = CGFloat(size[0]), H = CGFloat(size[1])
let green = CGColor(srgbRed: 0.90, green: 0.965, blue: 0.915, alpha: 1)   // the app's green, very light
let ink = CGColor(srgbRed: 0.06, green: 0.20, blue: 0.11, alpha: 1)

func lines(_ text: String, _ points: CGFloat, width: CGFloat) -> [CTLine] {
    let style = NSMutableParagraphStyle()
    style.lineBreakStrategy = [.hangulWordPriority, .pushOut]
    let string = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: points, weight: .bold), .paragraphStyle: style,
        NSAttributedString.Key(kCTLanguageAttributeName as String): locale,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink])
    let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil)
    let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(string), CFRange(), path, nil)
    return CTFrameGetLines(frame) as! [CTLine]
}

for frame in frames {
    guard let caption = captions[frame]?[locale] else { fail("\(frame): no \(locale) caption") }
    var shots = (1...9).map { "\(raw)/\(frame).\($0).png" }.prefix { FileManager.default.fileExists(atPath: $0) }.compactMap(load)
    let cards = !shots.isEmpty
    if !cards {
        guard let shot = load("\(raw)/\(frame).png") else { fail("no \(raw)/\(frame).png") }
        shots = [shot]
    }

    let textWidth = W * 0.88
    var points = W * 0.082
    var set = lines(caption, points, width: textWidth)
    let wanted = caption.contains("\n") ? caption.split(separator: "\n").count : 2
    while set.count > wanted, points > W * 0.055 { points -= 1; set = lines(caption, points, width: textWidth) }
    if set.count > wanted { fail("\(frame) \(locale): \"\(caption)\" needs \(set.count) lines") }

    guard let context = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("no context") }
    context.interpolationQuality = .high
    context.setFillColor(green)
    context.fill(CGRect(x: 0, y: 0, width: W, height: H))

    // The caption block is the same height on every frame, one line or two, so the devices line up.
    let leading = points * 1.22, block = W * 0.31
    var y = H - (block - leading * CGFloat(set.count)) / 2 - points * 0.95 - W * 0.02
    for line in set {
        let width = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
        context.textPosition = CGPoint(x: (W - width) / 2, y: y)
        CTLineDraw(line, context)
        y -= leading
    }

    let centred = cards || shots[0].width > shots[0].height
    let shotWidth = W * (centred ? 0.90 : 0.86), gap = W * 0.04, room = H - block
    let heights = shots.map { shotWidth * CGFloat($0.height) / CGFloat($0.width) }
    let total = heights.reduce(0, +) + gap * CGFloat(shots.count - 1)
    if centred, total > room - gap { fail("\(frame) \(locale): the cards are \(Int(total)) px high, the space is \(Int(room - gap))") }
    var top = centred ? room - (room - total) * 0.40 : room
    for (shot, height) in zip(shots, heights) {
        let rect = CGRect(x: (W - shotWidth) / 2, y: top - height, width: shotWidth, height: height)
        // The app's cards have 16 pt corners on a 408 pt card; the capture's own white corners go.
        // A Home Screen widget's are rounder, and outside them the crop still has wallpaper.
        let radius = shotWidth * (frame == "02_widget" ? 0.115 : centred ? 0.055 : 0.12)
        let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -W * 0.008), blur: W * 0.035,
                          color: CGColor(srgbRed: 0, green: 0.2, blue: 0.08, alpha: 0.28))
        context.addPath(shape); context.setFillColor(.white); context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(shape); context.clip()
        context.draw(shot, in: rect)
        context.restoreGState()
        top -= height + gap
    }

    try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    write(context.makeImage(), "\(out)/\(frame).png")
    print("ok \(locale) \(frame) \(set.count) line(s) at \(Int(points)) pt")
}
