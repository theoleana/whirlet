import AVFoundation
import ConverterCore
import NaturalLanguage

enum Voice {
    /// The best installed voice for the language of the text. Better ones, which the owner can add in System Settings, win.
    static func best(for text: String) throws -> AVSpeechSynthesisVoice {
        let mine = AVSpeechSynthesisVoice.currentLanguageCode()
        let language = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? mine
        let short = base(language)
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { base($0.language) == short && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
        let usual = short == base(mine) ? AVSpeechSynthesisVoice(language: mine) : AVSpeechSynthesisVoice(language: language)
        func score(_ voice: AVSpeechSynthesisVoice) -> Int {
            voice.quality.rawValue * 100 + (voice.identifier == usual?.identifier ? 40 : 0) + (voice.language == mine ? 20 : 0) + (voice.identifier.contains(".voice.") && !voice.identifier.contains("synthesis") ? 10 : 0)
        }
        guard let best = voices.max(by: { score($0) < score($1) }) else { throw ConversionError.noVoice }
        return best
    }

    private static func base(_ language: String) -> String { String(language.prefix { $0 != "-" && $0 != "_" }).lowercased() }
}
