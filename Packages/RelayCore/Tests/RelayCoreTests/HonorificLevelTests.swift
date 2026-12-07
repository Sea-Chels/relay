import Foundation
import Testing
import RelayCore

/// Drafts are Apple Translation's output and rewrites the on-device model's, from the Mac test
/// (docs/benchmarks/korean-honorific-levels.md).
@Suite struct HonorificLevelTests {
    @Test func tellsEndingsApart() {
        #expect(HonorificLevel.of(sentence: "오늘 도와주셔서 정말 감사합니다") == .formal)
        #expect(HonorificLevel.of(sentence: "가장 가까운 지하철역은 어디에 있습니까") == .formal)
        #expect(HonorificLevel.of(sentence: "잠시만 여기서 기다려 주십시오") == .formal)
        #expect(HonorificLevel.of(sentence: "같이 갑시다") == .formal)
        #expect(HonorificLevel.of(sentence: "이거 얼마예요") == .polite)
        #expect(HonorificLevel.of(sentence: "정말 춥죠") == .polite)
        #expect(HonorificLevel.of(sentence: "오늘 도와줘서 정말 고마워") == .casual)
        #expect(HonorificLevel.of(sentence: "나는 한국어를 배우고 있다") == .casual)
        #expect(HonorificLevel.of(sentence: "택시를 타고 호텔로 가자") == .casual)
    }

    @Test func loneWordsAndNonKoreanHaveNoLevel() {
        #expect(HonorificLevel.of(sentence: "네") == nil)
        #expect(HonorificLevel.of(sentence: "응") == nil)
        #expect(HonorificLevel.of(sentence: "OK") == nil)
        #expect(HonorificLevel.of(sentence: "7:30") == nil)
    }

    @Test func acceptsGoodRewrites() {
        #expect(HonorificLevel.formal.accepts("오늘 도와주셔서 정말 감사합니다.", draft: "오늘 도와줘서 정말 고마워."))
        #expect(HonorificLevel.polite.accepts("이 근처 좋은 식당 추천해줄래요?", draft: "이 근처 좋은 식당 추천해줄래?"))
        #expect(HonorificLevel.casual.accepts("아론이야. 시카고 출신이야.", draft: "내 이름은 아론이고 시카고 출신이야."))
        #expect(HonorificLevel.formal.accepts("우리는 강남역에서 7시 30분에 만나겠습니다.", draft: "우리는 강남역에서 7시 30분에 만나요."))
    }

    @Test func rejectsASentenceLeftAtAnotherLevel() {
        let draft = "미안해, 이해가 안됐어. 다시 말해줄래?"
        #expect(!HonorificLevel.formal.accepts(draft, draft: draft))
        #expect(!HonorificLevel.polite.accepts("점심 먹었어?", draft: "너 점심 먹었어?"))
        #expect(!HonorificLevel.casual.accepts("가장 가까운 지하철역은 어디에 있나요?", draft: "가장 가까운 지하철역은 어디에 있나요?"))
    }

    @Test func rejectsADroppedQuestion() {
        #expect(!HonorificLevel.polite.accepts("오늘 정말 추워요.", draft: "오늘 정말 추워, 그렇지 않나요?"))
    }

    @Test func rejectsASuggestionTurnedIntoACommandOrBrokenEnding() {
        let draft = "택시를 타고 호텔로 가자."
        #expect(!HonorificLevel.formal.accepts("택시를 타고 호텔로 가십시오.", draft: draft))
        #expect(HonorificLevel.formal.accepts("택시를 타고 호텔로 갑시다.", draft: draft))
        #expect(!HonorificLevel.polite.accepts("택시를 타고 호텔로 가자요.", draft: draft))
        #expect(HonorificLevel.polite.accepts("택시를 타고 호텔로 가요.", draft: draft))
    }

    /// All from the model in the Mac test.
    @Test func rejectsEndingsThatArentKorean() {
        #expect(!HonorificLevel.polite.accepts("저는 여기서 음식이 정말 마음에 들었다요.", draft: "나는 여기서 음식이 정말 마음에 들었다."))
        #expect(!HonorificLevel.formal.accepts("부산까지 얼마나 걸려습니까?", draft: "부산까지 얼마나 걸려요?"))
        #expect(HonorificLevel.formal.accepts("저는 한국어를 잘 못합니다.", draft: "저는 한국어를 잘 못해요."))
        #expect(HonorificLevel.formal.accepts("땅콩에 알레르기가 있습니다.", draft: "땅콩에 알레르기가 있어요."))
        #expect(!HonorificLevel.casual.accepts("비빔밥과 물 한 잔을.", draft: "비빔밥과 물 한 잔을 주세요."))
    }

    @Test func dropsTheLabelTheModelAdds() {
        #expect(HonorificLevel.polite.cleaned(reply: " 한국어: 만나서 반가웠어요.\n") == "만나서 반가웠어요.")
        #expect(HonorificLevel.casual.cleaned(reply: "Korean: 저는 학생이야.") == "나는 학생이야.")
    }

    @Test func rejectsLostNumbersOrNames() {
        #expect(!HonorificLevel.polite.accepts("강남역에서 만나요.", draft: "강남역에서 7시 30분에 만나."))
        #expect(!HonorificLevel.polite.accepts("커피 마셔요.", draft: "Starbucks에서 커피 마셔."))
        #expect(!HonorificLevel.polite.accepts("", draft: "고마워."))
    }

    @Test func fixesFirstPersonWordsForTheLevel() {
        #expect(HonorificLevel.polite.fixingPronouns(in: "나는 2년 동안 한국어를 배우고 있어요.") == "저는 2년 동안 한국어를 배우고 있어요.")
        #expect(HonorificLevel.formal.fixingPronouns(in: "내 이름은 아론입니다.") == "제 이름은 아론입니다.")
        #expect(HonorificLevel.casual.fixingPronouns(in: "저는 학생이야. 제가 할게.") == "나는 학생이야. 내가 할게.")
        #expect(HonorificLevel.polite.fixingPronouns(in: "나무가 커요.") == "나무가 커요.")
    }

    @Test func settingsKeepTheLevel() throws {
        var settings = AppSettings()
        #expect(settings.koreanLevel == .polite)
        settings.koreanLevel = .formal
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).koreanLevel == .formal)
    }
}

@Suite struct HonorificPromptTests {
    @Test(arguments: HonorificLevel.allCases)
    func instructionsNameTheLevelAndItsExample(level: HonorificLevel) {
        #expect(HonorificLevel.allCases.filter { level.instructions.contains("Example: \($0.example)") } == [level])
    }

    @Test func promptNamesTheOriginalLanguage() {
        #expect(HonorificLevel.prompt(original: "Thanks", in: .english, draft: "고마워") == "English: Thanks\nKorean draft: 고마워")
    }
}
