import Foundation
import FoundationModels

// Usage: rewrite LEVEL EN_FILE DRAFT_FILE. Relay's prompt, checks and pronoun fix, as in KoreanPolisher.
// Prints "ms<TAB>kept|draft<TAB>shown<TAB>[model's reply]".
let args = CommandLine.arguments
let level = HonorificLevel(rawValue: args[1])!
let english = try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n").map(String.init)
let drafts = try String(contentsOfFile: args[3], encoding: .utf8).split(separator: "\n").map(String.init)
let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
var kept = 0, draftAtLevel = 0, shownAtLevel = 0
var times: [Int] = []
func atLevel(_ text: String) -> Bool {
    HonorificLevel.sentences(of: text).allSatisfy { HonorificLevel.of(sentence: $0).map { $0 == level } ?? true }
}
for (source, draft) in zip(english, drafts) {
    let session = LanguageModelSession(model: model, instructions: level.instructions)
    let began = ContinuousClock.now
    let reply = try await session.respond(to: HonorificLevel.prompt(original: source, in: .english, draft: draft), options: GenerationOptions(sampling: .greedy))
    let ms = Int((ContinuousClock.now - began) / .milliseconds(1))
    times.append(ms)
    let rewrite = level.cleaned(reply: reply.content)
    let ok = level.accepts(rewrite, draft: draft)
    let shown = ok ? rewrite : draft
    if ok { kept += 1 }
    if atLevel(draft) { draftAtLevel += 1 }
    if atLevel(shown) { shownAtLevel += 1 }
    print("\(ms)\t\(ok ? "kept " : "draft")\t\(shown)\t[\(rewrite)]")
}
let sorted = times.sorted()
print("kept \(kept)/\(drafts.count); at level: draft \(draftAtLevel), shown \(shownAtLevel); ms median \(sorted[sorted.count / 2]), max \(sorted.last!)")
