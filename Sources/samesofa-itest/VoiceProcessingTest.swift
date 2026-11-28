import AVFoundation
import CoreAudio
import Foundation
import os
import SameSofaCore
import SameSofaKit

// Apple's voice processing on a Mac with no microphone (the test Mac mini):
//
//   samesofa-itest --voice-processing-test film.mp4
//
// A Core Audio tap of everything this Mac plays, made into an input device
// and made the default microphone, stands in for a microphone: a digital
// loopback, no driver, nothing installed. The system's sound output is muted
// for the test (and unmuted again after it if it was on before), so nothing
// is heard. The test then
//   - starts the call's engine with voice processing on (speakers) and off
//     (SameSofa only) and checks both run, ducking of other sound at "min";
//   - plays the film (AVPlayer, outside the engine) and the partner's voice
//     (in the engine) one at a time, and reads three levels each time: the
//     loopback itself (the system's mix: is the film turned down?), the
//     "microphone" after voice processing (does voice processing remove the
//     voice? the film?), and what reaches the call after SameSofa's canceller;
//   - switches the output to a device called headphones and back: voice
//     processing goes off and on again, the engine keeps running.
//
// The tap needs macOS's permission to record system audio. Without it the
// loopback delivers silence (or nothing): the level checks then say so and
// are skipped, and only the engine checks count.
@available(macOS 14.2, *)
enum VoiceProcessingTest {
    static func check(_ name: String, _ ok: Bool, _ detail: String = "") { AudioThreadTests.check(name, ok, detail) }
    static let began = Date()
    static func trace(_ what: String) { FileHandle.standardError.write(Data(String(format: "[%.1f s] %@\n", Date().timeIntervalSince(began), what).utf8)) }

    /// The system's own sound as an input device, and its level.
    final class TapInput {
        let tap: AudioObjectID
        let device: AudioObjectID
        private var proc: AudioDeviceIOProcID?
        struct Level { var sumSquares = 0.0; var frames = 0; var peak: Float = 0; var callbacks = 0 }
        let level = OSAllocatedUnfairLock(initialState: Level())

