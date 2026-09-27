import Foundation

/// Append-only JSON lines in `Documents/diagnostics.jsonl`. Pulled to the Mac with
/// `make ios-diagnostics` and checked by `ios/tools/gate_report.py`.
final class DiagnosticsLog: @unchecked Sendable {
    static let shared = DiagnosticsLog()

    let fileURL = URL.documentsDirectory.appendingPathComponent("diagnostics.jsonl")
    private let queue = DispatchQueue(label: "com.jetemple.scrawl.diagnostics")
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    func record(_ event: String, _ fields: [String: Any] = [:]) {
        var entry = fields
        entry["t"] = formatter.string(from: Date())
        entry["event"] = event
        guard JSONSerialization.isValidJSONObject(entry),
              var line = try? JSONSerialization.data(withJSONObject: entry, options: .sortedKeys)
        else { return }
        line.append(0x0A)
        let url = fileURL
        queue.async {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            } else {
                try? line.write(to: url)
            }
        }
    }
}
