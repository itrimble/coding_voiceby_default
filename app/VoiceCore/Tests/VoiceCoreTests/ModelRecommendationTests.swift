import Foundation
import Testing
@testable import VoiceCore

@Suite("Choosing a model for this Mac")
struct ModelRecommendationTests {
    let v2 = "parakeet-v2-en", v3 = "parakeet-v3", apple = "apple-speech"

    func choose(_ language: String = "en-US", arm: Bool = true, memory: Int = 16, gb: Int64 = 12,
                system: Bool = true, installed: Set<String> = [], timings: [ModelTiming] = []) -> String? {
        let mac = ModelProfile(appleSilicon: arm, memoryGiB: memory, freeBytes: gb * 1_000_000_000,
                               language: language, systemSpeech: system)
        return ModelRecommendation.choose(for: mac, installed: installed,
                                          sizes: [v2: 1_100_000_000, v3: 1_200_000_000], timings: timings).id
    }

    @Test func respectsCompatibility() {
        #expect(choose() == v2)
        #expect(choose("fr_CA") == v3)
        #expect(choose("uk") == v3)
        #expect(choose("ja") == apple)
        #expect(choose("ko", system: false) == nil)
        #expect(choose(arm: false, system: false) == nil)
        #expect(choose(arm: false) == apple)
    }

    @Test func respectsMemoryAndSpaceIncludingInstalledCopies() {
        #expect(choose(memory: 8) == apple)
        #expect(choose(memory: 8, system: false) == v2)
        #expect(choose(gb: 6) == apple)
        #expect(choose(gb: 6, system: false) == nil)
        #expect(choose(gb: 6, installed: [v3]) == v3)
        #expect(choose("es", gb: 4, installed: [v2]) == apple)
        #expect(choose("en", installed: ["custom-foo"]) == v2)
    }

    @Test func localComparisonsNeedMultipleShortDictationsPerCompatibleModel() {
        let a = ModelTiming(modelID: v2, duration: 3, latency: 0.4)
        let b = ModelTiming(modelID: v3, duration: 3, latency: 0.2)
        let slower = ModelTiming(modelID: v3, duration: 3, latency: 0.38)
        let long = ModelTiming(modelID: v3, duration: 75, latency: 0.1)
        let both: Set<String> = [v2, v3]
        #expect(choose(installed: both, timings: [a, a, a, b, b, long]) == v2)
        #expect(choose(installed: both, timings: [a, a, a, b, slower, slower]) == v2)
        #expect(choose(installed: both, timings: [a, a, a, b, b, slower]) == v3)
        #expect(choose("es", installed: both, timings: [a, a, a, slower, slower, slower]) == v3)
    }

    @Test func checksAreOptInAndAtMostDaily() {
        let now = Date()
        #expect(!ModelCheckSchedule.isDue(enabled: false, lastAttempt: nil))
        #expect(ModelCheckSchedule.isDue(enabled: true, lastAttempt: nil))
        #expect(!ModelCheckSchedule.isDue(enabled: true, lastAttempt: now.addingTimeInterval(-86399), now: now))
        #expect(ModelCheckSchedule.isDue(enabled: true, lastAttempt: now.addingTimeInterval(-86400), now: now))
        #expect(ModelCheckSchedule.isDue(enabled: true, lastAttempt: now.addingTimeInterval(500), now: now))
    }
}
