//
//  marketing_frame.swift
//  SilverScreen
//
//  Puts raw simulator screenshots on a captioned background at exact App Store
//  pixel sizes: framed screenshots (`marketing.py frame`) and the product page
//  header and search results art (`marketing.py header`), and the frames of the
//  looping header video (`marketing.py header --motion`). The script writes the
//  job list:
//
//    swift scripts/marketing_frame.swift jobs.json
//
//  macOS only. SwiftUI's ImageRenderer draws everything, so there are no packages
//  and no downloaded device bezels.
//

import AppKit
import SwiftUI

/// One image to write. Sizes are pixels. `kind` is `screenshot` (default, one
/// `input`), `header` (no input), `search` (one `input`, the phone shown), or
/// `event` (`inputs`: a full-bleed background, then the posters along the strip;
/// In-App Event card or details art, by its shape), or
/// `header-motion`: `frames` PNGs of the header written into the `output` folder,
/// with the film running `loops` pattern lengths along the strip over the loop.
struct Job: Decodable {
    let kind: String?
    let input: String?
    let inputs: [String]?
    let output: String
    let caption: String
    let subcaption: String?
    let width: Double
    let height: Double
    let device: String
    let appearance: String
    let frames: Int?
    let loops: Int?
}

/// Brand colors from the app icon's teal film strip and the in-app accent.
enum Palette {
    static let tealDeep = Color(red: 0.05, green: 0.17, blue: 0.22)
    static let tealMid = Color(red: 0.11, green: 0.33, blue: 0.40)
    static let teal = Color(red: 0.18, green: 0.45, blue: 0.53)
    static let silver = Color(red: 0.95, green: 0.96, blue: 0.97)
    static let mist = Color(red: 0.86, green: 0.91, blue: 0.93)
    static let accent = Color(red: 0.98, green: 0.51, blue: 0.08)
}

/// How a device's screen and body are drawn. Radii and camera are shares of the
/// framed screen's width, from each simulator's framebuffer mask (iPhone 17 Pro
/// Max, iPad Pro 13", iPhone Duo): the mask's corner run divided by 1.53, the
/// reach of a continuous corner.
struct DeviceLook {
    /// Hinge side on the iPhone Duo outer screen.
    var leadingCorner: Double
    var trailingCorner: Double
    /// Camera hole drawn over the screen: centre and diameter.
    var camera: (x: Double, y: Double, diameter: Double)?
    /// A faint fold down the middle of the unfolded iPhone Duo.
    var crease = false
    /// Fit the whole device above the bottom edge, so its outline shows. A new
    /// shape like the Duo's is only recognisable whole.
    var whole = false

    static func of(_ device: String) -> DeviceLook {
        switch device {
            case "ipad":
                DeviceLook(leadingCorner: 0.022, trailingCorner: 0.022)
            case "duo":
                // Mask 1252 × 1780, 106 pt runs; framed by its long side in landscape.
                DeviceLook(leadingCorner: 0.039, trailingCorner: 0.039, crease: true, whole: true)
            case "duo-outer":
                // Mask 466 × 678: square at the hinge (5 pt runs), round away from
                // it (59 pt). Camera measured from the outer screen in Device Hub.
                DeviceLook(
                    leadingCorner: 0.007,
                    trailingCorner: 0.083,
                    camera: (x: 0.897, y: 0.068, diameter: 0.082),
                    whole: true
                )
            default:
                DeviceLook(leadingCorner: 0.14, trailingCorner: 0.14)
        }
    }
}

/// The full App Store image: caption on top, the screenshot in a slim device
/// outline below, running off the bottom edge (or whole, for the iPhone Duo).
struct FramedShot: View {
    let job: Job
    let screenshot: NSImage

    private var isDark: Bool { job.appearance == "dark" }
    /// Squat canvases (iPad, both iPhone Duo screens) take the tablet proportions;
    /// a tall phone canvas is over 2:1.
    private var isSquat: Bool { job.height / job.width < 1.6 }
    /// The unfolded iPhone Duo inner screen is the one landscape set.
    private var isLandscape: Bool { job.width > job.height }
    /// Type and spacing scale with the short side, so a landscape canvas reads
    /// like its portrait twin instead of blowing the caption up.
    private var unit: Double { min(job.width, job.height) / 1320 }
    /// Caption band height; landscape tightens it so the device stays large.
    private var captionHeight: Double { (isLandscape ? 440 : isSquat ? 560 : 700) * unit }

