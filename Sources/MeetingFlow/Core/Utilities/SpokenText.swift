import Foundation
import NaturalLanguage
import MeetingFlowCore

// MARK: - SpokenWordCount

/// Counts words in a way that survives languages written without spaces.
///
/// Splitting on whitespace treats a whole Japanese or Chinese sentence as a
/// single word. Routing then judged every such question "a lone word" and
/// dropped it locally, so those languages were transcribed correctly and never
/// answered. Characters from unspaced scripts are therefore counted as roughly
/// two characters to a word, which is close to how those languages tokenize.
enum SpokenWordCount {

    /// Average characters per word in unspaced scripts (Han, kana, Thai, ...).
    static let charactersPerUnspacedWord = 2

    static func count(_ text: String) -> Int {
        var total = 0
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            var unspaced = 0
            var hasOtherLetters = false
            for scalar in token.unicodeScalars {
                if isUnspacedScript(scalar) {
                    unspaced += 1
                } else if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                    hasOtherLetters = true
                }
            }
            if unspaced == 0 {
                total += 1
            } else {
                total += (hasOtherLetters ? 1 : 0)
                    + (unspaced + charactersPerUnspacedWord - 1) / charactersPerUnspacedWord
            }
        }
        return total
    }

    /// Han, Hiragana, Katakana and the Southeast Asian scripts that do not put
    /// spaces between words. Korean (Hangul) does use spaces and is excluded.
    static func isUnspacedScript(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF,      // Hiragana, Katakana
             0x31F0...0x31FF,      // Katakana phonetic extensions
             0x3400...0x4DBF,      // CJK extension A
             0x4E00...0x9FFF,      // CJK unified ideographs
             0xF900...0xFAFF,      // CJK compatibility ideographs
             0xFF66...0xFF9F,      // Halfwidth katakana
             0x20000...0x2A6DF,    // CJK extension B
             0x0E00...0x0E7F,      // Thai
             0x0E80...0x0EFF,      // Lao
             0x1000...0x109F,      // Myanmar
             0x1780...0x17FF:      // Khmer
            return true
        default:
            return false
        }
    }
}

// MARK: - SpokenLanguageDetector

/// Identifies the language a transcript was actually spoken in.
///
/// The live engines do not report a language, so every streamed turn used to be
/// stamped with the language the meeting was *configured* for. A Spanish
/// question in a German meeting was then handed to the AI as German, and the AI
/// (and the answer-language checks) answered it in German.
enum SpokenLanguageDetector {

    /// Below this many letters a language guess is noise ("Yes", "Okay").
    static let minimumLetters = 12
    static let minimumConfidence = 0.65

    /// The base language code of `text` when it can be identified with
    /// confidence, otherwise `fallback`.
    static func detect(_ text: String, fallback: String) -> String {
        let resolvedFallback = fallback == WhisperModelResolver.automaticLanguageCode ? "en" : fallback
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        // Unspaced scripts carry more meaning per character, so a shorter
        // sample is already decisive.
        let unspaced = text.unicodeScalars.filter { SpokenWordCount.isUnspacedScript($0) }.count
        guard letters >= minimumLetters || unspaced >= 4 else {
            // Short Hindi/Bengali/Arabic/Korean questions still carry decisive
            // script evidence. Latin acknowledgements keep the meeting language.
            return MeetingFlowCore.detectSpokenLanguage(text: text, fallback: resolvedFallback)
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 5)
        guard let (language, confidence) = hypotheses.max(by: { $0.value < $1.value }),
              confidence >= minimumConfidence else { return resolvedFallback }

        let code = baseCode(of: language)
        guard SupportedLanguage.all.contains(where: { $0.code == code }) else { return resolvedFallback }
        guard code != resolvedFallback else { return code }
        let fallbackShare = hypotheses
            .filter { baseCode(of: $0.key) == resolvedFallback }
            .reduce(0) { $0 + $1.value }
        return Self.isClearSwitch(confidence: confidence, fallbackShare: fallbackShare) ? code : resolvedFallback
    }

    /// Leaving the meeting's language takes a decisive guess. English questions
    /// built from words French shares ("Interview question number four.") read
    /// as 73% French with 22% English, and were answered in French. A sentence
    /// really spoken in another language scores 0.95+ with the meeting
    /// language near zero.
    static let minimumSwitchConfidence = 0.9
    static let maximumFallbackShareForSwitch = 0.08

    static func isClearSwitch(confidence: Double, fallbackShare: Double) -> Bool {
        confidence >= minimumSwitchConfidence && fallbackShare <= maximumFallbackShareForSwitch
    }

    /// `zh-Hans` / `zh-Hant` -> `zh`; Norwegian Bokmål/Nynorsk -> `no`.
    static func baseCode(of language: NLLanguage) -> String {
        let raw = language.rawValue.lowercased()
        let base = raw.split(separator: "-").first.map(String.init) ?? raw
        switch base {
        case "nb", "nn": return "no"
        default: return base
        }
    }
}
