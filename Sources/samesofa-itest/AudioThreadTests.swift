import AVFoundation
import CoreAudio
import CWebRTCAudioDevice
import Foundation
import os
import SameSofaCore
import SameSofaKit
import WebRTC

// The call's audio without a call (no partner, no network, nothing audible):
//
//   samesofa-itest --audio-thread-test 1
//       No hardware at all. The output's and the microphone's audio threads run flat out
//       against each other while a third thread starts and ends "calls": the microphone
//       must never reach the speaker buffer (or the other way round), and nothing may crash.
//       Then the microphone converter at 8-192 kHz with 1-6 channels.
//
//   samesofa-itest --audio-engine-test film.mp4 [--real-output-switch 1]
//       The real engine at zero volume: a start that fails is tried again, the film's echo
//       reference never falls behind the clock, and (opt-in) the default sound output really
//       changes under a running film and call.

enum AudioThreadTests {
    static var failures = 0

    static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
        if !ok { failures += 1 }
    }

    static func finish(_ what: String) -> Never {
        print("SUMMARY \(failures == 0 ? "all \(what) checks passed" : "\(failures) \(what) checks FAILED")")
        exit(failures == 0 ? 0 : 1)
    }

    /// Stands in for WebRTC: plays a constant, and looks at what the microphone path delivers.
    final class FakeCall: NSObject, RTCAudioDeviceDelegate {
        static let voiceSample: Int16 = 8192
        /// Play digital silence instead (for tests with a real output).
        var silent = false
        /// Play a voice-like test signal (a 220 Hz tone with harmonics, rising and falling twice a second) instead of a constant.
        var voiceLike = false
        private var phase = 0.0, envelope = 0.0
        let state = OSAllocatedUnfairLock(initialState: State())

        struct State {
            var delivered = 0
            var foreign = 0
            var expected: Int16?
            var collected: [Int16] = []
            var collect = false
            /// Loudest sample delivered since it was last set to zero.
            var peak = 0
        }

        lazy var deliverRecordedData: RTCAudioDeviceDeliverRecordedDataBlock = { [state] _, _, _, frames, data, _, _ in
            guard let samples = data?.pointee.mBuffers.mData?.assumingMemoryBound(to: Int16.self) else { return noErr }
            state.withLock { s in
                s.delivered += Int(frames)
                for i in 0..<Int(frames) { s.peak = max(s.peak, abs(Int(samples[i]))) }
                if let expected = s.expected {
                    for i in 0..<Int(frames) where samples[i] != expected { s.foreign += 1 }
                }
                if s.collect { s.collected.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(frames))) }
            }
            return noErr
        }

        lazy var getPlayoutData: RTCAudioDeviceGetPlayoutDataBlock = { [unowned self] _, _, _, frames, data in
            guard let samples = data.pointee.mBuffers.mData?.assumingMemoryBound(to: Int16.self) else { return noErr }
            if self.voiceLike, !self.silent {
                for i in 0..<Int(frames) {
                    let level = 0.5 + 0.5 * sin(self.envelope)
                    let v = 0.25 * level * (sin(self.phase) + 0.5 * sin(2 * self.phase) + 0.25 * sin(3 * self.phase))
                    samples[i] = Int16(v * 32767)
                    self.phase += 2 * Double.pi * 220 / 48_000
                    self.envelope += 2 * Double.pi * 2 / 48_000
                }
                return noErr
            }
            let value = self.silent ? 0 : FakeCall.voiceSample
            for i in 0..<Int(frames) { samples[i] = value }
            return noErr
        }

        var preferredInputSampleRate: Double { 48_000 }
        var preferredInputIOBufferDuration: TimeInterval { 0.01 }
        var preferredOutputSampleRate: Double { 48_000 }
        var preferredOutputIOBufferDuration: TimeInterval { 0.01 }
        func notifyAudioInputParametersChange() {}
        func notifyAudioOutputParametersChange() {}
        func notifyAudioInputInterrupted() {}
        func notifyAudioOutputInterrupted() {}
        func dispatchAsync(_ block: @escaping () -> Void) { DispatchQueue.global().async(execute: block) }
        func dispatchSync(_ block: @escaping () -> Void) { block() }
    }

    static func floatFormat(rate: Double, channels: Int, interleaved: Bool) -> AudioStreamBasicDescription {
        var flags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagsNativeEndian
        if !interleaved { flags |= kAudioFormatFlagIsNonInterleaved }
        let bytes = UInt32(interleaved ? 4 * channels : 4)
        return AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags, mBytesPerPacket: bytes,
                                           mFramesPerPacket: 1, mBytesPerFrame: bytes, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
    }

    /// Calls `body` with an AudioBufferList of `frames` frames whose samples come from `sample(channel, frame)`.
    static func withBuffers(frames: Int, channels: Int, interleaved: Bool, sample: (Int, Int) -> Float, _ body: (UnsafePointer<AudioBufferList>) -> Void) {
        let bufferCount = interleaved ? 1 : channels
        let list = AudioBufferList.allocate(maximumBuffers: bufferCount)
        defer { free(list.unsafeMutablePointer) }
        var storage: [UnsafeMutablePointer<Float>] = []
        for b in 0..<bufferCount {
            let perBuffer = interleaved ? channels : 1
            let data = UnsafeMutablePointer<Float>.allocate(capacity: frames * perBuffer)
            for f in 0..<frames {
                if interleaved { for c in 0..<channels { data[f * channels + c] = sample(c, f) } } else { data[f] = sample(b, f) }
            }
            list[b] = AudioBuffer(mNumberChannels: UInt32(perBuffer), mDataByteSize: UInt32(frames * perBuffer * 4), mData: UnsafeMutableRawPointer(data))
            storage.append(data)
        }
        body(UnsafePointer(list.unsafeMutablePointer))
        storage.forEach { $0.deallocate() }
    }

    // MARK: Threads

    static func runThreadTest() -> Never {
        let hub = AudioHub(mode: .live)
        let call = FakeCall()
        _ = hub.initialize(with: call)
        hub.setCallStateForTesting(playing: true, recording: true)
        do { try hub.prepareCaptureForTesting(format: floatFormat(rate: 48_000, channels: 1, interleaved: false), cancelEcho: false) } catch {
            check("microphone path set up", false, "\(error)")
            finish("audio thread")
        }
        let microphoneSample: Float = -0.5 // arrives at WebRTC as -16384
        call.state.withLock { $0.expected = -16384 }
        let voice = Float(FakeCall.voiceSample) / 32768
        let stop = AtomicFlag()
        let speakerForeign = OSAllocatedUnfairLock(initialState: 0), rendered = OSAllocatedUnfairLock(initialState: 0)
        let group = DispatchGroup()

        // The output's audio thread.
        let renderThread = Thread {
            let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 512)
            var foreign = 0, count = 0
            while !stop.isSet {
                hub.renderForTesting(frames: 512, into: buffer)
                // Either the voice, or silence (no call at that instant): never anything else.
                for i in 0..<512 where buffer[i] != voice && buffer[i] != 0 { foreign += 1 }
                count += 1
            }
            buffer.deallocate()
            let foreignTotal = foreign, countTotal = count
            speakerForeign.withLock { $0 = foreignTotal }
            rendered.withLock { $0 = countTotal }
            group.leave()
        }
        // The microphone's audio thread.
        let captureThread = Thread {
            withBuffers(frames: 480, channels: 1, interleaved: false, sample: { _, _ in microphoneSample }) { buffers in
                while !stop.isSet { hub.captureForTesting(buffers, frames: 480) }
            }
            group.leave()
        }
        group.enter(); group.enter()
        renderThread.start(); captureThread.start()
        Thread.sleep(forTimeInterval: 3)
        let steady = call.state.withLock { ($0.delivered, $0.foreign) }

        // Calls starting and ending while both audio threads run.
        var cycles = 0
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            _ = hub.terminateDevice()
            _ = hub.initialize(with: call)
            hub.setCallStateForTesting(playing: true, recording: true)
            cycles += 1
        }
        Thread.sleep(forTimeInterval: 0.2)
        stop.set()
        group.wait()
        let total = call.state.withLock { ($0.delivered, $0.foreign) }
        let speaker = speakerForeign.withLock { $0 }, buffers = rendered.withLock { $0 }
        check("both audio threads ran flat out", buffers > 10_000 && steady.0 > 480_000, "\(buffers) output buffers, \(steady.0) microphone frames in 3 s")
        check("the microphone never reaches the speaker buffer", speaker == 0, "\(speaker) foreign samples in \(buffers * 512)")
        check("the voice never reaches the microphone signal", total.1 == 0, "\(total.1) foreign samples in \(total.0)")
        check("calls starting and ending under running audio threads", cycles > 1000 && total.0 > steady.0, "\(cycles) start/stop cycles, no crash")
        _ = hub.terminateDevice()

        // The microphone converter: every rate and channel count a device may have.
        let rates: [Double] = [8000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000, 192_000]
        var worst = "", combinations = 0
        for rate in rates {
            for channels in [1, 2, 3, 4, 6] {
                for interleaved in [false, true] {
                    for toneOnAllChannels in [true, false] where channels > 1 || toneOnAllChannels {
                        let blocks = [Int(rate / 100), 512, 137, 1024]
                        let block = blocks[combinations % blocks.count]
                        combinations += 1
                        if let problem = convertOne(hub: hub, call: call, rate: rate, channels: channels, interleaved: interleaved,
                                                    block: block, toneOnAllChannels: toneOnAllChannels) {
                            worst += "\n      \(Int(rate)) Hz, \(channels) ch, \(interleaved ? "interleaved" : "planar"), blocks of \(block), tone on \(toneOnAllChannels ? "all" : "last"): \(problem)"
                        }
                    }
                }
            }
        }
        check("microphone converter: 1 kHz tone arrives intact at 48 kHz mono from every format", worst.isEmpty,
              "\(combinations) combinations of 8-192 kHz, 1-6 channels, planar/interleaved, four block sizes\(worst)")
        // A format that cannot be used is refused, not crashed on.
        var bad = floatFormat(rate: 48_000, channels: 1, interleaved: false)
        bad.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        bad.mBitsPerChannel = 16
        var refused = false
        do { try hub.prepareCaptureForTesting(format: bad, cancelEcho: false) } catch { refused = true }
        check("a microphone format that cannot be used is refused", refused)
        // A buffer list that does not hold what it claims (a device going away) is skipped.
        do {
            try hub.prepareCaptureForTesting(format: floatFormat(rate: 48_000, channels: 3, interleaved: false), cancelEcho: true)
            _ = hub.initialize(with: call)
            hub.setCallStateForTesting(playing: true, recording: true)
            let before = call.state.withLock { $0.delivered }
            withBuffers(frames: 480, channels: 2, interleaved: false, sample: { _, _ in 0.1 }) { hub.captureForTesting($0, frames: 480) }
            var empty = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil))
            hub.captureForTesting(&empty, frames: 480)
            check("buffers that do not match the format are skipped", call.state.withLock { $0.delivered } == before)
            // And with the canceller in place a normal buffer goes through.
            withBuffers(frames: 480, channels: 3, interleaved: false, sample: { _, _ in 0.1 }) { hub.captureForTesting($0, frames: 480) }
            check("three-channel microphone through the echo canceller", call.state.withLock { $0.delivered } == before + 480)
        } catch { check("three-channel microphone set up", false, "\(error)") }
        hub.stop()
        finish("audio thread")
    }

    /// Two seconds of a 1 kHz tone through the microphone path; nil if it arrives intact.
    static func convertOne(hub: AudioHub, call: FakeCall, rate: Double, channels: Int, interleaved: Bool, block: Int, toneOnAllChannels: Bool) -> String? {
        do { try hub.prepareCaptureForTesting(format: floatFormat(rate: rate, channels: channels, interleaved: interleaved), cancelEcho: false) } catch { return "refused: \(error)" }
        _ = hub.initialize(with: call)
        hub.setCallStateForTesting(playing: true, recording: true)
        call.state.withLock { $0.expected = nil; $0.collected = []; $0.collect = true }
        let total = Int(rate * 2)
        var position = 0
        while position < total {
            let frames = min(block, total - position)
            let start = position
            withBuffers(frames: frames, channels: channels, interleaved: interleaved, sample: { channel, frame in
                toneOnAllChannels || channel == channels - 1 ? Float(0.5 * sin(2 * Double.pi * 1000 * Double(start + frame) / rate)) : 0
            }) { hub.captureForTesting($0, frames: frames) }
            position += frames
        }
        let out = call.state.withLock { s -> [Int16] in s.collect = false; return s.collected }
        // Length: two seconds, less what is still inside the converter and the 10 ms queue.
        guard out.count > 96_000 - 4800, out.count <= 96_000 else { return "\(out.count) frames out, expected about 96000" }
        let middle = Array(out[24_000..<72_000])
        var crossings = 0, peak = 0, largestStep = 0
        for i in 1..<middle.count {
            if middle[i - 1] < 0, middle[i] >= 0 { crossings += 1 }
            peak = max(peak, abs(Int(middle[i])))
            largestStep = max(largestStep, abs(Int(middle[i]) - Int(middle[i - 1])))
        }
        let expectedPeak = 16_384.0 / (toneOnAllChannels ? 1 : Double(channels))
        if abs(crossings - 1000) > 1 { return "\(crossings) cycles in one second, expected 1000" }
        if abs(Double(peak) - expectedPeak) > expectedPeak * 0.04 + 2 { return "peak \(peak), expected \(Int(expectedPeak))" }
        // A dropped or repeated stretch shows as a jump larger than the tone ever makes.
        let steepest = expectedPeak * 2 * Double.pi * 1000 / 48_000
        if Double(largestStep) > steepest * 1.15 + 3 { return "a jump of \(largestStep) between two samples (tone: at most \(Int(steepest)))" }
        return nil
    }

    // MARK: The real engine

    static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    @discardableResult
    static func waitUntil(_ timeout: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            spin(0.05)
        }
        return condition()
    }

    static func deviceUID(_ device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    /// A second sound output that plays through `device`: making it the default is a real change of output device.
    static func createAggregate(playingThrough device: AudioDeviceID, name: String = "SameSofa test output") -> AudioDeviceID? {
        guard let uid = deviceUID(device) else { return nil }
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: "samesofa-test-output-\(getpid())-\(name.hashValue & 0xffff)",
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceMasterSubDeviceKey: uid,
            kAudioAggregateDeviceIsPrivateKey: 0,
            kAudioAggregateDeviceIsStackedKey: 0,
        ]
        var aggregate = AudioDeviceID(0)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate) == noErr, aggregate != 0 else { return nil }
        return aggregate
    }

    static var cleanup: (() -> Void)?

    static func runEngineTest(film: URL?, realSwitch: Bool) -> Never {
        let hub = AudioHub(mode: .live)
        hub.voiceVolume = 0
        hub.filmVolume = 0
        let call = FakeCall()
        call.silent = true
        _ = hub.initialize(with: call)
        hub.setCallStateForTesting(playing: true, recording: true)
        hub.start()
        spin(1.5)
        var diagnostics = hub.diagnostics()
        check("the call's audio engine runs (zero volume)", diagnostics.engineRunning && hub.engineError == nil, hub.engineError ?? "microphone: \(hub.microphoneState)")
        var rendered = diagnostics.renderCallbacks
        spin(0.5)
        check("the output is calling back", hub.diagnostics().renderCallbacks > rendered)

        // 1.2.0 tried a restart once. A device that is still settling makes that one attempt fail.
        hub.supervisionForTesting = false
        hub.failStartsForTesting = 1
        hub.simulateDeviceChange()
        spin(3)
        check("as in 1.2.0 (no supervision): one failed restart leaves the call's audio down", !hub.diagnostics().engineRunning && hub.engineError != nil)
        hub.supervisionForTesting = true
        check("supervision brings it back", waitUntil(3) { hub.diagnostics().engineRunning } && hub.engineError == nil && hub.engineRecoveries >= 1,
              "\(hub.engineRecoveries) recoveries")
        hub.failStartsForTesting = 3
        let began = Date()
        let attemptsBefore = hub.startAttemptTimes.count
        hub.simulateDeviceChange()
        check("three failed restarts in a row: running again", waitUntil(12) { hub.diagnostics().engineRunning } && hub.engineError == nil,
              String(format: "after %.1f s", Date().timeIntervalSince(began)))
        let times = Array(hub.startAttemptTimes.suffix(from: max(0, min(attemptsBefore, hub.startAttemptTimes.count))))
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        check("the retries back off: 1 s, 2 s, 4 s (nothing in between, from the supervision or anyone)",
              gaps.count == 3 && gaps[0] >= 0.95 && gaps[1] >= 1.95 && gaps[2] >= 3.95,
              gaps.map { String(format: "%.2f s", $0) }.joined(separator: ", "))
        rendered = hub.diagnostics().renderCallbacks
        spin(0.5)
        check("the output is calling back again", hub.diagnostics().renderCallbacks > rendered)

        guard let film else { hub.stop(); finish("audio engine") }

        // A film playing (muted) next to the call: its echo reference.
        let playback = PlaybackController(role: .host, hub: hub)
        playback.player.isMuted = true
        let tapFrames = OSAllocatedUnfairLock(initialState: 0)
        playback.filmAudioMonitor = { _, frames, _, _ in tapFrames.withLock { $0 += frames } }
        playback.load(asset: AVURLAsset(url: film))
        guard waitUntil(15, { playback.isLoaded }) else { check("film loads", false); hub.stop(); finish("audio engine") }
        playback.play()
        /// Polls the echo reference as the microphone thread would, every 10 ms; returns its energy.
        func listen(_ seconds: Double) -> Double {
            var energy = 0.0
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                let reference = hub.referenceForTesting(atHostTime: AudioHub.hostClockNow)
                for sample in reference.left { energy += Double(sample * sample) }
                spin(0.01)
            }
            return energy
        }
        hub.filmVolume = 1 // scales the reference only; the player stays muted
        _ = listen(1.5)
        let playing = listen(2)
        check("film plays and its sound reaches the echo reference", playback.player.rate == 1 && tapFrames.withLock { $0 } > 48_000 && playing > 0 && hub.cancelsFilmEcho,
              "output: \(hub.outputRoute.transport.rawValue) -> \(hub.outputRoute.kind.rawValue), trim \(Int(hub.filmReferenceTrim * 1000)) ms")
        for index in 0..<6 {
            playback.seek(to: Double(5 + index * 7).truncatingRemainder(dividingBy: max(10, playback.duration - 10)))
            _ = listen(1.2)
        }
        let afterSeeks = listen(1.5)
        check("after six seeks the reference is never read later than the film's clock", hub.filmReferenceTrim <= 0.0401 && afterSeeks > 0,
              "trim \(Int(hub.filmReferenceTrim * 1000)) ms (lead 40 ms; 1.2.0 let it grow to 200), asked for sound not yet arrived \(hub.filmReferenceLate) times")

        // The echo cancellation setting, switched under a running film and call.
        let referenceBefore = listen(2)
        hub.echoCancellation = .sameSofaOnly
        spin(1)
        let only = hub.diagnostics()
        check("SameSofa only: the engine runs, Apple voice processing off", only.engineRunning && hub.engineError == nil && only.voiceProcessingOff)
        hub.echoCancellation = .appleVoiceProcessing
        spin(1)
        let apple = hub.diagnostics()
        let referenceAfter = listen(2)
        print("INFO output \(hub.outputRoute.kind.rawValue), microphone \(hub.microphoneState), voice processing expected \(apple.voiceProcessingExpected), on \(apple.voiceProcessingOn), ducking \(apple.otherAudioDucking ?? "none")")
        check("Apple voice processing (the standard setting): the engine runs, voice processing on exactly when the output is speakers and a microphone is in use",
              apple.engineRunning && hub.engineError == nil && apple.voiceProcessingOn == apple.voiceProcessingExpected
                && (apple.voiceProcessingOff || apple.otherAudioDucking == "min"),
              "on: \(apple.voiceProcessingOn), expected: \(apple.voiceProcessingExpected)")
        check("the film's sound keeps reaching the echo reference across the switch", referenceBefore > 0 && referenceAfter > 0 && playback.player.rate == 1,
              String(format: "reference energy %.1f before, %.1f after", referenceBefore, referenceAfter))
        // Voice processing that cannot start (here: on a Mac without a microphone) must not take the call's sound down.
        hub.forceVoiceProcessingForTesting = true
        hub.simulateDeviceChange()
        spin(1.5)
        let forced = hub.diagnostics()
        if hub.microphoneState == .noDevice {
            check("voice processing that cannot start (no microphone here): the call's audio runs without it, in the same attempt",
                  forced.engineRunning && hub.engineError == nil && forced.voiceProcessingOff && hub.voiceProcessingProblem != nil,
                  "problem: \(hub.voiceProcessingProblem ?? "none")")
        } else {
            check("voice processing forced on with this microphone: the engine runs with it, other sound ducked at the minimum",
                  forced.engineRunning && hub.engineError == nil && forced.voiceProcessingOn && forced.otherAudioDucking == "min",
                  "on \(forced.voiceProcessingOn), ducking \(forced.otherAudioDucking ?? "none"), problem \(hub.voiceProcessingProblem ?? "none")")
        }
        // Voice processing that fails to start with a microphone present (-10875, as with a USB headset dongle in 1.5.0,
        // which retried it several times a second and kept coreaudiod at 100 % CPU): one start without it in the same
        // attempt, and never again with these devices, whoever asks.
        AudioHub.forgetVoiceProcessingFailuresForTesting()
        hub.failVoiceProcessingForTesting = true
        let withBefore = hub.voiceProcessingStartAttempts, withoutBefore = hub.plainStartAttempts
        hub.simulateDeviceChange()
        spin(1.5)
        let fellBack = hub.diagnostics()
        check("voice processing fails to start (simulated -10875): one attempt with it, then the call's audio starts without it in the same attempt",
              fellBack.engineRunning && hub.engineError == nil && fellBack.voiceProcessingOff && !hub.voiceProcessingActive
                && hub.voiceProcessingStartAttempts - withBefore == 1 && hub.plainStartAttempts - withoutBefore == 1 && hub.voiceProcessingProblem != nil,
              "with: \(hub.voiceProcessingStartAttempts - withBefore), without: \(hub.plainStartAttempts - withoutBefore), problem: \(hub.voiceProcessingProblem ?? "none")")
        for _ in 0..<3 { hub.simulateDeviceChange(); spin(0.4) }
        hub.stop()
        hub.setCallStateForTesting(playing: true, recording: true)
        hub.start()
        hub.echoCancellation = .sameSofaOnly
        hub.echoCancellation = .appleVoiceProcessing
        spin(2.5)
        check("and voice processing is not tried again with these devices (rebuilds, a new call, the setting switched, the supervision)",
              hub.voiceProcessingStartAttempts - withBefore == 1 && hub.diagnostics().engineRunning && hub.engineError == nil,
              "\(hub.voiceProcessingStartAttempts - withBefore) attempts with voice processing")
        // Both fail (the device refuses to start at all): one attempt with voice processing, then only plain ones, backing off.
        AudioHub.forgetVoiceProcessingFailuresForTesting()
        let bothBefore = hub.voiceProcessingStartAttempts
        let timesBefore = hub.startAttemptTimes.count
        hub.failPlainStartsForTesting = 3
        hub.simulateDeviceChange()
        let recovered = waitUntil(12) { hub.diagnostics().engineRunning }
        let bothTimes = Array(hub.startAttemptTimes.suffix(from: max(0, min(timesBefore, hub.startAttemptTimes.count))))
        let bothGaps = zip(bothTimes.dropFirst(), bothTimes).map { $0 - $1 }
        check("voice processing and the plain start both fail: voice processing tried once, the plain start retried backing off (1, 2, 4 s), then running",
              recovered && hub.voiceProcessingStartAttempts - bothBefore == 1 && bothGaps.count == 4 && bothGaps[0] < 0.5
                && bothGaps[1] >= 0.95 && bothGaps[2] >= 1.95 && bothGaps[3] >= 3.95,
              "\(hub.voiceProcessingStartAttempts - bothBefore) with voice processing; gaps " + bothGaps.map { String(format: "%.2f s", $0) }.joined(separator: ", "))
        hub.failVoiceProcessingForTesting = false
        AudioHub.forgetVoiceProcessingFailuresForTesting()
        hub.forceVoiceProcessingForTesting = false
        // The microphone cannot be started (1.5.0 with Bluetooth headphones: the built-in microphone could not be
        // selected, the headset's was used instead and the call's audio failed with -10875, several times a second):
        // the other person's voice plays without it in the same attempt, and the microphone is tried again only later.
        hub.microphoneRetryBase = 2
        hub.failMicrophoneForTesting = true
        let micAttempts = hub.startAttemptTimes.count, outputOnlyBefore = hub.outputOnlyStartAttempts
        hub.simulateDeviceChange()
        spin(1)
        let micDown = hub.diagnostics()
        check("the microphone cannot be started: the call's audio runs without it at once (one attempt with it, one without)",
              micDown.engineRunning && hub.engineError == nil && hub.microphoneState == .unavailable("the microphone could not be selected (simulated)")
                && hub.startAttemptTimes.count - micAttempts == 2 && hub.outputOnlyStartAttempts - outputOnlyBefore == 1,
              "\(hub.startAttemptTimes.count - micAttempts) attempts, microphone \(hub.microphoneState)")
        spin(2.6)
        let afterFirstRetry = hub.startAttemptTimes.count - micAttempts
        spin(1.9)
        let afterWait = hub.startAttemptTimes.count - micAttempts
        check("the microphone is tried again after 2 s, then after 4 s (backing off), not in between",
              afterFirstRetry == 4 && afterWait == 4 && hub.diagnostics().engineRunning && hub.engineError == nil,
              "\(afterFirstRetry) attempts after 3.6 s, \(afterWait) after 5.5 s")
        hub.failMicrophoneForTesting = false
        let micBack = waitUntil(6) { hub.microphoneState != .unavailable("the microphone could not be selected (simulated)") && hub.diagnostics().engineRunning }
        check("once the microphone can be started again it is used (here: \(hub.microphoneState))", micBack && hub.engineError == nil)
        hub.microphoneRetryBase = 30
        hub.echoCancellation = .sameSofaOnly
        hub.echoCancellation = .appleVoiceProcessing
        spin(1)
        check("and back to normal", hub.diagnostics().engineRunning && hub.engineError == nil)
        // The microphone choice, changed under a running film and call: the engine is rebuilt and runs.
        let rebuildsBefore = hub.engineRestarts
        for choice in [MicrophoneChoice.systemDefault, .device(uid: "a-microphone-that-is-not-here"), .automatic] {
            hub.microphoneChoice = choice
            spin(1)
        }
        check("microphone choice changed three times: the engine rebuilt each time and runs (\(hub.microphoneState))",
              hub.diagnostics().engineRunning && hub.engineError == nil && hub.engineRestarts - rebuildsBefore == 3,
              "\(hub.engineRestarts - rebuildsBefore) rebuilds")
        // The echo canceller's log line (unified log, subsystem app.samesofa, category echo), whatever the microphone.
        hub.logEchoFiguresForTesting()
        print("INFO wrote the echo canceller line to the unified log (log show --predicate 'subsystem == \"app.samesofa\"')")

        if realSwitch {
            guard let original = AudioDevices.defaultOutput(), let aggregate = createAggregate(playingThrough: original.id) else {
                check("a second output device for the test", false)
                hub.stop()
                finish("audio engine")
            }
            cleanup = {
                AudioDevices.setDefault(original.id, input: false)
                AudioHardwareDestroyAggregateDevice(aggregate)
            }
            atexit { AudioThreadTests.cleanup?() }
            for sig in [SIGINT, SIGTERM, SIGHUP] { signal(sig) { _ in AudioThreadTests.cleanup?(); _exit(1) } }
            print("INFO default output before: id \(original.id) (\(original.summary))")
            func survives(_ what: String, mustRebuild: Bool = true) {
                let restarts = hub.engineRestarts, position = playback.currentTime
                let tapBefore = tapFrames.withLock { $0 }
                _ = listen(2)
                let renderedBefore = hub.diagnostics().renderCallbacks, tapMiddle = tapFrames.withLock { $0 }
                let energy = listen(2)
                let d = hub.diagnostics()
                if energy <= 0 {
                    print("INFO no film sound in the echo reference: output \(hub.outputRoute.name) [\(hub.outputRoute.transport.rawValue)] -> \(hub.outputRoute.kind.rawValue), cancels film echo \(hub.cancelsFilmEcho), wants reference \(hub.wantsFilmReference), film clock changes \(playback.filmClockChanges), late \(hub.filmReferenceLate), trim \(Int(hub.filmReferenceTrim * 1000)) ms, engine running \(d.engineRunning), error \(hub.engineError ?? "none"); \(hub.filmReferenceDescription()); player at \(playback.currentTime) s rate \(playback.player.rate)")
                }
                check("\(what): the call's audio engine runs", d.engineRunning && hub.engineError == nil && d.renderCallbacks > renderedBefore
                        && (!mustRebuild || hub.engineRestarts > restarts), "rebuilt \(hub.engineRestarts - restarts) time(s)")
                // (A real change of device can stall the player for a few tenths of a second; the sync engine then
                // brings it back with a short stop and start. The film must be running again, not running at this very instant.)
                check("\(what): the film plays on with sound", waitUntil(2) { playback.player.rate == 1 } && playback.currentTime - position > 3
                        && tapFrames.withLock { $0 } - tapMiddle > 48_000 && energy > 0,
                      String(format: "%.1f s of film in 4 s, %d frames of sound in the last 2 s (%d in the first 2 s)", playback.currentTime - position,
                             tapFrames.withLock { $0 } - tapMiddle, tapMiddle - tapBefore))
            }
            let switched = AudioDevices.setDefault(aggregate, input: false)
            check("the default sound output really changed", switched && waitUntil(2) { AudioDevices.defaultOutput()?.id == aggregate })
            print("INFO default output during: id \(aggregate) (\(AudioDevices.defaultOutput()?.summary ?? "?"))")
            survives("output device changed mid-film")
            AudioDevices.setDefault(original.id, input: false)
            waitUntil(2) { AudioDevices.defaultOutput()?.id == original.id }
            survives("output device changed back")
            // The device itself disappears (headphones unplugged).
            AudioHardwareDestroyAggregateDevice(aggregate)
            cleanup = nil
            survives("the other device removed", mustRebuild: false)
            print("INFO the player gave the film a new clock \(playback.filmClockChanges) time(s) during the device changes")
            let final = AudioDevices.defaultOutput()
            print("INFO default output after: id \(final?.id ?? 0) (\(final?.summary ?? "?"))")
            check("the default output is the original one again", final?.id == original.id)
        }
        playback.pause()
        playback.unload()
        hub.stop()
        finish("audio engine")
    }

    final class AtomicFlag: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: false)
        var isSet: Bool { lock.withLock { $0 } }
        func set() { lock.withLock { $0 = true } }
    }
}
