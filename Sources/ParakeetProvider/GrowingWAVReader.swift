import Foundation

/// Reads the audio of a 16 kHz mono 16-bit WAV file that is still being written. The sizes in the
/// header are only final once the recording stops, so the amount of audio comes from the file size.
struct GrowingWAVReader {
    private static let headerBytes = 8192
    private static let bytesPerSample = 2

    private let handle: FileHandle
    private let dataOffset: UInt64

    /// Returns nil when the file is missing, its header is not written yet, or it holds another format.
    init?(url: URL) {
        guard
            let handle = try? FileHandle(forReadingFrom: url),
            let header = try? handle.read(upToCount: Self.headerBytes),
            let dataOffset = Self.dataOffset(in: [UInt8](header))
        else {
            return nil
        }
        self.handle = handle
        self.dataOffset = dataOffset
    }

    func sampleCount() throws -> Int {
        let size = try handle.seekToEnd()
        return size > dataOffset ? Int(size - dataOffset) / Self.bytesPerSample : 0
    }

    func samples(in range: Range<Int>) throws -> [Float] {
        try handle.seek(toOffset: dataOffset + UInt64(range.lowerBound * Self.bytesPerSample))
        let bytes = try handle.read(upToCount: range.count * Self.bytesPerSample) ?? Data()
        return bytes.withUnsafeBytes { buffer in
            (0 ..< buffer.count / Self.bytesPerSample).map { index in
                let sample = buffer.loadUnaligned(fromByteOffset: index * Self.bytesPerSample, as: Int16.self)
                return Float(Int16(littleEndian: sample)) / 32768
            }
        }
    }

    private static func dataOffset(in header: [UInt8]) -> UInt64? {
        func text(at offset: Int) -> String {
            String(decoding: header[offset ..< offset + 4], as: UTF8.self)
        }
        func number(at offset: Int, bytes: Int) -> Int {
            header[offset ..< offset + bytes].reversed().reduce(0) { $0 << 8 | Int($1) }
        }

        guard header.count >= 12, text(at: 0) == "RIFF", text(at: 8) == "WAVE" else { return nil }
        var offset = 12
        var isExpectedFormat = false
        while offset + 8 <= header.count {
            let name = text(at: offset)
            let body = offset + 8
            if name == "data" {
                return isExpectedFormat ? UInt64(body) : nil
            }
            if name == "fmt ", body + 16 <= header.count {
                isExpectedFormat = number(at: body, bytes: 2) == 1
                    && number(at: body + 2, bytes: 2) == 1
                    && number(at: body + 4, bytes: 4) == GrowingTranscript.sampleRate
                    && number(at: body + 14, bytes: 2) == 16
            }
            let size = number(at: offset + 4, bytes: 4)
            offset = body + size + size % 2
        }
        return nil
    }
}
