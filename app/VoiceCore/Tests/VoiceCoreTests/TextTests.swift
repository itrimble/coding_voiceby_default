import Testing
import Foundation
@testable import VoiceCore

@Suite("Word error rate")
struct WordErrorRateTests {
    @Test func identicalTextScoresZero() {
        let r = WordErrorRate.score(reference: "Hello, world.", hypothesis: "hello world")
        #expect(r.errors == 0)
        #expect(r.percent == 0)
    }

    @Test func countsASubstitutionAndAnInsertion() {
        let r = WordErrorRate.score(reference: "a b c d", hypothesis: "a x c d e")
        #expect(r.substitutions == 1)
        #expect(r.insertions == 1)
        #expect(r.deletions == 0)
        #expect(r.referenceWords == 4)
        #expect(r.percent == 50)
    }

    @Test func countsADeletion() {
        let r = WordErrorRate.score(reference: "a b c", hypothesis: "a c")
        #expect(r.deletions == 1)
        #expect(r.errors == 1)
    }

    @Test func tiedAlignmentsStillGiveTheMinimumTotal() {
        // "the cat sat down" vs "cat big hat down" can be three substitutions or del+ins+sub:
        // either way the total is 3, and the total is what the percentage uses.
        let r = WordErrorRate.score(reference: "the cat sat down", hypothesis: "cat big hat down")
        #expect(r.errors == 3)
        #expect(r.errors == r.substitutions + r.deletions + r.insertions)
        #expect(r.percent == 75)
    }

    @Test func emptyHypothesisIsAllDeletions() {
        let r = WordErrorRate.score(reference: "one two three", hypothesis: "")
        #expect(r.deletions == 3)
        #expect(r.percent == 100)
    }

    @Test func emptyReferenceWithTextIsAllInsertions() {
        let r = WordErrorRate.score(reference: "", hypothesis: "stray words")
        #expect(r.insertions == 2)
        #expect(r.percent == 100)
    }

    @Test func hyphensApostrophesAndCaseAreNormalised() {
        #expect(WordErrorRate.words("Don’t stop-gap THIS!") == ["don't", "stop", "gap", "this"])
    }

    @Test func numbersAreWordsLikeAnyOther() {
        let r = WordErrorRate.score(reference: "build 42 now", hypothesis: "build forty two now")
        #expect(r.errors == 2)  // 42 → forty (sub) + two (ins); the harness reports this, it does not hide it
    }
}

@Suite("Text cleaner")
struct TextCleanerTests {
    @Test func removesFillersAndTheirCommas() {
        let c = TextCleaner()
        #expect(c.clean("So, um, I think uh we should go") == "So, I think we should go")
    }

    @Test func fillerInsideAWordIsKept() {
        // "umbrella" and "her" must survive "um" and "er".
        #expect(TextCleaner().clean("Bring her an umbrella") == "Bring her an umbrella")
    }

    @Test func leadingFillerGivesTheCapitalToTheNextWord() {
        #expect(TextCleaner().clean("Um, so what is next") == "So what is next")
    }

    @Test func leadingFillerDoesNotUppercaseABrandName() {
        let c = TextCleaner(dictionary: ["iphone": "iPhone"])
        #expect(c.clean("Um iphone sales are up") == "iPhone sales are up")
        #expect(c.clean("my iphone is here") == "my iPhone is here")
    }

    @Test func fillerRemovalCanBeSwitchedOff() {
        #expect(TextCleaner(removeFillers: false).clean("um okay") == "um okay")
    }

    @Test func customFillerList() {
        let c = TextCleaner(fillers: ["basically"])
        #expect(c.clean("It is basically done") == "It is done")
    }

    @Test func dictionaryReplacesWholeWordsOnly() {
        let c = TextCleaner(dictionary: ["swift ui": "SwiftUI", "cat": "Cat"])
        #expect(c.clean("Use swift ui with a cat, not a category") == "Use SwiftUI with a Cat, not a category")
    }

