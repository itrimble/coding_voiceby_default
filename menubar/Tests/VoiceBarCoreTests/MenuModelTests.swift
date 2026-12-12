import XCTest
@testable import VoiceBarCore

final class MenuModelTests: XCTestCase {
    private func menu(state: VoiceState? = VoiceState(), dictation: DictationState = .on,
                      voices: [String] = [], error: String? = nil) -> [MenuItemModel] {
        MenuModel.build(MenuContext(state: state, dictation: dictation, voices: voices, version: "9.9", voiceError: error))
    }

    private func item(_ titlePrefix: String, in items: [MenuItemModel]) -> MenuItemModel? {
        items.first { $0.title.hasPrefix(titlePrefix) }
    }

    func testHeaderShowsTheVersionAndIsNotClickable() {
        let header = menu()[0]
        XCTAssertEqual(header.kind, .header)
        XCTAssertEqual(header.title, "Voice by Default v9.9")
        XCTAssertFalse(header.enabled)
    }

    func testNarrationIsCheckedWhenNotMuted() {
        XCTAssertTrue(item("Narration", in: menu())!.checked)
        XCTAssertFalse(item("Narration", in: menu(state: VoiceState(muted: true, mutedBy: "flag")))!.checked)
        XCTAssertEqual(item("Narration", in: menu())!.action, .toggleNarration)
    }

    func testAMuteSetInTheConfigFileIsSaidOutLoud() {
        let muted = VoiceState(muted: true, mutedBy: "config", configMuted: true)
        XCTAssertEqual(item("Narration", in: menu(state: muted))!.title, "Narration (muted in config.toml)")
    }

    func testDictationFollowsHandy() {
        XCTAssertTrue(item("Dictation", in: menu(dictation: .on))!.checked)
        XCTAssertFalse(item("Dictation", in: menu(dictation: .off))!.checked)
        XCTAssertEqual(item("Dictation", in: menu(dictation: .off))!.action, .toggleDictation)
    }

    func testWhileHandyIsBeingStoppedTheItemCannotBeClickedTwice() {
        let working = item("Pausing", in: menu(dictation: .working("Pausing dictation…")))
        XCTAssertNotNil(working)
        XCTAssertFalse(working!.enabled)
        XCTAssertNil(working!.action)
    }

    func testMissingHandyDisablesTheItem() {
        let missing = item("Dictation", in: menu(dictation: .unknown))!
        XCTAssertFalse(missing.enabled)
        XCTAssertNil(missing.action)
    }

    func testWithoutVoiceStateOnlySettingsAndQuitStillWork() {
        let items = menu(state: nil)
        XCTAssertFalse(item("Narration", in: items)!.enabled)
        XCTAssertNil(item("Speed", in: items))
        XCTAssertNil(item("Volume", in: items))
        XCTAssertNil(item("Voice:", in: items))
        XCTAssertEqual(item("Settings", in: items)!.action, .openSettings)
        XCTAssertTrue(item("Settings", in: items)!.enabled)
        XCTAssertEqual(item("Quit", in: items)!.action, .quit)
        XCTAssertFalse(item("Repeat", in: items)!.enabled)
    }

    func testShortcutsMatchHandysMenu() {
        let items = menu()
        XCTAssertEqual(item("Settings", in: items)!.keyEquivalent, ",")
        XCTAssertEqual(item("Quit", in: items)!.keyEquivalent, "q")
    }

    func testSpeedSubmenuChecksTheCurrentSpeedOnly() {
        guard case .submenu(let speeds) = item("Speed", in: menu(state: VoiceState(speed: 1.2)))!.kind else { return XCTFail() }
        XCTAssertEqual(speeds.filter { $0.checked }.map { $0.title }, ["1.2×"])
        XCTAssertEqual(speeds.first!.action, .setSpeed(0.8))
        XCTAssertEqual(item("Speed", in: menu(state: VoiceState(speed: 1.2)))!.title, "Speed: 1.2×")
    }

    func testAnOffListSpeedChecksNothing() {
        guard case .submenu(let speeds) = item("Speed", in: menu(state: VoiceState(speed: 1.15)))!.kind else { return XCTFail() }
        XCTAssertTrue(speeds.allSatisfy { !$0.checked })
    }

    func testVolumeSubmenu() {
        let volume = item("Volume", in: menu(state: VoiceState(volume: 0.8)))!
        XCTAssertEqual(volume.title, "Volume: 80%")
        guard case .submenu(let levels) = volume.kind else { return XCTFail() }
        XCTAssertEqual(levels.filter { $0.checked }.map { $0.title }, ["80%"])
        XCTAssertEqual(levels.last!.action, .setVolume(1.0))
    }

    func testVoicesAreGroupedByAccentWithAmericanFirst() {
        let voices = ["bf_emma", "am_michael", "af_heart", "zf_xiaobei", "xx_odd"]
        guard case .submenu(let groups) = item("Voice:", in: menu(state: VoiceState(voice: "bf_emma"), voices: voices))!.kind
        else { return XCTFail() }
        XCTAssertEqual(groups.map { $0.title }, ["American English", "British English", "Mandarin Chinese", "Other"])
        guard case .submenu(let american) = groups[0].kind, case .submenu(let british) = groups[1].kind else { return XCTFail() }
        XCTAssertEqual(american.map { $0.title }, ["Michael (male)", "Heart (female)"])
        XCTAssertEqual(british.map { $0.action }, [.setVoice("bf_emma")])
        XCTAssertTrue(british[0].checked)
        XCTAssertFalse(american[0].checked)
    }

    func testWithoutAVoiceListTheCurrentVoiceAndTheReasonAreShown() {
        let voice = item("Voice:", in: menu(state: VoiceState(voice: "af_heart"), voices: [], error: "Voice server not reachable"))!
        XCTAssertEqual(voice.title, "Voice: Heart (female)")
        guard case .submenu(let children) = voice.kind else { return XCTFail() }
        XCTAssertEqual(children.map { $0.title }, ["Heart (female)", "Voice server not reachable"])
        XCTAssertTrue(children.allSatisfy { !$0.enabled })
    }

    func testVoiceDisplayNames() {
        XCTAssertEqual(VoiceNames.display("af_heart"), "Heart (female)")
        XCTAssertEqual(VoiceNames.display("bm_george"), "George (male)")
        XCTAssertEqual(VoiceNames.display("zf_xiaobei"), "Xiaobei (female)")
        XCTAssertEqual(VoiceNames.display("weird"), "weird")
    }

    func testRenderedMenuIsReadable() {
        let text = MenuModel.render(menu())
        XCTAssertTrue(text.contains("[x] Narration"))
        XCTAssertTrue(text.contains("[x] Dictation (Handy)"))
        XCTAssertTrue(text.contains("Settings…   ⌘,"))
        XCTAssertTrue(text.contains("Quit Voice Bar   ⌘Q"))
    }

    func testNothingIsClickableWithoutAnActionToRun() {
        func walk(_ items: [MenuItemModel], _ context: String) {
            for entry in items {
                if entry.kind == .item, entry.enabled, entry.action == nil {
                    XCTFail("\(entry.title) is clickable but does nothing (\(context))")
                }
                if case .submenu(let children) = entry.kind { walk(children, context) }
            }
        }
        for state in [VoiceState?.none, VoiceState()] {
            for dictation in [DictationState.on, .off, .unknown, .working("…")] {
                walk(menu(state: state, dictation: dictation), "state \(state == nil ? "missing" : "present"), \(dictation)")
            }
        }
    }
}
