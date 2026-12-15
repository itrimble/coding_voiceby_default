import AppKit
import SwiftUI
import Testing
import VoiceCore
@testable import VoiceBy

@Suite("Recording indicators")
struct RecordingIndicatorTests {
    @Test func colorAndTimerFollowTheMicAcrossLatchAndTail() {
        let start = ContinuousClock.now
        var indicator = RecordingIndicator()
        #expect(indicator.phase == nil)
        indicator.update(.starting)
        #expect(indicator.phase == .opening)
        #expect(indicator.elapsed(at: start) == nil)

        indicator.microphone(.start, at: start)
        #expect(indicator.phase == .listening)
        indicator.update(.recording(latched: false))
        #expect(indicator.detail.contains("Release"))
        indicator.update(.recording(latched: true))
        #expect(indicator.detail.contains("Tap"))
        #expect(indicator.elapsed(at: start.advanced(by: .seconds(65))) == "1:05")

        // The controller requests transcription before it drains the release tail.
        indicator.update(.transcribing)
        #expect(indicator.phase == .listening)
        #expect(indicator.detail.contains("Finishing"))
        indicator.microphone(.end)
        #expect(indicator.phase == .transcribing)
        #expect(indicator.elapsed(at: start.advanced(by: .seconds(66))) == nil)
        indicator.update(.idle)
        #expect(indicator.phase == nil)
    }

    @Test func failureAndCancellationNeverLeaveAStaleRecording() {
        var indicator = RecordingIndicator()
        indicator.update(.starting)
        indicator.update(.failed("No input"))
        #expect(indicator.phase == nil)
        #expect(indicator.detail == "No input")
        indicator.update(.starting)
        indicator.microphone(.start)
        indicator.update(.recording(latched: true))
        indicator.update(.idle)
        #expect(indicator.phase == .listening)
        indicator.microphone(.end)
        #expect(indicator.phase == nil)
        let start = ContinuousClock.now
        indicator.update(.starting)
        indicator.microphone(.start, at: start)
        #expect(indicator.elapsed(at: start) == "0:00")
    }

    @Test @MainActor func allMenuMarksKeepTheirShapeAndReturnToTemplate() throws {
        for icon in MenuBarIcon.allCases {
            let idle = try #require(BrandArt.menuIcon(icon))
            #expect(idle.isTemplate)
            for phase in RecordingPhase.allCases {
                let image = try #require(BrandArt.menuIcon(icon, phase: phase))
                #expect(!image.isTemplate)
                #expect(image.size == idle.size)
                let data = try #require(image.tiffRepresentation)
                let bitmap = try #require(NSBitmapImageRep(data: data))
                var solid = 0, clear = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        if c.alphaComponent < 0.01 { clear += 1 }
                        guard c.alphaComponent > 0.95 else { continue }
                        solid += 1
                        let (r, g, b) = (c.redComponent, c.greenComponent, c.blueComponent)
                        switch phase {
                        case .opening: #expect(r > g && g > b && g > 0.4)
                        case .listening: #expect(r > g + 0.35 && r > b + 0.35)
                        case .transcribing: #expect(b > g && b > r + 0.35)
                        }
                    }
                }
                #expect(solid > 0 && clear > 0)
            }
            #expect(BrandArt.menuIcon(icon)?.isTemplate == true)
        }
    }

    /// Render the actual pill and chosen menu image without a hotkey or microphone.
    @Test @MainActor func indicatorPreview() throws {
        var opening = RecordingIndicator()
        opening.update(.starting)
        var held = opening
        held.microphone(.start, at: .now.advanced(by: .seconds(-8)))
        held.update(.recording(latched: false))
        var latched = held
        latched.update(.recording(latched: true))
        var writing = latched
        writing.update(.transcribing)
        writing.microphone(.end)
        let states = [opening, held, latched, writing]
        let view = VStack(spacing: 12) {
            ForEach(states.indices, id: \.self) { i in
                HStack(spacing: 18) {
                    if let icon = BrandArt.menuIcon(.arc, phase: states[i].phase) {
                        Image(nsImage: icon).renderingMode(.original)
                    }
                    OverlayView(indicator: states[i])
                }
            }
        }
        .padding(24)
        .background(Color(red: 0.13, green: 0.14, blue: 0.18))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.height == 680)
        if let path = ProcessInfo.processInfo.environment["VOICEBY_INDICATOR_PREVIEW"] {
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path))
        }
    }
}