    @Test func longerDictionaryKeysWinFirst() {
        let c = TextCleaner(dictionary: ["open": "OPEN", "open ai": "OpenAI"])
        #expect(c.clean("I asked open ai") == "I asked OpenAI")
    }

    @Test func dictionaryReplacementIsLiteral() {
        let c = TextCleaner(dictionary: ["cost": "$1 each"])
        #expect(c.clean("the cost") == "the $1 each")
    }

    @Test func trailingSpaceOnlyWhenThereIsText() {
        #expect(TextCleaner(appendTrailingSpace: true).clean("done") == "done ")
        #expect(TextCleaner(appendTrailingSpace: true).clean("  um  ") == "")
    }

    @Test func spacesBeforePunctuationAreTidied() {
        #expect(TextCleaner(removeFillers: false).clean("well , yes  .") == "well, yes.")
    }
}

@Suite("Glob")
struct GlobTests {
    @Test func starStaysInOneFolder() {
        #expect(Glob("*.json").matches("config.json"))
        #expect(!Glob("*.json").matches("sub/config.json"))
    }

    @Test func doubleStarCrossesFolders() {
        let g = Glob("Encoder.mlmodelc/**")
        #expect(g.matches("Encoder.mlmodelc/weights/weight.bin"))
        #expect(g.matches("Encoder.mlmodelc/coremldata.bin"))
        #expect(!g.matches("EncoderInt4.mlmodelc/coremldata.bin"))
        #expect(!g.matches("Encoder_v2.mlmodelc/coremldata.bin"))
    }

    @Test func doubleStarSlashMatchesZeroFolders() {
        #expect(Glob("a/**/b.txt").matches("a/b.txt"))
        #expect(Glob("a/**/b.txt").matches("a/x/y/b.txt"))
    }

    @Test func dotsAreLiteral() {
        #expect(!Glob("config.json").matches("configXjson"))
    }
}

@Suite("Silence trimmer")
struct SilenceTrimmerTests {
    static func tone(seconds: Double, amplitude: Float = 0.3, hz: Double = 220) -> [Float] {
        (0..<Int(seconds * 16_000)).map { Float(sin(2 * .pi * hz * Double($0) / 16_000)) * amplitude }
    }
    static func hush(seconds: Double) -> [Float] {
        (0..<Int(seconds * 16_000)).map { _ in Float.random(in: -0.0005...0.0005) }
    }

    @Test func trimsDeadAirAroundSpeech() throws {
        let clip = Self.hush(seconds: 0.8) + Self.tone(seconds: 1.0) + Self.hush(seconds: 0.8)
        let trimmed = try #require(SilenceTrimmer().trim(clip))
        let seconds = Double(trimmed.count) / 16_000
        #expect(seconds > 1.0 && seconds < 1.5)  // the tone plus about 150 ms of padding each side
    }

    @Test func pureSilenceHasNoSpeech() {
        #expect(SilenceTrimmer().trim(Self.hush(seconds: 2)) == nil)
    }

    @Test func aShortClickIsNotSpeech() {
        let clip = Self.hush(seconds: 1) + Self.tone(seconds: 0.03, amplitude: 0.8) + Self.hush(seconds: 1)
        #expect(SilenceTrimmer().trim(clip) == nil)
    }

    @Test func tooShortToAnalyse() {
        #expect(SilenceTrimmer().trim([0.1, 0.2]) == nil)
    }

    @Test func quietButRealSpeechIsKept() throws {
        // -40 dBFS tone over a much quieter floor still counts.
        let clip = Self.hush(seconds: 0.5) + Self.tone(seconds: 0.8, amplitude: 0.02) + Self.hush(seconds: 0.5)
        #expect(SilenceTrimmer().trim(clip) != nil)
    }

    @Test func continuousSpeechKeepsEverything() throws {
        let clip = Self.tone(seconds: 2)
        let trimmed = try #require(SilenceTrimmer().trim(clip))
        #expect(trimmed.count == clip.count)
    }
}