    var body: some View {
        let look = DeviceLook.of(job.device)
        let bezel = (isSquat ? 22 : 20) * unit
        let aspect = screenshot.size.height / max(screenshot.size.width, 1)
        let widest = job.width * (isSquat ? 0.78 : 0.765)
        // A whole device shrinks until its body clears the bottom margin.
        let fitted = (job.height - captionHeight - 110 * unit - 2 * bezel) / aspect
        let screenWidth = look.whole ? min(widest, fitted) : widest

        ZStack(alignment: .top) {
            BrandBackground(isDark: isDark, size: CGSize(width: job.width, height: job.height))
            VStack(spacing: 0) {
                VStack(spacing: 26 * unit) {
                    Text(job.caption)
                        .font(.system(size: (isSquat ? 84 : 104) * unit, weight: .bold))
                        .tracking(-1.5 * unit)
                        .foregroundStyle(isDark ? Color.white : Palette.tealDeep)
                    if let subcaption = job.subcaption, !subcaption.isEmpty {
                        Text(subcaption)
                            // About 70% of the caption's size: the product page shows
                            // each screenshot at roughly a third of its width, so
                            // anything smaller is unreadable there.
                            .font(.system(size: (isSquat ? 58 : 72) * unit, weight: .semibold))
                            .foregroundStyle(isDark ? Color.white.opacity(0.85) : Palette.teal)
                    }
                }
                .multilineTextAlignment(.center)
                .lineSpacing(4 * unit)
                .frame(width: job.width * 0.86)
                .padding(.top, (isLandscape ? 100 : isSquat ? 130 : 160) * unit)
                .frame(height: captionHeight, alignment: .top)

                PhoneFrame(
                    screenshot: screenshot,
                    screenWidth: screenWidth,
                    look: look,
                    bezel: bezel,
                    unit: unit,
                    isDark: isDark
                )
            }
        }
        .frame(width: job.width, height: job.height, alignment: .top)
        .clipped()
    }
}

/// A screenshot in a slim device outline with a soft shadow.
struct PhoneFrame: View {
    let screenshot: NSImage
    let screenWidth: Double
    let look: DeviceLook
    let bezel: Double
    let unit: Double
    let isDark: Bool

    /// The screen's outline; the body follows it, `grow` points out.
    private func outline(grow: Double) -> UnevenRoundedRectangle {
        let leading = screenWidth * look.leadingCorner + grow
        let trailing = screenWidth * look.trailingCorner + grow
        return UnevenRoundedRectangle(
            topLeadingRadius: leading,
            bottomLeadingRadius: leading,
            bottomTrailingRadius: trailing,
            topTrailingRadius: trailing,
            style: .continuous
        )
    }

    var body: some View {
        let aspect = screenshot.size.height / max(screenshot.size.width, 1)
        Image(nsImage: screenshot)
            .resizable()
            .interpolation(.high)
            .frame(width: screenWidth, height: screenWidth * aspect)
            .overlay {
                if look.crease {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.07), .white.opacity(0.10), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 10 * unit)
                }
            }
            .overlay(alignment: .topLeading) {
                if let camera = look.camera {
                    let diameter = screenWidth * camera.diameter
                    Circle()
                        .fill(Color.black)
                        .frame(width: diameter, height: diameter)
                        .offset(
                            x: screenWidth * camera.x - diameter / 2,
                            y: screenWidth * aspect * camera.y - diameter / 2
                        )
                }
            }
            .clipShape(outline(grow: 0))
            .padding(bezel)
            .background(outline(grow: bezel).fill(Color(white: 0.06)))
            .overlay(
                outline(grow: bezel)
                    .strokeBorder(Color.white.opacity(isDark ? 0.22 : 0.5), lineWidth: 3 * unit)
            )
            .shadow(color: .black.opacity(isDark ? 0.55 : 0.28), radius: 60 * unit, y: 30 * unit)
    }
}

