@testable import ParakeetProvider
import XCTest

final class VocabularyCorrectionTests: XCTestCase {
    private let vocabulary = ["Codex", "Anduril", "Claude Code", "Boston"]

    func testReplacesASoundAlikeThatTheSecondDecodeHeardAsTheWord() {
        XCTAssertEqual(correct("Ask codecs to check it.", secondDecode: "Ask Codex to check it."), "Ask Codex to check it.")
    }

    func testKeepsASoundAlikeThatTheSecondDecodeDidNotConfirm() {
        let text = "Read the clause and rule on it."
        XCTAssertEqual(correct(text, secondDecode: text), text)
    }

    func testReplacesTwoWordsHeardForOneAndKeepsThePunctuation() {
        XCTAssertEqual(correct("We chose and rule, last week.", secondDecode: "We chose Anduril last week."), "We chose Anduril, last week.")
    }

    func testReplacesATermOfTwoWords() {
        XCTAssertEqual(correct("Open clawed code now.", secondDecode: "Open claude code now."), "Open Claude Code now.")
    }

    func testDoesNotRepeatTheLastWordOfATermWhenItAddsNoConsonants() {
        let terms = ["Scale AI"]
        for text in ["Ask Scale AI about it.", "Ask OpenAI about it."] {
            XCTAssertEqual(VocabularyCorrection.suspects(in: spoken(text), vocabulary: ["Scale AI", "OpenAI", "Open AI"]), [], text)
        }
        XCTAssertEqual(
            correct("Ask skill AI about it.", secondDecode: "Ask Scale AI about it.", vocabulary: terms),
            "Ask Scale AI about it."
        )
    }

    func testTakesNothingElseFromTheSecondDecode() {
        XCTAssertEqual(
            correct("Compare the results of codecs.", secondDecode: "Prepare a result for codex."),
            "Compare the results of Codex."
        )
    }

    func testIgnoresTheWordWhenItWasHeardAtAnotherMoment() {
        let tokens = spoken("codecs are old but they work")
        let suspects = VocabularyCorrection.suspects(in: tokens, vocabulary: vocabulary)
        let elsewhere = [SpokenToken(text: " Codex", start: 5)]
        XCTAssertEqual(suspects.count, 1)
        XCTAssertEqual(VocabularyCorrection.apply(suspects, heardIn: elsewhere, to: tokens), tokens)
    }

    func testOrdinarySpeechAndCorrectWordsNeedNoSecondDecode() {
        for text in ["Where did you put the box?", "Codex and Anduril", "open claude code", "Andrew was under the cloud", ""] {
            XCTAssertEqual(VocabularyCorrection.suspects(in: spoken(text), vocabulary: vocabulary), [], text)
        }
        XCTAssertEqual(VocabularyCorrection.suspects(in: spoken("codecs"), vocabulary: []), [])
    }

    @MainActor
    func testAMadeUpWordThatSoundsLikeTheTermNeedsNoSecondDecode() {
        let tokens = spoken("Is Andrel, ready?")
        let suspects = VocabularyCorrection.suspects(in: tokens, vocabulary: vocabulary)
        let certain = VocabularyCorrection.madeUp(suspects, in: tokens)
        let corrected = VocabularyCorrection.apply(suspects, certain: certain, heardIn: [], to: tokens)
        XCTAssertEqual(corrected.map(\.text).joined(), " Is Anduril, ready?")
    }

    @MainActor
    func testRealWordsAndPhrasesStillNeedASecondDecode() {
        for text in ["Ask codecs, to check it.", "Read the clause and rule on it."] {
            let tokens = spoken(text)
            let suspects = VocabularyCorrection.suspects(in: tokens, vocabulary: vocabulary)
            XCTAssertEqual(suspects.count, 1, text)
            XCTAssertEqual(VocabularyCorrection.madeUp(suspects, in: tokens), [], text)
        }
    }

    @MainActor
    func testWordsOfAnotherLanguageAreNotMadeUp() {
        for text in ["une fonction linéaire simple", "der Rost am Auto"] {
            let tokens = spoken(text)
            let suspects = VocabularyCorrection.suspects(in: tokens, vocabulary: ["Linear", "Rust"])
            XCTAssertEqual(suspects.count, 1, text)
            XCTAssertEqual(VocabularyCorrection.madeUp(suspects, in: tokens), [], text)
        }
    }

    func testShortWordsAreNotListenedFor() {
        XCTAssertEqual(VocabularyCorrection.suspects(in: spoken("the key is here"), vocabulary: ["Kai", "日本"]), [])
    }

    func testSoundKeys() {
        XCTAssertEqual(VocabularyCorrection.soundKey("Codex"), VocabularyCorrection.soundKey("codecs"))
        XCTAssertEqual(VocabularyCorrection.soundKey("Anduril"), VocabularyCorrection.soundKey("and rule"))
        XCTAssertEqual(VocabularyCorrection.soundKey("Anduril"), VocabularyCorrection.soundKey("Anderol"))
        XCTAssertNotEqual(VocabularyCorrection.soundKey("Codex"), VocabularyCorrection.soundKey("codes"))
        XCTAssertNotEqual(VocabularyCorrection.soundKey("Boston"), VocabularyCorrection.soundKey("fasten"))
    }

    private func correct(_ text: String, secondDecode: String, vocabulary terms: [String]? = nil) -> String {
        let tokens = spoken(text)
        let suspects = VocabularyCorrection.suspects(in: tokens, vocabulary: terms ?? vocabulary)
        return VocabularyCorrection.apply(suspects, heardIn: spoken(secondDecode), to: tokens)
            .map(\.text).joined().trimmingCharacters(in: .whitespaces)
    }

    /// Two pieces per word, as Parakeet reports them, and four words a second.
    private func spoken(_ text: String) -> [SpokenToken] {
        text.split(separator: " ").enumerated().flatMap { index, word in
            let start = Double(index) * 0.25
            return [
                SpokenToken(text: " " + word.prefix(2), start: start),
                SpokenToken(text: String(word.dropFirst(2)), start: start + 0.1),
            ].filter { !$0.text.isEmpty }
        }
    }
}
