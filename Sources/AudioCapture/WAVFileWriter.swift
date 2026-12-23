import Foundation

/// Writes 16-bit PCM audio to a WAV file piece by piece. Every piece can be read from the file as
/// soon as it is appended; the sizes in the header are filled in by `finish()`.
struct WAVFileWriter {
    static let headerBytes = 44
    private static let bytesPerSample = 2

    private let handle: FileHandle
    private(set) var audioBytes = 0

    init(url: URL, sampleRate: Int, channels: Int) throws {
        let frameBytes = channels * Self.bytesPerSample
        var header = Data("RIFF".utf8) + Self.littleEndian(UInt32(0)) + Data("WAVEfmt ".utf8)
        header += Self.littleEndian(UInt32(16)) // Length of the format fields below.
        header += Self.littleEndian(UInt16(1)) // Uncompressed PCM.
        header += Self.littleEndian(UInt16(channels))
        header += Self.littleEndian(UInt32(sampleRate))
        header += Self.littleEndian(UInt32(sampleRate * frameBytes))
        header += Self.littleEndian(UInt16(frameBytes))
        header += Self.littleEndian(UInt16(Self.bytesPerSample * 8))
        header += Data("data".utf8) + Self.littleEndian(UInt32(0))

        try header.write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    mutating func append(_ audio: Data) throws {
        try handle.write(contentsOf: audio)
        audioBytes += audio.count
    }

    func finish() throws {
        try handle.seek(toOffset: 4)
        try handle.write(contentsOf: Self.littleEndian(UInt32(Self.headerBytes - 8 + audioBytes)))
        try handle.seek(toOffset: UInt64(Self.headerBytes - 4))
        try handle.write(contentsOf: Self.littleEndian(UInt32(audioBytes)))
        try handle.close()
    }

    private static func littleEndian(_ value: some FixedWidthInteger) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
}