/// Teal gradient with a warm glow (dark) or silver with a teal glow (light).
struct BrandBackground: View {
    let isDark: Bool
    let size: CGSize
    /// Warm orange glow on dark screenshots; the header art uses a cool teal glow,
    /// since orange over a large teal field turns muddy.
    var warmGlow = true
    /// Multiplies the glow's strength; the header video pulses it around 1.
    var glowScale = 1.0

    var body: some View {
        let reach = max(size.width, size.height)
        ZStack {
            if isDark {
                LinearGradient(colors: [Palette.tealMid, Palette.tealDeep], startPoint: .top, endPoint: .bottom)
                RadialGradient(
                    colors: [(warmGlow ? Palette.accent.opacity(0.22 * glowScale) : Palette.teal.opacity(0.45 * glowScale)), .clear],
                    center: .init(x: 0.5, y: 0.55),
                    startRadius: 0,
                    endRadius: reach * 0.75
                )
            } else {
                LinearGradient(colors: [Palette.silver, Palette.mist], startPoint: .top, endPoint: .bottom)
                RadialGradient(
                    colors: [Palette.teal.opacity(0.16 * glowScale), .clear],
                    center: .init(x: 0.5, y: 0.6),
                    startRadius: 0,
                    endRadius: reach * 0.8
                )
            }
        }
    }
}

/// The app icon's motif: a film strip winding across the canvas, with frames down
/// the middle and sprocket holes along both edges. Drawn, so it scales to any size.
struct FilmStrip: View {
    /// Center line height (share of canvas height) at mid-width.
    let base: Double
    /// Rise from left to right edge, as a share of height (negative climbs to the right).
    let tilt: Double
    /// Wave height and number of waves across the width.
    let amplitude: Double
    let cycles: Double
    let phase: Double
    /// Band thickness as a share of canvas height.
    let thickness: Double
    let isDark: Bool
    /// How far the film has run along the strip, in points. Frames and sprocket
    /// holes move toward the strip's right end; the strip itself stays put.
    var travel = 0.0

    /// Frame and gap, and sprocket hole and gap, as shares of the band thickness.
    static let frameDash = [0.78, 0.1]
    static let holeDash = [0.1, 0.1]

    /// The distance, as a share of the band, after which frames and sprocket holes
    /// line up as they started: the least common multiple of their pitches (0.88 and
    /// 0.2 make 4.4). Running the film a whole number of these loops seamlessly.
    static var patternShare: Double {
        let quantum = 1000.0
        let pitches = [frameDash, holeDash].map { Int(($0.reduce(0, +) * quantum).rounded()) }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        return Double(pitches.reduce(1) { $0 / gcd($0, $1) * $1 }) / quantum
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let band = size.height * thickness
            let points = curve(in: size)
            let film = isDark ? Color(red: 0.72, green: 0.80, blue: 0.83) : Palette.teal
            let frame = isDark ? Color(red: 0.60, green: 0.69, blue: 0.73) : Color(red: 0.24, green: 0.53, blue: 0.62)
            let hole = isDark ? Palette.tealDeep : Palette.silver

            ZStack {
                Self.path(points)
                    .stroke(film, style: StrokeStyle(lineWidth: band, lineCap: .butt, lineJoin: .round))
                    .shadow(color: .black.opacity(isDark ? 0.45 : 0.18), radius: band * 0.25, y: band * 0.12)
                Self.path(points)
                    .stroke(frame, style: StrokeStyle(lineWidth: band * 0.56, lineCap: .butt, dash: Self.frameDash.map { band * $0 }, dashPhase: -travel))
                ForEach([-1.0, 1.0], id: \.self) { side in
                    Self.path(Self.offset(points, by: side * band * 0.39))
                        .stroke(hole, style: StrokeStyle(lineWidth: band * 0.1, lineCap: .butt, dash: Self.holeDash.map { band * $0 }, dashPhase: -travel))
                }
            }
        }
    }

    /// Sampled densely so the sprocket rows can follow the curve's normal.
    private func curve(in size: CGSize) -> [CGPoint] {
        let margin = size.width * 0.08
        let steps = 400
        return (0...steps).map { index in
            let t = Double(index) / Double(steps)
            let share = base + tilt * (t - 0.5) + amplitude * sin(2 * .pi * (cycles * t + phase))
            return CGPoint(x: -margin + t * (size.width + 2 * margin), y: share * size.height)
        }
    }

    static func offset(_ points: [CGPoint], by distance: Double) -> [CGPoint] {
        points.indices.map { index in
            let previous = points[max(index - 1, 0)]
            let next = points[min(index + 1, points.count - 1)]
            let dx = next.x - previous.x
            let dy = next.y - previous.y
            let length = max(sqrt(dx * dx + dy * dy), 0.0001)
            return CGPoint(x: points[index].x - dy / length * distance, y: points[index].y + dx / length * distance)
        }
    }

    static func path(_ points: [CGPoint]) -> Path {
        Path { path in
            path.addLines(points)
        }
    }
}

