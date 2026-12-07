#if DEBUG
import Foundation
import RelayCore

extension AppModel {
    /// Tests sharing between a phone and the simulator with no taps: `-debugHost` starts sharing and logs
    /// the code; `-debugAutoAllow` lets every joiner in; `-debugJoin CODE` joins it; `-debugSay TEXT` then
    /// sends TEXT as this phone's message, because the simulator can't recognize speech.
    func runDebugSharing(arguments: [String]) async {
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if arguments.contains("-debugAutoAllow") {
            link.onJoinRequest = { [weak self] person in self?.link.allow(person.phone) }
        }
        if arguments.contains("-debugHost") {
            await hostSharedConversation()
            if case .hosting(let code) = link.role {
                Diagnostics.link.info("debug host code \(code, privacy: .public)")
            }
        }
        if let code = value(after: "-debugJoin") {
            joinSharedConversation(code: code)
        }
        if let text = value(after: "-debugSay") {
            for _ in 0..<60 where !link.isLinked {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard link.isLinked else { return }
            try? await Task.sleep(for: .seconds(1))
            let end = Date.now
            heard(ListeningController.Heard(
                hypothesis: Hypothesis(language: seatLanguages.near, text: text, confidence: nil),
                start: end.addingTimeInterval(-2), end: end, level: -25
            ))
        }
    }
}
#endif
