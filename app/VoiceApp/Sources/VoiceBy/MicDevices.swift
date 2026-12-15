import CoreAudio
import Foundation
import VoiceCore

struct MicDevice: Identifiable, Hashable, Sendable {
    var id: String { uid }
    let uid: String
    let name: String
    let deviceID: AudioDeviceID
    let isBluetooth: Bool
}

enum MicSelection: Hashable, Sendable {
    case automatic(MicrophonePolicy)
    case device(String)

    init(_ settings: AppSettings) {
        if let uid = settings.microphoneUID {
            self = .device(uid)
        } else {
            self = .automatic(settings.microphonePolicy)
        }
    }

    func resolve(in inputs: [MicDevice], defaultID: AudioDeviceID?) throws -> MicDevice {
        let current = inputs.first { $0.deviceID == defaultID }
        switch self {
        case .device(let uid):
            guard let chosen = inputs.first(where: { $0.uid == uid }) else { throw MicError.unavailable }
            return chosen
        case .automatic(let policy):
            if policy != .system {
                if let current, current.isBluetooth { return current }
                let wireless = inputs.filter(\.isBluetooth)
                if wireless.count == 1 { return wireless[0] }
                if wireless.count > 1 { throw MicError.ambiguous }
                if policy == .bluetoothOnly { throw MicError.noBluetooth }
            }
            guard let current else { throw MicError.noInput }
            return current
        }
    }

    func route(in inputs: [MicDevice], defaultID: AudioDeviceID?) throws -> MicRoute {
        let device = try resolve(in: inputs, defaultID: defaultID)
        // macOS may route its default through a private aggregate. Rebinding that
        // engine to the same physical AirPods bypasses the working Bluetooth route.
        return MicRoute(device: device, usesDefault: device.deviceID == defaultID)
    }

    func apply(to settings: inout AppSettings) {
        switch self {
        case .device(let id):
            settings.microphoneUID = id
            settings.microphonePolicy = .system
        case .automatic(let policy):
            settings.microphoneUID = nil
            settings.microphonePolicy = policy
        }
    }
}

struct MicRoute: Equatable, Sendable {
    let device: MicDevice
    let usesDefault: Bool

    func accepts(defaultID: AudioDeviceID?) -> Bool {
        !usesDefault || device.deviceID == defaultID
    }
}

/// Input devices through Core Audio, by the UID that survives reboots and re-pairing.
enum MicDevices {
    static func all() -> [MicDevice] {
        deviceIDs().compactMap { id in
            guard hasInput(id), let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let transport = number(id, kAudioDevicePropertyTransportType)
            let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
            return MicDevice(uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Microphone",
                             deviceID: id, isBluetooth: bluetooth)
        }
    }

    static var defaultID: AudioDeviceID? {
        number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)
    }

    private static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    // MARK: Core Audio plumbing

    private static func deviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