/// Product page header (21:9): brand art and a wordmark, no app UI, like Apple's
/// examples. iPhone crops it to roughly the middle 60% of the width, and the back,
/// mute, and share buttons cover the top third. So the film strip runs across the
/// top, where the buttons may sit on it, and the wordmark sits below them, sized to
/// fit the middle of the width.
struct HeaderArt: View {
    let job: Job
    /// Film run along the strip and glow strength, for the header video's frames.
    var travel = 0.0
    var glowScale = 1.0

    /// Strip thickness as a share of height.
    static let thickness = 0.14
    /// Widest the wordmark may run, as a share of the canvas width. iPhone shows
    /// about 0.66 of it; the rest is margin so no letter meets the edge.
    static let wordmarkWidth = 0.5

    /// The distance after which the strip's pattern repeats exactly; see
    /// `FilmStrip.patternShare`.
    static func patternLength(height: Double) -> Double {
        height * thickness * FilmStrip.patternShare
    }

    private var isDark: Bool { job.appearance == "dark" }

    var body: some View {
        let unit = job.height / 1646
        ZStack {
            BrandBackground(isDark: isDark, size: CGSize(width: job.width, height: job.height), warmGlow: false, glowScale: glowScale)
            FilmStrip(
                base: 0.27,
                tilt: 0.08,
                amplitude: 0.07,
                cycles: 1.3,
                phase: 0.55,
                thickness: Self.thickness,
                isDark: isDark,
                travel: travel
            )
            VStack(spacing: 30 * unit) {
                Text(job.caption.uppercased())
                    .font(.system(size: 230 * unit, weight: .semibold).width(.expanded))
                    .tracking(14 * unit)
                    .lineLimit(1)
                    .minimumScaleFactor(0.3)
                    .foregroundStyle(isDark ? Color.white : Palette.tealDeep)
                    .shadow(color: .black.opacity(isDark ? 0.35 : 0.08), radius: 30 * unit)
                if let subcaption = job.subcaption, !subcaption.isEmpty {
                    Text(subcaption)
                        .font(.system(size: 64 * unit, weight: .medium))
                        .foregroundStyle(isDark ? Color.white.opacity(0.75) : Palette.teal)
                }
            }
            .frame(width: job.width * Self.wordmarkWidth)
            .offset(y: 300 * unit)
        }
        .frame(width: job.width, height: job.height)
        .clipped()
    }
}

/// In-App Event media for a watch guide: the target film's key art full bleed,
/// with a strip of film whose frames are the guide's essential posters running
/// across the upper half, leading to the premiere. No text, since the App Store
/// sets the event's badge, name, and short description over the lower part,
/// which a gradient darkens. The card is 16:9 and the details page 9:16.
struct EventArt: View {
    let job: Job
    /// Full-bleed background (the target's backdrop or poster).
    let background: NSImage
    /// Posters for the strip, in order.
    let posters: [NSImage]

    /// Apple publishes no exact safe area, so these follow observed App Store
    /// layouts: the event's text and buttons can cover the bottom 40% and the top
    /// 8%. The strip stays between them, tilt included.
    static let coveredTop = 0.08
    static let coveredBottom = 0.40

    private var isPortrait: Bool { job.height > job.width }
    /// Gentler on the wide card, where a steep tilt across 16:9 spans more height.
    private var tilt: Double { isPortrait ? -6 : -4 }

