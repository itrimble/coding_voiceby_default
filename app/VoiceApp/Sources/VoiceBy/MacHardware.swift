import Darwin
import Foundation

enum MacHardware {
    static let memoryGiB = Int(ProcessInfo.processInfo.physicalMemory >> 30)
    #if arch(arm64)
    static let appleSilicon = true
    #else
    static let appleSilicon = false
    #endif

    static let chip: String = {
        var length = 0
        let name = "machdep.cpu.brand_string"
        let fallback = appleSilicon ? "Apple silicon" : "Intel"
        guard sysctlbyname(name, nil, &length, nil, 0) == 0, (1...512).contains(length) else { return fallback }
        var bytes = [UInt8](repeating: 0, count: length)
        guard sysctlbyname(name, &bytes, &length, nil, 0) == 0 else { return fallback }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }()
}
