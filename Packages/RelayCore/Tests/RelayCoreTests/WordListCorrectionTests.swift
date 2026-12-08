import Testing
@testable import RelayCore

struct WordListCorrectionTests {
    private let words = [
        "Seoyeon", "Haeundae", "Thibault", "Kubernetes", "Jamsil", "Lotte", "Siobhan", "Nguyen", "Itaewon",
        "Joon-ho", "Dohyun", "Minji", "Seongsu",
    ]

    /// Cohere's own output for name-heavy sentences (clean and with noise), and what it should become.
    private static let fixes: [(heard: String, corrected: String)] = [
        ("Tell Jun Ho that Dahaiyan and Minji are at Xiangzu Station.", "Tell Joon-ho that Dohyun and Minji are at Seongsu Station."),
        ("I'm meeting Zia Ian at Hyundi Beach tomorrow.", "I'm meeting Zia Ian at Haeundae Beach tomorrow."),
        ("We deployed the Kubernetes cluster near Jamsul Latte Tower.", "We deployed the Kubernetes cluster near Jamsil Lotte Tower."),
        ("Did Dahayan finish the Kubernetes upgrade?", "Did Dohyun finish the Kubernetes upgrade?"),
        ("Junho lives in Xiangsu near the river.", "Joon-ho lives in Seongsu near the river."),
        ("Sivan, when was going out for dinner in a few months.", "Siobhan, when was going out for dinner in a few months."),
        ("Please ask Tivo about the Cubernet's rollout.", "Please ask Tivo about the Kubernetes rollout."),
    ]

    @Test(arguments: fixes.indices)
    func soundAlikeNamesAreReplaced(index: Int) {
        let fix = Self.fixes[index]
        #expect(WordList.correct(fix.heard, words: words).text == fix.corrected)
    }

    /// Sentences that must come back unchanged with the same list.
    private static let keeps = [
        "Thank you so much for helping me today.",
        "We'll meet at Gangnam station at seven thirty.",
        "The train leaves at 7 15.",
        "See you Monday, Sam.",
        "I'd like a latte, please.",
        "Tell Minji I said hello.",
        "Is this the way to Seoul Station?",
        "The Iyan and Minji took the train.",
        "Can I get a receipt?",
    ]

    @Test(arguments: keeps)
    func ordinaryTextIsKept(sentence: String) {
        let result = WordList.correct(sentence, words: words)
        #expect(result.text == sentence)
        #expect(result.replaced == 0)
    }

    @Test func nothingChangesWithoutAList() {
        #expect(WordList.correct("Tell Jun Ho.", words: []).text == "Tell Jun Ho.")
    }

    @Test func soundKeysGroupLikeSounds() {
        #expect(WordList.soundKey(of: "Jun Ho") == WordList.soundKey(of: "Joon-ho"))
        #expect(WordList.soundKey(of: "Xiangzu") == WordList.soundKey(of: "Seongsu"))
        #expect(WordList.soundKey(of: "Monday") != WordList.soundKey(of: "Minji"))
    }

    @Test func multiWordEntriesMatchAcrossTokens() {
        #expect(WordList.correct("We went to Lote World.", words: ["Lotte World"]).text == "We went to Lotte World.")
    }
}