    var body: some View {
        let unit = min(job.width, job.height) / 1080
        let posterHeight = (isPortrait ? 340 : 300) * unit
        let clearTop = job.height * Self.coveredTop
        let clearBottom = job.height * (1 - Self.coveredBottom)
        // Height the tilted strip covers across the canvas.
        let radians = abs(tilt) * .pi / 180
        let reach = (posterHeight + 92 * unit) / cos(radians) + job.width * tan(radians)
        // The card centers the strip in the clear band; the details page rests it on
        // the band's bottom so the key art's face shows above it.
        let reelY = isPortrait ? clearBottom - reach / 2 : (clearTop + clearBottom) / 2
        ZStack {
            // The portrait key art is enlarged from the top so its title block falls
            // off the bottom instead of under the App Store's text.
            Image(nsImage: background)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: job.width, height: job.height * (isPortrait ? 1.32 : 1))
                .frame(width: job.width, height: job.height, alignment: .top)
                .clipped()
            Palette.tealDeep.opacity(0.35)
            PosterReel(posters: posters, posterHeight: posterHeight, unit: unit)
                .rotationEffect(.degrees(tilt))
                .position(x: job.width / 2, y: reelY)
            // Darkens the bottom, where the App Store sets the event's text.
            LinearGradient(
                colors: [.clear, .black.opacity(0.85)],
                startPoint: .init(x: 0.5, y: 1 - Self.coveredBottom),
                endPoint: .bottom
            )
        }
        .frame(width: job.width, height: job.height)
        .clipped()
    }
}

/// A straight piece of film with posters for frames and sprocket holes along
/// both edges, wider than any canvas so it runs off both sides.
struct PosterReel: View {
    let posters: [NSImage]
    let posterHeight: Double
    let unit: Double

    var body: some View {
        let gap = 16 * unit
        let rail = 46 * unit
        let posterWidth = posterHeight * 2 / 3
        let holes = Int((Double(posters.count) * (posterWidth + gap)) / (24 * unit)) + 1
        VStack(spacing: 0) {
            sprockets(count: holes)
                .frame(height: rail)
            HStack(spacing: gap) {
                ForEach(posters.indices, id: \.self) { index in
                    Image(nsImage: posters[index])
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: posterWidth, height: posterHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 6 * unit))
                }
            }
            .padding(.horizontal, gap / 2)
            sprockets(count: holes)
                .frame(height: rail)
        }
        .background(Color(white: 0.06))
        .fixedSize()
        .shadow(color: .black.opacity(0.6), radius: 40 * unit, y: 20 * unit)
    }

    private func sprockets(count: Int) -> some View {
        HStack(spacing: 10 * unit) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 3 * unit)
                    .fill(Color(white: 0.82))
                    .frame(width: 14 * unit, height: 20 * unit)
            }
        }
    }
}

/// Search results art (3:2): one phrase on the left and one phone on the right,
/// like Apple's Forest Explorer and Airline examples.
struct SearchArt: View {
    let job: Job
    let screenshot: NSImage

    private var isDark: Bool { job.appearance == "dark" }

    var body: some View {
        let unit = job.height / 2560
        let phoneWidth = 1040 * unit
        ZStack(alignment: .topLeading) {
            BrandBackground(isDark: isDark, size: CGSize(width: job.width, height: job.height), warmGlow: false)
            FilmStrip(base: 0.74, tilt: -0.72, amplitude: 0.04, cycles: 1, phase: 0, thickness: 0.15, isDark: isDark)
                .opacity(0.9)

            VStack(alignment: .leading, spacing: 56 * unit) {
                Text(job.caption.replacingOccurrences(of: ". ", with: ".\n"))
                    .font(.system(size: 250 * unit, weight: .bold))
                    .tracking(-4 * unit)
                    .lineSpacing(-10 * unit)
                    .foregroundStyle(isDark ? Color.white : Palette.tealDeep)
                if let subcaption = job.subcaption, !subcaption.isEmpty {
                    // The store shows this art as a card about 350 points wide on an
                    // iPhone, a tenth of its size, so this is about the smallest that
                    // stays readable there. Keep the subcaption to a short phrase.
                    Text(subcaption)
                        .font(.system(size: 150 * unit, weight: .semibold))
                        .foregroundStyle(isDark ? Color.white.opacity(0.85) : Palette.teal)
                        .frame(width: 1850 * unit, alignment: .leading)
                }
            }
            .padding(.leading, 300 * unit)
            .padding(.top, 460 * unit)

            PhoneFrame(
                screenshot: screenshot,
                screenWidth: phoneWidth,
                look: .of("iphone"),
                bezel: 18 * unit,
                unit: unit,
                isDark: isDark
            )
            .offset(x: job.width - phoneWidth - 520 * unit, y: 300 * unit)
        }
        .frame(width: job.width, height: job.height, alignment: .topLeading)
        .clipped()
    }
}

