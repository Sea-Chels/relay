import Foundation
import FoundationModels

let model = SystemLanguageModel.default
print("availability: \(model.availability)")
print("korean supported: \(model.supportsLocale(Locale(identifier: "ko_KR")))")
print("languages: \(model.supportedLanguages.map { $0.languageCode?.identifier ?? "?" }.sorted().joined(separator: ","))")
