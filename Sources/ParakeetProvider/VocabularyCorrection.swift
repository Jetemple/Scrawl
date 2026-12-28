import NaturalLanguage
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// Finds words that sound like a dictionary word but were written differently, such as "codecs" for "Codex".
///
/// Parakeet can favor given words while it decodes, but that also changes the ordinary speech around them. So the
/// normal transcript is kept, and a second decode that favors the dictionary words only settles the suspects.
/// A suspect that is no real word, such as "Andrel" for "Anduril", needs no second decode.
enum VocabularyCorrection {
    struct Suspect: Equatable {
        let term: String
        let start: Double
        let tokens: Range<Int>
    }

    private struct Word {
        let text: String
        let start: Double
        let tokens: Range<Int>
    }

    /// Shorter keys match too much ordinary speech.
    private static let minimumKeyLength = 3
    /// How far apart the two decodes may place the same word.
    private static let toleranceSeconds = 0.5
    /// Short English phrases with a made-up word in them score above this, and other languages below it.
    private static let minimumEnglishProbability = 0.1

    static func suspects(in tokens: [SpokenToken], vocabulary: [String]) -> [Suspect] {
        let known = Set(vocabulary.map(plain))
        let termsByKey = Dictionary(vocabulary.map { (soundKey($0), $0) }, uniquingKeysWith: { first, _ in first })
            .filter { $0.key.count >= minimumKeyLength }
        guard !termsByKey.isEmpty else { return [] }
        // A word is often heard as one word more than it has: "Anduril" as "and rule".
        let longest = (termsByKey.values.map(wordCount).max() ?? 0) + 1

        let words = words(in: tokens)
        var suspects: [Suspect] = []
        var index = 0
        while index < words.count {
            let phrases = (index + 1...min(index + longest, words.count)).map { end in
                (end: end, text: words[index..<end].map(\.text).joined())
            }
            if let correct = phrases.first(where: { known.contains(plain($0.text)) }) {
                index = correct.end
                continue
            }
            let matches = phrases.compactMap { phrase in
                termsByKey[soundKey(phrase.text)].map { (end: phrase.end, term: $0, extraWords: phrase.end - index - wordCount($0)) }
            }
            // "skill" sounds like "Scale AI" on its own, but in "skill AI" both words have to be replaced.
            guard let best = matches.filter({ $0.extraWords <= 1 }).min(by: { abs($0.extraWords) < abs($1.extraWords) }) else {
                index += 1
                continue
            }
            let range = words[index].tokens.lowerBound..<words[best.end - 1].tokens.upperBound
            suspects.append(Suspect(term: best.term, start: words[index].start, tokens: range))
            index = best.end
        }
        return suspects
    }

    /// The suspects written as a single word that English does not have. None if the speech may be in another
    /// language, where such a word can be a real one.
    @MainActor
    static func madeUp(_ suspects: [Suspect], in tokens: [SpokenToken]) -> [Suspect] {
        guard mayBeEnglish(tokens.map(\.text).joined()) else { return [] }
        return suspects.filter { suspect in
            let heard = words(in: Array(tokens[suspect.tokens]))
            guard heard.count == 1, let word = heard.first?.text.trimmingCharacters(in: .alphanumerics.inverted) else { return false }
            return isMisspelled(word)
        }
    }

    @MainActor
    private static func isMisspelled(_ word: String) -> Bool {
        #if canImport(AppKit)
            let misspelled = NSSpellChecker.shared.checkSpelling(
                of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
            )
        #else
            let wholeWord = NSRange(location: 0, length: word.utf16.count)
            let misspelled = UITextChecker().rangeOfMisspelledWord(
                in: word, range: wholeWord, startingAt: 0, wrap: false, language: "en_US"
            )
        #endif
        return misspelled.location != NSNotFound
    }

    private static func mayBeEnglish(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 5)[.english, default: 0] >= minimumEnglishProbability
    }

    /// Replaces the suspects in `certain`, and those that `secondDecode` heard as the dictionary word at the same moment.
    static func apply(
        _ suspects: [Suspect],
        certain: [Suspect] = [],
        heardIn secondDecode: [SpokenToken],
        to tokens: [SpokenToken]
    ) -> [SpokenToken] {
        let heard = words(in: secondDecode)
        var corrected = tokens
        for suspect in suspects.reversed() where certain.contains(suspect) || contains(suspect, in: heard) {
            let original = tokens[suspect.tokens].map(\.text).joined()
            let punctuation = String(original.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
            let word = SpokenToken(text: " " + suspect.term + punctuation, start: suspect.start, end: tokens[suspect.tokens].last?.end)
            corrected.replaceSubrange(suspect.tokens, with: [word])
        }
        return corrected
    }

    /// Roughly how a phrase sounds: its consonants, plus a mark when it begins with a vowel.
    static func soundKey(_ phrase: String) -> String {
        var letters = plain(phrase).filter { ("a"..."z").contains($0) }
        let sounds = [
            ("tch", "C"), ("ch", "C"), ("ck", "k"), ("ph", "f"), ("sh", "S"), ("th", "T"), ("dg", "j"), ("x", "ks"),
            ("ce", "se"), ("ci", "si"), ("cy", "sy"), ("c", "k"), ("q", "k"), ("z", "s"),
        ]
        for (spelling, sound) in sounds {
            letters = letters.replacingOccurrences(of: spelling, with: sound)
        }
        var key = letters.first.map { "aeiou".contains($0) } == true ? "A" : ""
        for letter in letters where !"aeiouwyh".contains(letter) && letter != key.last {
            key.append(letter)
        }
        return key
    }

    private static func contains(_ suspect: Suspect, in words: [Word]) -> Bool {
        let length = wordCount(suspect.term)
        return words.indices.contains { index in
            index + length <= words.count
                && abs(words[index].start - suspect.start) <= toleranceSeconds
                && plain(words[index..<index + length].map(\.text).joined()) == plain(suspect.term)
        }
    }

    private static func words(in tokens: [SpokenToken]) -> [Word] {
        let starts = tokens.indices.filter { $0 == 0 || (tokens[$0].beginsWord && !tokens[$0].isPunctuation) }
        return starts.enumerated().map { position, start in
            let range = start..<(position + 1 < starts.count ? starts[position + 1] : tokens.count)
            return Word(text: tokens[range].map(\.text).joined(), start: tokens[start].start, tokens: range)
        }
    }

    private static func wordCount(_ term: String) -> Int {
        term.split(separator: " ").count
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
}
