import AppKit
import CoreGraphics
import Foundation

let artifactDir = URL(fileURLWithPath: "/Users/lizhuolun/.gemini/antigravity/brain/efe2110e-7ff5-4756-8231-2ea5cbd9a96e")

func renderIcon(size: CGFloat, drawContent: (CGContext, CGRect, CGFloat) -> Void) -> NSImage {
    let img = NSImage(size: NSSize(width: size, height: size))
    img.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        img.unlockFocus()
        return img
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    let inset = size * 0.097
    let card = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let r = card.width * 0.2237
    let squircle = CGPath(roundedRect: card, cornerWidth: r, cornerHeight: r, transform: nil)

    // Outer ambient shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.038,
        color: NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 0.28).cgColor
    )
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    drawContent(ctx, card, r)
    ctx.restoreGState()

    img.unlockFocus()
    return img
}

func savePNG(_ image: NSImage, to url: URL, width: Int, height: Int) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { fatalError("bitmap alloc failed") }
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let cs = CGColorSpaceCreateDeviceRGB()

// =========================================================================
// Concept A: Apple Native Ceramic (Clean White/Silver + Interlocking Signal Link + Live Dot)
// =========================================================================
let conceptA = renderIcon(size: 1024) { ctx, card, r in
    let w = card.width
    let cx = card.midX
    let cy = card.midY

    // Pearl white to subtle cool alabaster gradient
    let bg = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.995, green: 0.997, blue: 1.0, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.945, green: 0.962, blue: 0.985, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.895, green: 0.925, blue: 0.965, alpha: 1).cgColor
    ] as CFArray, locations: [0.0, 0.58, 1.0])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: cx, y: card.maxY), end: CGPoint(x: cx, y: card.minY), options: [])

    // Soft sky glow behind center
    let glow = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.08, green: 0.52, blue: 1.0, alpha: 0.14).cgColor,
        NSColor(calibratedRed: 0.08, green: 0.52, blue: 1.0, alpha: 0.0).cgColor
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: cx, y: cy), startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: w * 0.42, options: [])

    // Subtle concentric orbital track
    ctx.saveGState()
    ctx.setStrokeColor(NSColor(calibratedRed: 0.10, green: 0.25, blue: 0.55, alpha: 0.08).cgColor)
    ctx.setLineWidth(w * 0.012)
    ctx.addArc(center: CGPoint(x: cx, y: cy), radius: w * 0.34, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    // Interlocking twin rounded capsules (seamless network handoff) tilted 35 deg
    func drawCapsule(angle: CGFloat, dx: CGFloat, dy: CGFloat, colors: [CGColor]) {
        ctx.saveGState()
        ctx.translateBy(x: cx + dx, y: cy + dy)
        ctx.rotate(by: angle)
        let cw = w * 0.37
        let ch = w * 0.20
        let cr = ch / 2
        let outer = CGPath(roundedRect: CGRect(x: -cw/2, y: -ch/2, width: cw, height: ch), cornerWidth: cr, cornerHeight: cr, transform: nil)
        let strokeW = w * 0.068

        ctx.setShadow(offset: CGSize(width: 0, height: -w * 0.015), blur: w * 0.032, color: NSColor(calibratedRed: 0.0, green: 0.25, blue: 0.65, alpha: 0.24).cgColor)
        ctx.addPath(outer)
        ctx.setLineWidth(strokeW)
        ctx.replacePathWithStrokedPath()
        ctx.clip()

        let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: -cw/2, y: ch/2), end: CGPoint(x: cw/2, y: -ch/2), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    drawCapsule(angle: .pi * 0.22, dx: -w * 0.075, dy: -w * 0.035, colors: [
        NSColor(calibratedRed: 0.02, green: 0.44, blue: 0.96, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.72, blue: 0.98, alpha: 1).cgColor
    ])
    drawCapsule(angle: .pi * 0.22, dx: w * 0.075, dy: w * 0.035, colors: [
        NSColor(calibratedRed: 0.14, green: 0.30, blue: 0.86, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.05, green: 0.54, blue: 0.99, alpha: 1).cgColor
    ])

    // Live connected emerald status badge orb on upper-right orbit
    let dotCenter = CGPoint(x: cx + w * 0.245, y: cy + w * 0.24)
    let dotR = w * 0.072
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -w * 0.010), blur: w * 0.022, color: NSColor(calibratedRed: 0.08, green: 0.72, blue: 0.38, alpha: 0.45).cgColor)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotR * 1.28, y: dotCenter.y - dotR * 1.28, width: dotR * 2.56, height: dotR * 2.56))
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2))
    ctx.clip()
    let gDot = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.25, green: 0.90, blue: 0.52, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.08, green: 0.72, blue: 0.40, alpha: 1).cgColor
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gDot, start: CGPoint(x: dotCenter.x, y: dotCenter.y + dotR), end: CGPoint(x: dotCenter.x, y: dotCenter.y - dotR), options: [])
    ctx.restoreGState()

    // Crisp rim
    ctx.setStrokeColor(NSColor(calibratedWhite: 0.0, alpha: 0.08).cgColor)
    ctx.setLineWidth(w * 0.008)
    ctx.addPath(CGPath(roundedRect: card.insetBy(dx: w * 0.004, dy: w * 0.004), cornerWidth: r, cornerHeight: r, transform: nil))
    ctx.strokePath()
}

