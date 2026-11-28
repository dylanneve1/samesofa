import AppKit
import CoreVideo
import WebRTC

/// A stand-in camera that draws a soft gradient with a moving circle and a
/// label. Used by tests and for screenshots, so no real camera is involved.
final class SyntheticCapturer: RTCVideoCapturer {
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "samesofa.synthetic.camera")
    private let label: String
    private let hue: Double
    private var frameIndex = 0
    private var pool: CVPixelBufferPool?
    let width = 640, height = 480

    init(delegate: RTCVideoCapturerDelegate, label: String, hue: Double) {
        self.label = label
        self.hue = hue
        super.init(delegate: delegate)
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(66))
        timer.setEventHandler { [weak self] in self?.emit() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func emit() {
        guard let pool else { return }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pb else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb),
           let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            draw(in: ctx)
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        frameIndex += 1
        let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: pb), rotation: ._0,
                                  timeStampNs: Int64(DispatchTime.now().uptimeNanoseconds))
        delegate?.capturer(self, didCapture: frame)
    }

    private func draw(in ctx: CGContext) {
        let w = CGFloat(width), h = CGFloat(height)
        let top = NSColor(hue: hue, saturation: 0.45, brightness: 0.55, alpha: 1).cgColor
        let bottom = NSColor(hue: fmod(hue + 0.08, 1), saturation: 0.6, brightness: 0.25, alpha: 1).cgColor
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
        // A friendly cartoon person that sways gently: enough of a person for
        // Vision's segmentation, so the camera effects can be seen in tests and screenshots.
        let t = Double(frameIndex) / 15
        let cx = w / 2 + CGFloat(sin(t * 0.7) * 18)
        let s = h / 480
        let torso = CGMutablePath()
        torso.move(to: CGPoint(x: cx - 190 * s, y: 0))
        torso.addCurve(to: CGPoint(x: cx - 60 * s, y: h * 0.36), control1: CGPoint(x: cx - 185 * s, y: h * 0.25), control2: CGPoint(x: cx - 150 * s, y: h * 0.34))
        torso.addLine(to: CGPoint(x: cx + 60 * s, y: h * 0.36))
        torso.addCurve(to: CGPoint(x: cx + 190 * s, y: 0), control1: CGPoint(x: cx + 150 * s, y: h * 0.34), control2: CGPoint(x: cx + 185 * s, y: h * 0.25))
        torso.closeSubpath()
        ctx.setFillColor(NSColor(hue: fmod(hue + 0.45, 1), saturation: 0.55, brightness: 0.55, alpha: 1).cgColor)
        ctx.addPath(torso)
        ctx.fillPath()
        let skin = NSColor(calibratedRed: 0.87, green: 0.68, blue: 0.56, alpha: 1).cgColor
        let headY = h * 0.40
        ctx.setFillColor(skin)
        ctx.fill(CGRect(x: cx - 30 * s, y: h * 0.33, width: 60 * s, height: 50 * s))
        ctx.fillEllipse(in: CGRect(x: cx - 84 * s, y: headY + 70 * s, width: 22 * s, height: 40 * s))
        ctx.fillEllipse(in: CGRect(x: cx + 62 * s, y: headY + 70 * s, width: 22 * s, height: 40 * s))
        ctx.fillEllipse(in: CGRect(x: cx - 72 * s, y: headY, width: 144 * s, height: 180 * s))
        ctx.setFillColor(NSColor(calibratedRed: 0.22, green: 0.14, blue: 0.09, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 80 * s, y: headY + 95 * s, width: 160 * s, height: 105 * s))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 42 * s, y: headY + 92 * s, width: 26 * s, height: 14 * s))
        ctx.fillEllipse(in: CGRect(x: cx + 16 * s, y: headY + 92 * s, width: 26 * s, height: 14 * s))
        ctx.setFillColor(NSColor(calibratedRed: 0.25, green: 0.18, blue: 0.12, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 34 * s, y: headY + 94 * s, width: 10 * s, height: 10 * s))
        ctx.fillEllipse(in: CGRect(x: cx + 24 * s, y: headY + 94 * s, width: 10 * s, height: 10 * s))
        ctx.setFillColor(NSColor(calibratedRed: 0.7, green: 0.35, blue: 0.35, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 22 * s, y: headY + 38 * s, width: 44 * s, height: 14 * s))
        ctx.setFillColor(NSColor(calibratedRed: 0.78, green: 0.58, blue: 0.47, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 9 * s, y: headY + 62 * s, width: 18 * s, height: 26 * s))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold),
            .foregroundColor: NSColor(white: 1, alpha: 0.85),
        ]
        let text = NSAttributedString(string: label, attributes: attrs)
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        ctx.textPosition = CGPoint(x: (w - bounds.width) / 2, y: 28)
        CTLineDraw(line, ctx)
    }
}
