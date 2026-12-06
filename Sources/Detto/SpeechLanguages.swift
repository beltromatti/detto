import Foundation
import NaturalLanguage

enum SpeechLanguages {
    static func confidentLanguages(in text: String) -> Set<NLLanguage> {
        let phrases = text.split { ".!?;:\n。！？；،".contains($0) }
        guard phrases.count > 1 else { return [] }
        return Set(phrases.compactMap { confidentLanguage(in: String($0)) })
    }

    static func confidentLanguage(in text: String) -> NLLanguage? {
        guard TextEditing.words(text).count >= 4 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage,
              recognizer.languageHypotheses(withMaximum: 2)[language, default: 0] >= 0.75 else { return nil }
        return language
    }

    static func preservesSwitches(from source: String, to result: String) -> Bool {
        let original = confidentLanguages(in: source)
        return original.count < 2 || original.isSubset(of: confidentLanguages(in: result))
    }
}
