import Foundation

/// Keeps the iOS diagnostics log (JSON lines) free of dictated text and bounded in size.
/// Pure so `swift test` covers it; the app runs both over the file at launch.
public enum DiagnosticsRetention {
    /// Scrubs then trims the log at `url`, rewriting it only when something changed. Returns
    /// whether it rewrote the file. A missing log stays missing.
    @discardableResult
    public static func compact(fileAt url: URL, removing fields: Set<String>, maxBytes: Int) -> Bool {
        guard let log = try? Data(contentsOf: url) else { return false }
        let compacted = trimmed(scrubbed(log, removing: fields), toAtMost: maxBytes)
        guard compacted != log else { return false }
        return (try? compacted.write(to: url, options: .atomic)) != nil
    }

    /// Drops `fields` from every entry. A line that is not a JSON object (a torn write) is
    /// dropped whole, since it could hold part of a field that should be gone. Untouched lines
    /// are copied as they are, so a clean log comes back identical.
    public static func scrubbed(_ log: Data, removing fields: Set<String>) -> Data {
        var output = Data(capacity: log.count)
        for line in log.split(separator: 0x0A) {
            guard var entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            if fields.isDisjoint(with: entry.keys) {
                output.append(line)
            } else {
                for field in fields {
                    entry.removeValue(forKey: field)
                }
                guard let rewritten = try? JSONSerialization.data(withJSONObject: entry, options: .sortedKeys) else { continue }
                output.append(rewritten)
            }
            output.append(0x0A)
        }
        return output
    }

    /// The newest whole lines that fit in `maxBytes`. A log already within the cap is returned
    /// as it is.
    public static func trimmed(_ log: Data, toAtMost maxBytes: Int) -> Data {
        let maxBytes = max(0, maxBytes)
        guard log.count > maxBytes else { return log }
        // The kept suffix starts right after a newline, at or past `earliest`.
        let earliest = log.endIndex - maxBytes
        guard let newline = log[(earliest - 1)...].firstIndex(of: 0x0A) else { return Data() }
        return Data(log[(newline + 1)...])
    }
}