// =========================================================================
// Concept B: Obsidian Dark Tool (Raycast / Linear style — Geometric "A" Node Prism)
// =========================================================================
let conceptB = renderIcon(size: 1024) { ctx, card, r in
    let w = card.width
    let cx = card.midX
    let cy = card.midY

    // Deep obsidian slate gradient
    let bg = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.145, green: 0.160, blue: 0.205, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.075, green: 0.082, blue: 0.112, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.045, green: 0.050, blue: 0.072, alpha: 1).cgColor
    ] as CFArray, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: cx, y: card.maxY), end: CGPoint(x: cx, y: card.minY), options: [])

    // Subtle studio top-center cyan/indigo backlight
    let spot = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.22, green: 0.62, blue: 1.0, alpha: 0.34).cgColor,
        NSColor(calibratedRed: 0.32, green: 0.25, blue: 0.95, alpha: 0.12).cgColor,
        NSColor(calibratedRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.0).cgColor
    ] as CFArray, locations: [0.0, 0.48, 1.0])!
    ctx.drawRadialGradient(spot, startCenter: CGPoint(x: cx, y: cy + w * 0.14), startRadius: 0, endCenter: CGPoint(x: cx, y: cy + w * 0.05), endRadius: w * 0.52, options: [])

    // Subtle precision grid dots
    ctx.saveGState()
    ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.06).cgColor)
    let step = w / 10.0
    for ix in 1..<10 {
        for iy in 1..<10 {
            let px = card.minX + CGFloat(ix) * step
            let py = card.minY + CGFloat(iy) * step
            ctx.fillEllipse(in: CGRect(x: px - 2.2, y: py - 2.2, width: 4.4, height: 4.4))
        }
    }
    ctx.restoreGState()

    // Geometric architectural "A" formed by two crisp glowing struts + pulse crossbar
    let apex = CGPoint(x: cx, y: cy + w * 0.265)
    let leftBase = CGPoint(x: cx - w * 0.235, y: cy - w * 0.235)
    let rightBase = CGPoint(x: cx + w * 0.235, y: cy - w * 0.235)
    let barLeft = CGPoint(x: cx - w * 0.125, y: cy - w * 0.035)
    let barRight = CGPoint(x: cx + w * 0.125, y: cy - w * 0.035)

    // Left & right titanium-white legs
    let aPath = CGMutablePath()
    aPath.move(to: leftBase)
    aPath.addLine(to: apex)
    aPath.addLine(to: rightBase)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -w * 0.014), blur: w * 0.035, color: NSColor(calibratedRed: 0.15, green: 0.65, blue: 1.0, alpha: 0.35).cgColor)
    ctx.addPath(aPath)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(w * 0.088)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let legGrad = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedWhite: 1.0, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.80, green: 0.88, blue: 0.98, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.56, green: 0.66, blue: 0.82, alpha: 1.0).cgColor
    ] as CFArray, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(legGrad, start: CGPoint(x: cx, y: apex.y + 40), end: CGPoint(x: cx, y: leftBase.y - 40), options: [])
    ctx.restoreGState()

    // Glowing electric-cyan bridge bar (AutoNet connection beam)
    let barPath = CGMutablePath()
    barPath.move(to: barLeft)
    barPath.addLine(to: barRight)

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: w * 0.045, color: NSColor(calibratedRed: 0.12, green: 0.85, blue: 1.0, alpha: 0.85).cgColor)
    ctx.addPath(barPath)
    ctx.setLineCap(.round)
    ctx.setLineWidth(w * 0.068)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let beamGrad = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.15, green: 0.92, blue: 0.86, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.22, green: 0.68, blue: 1.0, alpha: 1).cgColor
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(beamGrad, start: barLeft, end: barRight, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // Subtle luminous node accent above apex
    let haloR = w * 0.042
    let topDot = CGPoint(x: cx, y: apex.y + w * 0.005)
    ctx.setFillColor(NSColor(calibratedRed: 0.35, green: 0.95, blue: 1.0, alpha: 1.0).cgColor)
    ctx.fillEllipse(in: CGRect(x: topDot.x - haloR * 0.55, y: topDot.y - haloR * 0.55, width: haloR * 1.1, height: haloR * 1.1))

    // Metallic top-lit dark border
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor)
    ctx.setLineWidth(w * 0.010)
    ctx.addPath(CGPath(roundedRect: card.insetBy(dx: w * 0.005, dy: w * 0.005), cornerWidth: r - w * 0.005, cornerHeight: r - w * 0.005, transform: nil))
    ctx.strokePath()
}

