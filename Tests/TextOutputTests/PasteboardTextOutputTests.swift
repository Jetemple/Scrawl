@testable import TextOutput
import XCTest

final class PasteboardTextOutputTests: XCTestCase {
    private func makePasteboard(seed: String) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        pasteboard.clearContents()
        pasteboard.setString(seed, forType: .string)
        return pasteboard
    }

    func testTranscriptWriteMarksTransientAndConcealed() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        PasteboardTextOutput.writeTranscript("hello world", to: pasteboard)
        let item = pasteboard.pasteboardItems?.first
        XCTAssertEqual(item?.string(forType: .string), "hello world")
        XCTAssertTrue(item?.types.contains(.init("org.nspasteboard.TransientType")) ?? false)
        XCTAssertTrue(item?.types.contains(.init("org.nspasteboard.ConcealedType")) ?? false)
    }

    func testWriteTranscriptWithMarkPrivateFalseOmitsMarkers() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        PasteboardTextOutput.writeTranscript("hello world", to: pasteboard, markPrivate: false)
        let item = pasteboard.pasteboardItems?.first
        XCTAssertEqual(item?.string(forType: .string), "hello world")
        XCTAssertFalse(item?.types.contains(.init("org.nspasteboard.TransientType")) ?? true)
        XCTAssertFalse(item?.types.contains(.init("org.nspasteboard.ConcealedType")) ?? true)
    }

    func testWriteTranscriptWithMarkPrivateTrueIncludesMarkers() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        PasteboardTextOutput.writeTranscript("hello world", to: pasteboard, markPrivate: true)
        let item = pasteboard.pasteboardItems?.first
        XCTAssertTrue(item?.types.contains(.init("org.nspasteboard.TransientType")) ?? false)
        XCTAssertTrue(item?.types.contains(.init("org.nspasteboard.ConcealedType")) ?? false)
    }

    func testRestoreSkippedWhenPasteboardChangedExternally() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        pasteboard.clearContents()
        pasteboard.setString("original", forType: .string)
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        PasteboardTextOutput.writeTranscript("transcript", to: pasteboard)
        let countAfterWrite = pasteboard.changeCount
        pasteboard.clearContents()
        pasteboard.setString("user copied this meanwhile", forType: .string)
        snapshot.restoreIfUnchanged(into: pasteboard, expectedChangeCount: countAfterWrite)
        XCTAssertEqual(pasteboard.string(forType: .string), "user copied this meanwhile")
    }

    func testRestoreAppliedWhenChangeCountMatches() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        pasteboard.clearContents()
        pasteboard.setString("original", forType: .string)
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        PasteboardTextOutput.writeTranscript("transcript", to: pasteboard)
        let countAfterWrite = pasteboard.changeCount
        snapshot.restoreIfUnchanged(into: pasteboard, expectedChangeCount: countAfterWrite)
        XCTAssertEqual(pasteboard.string(forType: .string), "original")
    }

    func testOutputRestoresPreviousClipboardWhenTranscriptIsPrivate() async throws {
        let pasteboard = makePasteboard(seed: "original")
        let output = PasteboardTextOutput(
            pasteboard: pasteboard,
            isAccessibilityTrusted: { true },
            isSecureInputActive: { false },
            sendPasteCommand: {},
            pasteSettleDelayNanoseconds: 0
        )

        try await output.output("transcript", markPrivate: true)

        XCTAssertEqual(pasteboard.string(forType: .string), "original")
    }

    func testOutputLeavesTranscriptOnClipboardWhenTranscriptIsNotPrivate() async throws {
        let pasteboard = makePasteboard(seed: "original")
        let output = PasteboardTextOutput(
            pasteboard: pasteboard,
            isAccessibilityTrusted: { true },
            isSecureInputActive: { false },
            sendPasteCommand: {},
            pasteSettleDelayNanoseconds: 0
        )

        try await output.output("transcript", markPrivate: false)

        XCTAssertEqual(pasteboard.string(forType: .string), "transcript")
    }

    func testOutputRestoresClipboardWhenCancelledDuringSettleSleep() async {
        let pasteboard = makePasteboard(seed: "original")
        let output = PasteboardTextOutput(
            pasteboard: pasteboard,
            isAccessibilityTrusted: { true },
            isSecureInputActive: { false },
            sendPasteCommand: {},
            pasteSettleDelayNanoseconds: 5_000_000_000
        )

        let task = Task {
            try await output.output("secret transcript", markPrivate: true)
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        _ = await task.result

        XCTAssertEqual(pasteboard.string(forType: .string), "original")
    }

    func testConcurrentOutputsSerializeAndRestoreOriginalClipboard() async throws {
        let pasteboard = makePasteboard(seed: "original")
        let output = PasteboardTextOutput(
            pasteboard: pasteboard,
            isAccessibilityTrusted: { true },
            isSecureInputActive: { false },
            sendPasteCommand: {},
            pasteSettleDelayNanoseconds: 40_000_000
        )

        async let first: Void = output.output("first transcript", markPrivate: true)
        async let second: Void = output.output("second transcript", markPrivate: true)
        _ = try await (first, second)

        XCTAssertEqual(pasteboard.string(forType: .string), "original")
    }
}
