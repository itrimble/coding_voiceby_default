import AVFoundation
import AudioToolbox
import Foundation
import VoiceCore

enum MicError: LocalizedError {
    case denied, noInput, noAudio

    var errorDescription: String? {
        switch self {
        case .denied: "Microphone access is off. Turn it on in System Settings > Privacy & Security > Microphone."
        case .noInput: "No microphone is available."
        case .noAudio: "The microphone opened but sent no audio."
        }
    }
}

/// Opens the microphone only while a dictation is running and closes it the moment it ends, so
/// AirPods stay in their high-quality playback mode the rest of the time.
final class MicRecorder: AudioRecording, @unchecked Sendable {
    private let deviceUID: @Sendable () -> String?
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var samples: [Float] = []
    private var gotAudio = false

    init(deviceUID: @escaping @Sendable () -> String?) { self.deviceUID = deviceUID }

    func start() async throws {
        try await Self.requirePermission()
        let engine = AVAudioEngine()
        if let uid = deviceUID(), let device = MicDevices.deviceID(forUID: uid), let unit = engine.inputNode.audioUnit {
            var id = device
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let hardware = engine.inputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: hardware, to: target) else { throw MicError.noInput }

        lock.withLock { samples = []; gotAudio = false }
        let tap = Tap(converter: converter, target: target) { [weak self] chunk in
            self?.lock.withLock { self?.samples.append(contentsOf: chunk); self?.gotAudio = true }
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: hardware) { buffer, _ in tap.handle(buffer) }
        engine.prepare()
        try engine.start()
        lock.withLock { self.engine = engine }

        // Report "recording" only once audio is really flowing; a Bluetooth mic can take a moment to switch mode.
        for _ in 0..<150 {
            if lock.withLock({ gotAudio }) { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        await cancel()
        throw MicError.noAudio
    }

    func stop() async -> [Float] {
        close()
        return lock.withLock { let s = samples; samples = []; return s }
    }

    func cancel() async {
        close()
        lock.withLock { samples = [] }
    }

    private func close() {
        let running = lock.withLock { let e = engine; engine = nil; return e }
        running?.inputNode.removeTap(onBus: 0)
        running?.stop()
    }

    private static func requirePermission() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined: if await AVCaptureDevice.requestAccess(for: .audio) { return }; throw MicError.denied
        default: throw MicError.denied
        }
    }

    /// Converts each hardware buffer to 16 kHz mono. Tap callbacks arrive one at a time on an audio thread.
    private final class Tap: @unchecked Sendable {
        let converter: AVAudioConverter
        let target: AVAudioFormat
        let deliver: @Sendable ([Float]) -> Void

        init(converter: AVAudioConverter, target: AVAudioFormat, deliver: @escaping @Sendable ([Float]) -> Void) {
            self.converter = converter; self.target = target; self.deliver = deliver
        }

        func handle(_ buffer: AVAudioPCMBuffer) {
            let ratio = target.sampleRate / buffer.format.sampleRate
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64) else { return }
            var supplied = false
            var failure: NSError?
            converter.convert(to: out, error: &failure) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true; status.pointee = .haveData; return buffer
            }
            guard failure == nil, out.frameLength > 0, let data = out.floatChannelData?[0] else { return }
            deliver(Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength))))
        }
    }
}
