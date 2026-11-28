import SameSofaVideo
import WebRTC

/// Sits between the camera (real or synthetic) and the call's video source:
/// every frame goes through the camera effects, if there are any, before it
/// is encoded and sent. With no engine, or no effect on, frames pass as they are.
final class EffectsPipe: NSObject, RTCVideoCapturerDelegate {
    private let output: RTCVideoSource
    private let engine: VideoEffectsEngine?

    init(output: RTCVideoSource, engine: VideoEffectsEngine?) {
        self.output = output
        self.engine = engine
    }

    /// Called on the capturer's queue, one frame at a time.
    func capturer(_ capturer: RTCVideoCapturer, didCapture frame: RTCVideoFrame) {
        guard let engine, let buffer = frame.buffer as? RTCCVPixelBuffer else {
            output.capturer(capturer, didCapture: frame)
            return
        }
        // nil: let go to keep up (the engine is over its time budget).
        guard let processed = engine.process(buffer.pixelBuffer, timestampNs: frame.timeStampNs) else { return }
        if processed === buffer.pixelBuffer {
            output.capturer(capturer, didCapture: frame)
        } else {
            output.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: processed),
                                                                rotation: frame.rotation, timeStampNs: frame.timeStampNs))
        }
    }
}
