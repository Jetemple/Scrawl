import DictationBridge
import XCTest

final class DiagnosticsRetentionTests: XCTestCase {
    func testScrubRemovesTheNamedFieldAndKeepsTheRestOfTheEntry() throws {
        let log = Data(lines(
            #"{"event":"transcribed","raw":"my secret words","words":3}"#,
            #"{"event":"armed","route":"MicrophoneBuiltIn"}"#
        ).utf8)

        let scrubbed = DiagnosticsRetention.scrubbed(log, removing: ["raw"])

        let entries = try entries(in: scrubbed)
        XCTAssertEqual(entries.count, 2)
        XCTAssertNil(entries[0]["raw"])
        XCTAssertEqual(entries[0]["event"] as? String, "transcribed")
        XCTAssertEqual(entries[0]["words"] as? Int, 3)
        XCTAssertEqual(entries[1]["route"] as? String, "MicrophoneBuiltIn")
        XCTAssertEqual(String(bytes: scrubbed, encoding: .utf8)?.contains("secret"), false)
    }

    func testScrubDropsATornLineThatCouldStillHoldText() {
        let log = Data(lines(
            #"{"event":"transcribed","raw":"my secret wo"#,
            #"{"event":"armed"}"#
        ).utf8)

        let scrubbed = DiagnosticsRetention.scrubbed(log, removing: ["raw"])

        XCTAssertEqual(String(bytes: scrubbed, encoding: .utf8), "{\"event\":\"armed\"}\n")
    }

    func testScrubLeavesACleanLogByteForByteIdentical() {
        let log = Data(lines(
            #"{"words":3,"event":"transcribed"}"#,
            #"{"event":"armed"}"#
        ).utf8)

        XCTAssertEqual(DiagnosticsRetention.scrubbed(log, removing: ["raw"]), log)
    }

    func testTrimKeepsTheNewestWholeLinesThatFit() {
        let log = Data("line-one\nline-two\nline-three\n".utf8)

        // "line-three\n" is 11 bytes and "line-two\n" is 9, so both fit in 20 but not in 19.
        XCTAssertEqual(
            String(bytes: DiagnosticsRetention.trimmed(log, toAtMost: 19), encoding: .utf8),
            "line-three\n"
        )
        XCTAssertEqual(
            String(bytes: DiagnosticsRetention.trimmed(log, toAtMost: 20), encoding: .utf8),
            "line-two\nline-three\n"
        )
    }

    func testTrimLeavesALogWithinTheCapAlone() {
        let log = Data("line-one\nline-two\n".utf8)

        XCTAssertEqual(DiagnosticsRetention.trimmed(log, toAtMost: 18), log)
    }

    func testTrimDropsEverythingWhenEvenTheNewestLineIsTooBig() {
        let log = Data("line-one\nline-two\n".utf8)

        XCTAssertEqual(DiagnosticsRetention.trimmed(log, toAtMost: 4), Data())
    }

    func testCompactScrubsAndTrimsTheFileOnDisk() throws {
        let url = try logFile(containing: lines(
            #"{"event":"armed"}"#,
            #"{"event":"transcribed","raw":"my secret words"}"#,
            #"{"event":"idle"}"#
        ))

        // The scrubbed log is 18 + 24 + 17 = 59 bytes; 45 leaves room for the last two lines.
        XCTAssertTrue(DiagnosticsRetention.compact(fileAt: url, removing: ["raw"], maxBytes: 45))

        XCTAssertEqual(
            try String(contentsOf: url, encoding: .utf8),
            "{\"event\":\"transcribed\"}\n{\"event\":\"idle\"}\n"
        )
    }

    func testCompactDoesNotRewriteACleanLogWithinTheCap() throws {
        let url = try logFile(containing: "{\"event\":\"armed\"}\n")
        let longAgo = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: url.path)

        XCTAssertFalse(DiagnosticsRetention.compact(fileAt: url, removing: ["raw"], maxBytes: 1000))

        let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        XCTAssertEqual(modified, longAgo)
    }

    func testCompactDoesNotCreateAMissingLog() throws {
        let url = try logFile(containing: "")
        try FileManager.default.removeItem(at: url)

        XCTAssertFalse(DiagnosticsRetention.compact(fileAt: url, removing: ["raw"], maxBytes: 1000))

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// Each entry on its own newline-terminated line, the way the app writes them.
    private func lines(_ entries: String...) -> String {
        entries.map { $0 + "\n" }.joined()
    }

    private func logFile(containing text: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagnosticsRetentionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("diagnostics.jsonl")
        try Data(text.utf8).write(to: url)
        return url
    }

    private func entries(in log: Data) throws -> [[String: Any]] {
        try log.split(separator: 0x0A).map { line in
            try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
        }
    }
}