// =========================================================================
// Concept C: Aurora Liquid Glass (Indigo-Violet-Teal + Layered Translucent Rings & Core)
// =========================================================================
let conceptC = renderIcon(size: 1024) { ctx, card, r in
    let w = card.width
    let cx = card.midX
    let cy = card.midY

    // Deep indigo -> royal violet -> luminous teal aurora
    let bg = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.12, green: 0.10, blue: 0.32, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.26, green: 0.18, blue: 0.62, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.54, blue: 0.78, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.16, green: 0.80, blue: 0.74, alpha: 1).cgColor
    ] as CFArray, locations: [0.0, 0.35, 0.72, 1.0])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: card.minX, y: card.minY), end: CGPoint(x: card.maxX, y: card.maxY), options: [])

    // Soft magenta-pink ambient orb in top-left for rich glass refraction
    let orb1 = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.75, green: 0.32, blue: 0.98, alpha: 0.45).cgColor,
        NSColor(calibratedRed: 0.75, green: 0.32, blue: 0.98, alpha: 0.0).cgColor
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(orb1, startCenter: CGPoint(x: card.minX + w * 0.22, y: card.maxY - w * 0.20), startRadius: 0, endCenter: CGPoint(x: card.minX + w * 0.22, y: card.maxY - w * 0.20), endRadius: w * 0.55, options: [])

    // Two intersecting frosted glass circles (representing dual networks / auto bridge)
    let ringR = w * 0.225
    let leftC = CGPoint(x: cx - w * 0.115, y: cy - w * 0.015)
    let rightC = CGPoint(x: cx + w * 0.115, y: cy + w * 0.015)

    for (center, fillAlpha) in [(leftC, 0.24), (rightC, 0.32)] {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -w * 0.018), blur: w * 0.035, color: NSColor(calibratedRed: 0.05, green: 0.04, blue: 0.22, alpha: 0.35).cgColor)
        let circleRect = CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2)
        ctx.addEllipse(in: circleRect)
        ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: fillAlpha).cgColor)
        ctx.fillPath()
        ctx.addEllipse(in: circleRect)
        ctx.setLineWidth(w * 0.014)
        ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.58).cgColor)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Crisp bright intersection lens (vesica piscis) filled with pure radiant white
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: leftC.x - ringR, y: leftC.y - ringR, width: ringR * 2, height: ringR * 2))
    ctx.clip()
    ctx.addEllipse(in: CGRect(x: rightC.x - ringR, y: rightC.y - ringR, width: ringR * 2, height: ringR * 2))
    ctx.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.94).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Specular border
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.26).cgColor)
    ctx.setLineWidth(w * 0.010)
    ctx.addPath(CGPath(roundedRect: card.insetBy(dx: w * 0.005, dy: w * 0.005), cornerWidth: r - w * 0.005, cornerHeight: r - w * 0.005, transform: nil))
    ctx.strokePath()
}

