import AppKit
import AVFoundation
import SwiftUI
import Testing
import VoiceCore
@testable import VoiceBy

@Suite("Microphone selection")
struct MicrophoneSelectionTests {
    let usb = MicDevice(uid: "usb", name: "USB Audio", deviceID: 191, isBluetooth: false)
    let air = MicDevice(uid: "air", name: "AirPods", deviceID: 333, isBluetooth: true)

    @Test func headsetOnlyNeverFallsBackToUSBOnDisconnect() throws {
        let choice = MicSelection.automatic(.bluetoothOnly)
        #expect(try choice.resolve(in: [usb, air], defaultID: 191) == air)
        #expect(throws: MicError.noBluetooth) { try choice.resolve(in: [usb], defaultID: 191) }
        let reconnected = MicDevice(uid: "air", name: "AirPods", deviceID: 450, isBluetooth: true)
        #expect(try choice.resolve(in: [usb, reconnected], defaultID: 191) == reconnected)
    }

    @Test func aPinnedInputCannotSilentlyUseTheWrongDevice() throws {
        let pinned = MicSelection.device(air.uid)
        #expect(throws: MicError.unavailable) { try pinned.resolve(in: [usb], defaultID: 191) }
        #expect(try pinned.resolve(in: [usb, air], defaultID: 191) == air)
    }

    @Test func defaultAndExplicitFallbackFollowDifferentRules() throws {
        let prefer = MicSelection.automatic(.preferBluetooth)
        let system = MicSelection.automatic(.system)
        #expect(try system.resolve(in: [usb, air], defaultID: 191) == usb)
        #expect(try prefer.resolve(in: [usb, air], defaultID: 191) == air)
        #expect(try prefer.resolve(in: [usb], defaultID: 191) == usb)
        #expect(throws: MicError.noInput) { try system.resolve(in: [usb], defaultID: nil) }
        let other = MicDevice(uid: "bt2", name: "Headset", deviceID: 4, isBluetooth: true)
        #expect(try prefer.resolve(in: [usb, air, other], defaultID: 4) == other)
        #expect(throws: MicError.ambiguous) { try prefer.resolve(in: [usb, air, other], defaultID: 191) }
    }

    @Test func headsetAlreadySelectedByMacUsesTheWorkingDefaultRoute() throws {
        let choices: [MicSelection] = [.automatic(.bluetoothOnly), .automatic(.preferBluetooth), .device(air.uid)]
        let system = try MicSelection.automatic(.system).route(in: [usb, air], defaultID: air.deviceID)
        #expect(system.usesDefault)
        for choice in choices {
            let route = try choice.route(in: [usb, air], defaultID: air.deviceID)
            #expect(route == system)
            #expect(route.accepts(defaultID: air.deviceID))
            #expect(!route.accepts(defaultID: usb.deviceID))
            #expect(!route.accepts(defaultID: nil))
        }
    }

    @Test func headsetOnlySelectsThePhysicalHeadsetWhenUSBIsDefault() throws {
        let choice = MicSelection.automatic(.bluetoothOnly)
        let route = try choice.route(in: [usb, air], defaultID: usb.deviceID)
        #expect(!route.usesDefault)
        #expect(route.device == air)
        #expect(throws: MicError.noBluetooth) { try choice.route(in: [usb], defaultID: usb.deviceID) }
    }

    @Test func oldSettingsAndNewSelectionsRoundTrip() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(MicSelection(settings) == .automatic(.system))
        for item in [MicSelection.device("usb"), .automatic(.bluetoothOnly), .automatic(.preferBluetooth), .automatic(.system)] {
            item.apply(to: &settings)
            let data = try JSONEncoder().encode(settings)
            #expect(try MicSelection(JSONDecoder().decode(AppSettings.self, from: data)) == item)
        }
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"microphoneUID":"usb"}"#.utf8))
        #expect(MicSelection(old) == .device("usb"))
    }
}

