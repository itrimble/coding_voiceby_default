import Foundation
import AVFoundation
import Darwin

/// Reads any audio file the system can decode and returns 16 kHz mono floats, the format every
/// engine here takes. The benchmark and the tests share it with the live recorder's output format.
public enum AudioFileLoader {
    public static let sampleRate: Double = 16_000

    public static func load16kMono(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: target) else {
            throw EngineError.unsupported("cannot convert \(url.lastPathComponent) to 16 kHz mono")
        }
        let inFrames = AVAudioFrameCount(file.length)
        guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: max(inFrames, 1)) else {
            throw EngineError.failed("could not allocate a buffer for \(url.lastPathComponent)")
        }
        try file.read(into: input)
        let ratio = sampleRate / file.processingFormat.sampleRate
        let outCapacity = AVAudioFrameCount(Double(inFrames) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else {
            throw EngineError.failed("could not allocate an output buffer")
        }
        var supplied = false
        var convertError: NSError?
        converter.convert(to: output, error: &convertError) { _, status in
            if supplied { status.pointee = .endOfStream; return nil }
            supplied = true
            status.pointee = .haveData
            return input
        }
        if let convertError { throw convertError }
        guard let data = output.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
    }

    public static func duration(of samples: [Float]) -> Double { Double(samples.count) / sampleRate }
}

/// This process's memory as the kernel counts it (`phys_footprint`, which stays honest when
/// pages are compressed or shared). It does not show memory the system holds for us outside the
/// process, such as the Neural Engine's: nothing here has measured that, and the benchmark only
/// samples the Neural Engine daemons next to it. Treat "light on RAM" as proven only for what
/// this number and that sample cover.
public enum MemoryFootprint {
    public static func currentBytes() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }
}