        init?() {
            let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            description.uuid = UUID()
            description.isPrivate = false
            description.muteBehavior = .unmuted
            var tap = AudioObjectID(0)
            guard AudioHardwareCreateProcessTap(description, &tap) == noErr, tap != 0 else { return nil }
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "SameSofa test loopback",
                kAudioAggregateDeviceUIDKey: "samesofa-test-loopback-\(getpid())",
                kAudioAggregateDeviceIsPrivateKey: 0,
                kAudioAggregateDeviceIsStackedKey: 0,
                kAudioAggregateDeviceTapAutoStartKey: 1,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: 1]],
            ]
            var device = AudioObjectID(0)
            guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device) == noErr, device != 0 else {
                AudioHardwareDestroyProcessTap(tap)
                return nil
            }
            self.tap = tap
            self.device = device
            let level = self.level
            AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, _, _ in
                let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                var sum = 0.0, peak: Float = 0, frames = 0
                for buffer in buffers {
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let count = Int(buffer.mDataByteSize) / 4
                    for i in 0..<count { sum += Double(data[i] * data[i]); peak = max(peak, abs(data[i])) }
                    frames += count
                }
                level.withLock { $0.sumSquares += sum; $0.frames += frames; $0.peak = max($0.peak, peak); $0.callbacks += 1 }
            }
            if let proc { AudioDeviceStart(device, proc) }
        }

        func reset() { level.withLock { $0 = Level() } }

        /// Test devices a killed run left behind.
        static func removeStale() {
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return }
            var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return }
            for id in ids {
                if let uid = AudioThreadTests.deviceUID(id), uid.hasPrefix("samesofa-test-") { AudioHardwareDestroyAggregateDevice(id) }
            }
        }
        /// RMS (dBFS), peak, callbacks since the last reset.
        func read() -> (rms: Double, peak: Float, callbacks: Int) {
            level.withLock { l in (l.frames > 0 ? 10 * log10(max(1e-12, l.sumSquares / Double(l.frames))) : -120, l.peak, l.callbacks) }
        }

        func close() {
            if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
            AudioHardwareDestroyAggregateDevice(device)
            AudioHardwareDestroyProcessTap(tap)
        }
    }

    static func db(_ x: Double) -> String { x <= 1e-6 ? "silence" : String(format: "%.1f dBFS", 20 * log10(x)) }

    static var cleanup: (() -> Void)?

    static func muteAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }
    static func muted(_ device: AudioDeviceID) -> Bool {
        var address = muteAddress(), value = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }
    static func setMuted(_ device: AudioDeviceID, _ on: Bool) {
        var address = muteAddress(), value = UInt32(on ? 1 : 0)
        AudioObjectSetPropertyData(device, &address, 0, nil, 4, &value)
    }

    static func run(film: URL) -> Never {
        let originalOutput = AudioDevices.defaultOutput()
        // Muted at the device (Core Audio), so that the clean-up can unmute from a signal handler too.
        let speaker = originalOutput?.id ?? 0
        let wasMuted = muted(speaker)
        setMuted(speaker, true)
        trace("output muted (was \(wasMuted))")
        TapInput.removeStale()
        trace("creating the loopback")
        // Starting a tap waits for macOS's permission to record system audio; asked from a shell with nobody at the
        // screen, that wait never ends. Ten seconds, then the test says so and stops.
        let made = DispatchSemaphore(value: 0)
        var created: TapInput?
        DispatchQueue.global().async { created = TapInput(); made.signal() }
        if made.wait(timeout: .now() + 10) == .timedOut {
            print("FAIL the loopback did not start within 10 s: macOS is waiting for permission to record system audio (System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording) for the app this test was started from")
            if !wasMuted { setMuted(speaker, false) }
            TapInput.removeStale()
            print("SUMMARY voice processing test could not run (no permission to record system audio)")
            _exit(2)
        }
        guard let loopback = created else {
            check("a loopback input device from a Core Audio tap", false)
            if !wasMuted { setMuted(speaker, false) }
            AudioThreadTests.finish("voice processing")
        }
        trace("loopback \(loopback.device)")
        var headphones: AudioDeviceID?
        cleanup = {
            if let originalOutput { AudioDevices.setDefault(originalOutput.id, input: false) }
            if let headphones { AudioHardwareDestroyAggregateDevice(headphones) }
            loopback.close()
            if !wasMuted { setMuted(speaker, false) }
        }
        atexit { VoiceProcessingTest.cleanup?(); VoiceProcessingTest.cleanup = nil }
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGALRM] { signal(sig) { _ in VoiceProcessingTest.cleanup?(); _exit(1) } }

        trace("signals set")
        // macOS doesn't let a tap device be the system's default microphone; the call records from it by choice instead.
        AudioThreadTests.waitUntil(2) { AVCaptureDevice.default(for: .audio) != nil }
        check("the loopback is there as a microphone", AVCaptureDevice.default(for: .audio) != nil,
              "output: \(AudioDevices.defaultOutput()?.summary ?? "?")")

        trace("starting the hub")
        let hub = AudioHub(mode: .live)
        hub.inputDeviceForTesting = loopback.device
        hub.voiceVolume = 1
        hub.filmVolume = 1
        let call = AudioThreadTests.FakeCall()
        call.voiceLike = true
        call.silent = true
        _ = hub.initialize(with: call)
        hub.setCallStateForTesting(playing: true, recording: true)
        hub.echoCancellation = .appleVoiceProcessing
        hub.start()
        AudioThreadTests.spin(2)
        var d = hub.diagnostics()
        print("INFO output \(hub.outputRoute.kind.rawValue), microphone \(hub.microphoneState), format \(d.inputFormat ?? "?"); voice processing problem: \(hub.voiceProcessingProblem ?? "none")")
        check("speakers, Apple voice processing: the engine runs with voice processing on", d.engineRunning && hub.engineError == nil && d.voiceProcessingOn && hub.voiceProcessingActive,
              "running \(d.engineRunning), on \(d.voiceProcessingOn), expected \(d.voiceProcessingExpected)")
        check("other sound (the film) is ducked at the minimum", d.otherAudioDucking == "min", d.otherAudioDucking ?? "not set")
        let callbacks = d.captureCallbacks
        AudioThreadTests.spin(1)
        let microphoneRuns = hub.diagnostics().captureCallbacks > callbacks
        print("INFO the loopback microphone calls back: \(microphoneRuns)")

        trace("loading the film")
        // The film (AVPlayer, outside the engine).
        let playback = PlaybackController(role: .host, hub: hub)
        playback.player.isMuted = false
        playback.player.volume = 1
        playback.load(asset: AVURLAsset(url: film))
        guard AudioThreadTests.waitUntil(15, { playback.isLoaded }) else { check("film loads", false); hub.stop(); AudioThreadTests.finish("voice processing") }

        struct Reading { var loop: Double; var loopPeak: Float; var mic: Float; var sent: Float; var callbacks: Int }
        /// Lets `seconds` pass and reads the loopback (the system's mix), the microphone after voice processing and what reaches the call.
        func read(_ seconds: Double) -> Reading {
            AudioThreadTests.spin(1) // settle
            loopback.reset()
            _ = hub.diagnostics()
            call.state.withLock { $0.peak = 0 }
            var micPeak: Float = 0
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { AudioThreadTests.spin(0.25); micPeak = max(micPeak, hub.diagnostics().capturedPeak) }
            let l = loopback.read()
            return Reading(loop: l.rms, loopPeak: l.peak, mic: micPeak, sent: Float(call.state.withLock { $0.peak }) / 32768, callbacks: l.callbacks)
        }
        func describe(_ r: Reading) -> String {
            String(format: "loopback %.1f dBFS rms (peak %@), microphone after voice processing %@, to the call after SameSofa's canceller %@",
                   r.loop, db(Double(r.loopPeak)), db(Double(r.mic)), db(Double(r.sent)))
        }
        var results: [String: (film: Reading, voice: Reading)] = [:]
        for mode in [EchoCancellationMode.sameSofaOnly, .appleVoiceProcessing] {
            trace("mode \(mode.rawValue)")
            hub.echoCancellation = mode
            AudioThreadTests.spin(1.5)
            trace("engine rebuilt")
            d = hub.diagnostics()
            check("\(mode.rawValue): the engine runs, voice processing \(mode == .appleVoiceProcessing ? "on" : "off")",
                  d.engineRunning && hub.engineError == nil && d.voiceProcessingOn == (mode == .appleVoiceProcessing))
            playback.seek(to: 30)
            playback.play()
            AudioThreadTests.spin(1)
            trace("film playing")
            let film = read(5)
            trace("film read")
            playback.pause()
            call.silent = false
            let voice = read(5)
            trace("voice read")
            call.silent = true
            print("INFO \(mode.rawValue), film only: \(describe(film))")
            print("INFO \(mode.rawValue), voice only: \(describe(voice))")
            results[mode.rawValue] = (film, voice)
        }
        if let off = results["sameSofaOnly"], let on = results["appleVoiceProcessing"] {
            let heard = off.film.loopPeak > 0.001 && off.film.callbacks > 0
            if heard {
                let ducked = off.film.loop - on.film.loop
                check("the film is not turned down by voice processing (system mix, ducking min)", ducked < 3,
                      String(format: "film in the system's mix %.1f dBFS without, %.1f dBFS with voice processing (%.1f dB lower)", off.film.loop, on.film.loop, ducked))
                print(String(format: "INFO voice processing on the partner's voice: microphone %@ without, %@ with; to the call %@ without, %@ with",
                             db(Double(off.voice.mic)), db(Double(on.voice.mic)), db(Double(off.voice.sent)), db(Double(on.voice.sent))))
                print(String(format: "INFO voice processing on the film (it only knows the engine's own sound): microphone %@ without, %@ with; to the call %@ without, %@ with",
                             db(Double(off.film.mic)), db(Double(on.film.mic)), db(Double(off.film.sent)), db(Double(on.film.sent))))
            } else {
                print("INFO the loopback delivers silence (\(off.film.callbacks) callbacks): macOS has not allowed this process to record system audio, so levels can't be measured here; the engine checks still count")
            }
        }

        // Headphones and back: voice processing off and on, the engine keeps running.
        if let original = originalOutput, let device = AudioThreadTests.createAggregate(playingThrough: original.id, name: "SameSofa test Headphones") {
            headphones = device
            AudioDevices.setDefault(device, input: false)
            AudioThreadTests.waitUntil(2) { AudioDevices.defaultOutput()?.id == device }
            AudioThreadTests.waitUntil(4) { hub.outputRoute.kind == .headphones && !hub.voiceProcessingActive && hub.diagnostics().engineRunning }
            d = hub.diagnostics()
            check("switched to headphones: the engine runs, voice processing off", d.engineRunning && hub.engineError == nil && d.voiceProcessingOff && hub.outputRoute.kind == .headphones,
                  "output kind \(hub.outputRoute.kind.rawValue), on \(d.voiceProcessingOn)")
            AudioDevices.setDefault(original.id, input: false)
            AudioThreadTests.waitUntil(2) { AudioDevices.defaultOutput()?.id == original.id }
            AudioThreadTests.waitUntil(4) { hub.outputRoute.kind == .speakers && hub.voiceProcessingActive && hub.diagnostics().engineRunning }
            d = hub.diagnostics()
            check("back to the speakers: the engine runs, voice processing on again", d.engineRunning && hub.engineError == nil && d.voiceProcessingOn,
                  "output kind \(hub.outputRoute.kind.rawValue), \(hub.engineRestarts) rebuilds in all")
            AudioHardwareDestroyAggregateDevice(device)
            headphones = nil
        } else {
            check("a headphones device for the test", false)
        }
        hub.logEchoFiguresForTesting()
        playback.unload()
        hub.stop()
        cleanup?()
        cleanup = nil
        AudioThreadTests.finish("voice processing")
    }
}
