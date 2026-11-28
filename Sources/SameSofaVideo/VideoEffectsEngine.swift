import CoreImage
import CoreVideo
import Foundation
import Metal
import Vision

/// Applies `VideoEffectsSettings` to camera frames, one at a time, on the
/// thread that delivers them (the camera's own queue). Person segmentation
/// is Vision's (`VNGeneratePersonSegmentationRequest`, which runs on the
/// Neural Engine where there is one); blending and looks are Core Image on
/// the GPU. With no effect on, a frame is handed back untouched.
///
/// It keeps itself within a time budget (about half a frame interval): when
/// frames take too long it computes the person mask only every second frame,
/// then with the faster model, then also lets every second frame go; when
/// there is room again it steps back up.
public final class VideoEffectsEngine: @unchecked Sendable {
    public struct Stats: Equatable, Sendable {
        /// Frames handed to the engine, frames that came out changed, frames let go under load.
        public var framesIn = 0
        public var framesProcessed = 0
        public var framesDropped = 0
        /// Smoothed time per processed frame, and the person mask alone (ms).
        public var averageMs = 0.0
        public var segmentationMs = 0.0
        /// Slowest processed frame in the last couple of seconds (ms).
        public var worstMs = 0.0
        /// 0 (everything, every frame) ... `VideoEffectsEngine.levels.count - 1` (cheapest).
        public var level = 0
        public var levelName = VideoEffectsEngine.levels[0].name
        public var active = false
        public var width = 0
        public var height = 0

        public init() {}
    }

    struct Level {
        let fast: Bool
        /// The person mask is computed on one frame in `maskEvery`.
        let maskEvery: Int
        /// 0: no frame is dropped; n: one frame in n is let go.
        let dropEvery: Int
        let name: String
    }

    static let levels = [
        Level(fast: false, maskEvery: 1, dropEvery: 0, name: "full quality"),
        Level(fast: false, maskEvery: 2, dropEvery: 0, name: "mask on every second frame"),
        Level(fast: true, maskEvery: 2, dropEvery: 0, name: "faster mask"),
        Level(fast: true, maskEvery: 2, dropEvery: 2, name: "faster mask, half frame rate"),
    ]

    private let lock = NSLock()
    private let processing = NSLock()
    private var _settings: VideoEffectsSettings
    private var _stats = Stats()
    /// Tests: stay at this level instead of adapting.
    public var fixedLevel: Int?

    public init(settings: VideoEffectsSettings = VideoEffectsSettings()) {
        _settings = settings
        balanced.qualityLevel = .balanced
        balanced.outputPixelFormat = kCVPixelFormatType_OneComponent8
        fast.qualityLevel = .fast
        fast.outputPixelFormat = kCVPixelFormatType_OneComponent8
    }

    public var settings: VideoEffectsSettings {
        get { lock.lock(); defer { lock.unlock() }; return _settings }
        set { lock.lock(); _settings = newValue; lock.unlock() }
    }

    public var stats: Stats {
        lock.lock(); defer { lock.unlock() }
        return _stats
    }

    // Everything below is used on the processing thread only.

