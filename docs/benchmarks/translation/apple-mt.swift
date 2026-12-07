import Foundation
@preconcurrency import Translation

// Usage: apple-mt SRC TGT INPUT OUTPUT — one sentence per line; writes translations and per-line milliseconds.
let args = CommandLine.arguments
let (source, target) = (Locale.Language(identifier: args[1]), Locale.Language(identifier: args[2]))
let lines = try String(contentsOfFile: args[3], encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
let availability = LanguageAvailability()
let status = await availability.status(from: source, to: target)
print("status \(status)")
let session = TranslationSession(installedSource: source, target: target)
var out: [String] = []
var times: [Double] = []
for line in lines where !line.isEmpty {
    let start = ContinuousClock.now
    let response = try await session.translate(line)
    let elapsed = ContinuousClock.now - start
    times.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
    out.append(response.targetText.replacingOccurrences(of: "\n", with: " "))
}
try out.joined(separator: "\n").write(toFile: args[4], atomically: true, encoding: .utf8)
try times.map { String(format: "%.1f", $0) }.joined(separator: "\n").write(toFile: args[4] + ".ms", atomically: true, encoding: .utf8)
print("done \(out.count)")
