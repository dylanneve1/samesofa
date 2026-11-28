import CoreImage
import CoreVideo
import XCTest
@testable import SameSofaVideo

/// The camera effects on synthetic frames (no camera): what comes out, how it
/// looks in broad strokes, and how long a frame takes.
final class VideoEffectsTests: XCTestCase {
    static let context = CIContext()

    /// A 640x480 picture like the synthetic camera's: a gradient and a light "head and shoulders".
    static func frame(width: Int = 640, height: Int = 480, format: OSType = kCVPixelFormatType_32BGRA, grey: Bool = false) -> CVPixelBuffer {
        var bgra: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &bgra)
        let pb = bgra!
        CVPixelBufferLockBaseAddress(pb, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        if grey {
            ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        } else {
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                               colors: [CGColor(srgbRed: 0.3, green: 0.4, blue: 0.6, alpha: 1), CGColor(srgbRed: 0.1, green: 0.1, blue: 0.2, alpha: 1)] as CFArray,
                               locations: [0, 1])!
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: height), end: .zero, options: [])
            ctx.setFillColor(CGColor(srgbRed: 0.85, green: 0.7, blue: 0.6, alpha: 1))
            let w = CGFloat(width), h = CGFloat(height)
            ctx.fillEllipse(in: CGRect(x: w / 2 - w * 0.11, y: h * 0.42, width: w * 0.22, height: h * 0.3))
            ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.25, blue: 0.5, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: w / 2 - w * 0.25, y: -h * 0.25, width: w * 0.5, height: h * 0.7))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        guard format != kCVPixelFormatType_32BGRA else { return pb }
        var converted: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, attrs as CFDictionary, &converted)
        context.render(CIImage(cvPixelBuffer: pb), to: converted!)
        return converted!
    }

    /// Average R, G, B (0...1) of a buffer.
    static func average(_ pb: CVPixelBuffer) -> (r: Double, g: Double, b: Double) {
        let image = CIImage(cvPixelBuffer: pb)
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var px = [UInt8](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }

    func testOffLeavesFramesUntouched() {
        let engine = VideoEffectsEngine()
        for format in [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange] {
            let input = Self.frame(format: format)
            let output = engine.process(input)
            XCTAssertTrue(output === input, "no effect: the very same buffer goes out")
        }
        // A custom background without a picture is no effect either.
        engine.settings = VideoEffectsSettings(background: .custom, customImagePath: nil)
        let input = Self.frame()
        XCTAssertTrue(engine.process(input) === input)
        XCTAssertEqual(engine.stats.framesProcessed, 0)
    }

    func testEveryEffectKeepsSizeAndFormat() throws {
        let custom = FileManager.default.temporaryDirectory.appendingPathComponent("samesofa-test-bg-\(getpid()).png")
        let cg = try XCTUnwrap(BackgroundPreset.named("sea").image(width: 300, height: 500))
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(custom as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        defer { try? FileManager.default.removeItem(at: custom) }

        let all: [VideoEffectsSettings] = [
            VideoEffectsSettings(background: .blur, blurStrength: 0),
            VideoEffectsSettings(background: .blur, blurStrength: 1),
            VideoEffectsSettings(background: .preset, presetID: "lamplight"),
            VideoEffectsSettings(background: .custom, customImagePath: custom.path),
        ] + VideoEffectsSettings.Look.allCases.filter { $0 != .natural }.map { VideoEffectsSettings(look: $0) }
        for format in [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] {
            for (width, height) in [(640, 480), (1280, 720)] {
                for settings in all {
                    let engine = VideoEffectsEngine(settings: settings)
                    let input = Self.frame(width: width, height: height, format: format)
                    let output = try XCTUnwrap(engine.process(input), "\(settings)")
                    XCTAssertFalse(output === input)
                    XCTAssertEqual(CVPixelBufferGetWidth(output), width)
                    XCTAssertEqual(CVPixelBufferGetHeight(output), height)
                    XCTAssertEqual(CVPixelBufferGetPixelFormatType(output), format)
                }
            }
        }
    }

    func testLooks() {
        func run(_ look: VideoEffectsSettings.Look) -> (r: Double, g: Double, b: Double) {
            let engine = VideoEffectsEngine(settings: VideoEffectsSettings(look: look))
            return Self.average(engine.process(Self.frame(grey: true))!)
        }
        let natural = Self.average(Self.frame(grey: true))
        let warm = run(.warm), cool = run(.cool), mono = run(.mono), touchUp = run(.touchUp)
        XCTAssertGreaterThan(warm.r - warm.b, natural.r - natural.b + 0.02, "warm: redder")
        XCTAssertLessThan(cool.r - cool.b, natural.r - natural.b - 0.02, "cool: bluer")
        XCTAssertEqual(mono.r, mono.b, accuracy: 0.02, "black and white: no colour")
        XCTAssertGreaterThan(touchUp.g, natural.g, "touch-up: a little brighter")
    }

    func testBlurChangesTheBackground() {
        let engine = VideoEffectsEngine(settings: VideoEffectsSettings(background: .preset, presetID: "dusk"))
        let input = Self.frame()
        let output = engine.process(input)!
        // The synthetic figure is no real person; wherever Vision sees background, the preset shows.
        let a = Self.average(input), b = Self.average(output)
        XCTAssertGreaterThan(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b), 0.0, "something changed")
    }

    /// Time per 640x480 frame at 30 fps, after the model has loaded. Prints the figures.
    func testFrameTimeBudget() {
        let cases: [(String, VideoEffectsSettings, Int)] = [
            ("blur, full quality", VideoEffectsSettings(background: .blur, blurStrength: 0.6), 0),
            ("blur, mask every 2nd frame", VideoEffectsSettings(background: .blur, blurStrength: 0.6), 1),
            ("blur, fast mask", VideoEffectsSettings(background: .blur, blurStrength: 0.6), 2),
            ("preset background", VideoEffectsSettings(background: .preset, presetID: "lamplight"), 0),
            ("look only (warm)", VideoEffectsSettings(look: .warm), 0),
            ("look only (touch-up)", VideoEffectsSettings(look: .touchUp), 0),
            ("blur + touch-up", VideoEffectsSettings(background: .blur, look: .touchUp), 0),
        ]
        let frames = (0..<4).map { _ in Self.frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) }
        var full = 0.0
        for (name, settings, level) in cases {
            let engine = VideoEffectsEngine(settings: settings)
            engine.fixedLevel = level
            var t: Int64 = 0
            for i in 0..<15 { _ = engine.process(frames[i % 4], timestampNs: t); t += 33_333_333 }   // warm-up
            var times: [Double] = []
            for i in 0..<60 {
                let start = DispatchTime.now().uptimeNanoseconds
                _ = engine.process(frames[i % 4], timestampNs: t)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                t += 33_333_333
            }
            times.sort()
            let mean = times.reduce(0, +) / Double(times.count)
            print(String(format: "EFFECTS-BENCH 640x480 %@: mean %.2f ms, median %.2f ms, p95 %.2f ms, max %.2f ms (mask %.2f ms)",
                         name, mean, times[times.count / 2], times[Int(Double(times.count) * 0.95)], times.last!, engine.stats.segmentationMs))
            if level == 0, settings.background == .blur, settings.look == .natural { full = mean }
        }
        // A frame at 30 fps is 33 ms; the effects must leave most of it to the encoder.
        XCTAssertLessThan(full, 25, "blur at full quality must fit in a frame")
    }

    /// Under load it steps down, then lets frames go, and keeps going.
    func testStepsDownUnderLoad() {
        let engine = VideoEffectsEngine(settings: VideoEffectsSettings(background: .blur))
        let frame = Self.frame()
        var t: Int64 = 0
        var nils = 0
        for _ in 0..<200 {
            // 3 ms between frames (333 fps): a budget of 1.5 ms, which nothing here meets.
            if engine.process(frame, timestampNs: t) == nil { nils += 1 }
            t += 3_000_000
        }
        XCTAssertEqual(engine.stats.level, VideoEffectsEngine.levels.count - 1)
        XCTAssertGreaterThan(nils, 0)
        XCTAssertEqual(engine.stats.framesDropped, nils)
        XCTAssertEqual(engine.stats.framesIn, 200)
        // Effects off again: straight through, nothing dropped.
        engine.settings = VideoEffectsSettings()
        XCTAssertTrue(engine.process(frame, timestampNs: t) === frame)
    }

    func testSettingsSaveAndLoad() {
        let s = VideoEffectsSettings(background: .preset, blurStrength: 0.3, presetID: "moss", customImagePath: "/tmp/x.jpg", look: .cool)
        XCTAssertEqual(VideoEffectsSettings.decode(s.encoded), s)
        XCTAssertEqual(VideoEffectsSettings.decode(nil), VideoEffectsSettings())
        // Unknown values and missing keys (another version): sensible defaults, no failure.
        let odd = VideoEffectsSettings.decode(Data(#"{"background":"hologram","look":"warm","blurStrength":7}"#.utf8))
        XCTAssertEqual(odd.background, .none)
        XCTAssertEqual(odd.look, .warm)
        XCTAssertEqual(odd.blurStrength, 1)
        XCTAssertFalse(VideoEffectsSettings().isActive)
        XCTAssertTrue(VideoEffectsSettings(look: .mono).isActive)
        XCTAssertFalse(VideoEffectsSettings(look: .mono).needsSegmentation)
    }

    func testPresetsDraw() {
        var seen = Set<String>()
        for preset in BackgroundPreset.all {
            let image = BackgroundPreset.named(preset.id).image(width: 160, height: 120)
            XCTAssertNotNil(image, preset.id)
            XCTAssertEqual(image?.width, 160)
            if let image, let data = image.dataProvider?.data as Data? { seen.insert(String(data.hashValue)) }
        }
        XCTAssertEqual(seen.count, BackgroundPreset.all.count, "each preset is its own picture")
        XCTAssertEqual(BackgroundPreset.named("nonsense").id, BackgroundPreset.all[0].id)
    }
}