    private lazy var context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .name: "SameSofa camera effects"]
        if let device = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: device, options: options) }
        return CIContext(options: options)
    }()
    private let balanced = VNGeneratePersonSegmentationRequest()
    private let fast = VNGeneratePersonSegmentationRequest()
    private let sequence = VNSequenceRequestHandler()
    private var mask: CIImage?
    private var pool: CVPixelBufferPool?
    private var poolKey: (Int, Int, OSType) = (0, 0, 0)
    private var backgroundCache: (key: String, size: CGSize, image: CIImage)?
    private var pictures: [String: CIImage] = [:]
    private var frameIndex = 0
    private var level = 0
    private var wasActive = false
    private var warmup = 0
    private var over = 0, under = 0
    private var lastTimestamp: Int64?
    private var frameInterval = 1.0 / 30
    private var worstWindow: [Double] = []

    /// The frame to send instead of `buffer`: `buffer` itself when no effect
    /// is on, a new buffer of the same size and pixel format when one is, and
    /// nil when this frame is let go to keep up. `timestampNs` helps it learn the frame rate.
    public func process(_ buffer: CVPixelBuffer, timestampNs: Int64? = nil) -> CVPixelBuffer? {
        // One frame at a time, even when two capturers overlap for a moment (a call being replaced).
        processing.lock()
        defer { processing.unlock() }
        let settings = self.settings
        noteTimestamp(timestampNs)
        guard settings.isActive else {
            if wasActive { deactivate() }
            update { $0.framesIn += 1; $0.active = false }
            return buffer
        }
        if !wasActive {
            wasActive = true
            level = fixedLevel ?? 0
            warmup = 8
            over = 0; under = 0
        }
        if let fixedLevel { level = fixedLevel }
        frameIndex += 1
        let lvl = Self.levels[level]
        if lvl.dropEvery > 0, frameIndex % lvl.dropEvery == 0 {
            update { $0.framesIn += 1; $0.framesDropped += 1 }
            return nil
        }

        let start = DispatchTime.now().uptimeNanoseconds
        let input = CIImage(cvPixelBuffer: buffer)
        let extent = input.extent
        var image = input
        var segmentationMs: Double?
        if settings.needsSegmentation {
            if mask == nil || frameIndex % lvl.maskEvery == 0 {
                let t = DispatchTime.now().uptimeNanoseconds
                if let fresh = segment(buffer, fast: lvl.fast) { mask = fresh }
                segmentationMs = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
            }
            if let mask, let background = backgroundImage(settings, input: input) {
                let sx = extent.width / mask.extent.width, sy = extent.height / mask.extent.height
                // Scaled up to the frame and feathered a little: no hard, stepped edge around the person.
                let scaled = mask.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                    .clampedToExtent().applyingGaussianBlur(sigma: max(1, extent.width / 420)).cropped(to: extent)
                image = input.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: background,
                    kCIInputMaskImageKey: scaled,
                ])
            }
        }
        image = Self.applyLook(settings.look, to: image)

        guard let out = makeBuffer(like: buffer) else { return buffer }
        CVBufferPropagateAttachments(buffer, out)
        let space = CVImageBufferGetColorSpace(buffer)?.takeUnretainedValue() ?? CGColorSpace(name: CGColorSpace.sRGB)
        context.render(image.cropped(to: extent), to: out, bounds: extent, colorSpace: space)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        adapt(ms)
        let currentLevel = level
        update { s in
            s.framesIn += 1
            s.framesProcessed += 1
            s.averageMs = s.framesProcessed == 1 ? ms : s.averageMs * 0.9 + ms * 0.1
            if let segmentationMs { s.segmentationMs = s.segmentationMs == 0 ? segmentationMs : s.segmentationMs * 0.9 + segmentationMs * 0.1 }
            s.worstMs = self.worstWindow.max() ?? ms
            s.level = currentLevel
            s.levelName = Self.levels[currentLevel].name
            s.active = true
            s.width = Int(extent.width)
            s.height = Int(extent.height)
        }
        return out
    }

    /// The time a frame may take: half the time between frames (the encoder needs the rest), at most 20 ms.
    public var budgetMs: Double { min(20, frameInterval * 1000 * 0.5) }

    private func update(_ change: (inout Stats) -> Void) {
        lock.lock()
        change(&_stats)
        lock.unlock()
    }

    private func deactivate() {
        wasActive = false
        mask = nil
        backgroundCache = nil
        worstWindow.removeAll()
    }

    private func noteTimestamp(_ ns: Int64?) {
        guard let ns else { return }
        if let last = lastTimestamp, ns > last {
            let dt = Double(ns - last) / 1e9
            if dt > 0.002, dt < 0.5 { frameInterval = frameInterval * 0.9 + dt * 0.1 }
        }
        lastTimestamp = ns
    }

    private func adapt(_ ms: Double) {
        worstWindow.append(ms)
        if worstWindow.count > 60 { worstWindow.removeFirst(worstWindow.count - 60) }
        if warmup > 0 { warmup -= 1; return }   // the first frames load the model
        guard fixedLevel == nil else { return }
        let recent = worstWindow.suffix(10)
        let average = recent.reduce(0, +) / Double(recent.count)
        if average > budgetMs { over += 1; under = 0 } else if average < budgetMs * 0.4 { under += 1; over = 0 } else { over = 0; under = 0 }
        if over >= 10, level < Self.levels.count - 1 { level += 1; over = 0; warmup = 4 }
        if under >= 150, level > 0 { level -= 1; under = 0; warmup = 4 }
    }

    private func segment(_ buffer: CVPixelBuffer, fast useFast: Bool) -> CIImage? {
        let request = useFast ? fast : balanced
        do {
            try sequence.perform([request], on: buffer, orientation: .up)
        } catch {
            return nil
        }
        guard let observation = request.results?.first else { return nil }
        return CIImage(cvPixelBuffer: observation.pixelBuffer)
    }

    /// What goes behind the person, at the frame's size.
    private func backgroundImage(_ settings: VideoEffectsSettings, input: CIImage) -> CIImage? {
        let extent = input.extent
        switch settings.effectiveBackground {
        case .none:
            return nil
        case .blur:
            // In full-size pixels: a light softening up to a strong blur, the same look at any size.
            let sigma = (3 + 27 * settings.blurStrength) * extent.width / 640
            // Blurred at a quarter (or half) of the size: far cheaper, and it looks the same.
            let scale: CGFloat = sigma >= 8 ? 0.25 : 0.5
            let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return small.clampedToExtent().applyingGaussianBlur(sigma: sigma * scale)
                .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                .cropped(to: extent)
        case .preset, .custom:
            let key = settings.effectiveBackground == .preset ? "preset:" + settings.presetID : "custom:" + (settings.customImagePath ?? "")
            if let cached = backgroundCache, cached.key == key, cached.size == extent.size { return cached.image }
            guard let picture = picture(for: settings, key: key) else { return nil }
            // Fills the frame, centred, cut to its shape.
            let p = picture.extent
            let scale = max(extent.width / p.width, extent.height / p.height)
            let scaled = picture.transformed(by: CGAffineTransform(translationX: -p.minX, y: -p.minY).scaledBy(x: scale, y: scale))
            let dx = (p.width * scale - extent.width) / 2, dy = (p.height * scale - extent.height) / 2
            let filled = scaled.transformed(by: CGAffineTransform(translationX: -dx, y: -dy)).cropped(to: extent)
            // Rendered once at this size, so each frame only reads it.
            let image: CIImage
            if let cg = context.createCGImage(filled, from: extent) { image = CIImage(cgImage: cg) } else { image = filled }
            backgroundCache = (key, extent.size, image)
            return image
        }
    }

    private func picture(for settings: VideoEffectsSettings, key: String) -> CIImage? {
        if let known = pictures[key] { return known }
        var image: CIImage?
        if settings.effectiveBackground == .preset {
            image = BackgroundPreset.named(settings.presetID).image().map { CIImage(cgImage: $0) }
        } else if let path = settings.customImagePath {
            image = CIImage(contentsOf: URL(fileURLWithPath: path), options: [.applyOrientationProperty: true])
        }
        if let image { pictures = [key: image] }   // only the one in use is kept
        return image
    }

    /// Colour looks, applied to the whole picture after the background.
    static func applyLook(_ look: VideoEffectsSettings.Look, to image: CIImage) -> CIImage {
        switch look {
        case .natural:
            return image
        case .warm:
            return image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5000, y: 0)])
        case .cool:
            return image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 8000, y: 0)])
        case .mono:
            return image.applyingFilter("CIPhotoEffectMono")
        case .touchUp:
            // A little brighter, lifted shadows, slightly smoother, a touch more colour.
            return image
                .applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.18])
                .applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.35, "inputHighlightAmount": 0.95])
                .applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.03, "inputSharpness": 0.35])
                .applyingFilter("CIVibrance", parameters: ["inputAmount": 0.12])
        }
    }

    private func makeBuffer(like buffer: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        var format = CVPixelBufferGetPixelFormatType(buffer)
        let renderable: Set<OSType> = [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        if !renderable.contains(format) { format = kCVPixelFormatType_32BGRA }
        if pool == nil || poolKey != (width, height, format) {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 4] as CFDictionary, attrs as CFDictionary, &created)
            pool = created
            poolKey = (width, height, format)
            backgroundCache = nil
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        return out
    }
}
