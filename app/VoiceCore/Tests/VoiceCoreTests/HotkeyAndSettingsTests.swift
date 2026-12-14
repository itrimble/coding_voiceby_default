import Testing
import Foundation
@testable import VoiceCore

@Suite("Hotkey matcher")
struct HotkeyMatcherTests {
    // CGEventFlags: right option = device bit 0x40 plus the shared option flag 0x80000.
    static let rightOptionDown: UInt64 = 0x40 | 0x80000
    static let leftOptionDown: UInt64 = 0x20 | 0x80000

    @Test func modifierKeyPressAndRelease() {
        var m = HotkeyMatcher(hotkey: .rightOption)
        #expect(m.handle(.flagsChanged(keyCode: 61, flags: Self.rightOptionDown)) == [.pressed])
        #expect(m.handle(.flagsChanged(keyCode: 61, flags: 0)) == [.released])
    }

    @Test func otherSideOfTheSameModifierIsIgnored() {
        var m = HotkeyMatcher(hotkey: .rightOption)
        #expect(m.handle(.flagsChanged(keyCode: 58, flags: Self.leftOptionDown)).isEmpty)
        #expect(m.handle(.flagsChanged(keyCode: 58, flags: 0)).isEmpty)
    }

    @Test func holdingBothSidesThenReleasingOneStillReleases() {
        var m = HotkeyMatcher(hotkey: .rightOption)
        _ = m.handle(.flagsChanged(keyCode: 61, flags: Self.rightOptionDown))
        // Left option goes down while right is held, then right comes up but left keeps the shared flag set.
        _ = m.handle(.flagsChanged(keyCode: 58, flags: Self.rightOptionDown | Self.leftOptionDown))
        #expect(m.handle(.flagsChanged(keyCode: 61, flags: Self.leftOptionDown)) == [.released])
    }

    @Test func repeatedFlagsWhileDownDoNotPressTwice() {
        var m = HotkeyMatcher(hotkey: .rightOption)
        _ = m.handle(.flagsChanged(keyCode: 61, flags: Self.rightOptionDown))
        #expect(m.handle(.flagsChanged(keyCode: 61, flags: Self.rightOptionDown)).isEmpty)
    }

    @Test func aChordInterruptsOnce() {
        var m = HotkeyMatcher(hotkey: .rightOption)
        _ = m.handle(.flagsChanged(keyCode: 61, flags: Self.rightOptionDown))
        #expect(m.handle(.keyDown(keyCode: 14, flags: Self.rightOptionDown, isRepeat: false)) == [.interrupted])  // Option+E
        #expect(m.handle(.keyDown(keyCode: 14, flags: Self.rightOptionDown, isRepeat: true)).isEmpty)
    }

    @Test func typingWithoutTheHotkeyDownIsIgnored() {
        var m = HotkeyMatcher(hotkey: .rightOption)
        #expect(m.handle(.keyDown(keyCode: 14, flags: 0, isRepeat: false)).isEmpty)
    }

    @Test func escapeIsTheCancelKey() {
        var m = HotkeyMatcher(hotkey: .rightOption)
        #expect(m.handle(.keyDown(keyCode: 53, flags: 0, isRepeat: false)) == [.cancel])
    }

    @Test func regularKeyHotkeyNeedsItsModifiers() {
        let f5 = Hotkey(keyCode: 96)
        var m = HotkeyMatcher(hotkey: f5)
        #expect(m.handle(.keyDown(keyCode: 96, flags: 0, isRepeat: false)) == [.pressed])
        #expect(m.handle(.keyDown(keyCode: 96, flags: 0, isRepeat: true)).isEmpty)  // auto-repeat
        #expect(m.handle(.keyUp(keyCode: 96, flags: 0)) == [.released])

        let cmdF5 = Hotkey(keyCode: 96, modifiers: 0x100000)
        var strict = HotkeyMatcher(hotkey: cmdF5)
        #expect(strict.handle(.keyDown(keyCode: 96, flags: 0, isRepeat: false)).isEmpty)
        #expect(strict.handle(.keyDown(keyCode: 96, flags: 0x100000, isRepeat: false)) == [.pressed])
    }

    @Test func displayNames() {
        #expect(Hotkey.rightOption.displayName == "Right Option")
        #expect(Hotkey(keyCode: 96, modifiers: 0x100000).displayName == "⌘F5")
    }
}

@Suite("Settings")
struct SettingsTests {
    @Test func defaultAvoidsHandysKey() {
        // Handy owns Left Shift on this Mac; two apps on one key would paste twice.
        #expect(AppSettings.default.hotkey != .leftShift)
    }

    @Test func roundTrips() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(url: dir.appendingPathComponent("settings.json"))
        var s = AppSettings.default
        s.modelID = "parakeet-v2-en"; s.holdThresholdMs = 450; s.cleaner.dictionary = ["swift ui": "SwiftUI"]
        s.menuBarIcon = .keycap
        s.postProcessCommand = "tr a-z A-Z"
        s.postProcessTimeout = 3
        s.menuBarPulse = false
        try store.save(s)
        #expect(store.load() == s)
    }

    @Test func missingFileGivesDefaults() {
        let store = SettingsStore(url: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)/settings.json"))
        #expect(store.load() == .default)
    }

    @Test func savedSettingsAreOwnerOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try SettingsStore(url: url).save(.default)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        #expect((dirAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }

    @Test func olderFileWithFewerKeysStillLoads() throws {
        let json = #"{"modelID":"parakeet-v3","historyLimit":7}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(s.modelID == "parakeet-v3")
        #expect(s.historyLimit == 7)
        #expect(s.hotkey == AppSettings.default.hotkey)
        #expect(s.activation == .holdOrToggle)
        #expect(s.menuBarIcon == .arc)
        #expect(s.postProcessCommand.isEmpty)
        #expect(s.postProcessTimeout == 8)
        #expect(s.menuBarPulse)
    }

    @Test func unknownMenuBarIconFallsBack() throws {
        let json = #"{"menuBarIcon":"hologram"}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(s.menuBarIcon == .arc)
    }

    @Test func corruptFileFallsBackToDefaults() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try Data("not json".utf8).write(to: url)
        #expect(SettingsStore(url: url).load() == .default)
    }
}

@Suite("History")
struct HistoryTests {
    func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("vc-\(UUID().uuidString)/history.json")
    }

    @Test func newestFirstAndCapped() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let h = HistoryStore(url: url, limit: 2)
        for n in 1...3 { await h.add(HistoryItem(text: "t\(n)", modelID: "m", audioSeconds: 1, latencySeconds: 0.2)) }
        #expect(await h.all().map(\.text) == ["t3", "t2"])
        #expect(await h.last()?.text == "t3")
    }

    @Test func survivesARestart() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let first = HistoryStore(url: url, limit: 5)
        await first.add(HistoryItem(text: "kept", modelID: "m", audioSeconds: 1, latencySeconds: 0.2))
        let second = HistoryStore(url: url, limit: 5)
        #expect(await second.all().map(\.text) == ["kept"])
    }

    @Test func zeroLimitKeepsNothing() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let h = HistoryStore(url: url, limit: 0)
        await h.add(HistoryItem(text: "gone", modelID: "m", audioSeconds: 1, latencySeconds: 0.2))
        #expect(await h.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func loweringTheLimitTrims() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let h = HistoryStore(url: url, limit: 5)
        for n in 1...4 { await h.add(HistoryItem(text: "t\(n)", modelID: "m", audioSeconds: 1, latencySeconds: 0.2)) }
        await h.setLimit(2)
        #expect(await h.all().map(\.text) == ["t4", "t3"])
    }
}
