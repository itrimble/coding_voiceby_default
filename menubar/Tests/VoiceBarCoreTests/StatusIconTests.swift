import XCTest
@testable import VoiceBarCore
#if canImport(AppKit)
import AppKit
#endif

final class StatusIconTests: XCTestCase {
    private let cases: [(Bool?, Bool?)] = [(true, true), (false, true), (true, false), (false, false), (nil, nil), (true, nil), (nil, false)]

    func testEachStateHasItsOwnSymbol() {
        let four = [(true, true), (false, true), (true, false), (false, false)].map { StatusIcon.symbol(narration: $0.0, dictation: $0.1) }
        XCTAssertEqual(Set(four).count, 4)
        XCTAssertEqual(StatusIcon.symbol(narration: nil, dictation: true), StatusIcon.symbol(narration: nil, dictation: nil))
    }

    func testEveryStateHasASpokenDescription() {
        for (narration, dictation) in cases {
            XCTAssertTrue(StatusIcon.description(narration: narration, dictation: dictation).hasPrefix("Voice by Default"))
        }
    }

    #if canImport(AppKit)
    func testEverySymbolExistsOnThisMac() {
        for (narration, dictation) in cases {
            let name = StatusIcon.symbol(narration: narration, dictation: dictation)
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), "\(name) is not an SF Symbol here")
        }
    }
    #endif
}