@Suite("Transcript delivery")
struct TranscriptDeliveryTests {
    @Test func onlyANewTranscriptCanBeCopiedAfterAnotherAttempt() {
        var indicator = RecordingIndicator()
        let old = HistoryItem(text: "older", modelID: "test", audioSeconds: 3, latencySeconds: 1)
        let new = HistoryItem(text: "new", modelID: "test", audioSeconds: 6, latencySeconds: 1)
        indicator.outcome = .transcript(old.id)
        #expect(indicator.copyable(in: [old]) == old)
        indicator.update(.starting)
        #expect(indicator.copyable(in: [old]) == nil)
        indicator.inputName = "USB Audio"
        indicator.microphone(.start)
        indicator.update(.recording(latched: true))
        #expect(indicator.title.contains("USB Audio"))
        indicator.microphone(.end)
        indicator.update(.transcribing)
        indicator.outcome = .noSpeech
        indicator.update(.idle)
        #expect(indicator.hasNotice)
        #expect(indicator.title == "No speech detected")
        #expect(indicator.detail.contains("USB Audio"))
        #expect(indicator.copyable(in: [old]) == nil)
        indicator.update(.starting)
        #expect(indicator.inputName == nil)
        indicator.outcome = .noText
        indicator.update(.idle)
        #expect(indicator.hasNotice)
        #expect(indicator.copyable(in: [old]) == nil)
        indicator.update(.starting)
        indicator.outcome = .transcript(new.id)
        indicator.update(.failed("Use the clipboard"))
        #expect(indicator.title == "Couldn’t paste")
        #expect(indicator.copyable(in: [old]) == nil)
        #expect(indicator.copyable(in: [new, old]) == new)
        #expect(indicator.copyable(in: []) == nil)
        indicator.update(.starting)
        indicator.update(.idle)
        #expect(!indicator.hasNotice)
        #expect(indicator.copyable(in: [new, old]) == nil)
    }

    @Test @MainActor func restorePreservesMultipleItemsAndPasteReadsTheNewText() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let originals = ["earlier", "another"].map { text in
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            return item
        }
        try #require(pb.writeObjects(originals))
        let backup = try Paster.ClipboardBackup(replacing: pb, with: "fresh dictation", restore: true)
        let target = NSTextView(frame: .init(x: 0, y: 0, width: 300, height: 80))
        #expect(target.readSelection(from: pb))
        #expect(target.string == "fresh dictation")
        backup.restoreIfUnchanged(pb)
        #expect(pb.pasteboardItems?.compactMap { $0.string(forType: .string) } == ["earlier", "another"])
    }

    @Test @MainActor func aNewManualCopyWinsOverPendingRestoration() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        try #require(Paster.write("previous", to: pb))
        let backup = try Paster.ClipboardBackup(replacing: pb, with: "dictation", restore: true)
        try #require(Paster.write("manual", to: pb, transient: false))
        backup.restoreIfUnchanged(pb)
        #expect(pb.string(forType: .string) == "manual")
        #expect(pb.data(forType: .init("org.nspasteboard.TransientType")) == nil)
        #expect(!Paster.write("", to: pb))
        #expect(pb.string(forType: .string) == "manual")
    }

    @Test func meterTracksInputAndExpiresWhenBuffersStop() {
        let meter = MicrophoneLevel()
        let now = ContinuousClock.now
        meter.receive([0, 0, 0], at: now)
        #expect(meter.bars(at: now) == 0)
        meter.receive([0.04, -0.04], at: now)
        #expect(meter.bars(at: now) == 3)
        #expect(meter.bars(at: now.advanced(by: .milliseconds(600))) == 0)
        meter.receive([1, -1], at: now)
        #expect(meter.bars(at: now) == 5)
        meter.reset()
        #expect(meter.bars(at: now) == 0)
    }

    @Test @MainActor func feedbackExplainsTheInputAndRecoveryAction() throws {
        var live = RecordingIndicator()
        live.update(.starting)
        live.inputName = "USB Audio"
        live.microphone(.start, at: .now.advanced(by: .seconds(-8)))
        live.update(.recording(latched: true))
        var silent = live
        silent.microphone(.end)
        silent.outcome = .noSpeech
        silent.update(.idle)
        var missing = RecordingIndicator()
        missing.update(.failed(MicError.noBluetooth.localizedDescription))
        var copied = RecordingIndicator()
        copied.copyNotice = .copied(Date())
        #expect(copied.detail.contains("⌘V"))
        #expect(copied.didCopy && copied.hasNotice)
        var denied = RecordingIndicator()
        denied.outcome = .transcript(UUID())
        denied.update(.failed(OutputError.needsAccessibility.localizedDescription))
        #expect(denied.detail.contains("⌘V"))
        var failed = RecordingIndicator()
        failed.copyNotice = .failed
        #expect(!failed.didCopy && failed.hasNotice && !failed.detail.contains("⌘V"))
        #expect(missing.detail.contains("AirPods"))
        guard let path = ProcessInfo.processInfo.environment["VOICEBY_DELIVERY_PREVIEW"] else { return }
        let meter = MicrophoneLevel()
        let states = [live, silent, missing, denied, copied, failed]
        let view = VStack(spacing: 12) {
            ForEach(states.indices, id: \.self) { i in
                OverlayView(indicator: states[i], level: meter)
            }
        }
        .padding(20)
        .background(Color(red: 0.13, green: 0.14, blue: 0.18))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        meter.receive([0.04, -0.04])
        let image = try #require(renderer.cgImage)
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: path))
    }
}