/// The same pixels without an alpha channel. App Store Connect rejects header and
/// search art with one, and has rejected screenshots with one before.
func opaque(_ image: CGImage) -> CGImage? {
    guard let context = CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        return nil
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}

/// Draws `content` at the job's size and writes it as an opaque PNG.
@MainActor
func writePNG(_ content: AnyView, job: Job, to output: String, quiet: Bool = false) throws {
    let renderer = ImageRenderer(content: content)
    renderer.scale = 1
    renderer.proposedSize = ProposedViewSize(width: job.width, height: job.height)
    guard
        let cgImage = renderer.cgImage.flatMap(opaque),
        let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    else {
        throw NSError(domain: "frame", code: 2, userInfo: [NSLocalizedDescriptionKey: "Render failed for \(output)"])
    }
    try FileManager.default.createDirectory(
        at: URL(fileURLWithPath: output).deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try png.write(to: URL(fileURLWithPath: output))
    if !quiet {
        print("framed \(output) (\(cgImage.width)x\(cgImage.height))")
    }
}

/// The header video's frames, `frame-0000.png` up, into the job's `output` folder.
/// The film runs `loops` pattern lengths and the glow pulses ±12% once, so the last
/// frame leads straight back into the first.
@MainActor
func renderHeaderMotion(_ job: Job) throws {
    guard let frames = job.frames, let loops = job.loops, frames > 0 else {
        throw NSError(domain: "frame", code: 3, userInfo: [NSLocalizedDescriptionKey: "header-motion needs `frames` and `loops`"])
    }
    let distance = Double(loops) * HeaderArt.patternLength(height: job.height)
    for index in 0..<frames {
        let progress = Double(index) / Double(frames)
        let art = HeaderArt(job: job, travel: distance * progress, glowScale: 1 + 0.12 * sin(2 * .pi * progress))
        let path = (job.output as NSString).appendingPathComponent(String(format: "frame-%04d.png", index))
        // The whole script runs in one pass with no run loop to drain autoreleased
        // images, so each 4K frame's buffers would otherwise pile up until exit.
        try autoreleasepool {
            try writePNG(AnyView(art), job: job, to: path, quiet: true)
        }
        if index % 60 == 0 || index == frames - 1 {
            print("header video \(job.appearance): frame \(index + 1)/\(frames)")
        }
    }
}

@MainActor
func render(_ job: Job) throws {
    if job.kind == "header-motion" {
        try renderHeaderMotion(job)
        return
    }
    let images = try ([job.input].compactMap { $0 } + (job.inputs ?? [])).map { path in
        guard let image = NSImage(contentsOfFile: path) else {
            throw NSError(domain: "frame", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unreadable \(path)"])
        }
        return image
    }
    let content: AnyView
    switch job.kind {
        case "header":
            content = AnyView(HeaderArt(job: job))
        case "search":
            content = AnyView(SearchArt(job: job, screenshot: images[0]))
        case "event":
            content = AnyView(EventArt(job: job, background: images[0], posters: Array(images.dropFirst())))
        default:
            content = AnyView(FramedShot(job: job, screenshot: images[0]))
    }
    try writePNG(content, job: job, to: job.output)
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift marketing_frame.swift jobs.json\n".utf8))
    exit(2)
}
do {
    let jobs = try JSONDecoder().decode([Job].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
    try MainActor.assumeIsolated {
        for job in jobs {
            try render(job)
        }
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
