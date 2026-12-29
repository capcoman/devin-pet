import AppKit
import ImageIO
import UniformTypeIdentifiers

// Renders a demo GIF of Mini Devin: idle -> working (dots) -> done (shake + check) -> idle.
// Usage: swift render_demo.swift <plush.png> <out.gif>

let args = CommandLine.arguments
guard args.count == 3 else { fatalError("usage: render_demo.swift <plush.png> <out.gif>") }
guard let plush = NSImage(contentsOfFile: args[1]),
      let plushCG = plush.cgImage(forProposedRect: nil, context: nil, hints: nil)
else { fatalError("cannot load plush") }

let W = 250, H = 300
let fps = 15.0
let dt = 1.0 / fps

// timeline (seconds)
enum Mood { case idle, working, celebrate }
func moodAt(_ t: Double) -> Mood {
    if t < 1.8 { return .idle }
    if t < 5.2 { return .working }
    if t < 8.2 { return .celebrate }
    return .idle
}
let totalT = 9.0
let frameCount = Int(totalT * fps)

// eased motion params (mirrors PetController.tick)
var rotPhase = 0.0, yPhase = 0.0
var rotF: CGFloat = 0.55, rotA: CGFloat = 0.02
var yF: CGFloat = 0.8, yA: CGFloat = 1.5
var pulseA: CGFloat = 0

let cs = CGColorSpaceCreateDeviceRGB()

func makeFrame(t: Double) -> CGImage {
    // targets per mood
    var tRotF: CGFloat = 0.55, tRotA: CGFloat = 0.02
    var tyF: CGFloat = 0.8, tyA: CGFloat = 1.5
    var tPulse: CGFloat = 0
    switch moodAt(t) {
    case .idle: break
    case .working:
        tRotF = 4;   tRotA = 0.04
        tyF = 4;     tyA = 1.5
    case .celebrate:
        tRotF = 5.5; tRotA = 0.06
        tyF = 2.75;  tyA = 3
        tPulse = 0.02
    }
    let k: CGFloat = 0.10 // faster settle so GIF transitions show clearly
    rotF += (tRotF - rotF) * k
    rotA += (tRotA - rotA) * k
    yF += (tyF - yF) * k
    yA += (tyA - yA) * k
    pulseA += (tPulse - pulseA) * k
    rotPhase += Double(rotF) * dt
    yPhase += Double(yF) * dt

    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

    // warm paper background
    let grad = CGGradient(colorsSpace: cs, colors: [
        CGColor(srgbRed: 0.99, green: 0.97, blue: 0.94, alpha: 1),
        CGColor(srgbRed: 0.93, green: 0.89, blue: 0.83, alpha: 1)
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: W/2, y: H), end: CGPoint(x: W/2, y: 0), options: [])

    // subtle floor shadow
    ctx.saveGState()
    ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10))
    ctx.fillEllipse(in: CGRect(x: W/2 - 55, y: 18, width: 110, height: 16))
    ctx.restoreGState()

    // sprite rect with margin (like PlushView canvas)
    let margin: CGFloat = 28
    var canvas = CGRect(x: 0, y: 0, width: W, height: H).insetBy(dx: margin, dy: margin)
    let ar = CGFloat(plushCG.width) / CGFloat(plushCG.height)
    var r = canvas
    if canvas.width / canvas.height > ar { r.size.width = canvas.height * ar } else { r.size.height = canvas.width / ar }
    r.origin.x = canvas.midX - r.width / 2
    r.origin.y = canvas.midY - r.height / 2
    canvas = r

    // motion transform about sprite center
    let y = abs(CGFloat(sin(yPhase))) * yA * 2.2
    let rot = CGFloat(sin(rotPhase)) * rotA
    let pulse = CGFloat(sin(rotPhase)) * pulseA
    ctx.saveGState()
    let ccx = canvas.midX, ccy = canvas.midY
    ctx.translateBy(x: ccx, y: ccy + y)
    ctx.rotate(by: rot)
    ctx.scaleBy(x: 1 + pulse, y: 1 + pulse)
    ctx.translateBy(x: -ccx, y: -ccy)
    ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 8,
                  color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22))
    ctx.draw(plushCG, in: canvas)
    ctx.restoreGState()

    // thinking dots (working) — same position/animation as the app
    let working = moodAt(t) == .working
    let dotFadeIn = min(1, max(0, (t - 2.0) / 0.4))
    let dotFadeOut = min(1, max(0, (8.4 - t) / 0.4))
    if working || (t >= 5.2 && t < 8.4 && dotFadeOut < 1) {
        let d = CGFloat(W) * 0.045
        for i in 0..<3 {
            let ph = t * (2 * .pi) / 0.8 - Double(i) * 0.27 * (2 * .pi) / 0.8
            var op = 0.15 + 0.85 * (0.5 + 0.5 * sin(ph))
            if !working { op *= dotFadeOut } else { op *= dotFadeIn }
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: op))
            ctx.fillEllipse(in: CGRect(
                x: CGFloat(W) * 0.70 + CGFloat(i) * d * 1.9,
                y: CGFloat(H) * 0.86,
                width: d, height: d))
        }
    }

    // done check (celebrate): pop in, hold, fade
    let cs0 = 5.3  // check start
    if t >= cs0 && t < cs0 + 1.6 {
        let e = t - cs0
        var scale: CGFloat = 0, alpha: CGFloat = 0
        if e < 0.12 { scale = CGFloat(e / 0.12) * 1.2; alpha = CGFloat(e / 0.12) }
        else if e < 0.25 { scale = 1.2 - CGFloat((e - 0.12) / 0.13) * 0.2; alpha = 1 }
        else { scale = 1; alpha = 1 }
        if e > 1.3 { alpha = 1 - CGFloat((e - 1.3) / 0.3) }
        let size = CGFloat(W) * 0.26 * scale
        let gx = CGFloat(W) - size - 14
        let gy = CGFloat(H) - size - 14
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setFillColor(CGColor(srgbRed: 0.20, green: 0.75, blue: 0.35, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: gx, y: gy, width: size, height: size))
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(size * 0.13)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let u = size / 10
        ctx.move(to: CGPoint(x: gx + 2.2 * u, y: gy + 4.8 * u))
        ctx.addLine(to: CGPoint(x: gx + 4.3 * u, y: gy + 2.9 * u))
        ctx.addLine(to: CGPoint(x: gx + 7.8 * u, y: gy + 7.0 * u))
        ctx.strokePath()
        ctx.restoreGState()
    }

    return ctx.makeImage()!
}

let outURL = URL(fileURLWithPath: args[2])
guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.gif.identifier as CFString,
                                                 frameCount, nil)
else { fatalError("gif dest failed") }
CGImageDestinationSetProperties(dest, [
    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
] as CFDictionary)
for i in 0..<frameCount {
    let img = makeFrame(t: Double(i) * dt)
    CGImageDestinationAddImage(dest, img, [
        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: dt]
    ] as CFDictionary)
}
guard CGImageDestinationFinalize(dest) else { fatalError("finalize failed") }
print("wrote \(args[2]) (\(frameCount) frames)")
