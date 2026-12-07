import Foundation
import Testing
import RelayCore

/// Transcripts are real output from Apple's recognizers on the Mac (docs/benchmarks/words-to-listen-for.md).
@Suite struct WordListTests {
    private let words = WordList.clean("Seoyeon, Haeundae, Thibault, Kubernetes, Jamsil, Lotte\nSiobhan, Nguyen, Itaewon, Joon-ho, Dohyun, Minji, Seongsu")

    @Test func cleansTypedText() {
        #expect(WordList.clean(" Thibault ,\n\nthibault, Haeundae  beach\n,") == ["Thibault", "Haeundae beach"])
        #expect(WordList.clean(String(repeating: "x,", count: 200)).count == 1)
        #expect(WordList.clean((0..<200).map { "w\($0)" }.joined(separator: ",")).count == WordList.maximumCount)
        #expect(WordList.text(of: ["a", "b"]) == "a\nb")
    }

    @Test func takesAListedNameDictationHeard() {
        let merged = WordList.merge(
            heard: "Please ask T-Bo about the Kubernitz rollout.",
            dictated: "Please ask Thibault about the Cuban needs roll", words: words
        )
        #expect(merged.text == "Please ask Thibault about the Kubernitz rollout.")
        #expect(merged.replaced == 1)
    }

    @Test func replacesSeveralStretchesAndKeepsPunctuation() {
        let merged = WordList.merge(
            heard: "Tell Jun Ho that Dahayan and Menji are at Zianzu station.",
            dictated: "Tell Joon-ho that Dohyun and Minji are at Zizo station", words: words
        )
        #expect(merged.text == "Tell Joon-ho that Dohyun and Minji are at Zianzu station.")
        #expect(merged.replaced == 3)
        #expect(WordList.merge(heard: "Ask T-Bo.", dictated: "Ask Thibault", words: words).text == "Ask Thibault.")
    }

    @Test func aMisheardCommonWordBecomesTheListedOne() {
        let merged = WordList.merge(
            heard: "We are staying in Jamsil near the latte tower.",
            dictated: "We are staying in Jamsil near the Lotte Tower", words: words
        )
        #expect(merged.text == "We are staying in Jamsil near the Lotte tower.")
    }

    @Test func keepsTheMainRecognizerWhereDictationHeardNothingListed() {
        let heard = "Siobhan Wynn will join us for dinner in a tea win."
        let merged = WordList.merge(heard: heard, dictated: "Siobhan when will join us for dinner in a tea", words: words)
        #expect(merged.text == heard && merged.replaced == 0)
    }

    @Test func neverAddsWordsTheMainRecognizerDidntHear() {
        let merged = WordList.merge(heard: "Ask about it", dictated: "Ask Thibault about it", words: words)
        #expect(merged.text == "Ask about it")
    }

    @Test func multiWordEntriesMatchAsOne() {
        let merged = WordList.merge(
            heard: "Meet me at Hey On Day beach", dictated: "Meet me at Hae Undae beach", words: ["Haeundae"]
        )
        #expect(merged.text == "Meet me at Haeundae beach")
    }

    @Test func nothingToMergeLeavesTheTextAlone() {
        #expect(WordList.merge(heard: "Hello there", dictated: "Hello Thibault", words: []).text == "Hello there")
        #expect(WordList.merge(heard: "Hello there", dictated: "", words: words).text == "Hello there")
        #expect(WordList.merge(heard: "", dictated: "Thibault", words: words).text == "")
    }

    @Test func settingsKeepTheListCleaned() throws {
        var settings = AppSettings()
        settings.listenFor = ["Thibault", "Jamsil"]
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).listenFor == ["Thibault", "Jamsil"])
        let messy = Data(#"{"listenFor":[" Thibault ","thibault",""]}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: messy).listenFor == ["Thibault"])
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).listenFor == [])
    }
}