@Suite("Microphone audio formats")
struct MicrophoneFormatTests {
    private func tone(rate: Double) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 10)))
        buffer.frameLength = buffer.frameCapacity
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<Int(buffer.frameLength) {
            samples[i] = Float(0.25 * sin(2 * Double.pi * 440 * Double(i) / rate))
        }
        return buffer
    }

    @Test func airPodsSwitchFromPlaybackToMicrophoneRate() throws {
        let frames = MicFrames(level: MicrophoneLevel())
        #expect(!frames.hasAudio)
        frames.receive(try tone(rate: 48_000))
        frames.receive(try tone(rate: 24_000))
        #expect(frames.hasAudio)
        let pcm = frames.finish()
        // Two tenths of a second at 16 kHz, including the converter's final frames.
        #expect(pcm.count == 3_200)
        #expect(pcm.prefix(1200).contains { $0 > 0.2 })
        #expect(pcm.suffix(1200).contains { $0 > 0.2 })
    }

    @Test func cancelledTakeIgnoresLateAudio() throws {
        let level = MicrophoneLevel()
        let frames = MicFrames(level: level)
        let input = try tone(rate: 24_000)
        frames.receive(input)
        #expect(frames.hasAudio && level.bars() > 0)
        _ = frames.finish()
        level.reset()
        frames.receive(input)
        #expect(!frames.hasAudio && frames.finish().isEmpty)
        #expect(level.bars() == 0)
    }

    @Test func deviceBoundSessionConvertsItsNativeSampleBuffer() throws {
        let audio = try tone(rate: 24_000)
        let size = Int(audio.frameLength) * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        let allocated = CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size,
            flags: 0, blockBufferOut: &block)
        try #require(allocated == noErr)
        let data = try #require(block)
        let source = try #require(audio.floatChannelData?[0])
        try #require(CMBlockBufferReplaceDataBytes(with: source, blockBuffer: data,
                                                   offsetIntoDestination: 0, dataLength: size) == noErr)
        var sample: CMSampleBuffer?
        let created = CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data,
            formatDescription: audio.format.formatDescription, sampleCount: Int(audio.frameLength),
            presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
        try #require(created == noErr)
        let frames = MicFrames(level: MicrophoneLevel())
        frames.receive(try #require(sample))
        let pcm = frames.finish()
        #expect(pcm.count == 1_600)
        #expect(pcm.contains { $0 > 0.2 })
    }
}