// =========================================================================
// Concept D: Fresh Mint-Ocean Ribbon (Continuous Smooth Pulse Wave + Floating Node)
// =========================================================================
let conceptD = renderIcon(size: 1024) { ctx, card, r in
    let w = card.width
    let cx = card.midX
    let cy = card.midY

    // Vibrant emerald-mint to sky-cobalt gradient
    let bg = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedRed: 0.05, green: 0.24, blue: 0.58, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.04, green: 0.58, blue: 0.80, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.18, green: 0.84, blue: 0.68, alpha: 1).cgColor
    ] as CFArray, locations: [0.0, 0.52, 1.0])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: card.minX, y: card.minY), end: CGPoint(x: card.maxX, y: card.maxY), options: [])

    // Subtle soft white glow in center
    let glow = CGGradient(colorsSpace: cs, colors: [
        NSColor(calibratedWhite: 1.0, alpha: 0.26).cgColor,
        NSColor(calibratedWhite: 1.0, alpha: 0.0).cgColor
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: cx, y: cy + w * 0.08), startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: w * 0.48, options: [])

    // Continuous smooth "N / Pulse" AutoNet ribbon path
    let path = CGMutablePath()
    path.move(to: CGPoint(x: cx - w * 0.28, y: cy - w * 0.14))
    path.addCurve(
        to: CGPoint(x: cx - w * 0.06, y: cy + w * 0.19),
        control1: CGPoint(x: cx - w * 0.20, y: cy - w * 0.14),
        control2: CGPoint(x: cx - w * 0.16, y: cy + w * 0.19)
    )
    path.addCurve(
        to: CGPoint(x: cx + w * 0.08, y: cy - w * 0.16),
        control1: CGPoint(x: cx + w * 0.02, y: cy + w * 0.19),
        control2: CGPoint(x: cx + w * 0.00, y: cy - w * 0.16)
    )
    path.addCurve(
        to: CGPoint(x: cx + w * 0.28, y: cy + w * 0.14),
        control1: CGPoint(x: cx + w * 0.16, y: cy - w * 0.16),
        control2: CGPoint(x: cx + w * 0.20, y: cy + w * 0.14)
    )

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -w * 0.016), blur: w * 0.030, color: NSColor(calibratedRed: 0.02, green: 0.16, blue: 0.34, alpha: 0.36).cgColor)
    ctx.addPath(path)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(w * 0.086)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    // Two clean endpoint status dots
    let pStart = CGPoint(x: cx - w * 0.28, y: cy - w * 0.14)
    let pEnd = CGPoint(x: cx + w * 0.28, y: cy + w * 0.14)
    for pt in [pStart, pEnd] {
        let dr = w * 0.032
        ctx.setFillColor(NSColor(calibratedRed: 0.05, green: 0.56, blue: 0.78, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: pt.x - dr, y: pt.y - dr, width: dr * 2, height: dr * 2))
    }

    // Specular border
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor)
    ctx.setLineWidth(w * 0.010)
    ctx.addPath(CGPath(roundedRect: card.insetBy(dx: w * 0.005, dy: w * 0.005), cornerWidth: r - w * 0.005, cornerHeight: r - w * 0.005, transform: nil))
    ctx.strokePath()
}

// Save individual icons (512x512)
let icons: [(String, String, String, NSImage)] = [
    ("concept_a.png", "A · 极简苹果白瓷风", "双环互联 + 在线绿点", conceptA),
    ("concept_b.png", "B · 深空暗黑极客风", "几何 A 节点光束（Linear/Raycast 风）", conceptB),
    ("concept_c.png", "C · 液态玻璃极光风", "双网交融磨砂镜片", conceptC),
    ("concept_d.png", "D · 清新薄荷脉冲风", "流动连接波纹丝带", conceptD)
]

for (file, _, _, img) in icons {
    try savePNG(img, to: artifactDir.appendingPathComponent(file), width: 512, height: 512)
}

// Render 2x2 showcase board on soft light neutral backdrop
let boardW: CGFloat = 1280
let boardH: CGFloat = 1120
let board = NSImage(size: NSSize(width: boardW, height: boardH))
board.lockFocus()
if let ctx = NSGraphicsContext.current?.cgContext {
    ctx.setFillColor(NSColor(calibratedRed: 0.955, green: 0.962, blue: 0.975, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: boardW, height: boardH))

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 34, weight: .bold),
        .foregroundColor: NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.18, alpha: 1)
    ]
    let header = NSAttributedString(string: "AutoNet 图标方案预览", attributes: titleAttrs)
    header.draw(at: NSPoint(x: (boardW - header.size().width) / 2, y: boardH - 72))

    let positions: [(CGFloat, CGFloat)] = [
        (160, 560), (760, 560),
        (160, 75),  (760, 75)
    ]

    for (idx, (_, title, sub, img)) in icons.enumerated() {
        let (x, y) = positions[idx]
        let cardBox = CGRect(x: x - 40, y: y - 20, width: 440, height: 455)
        let cardPath = CGPath(roundedRect: cardBox, cornerWidth: 28, cornerHeight: 28, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 16, color: NSColor(calibratedWhite: 0, alpha: 0.06).cgColor)
        ctx.addPath(cardPath)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        img.draw(in: NSRect(x: x + 20, y: y + 95, width: 320, height: 320))

        let tAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.20, alpha: 1)
        ]
        let sAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: NSColor(calibratedRed: 0.42, green: 0.46, blue: 0.54, alpha: 1)
        ]
        let tStr = NSAttributedString(string: title, attributes: tAttr)
        let sStr = NSAttributedString(string: sub, attributes: sAttr)
        tStr.draw(at: NSPoint(x: cardBox.midX - tStr.size().width / 2, y: y + 48))
        sStr.draw(at: NSPoint(x: cardBox.midX - sStr.size().width / 2, y: y + 18))
    }
}
board.unlockFocus()
try savePNG(board, to: artifactDir.appendingPathComponent("autonet_icon_showcase.png"), width: Int(boardW), height: Int(boardH))
print("All 4 concepts rendered successfully!")
