import AVFoundation
import AudioToolbox
import Foundation
import VoiceCore

enum MicError: LocalizedError {
    case denied, noInput, noAudio, unavailable, noBluetooth, ambiguous, selectionFailed

    var errorDescription: String? {
        switch self {
        case .denied: "Microphone access is off. Turn it on in System Settings > Privacy & Security > Microphone."
        case .noInput: "No microphone is available."
        case .noAudio: "The microphone opened but sent no audio."
        case .unavailable: "Reconnect the selected mic or choose another in Settings."
        case .noBluetooth: "Connect your AirPods or choose another mic in Settings."
        case .ambiguous: "Multiple Bluetooth mics. Choose one in Settings."
        case .selectionFailed: "Couldn’t open the selected microphone. Check Settings."
        }
    }
}

/// The overlay can sample this coarse level without holding any audio. The
/// reading expires if a device stops delivering buffers while the mic is live.
final class MicrophoneLevel: @unchecked Sendable {
    private let lock = NSLock()
    private var reading: (instant: ContinuousClock.Instant, bars: Int)?

    func receive(_ samples: [Float], at time: ContinuousClock.Instant = .now) {
        guard !samples.isEmpty else { return }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        let power = sum / Float(samples.count)
        let dB = power.isFinite ? 10 * log10(max(power, 1e-12)) : -120
        let bars = min(5, max(0, Int((dB + 65) / 10)))
        lock.withLock { reading = (time, bars) }
    }

    func bars(at time: ContinuousClock.Instant = .now) -> Int {
        lock.withLock {
            guard let reading, reading.instant.duration(to: time) < .milliseconds(400) else { return 0 }
            return reading.bars
        }
    }

    func reset() { lock.withLock { reading = nil } }
}

/// Keep the normal macOS input path when the chosen mic is already the default.
/// A different input gets its own device-bound session, without changing the Mac's default.
actor MicRecorder: AudioRecording {
    private let level: MicrophoneLevel
    private let selection: @Sendable () -> MicSelection
    private let onInput: @Sendable (MicDevice) -> Void
    private var engine: AVAudioEngine?
    private var session: AVCaptureSession?
    private var frames: MicFrames?

    init(level: MicrophoneLevel, selection: @escaping @Sendable () -> MicSelection,
         onInput: @escaping @Sendable (MicDevice) -> Void) {
        self.level = level
        self.selection = selection
        self.onInput = onInput
    }

    func start() async throws {
        guard frames == nil else { throw MicError.selectionFailed }
        level.reset()
        let pending = MicFrames(level: level)
        frames = pending
        do {
            try await Self.requirePermission()
            guard frames === pending else { throw CancellationError() }
            let route = try selection().route(in: MicDevices.all(), defaultID: MicDevices.defaultID)
            onInput(route.device)
            if route.usesDefault {
                try openDefault(route, pending)
            } else {
                try openDevice(route.device, pending)
            }

            // A Bluetooth headset may still be switching from playback to microphone mode.
            // Never claim the mic is live until at least one buffer actually converted.
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(route.device.isBluetooth ? 2500 : 1500))
            while frames === pending {
                try Task.checkCancellation()
                if pending.hasAudio {
                    guard route.accepts(defaultID: MicDevices.defaultID) else { throw MicError.selectionFailed }
                    return
                }
                guard ContinuousClock.now < deadline else { throw MicError.noAudio }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw CancellationError()
        } catch {
            if frames === pending { _ = close() }
            throw error
        }
    }

    private func openDefault(_ route: MicRoute, _ pending: MicFrames) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicError.noInput }
        guard route.accepts(defaultID: MicDevices.defaultID) else { throw MicError.selectionFailed }
        // The format seen while opening can still be 48 kHz when the AirPods
        // are about to deliver 24 kHz. Let the hardware negotiate the tap.
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { @Sendable buffer, _ in
            pending.receive(buffer)
        }
        self.engine = engine
        engine.prepare()
        try engine.start()
    }

    private func openDevice(_ mic: MicDevice, _ pending: MicFrames) throws {
        guard let device = AVCaptureDevice(uniqueID: mic.uid), device.isConnected,
              device.hasMediaType(.audio), device.uniqueID == mic.uid else { throw MicError.unavailable }
        let input = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession()
        guard session.canAddInput(input) else { throw MicError.selectionFailed }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddOutput(output) else { throw MicError.selectionFailed }
        session.addOutput(output)
        output.setSampleBufferDelegate(pending, queue: DispatchQueue(label: "VoiceBy.mic"))
        self.session = session
        session.startRunning()
        guard session.isRunning, device.isConnected else { throw MicError.selectionFailed }
    }

    func stop() async -> [Float] { close() }
    func cancel() async { _ = close() }

    private func close() -> [Float] {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        session?.stopRunning()
        session = nil
        let result = frames?.finish() ?? []
        frames = nil
        level.reset()
        return result
    }

    private static func requirePermission() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return
        case .notDetermined: if await AVCaptureDevice.requestAccess(for: .audio) { return }; throw MicError.denied
        default: throw MicError.denied
        }
    }
}

/// Each take owns one serial audio callback and one converter. Recreate the
/// converter when the incoming format changes, including on a Bluetooth mode switch.
final class MicFrames: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let level: MicrophoneLevel
    private let lock = NSLock()
    private var samples: [Float]? = []
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)

    init(level: MicrophoneLevel) { self.level = level }

    var hasAudio: Bool { lock.withLock { samples?.isEmpty == false } }

    func finish() -> [Float] {
        lock.withLock {
            flush()
            defer { samples = nil }
            return samples ?? []
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        receive(sampleBuffer)
    }

    func receive(_ sample: CMSampleBuffer) {
        guard let description = sample.formatDescription,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              format.pointee.mFormatID == kAudioFormatLinearPCM,
              let pcm = AVAudioFormat(streamDescription: format),
              let count = Int32(exactly: sample.numSamples), count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(count)) else { return }
        buffer.frameLength = buffer.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: count,
                                                          into: buffer.mutableAudioBufferList) == noErr else { return }
        receive(buffer)
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard samples != nil, let target, buffer.frameLength > 0, buffer.format.sampleRate > 0 else { return }
            if converter?.inputFormat != buffer.format {
                flush()
                converter = AVAudioConverter(from: buffer.format, to: target)
            }
            guard let converter else { return }
            let ratio = target.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var supplied = false
            var failure: NSError?
            converter.convert(to: out, error: &failure) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true
                status.pointee = .haveData
                return buffer
            }
            if failure == nil { append(out) }
        }
    }

    // The resampler can still be holding the end of a word when the input
    // switches rate or stops. Drain it before replacing it or closing the take.
    private func flush() {
        guard let converter, let target,
              let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 1024) else { return }
        defer { self.converter = nil }
        var failure: NSError?
        repeat {
            out.frameLength = 0
            let status = converter.convert(to: out, error: &failure) { _, inputStatus in
                inputStatus.pointee = .endOfStream
                return nil
            }
            guard failure == nil, out.frameLength > 0 else { return }
            append(out)
            if status != .haveData { return }
        } while out.frameLength == out.frameCapacity
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let data = buffer.floatChannelData?[0] else { return }
        let chunk = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        level.receive(chunk)
        samples?.append(contentsOf: chunk)
    }
}
