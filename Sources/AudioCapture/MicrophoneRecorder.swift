import AudioToolbox
import AVFoundation
import os

/// How loud one short piece of a recording was.
public struct AudioLevelReading: Equatable, Sendable {
    public let decibels: Float
    /// When the piece ended, on the `ProcessInfo.systemUptime` clock.
    public let endTime: TimeInterval

    public init(decibels: Float, endTime: TimeInterval) {
        self.decibels = decibels
        self.endTime = endTime
    }
}

/// Records the default microphone to a 16-bit WAV file, adding to the file every 20 ms.
///
/// `AVAudioRecorder` uses the same kind of audio queue but writes only about every 300 ms. That is too
/// late to tell at a stop whether the speaker is done, or to start transcribing right then.
final class MicrophoneRecorder: @unchecked Sendable {
    private static let pieceSeconds = 0.02
    /// Half a second of room, in case writing to the disk stalls.
    private static let bufferCount = 25
    static let log = Logger(subsystem: "com.jetemple.scrawl", category: "AudioCapture")

    private let sampleRate: Double
    private let bytesPerFrame: Int
    private let audioQueue = DispatchQueue(label: "com.jetemple.scrawl.microphone", qos: .userInteractive)
    private var queue: AudioQueueRef?

    /// Guards everything below, which the audio queue changes while the app reads it.
    private let lock = NSLock()
    private var file: WAVFileWriter
    private var newLevels: [AudioLevelReading] = []
    private var writeFailed = false

    init(url: URL, sampleRate: Double, channels: Int) throws {
        self.sampleRate = sampleRate
        bytesPerFrame = channels * MemoryLayout<Int16>.size
        file = try WAVFileWriter(url: url, sampleRate: Int(sampleRate), channels: channels)

        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(bytesPerFrame),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 16,
            mReserved: 0
        )
        try Self.check(AudioQueueNewInputWithDispatchQueue(&queue, &format, 0, audioQueue) { [weak self] queue, buffer, start, _, _ in
            self?.receive(buffer.pointee, startedAt: start.pointee)
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        })
        guard let queue else { throw AudioCaptureError.recorderCreationFailed }

        for _ in 0..<Self.bufferCount {
            var buffer: AudioQueueBufferRef?
            try Self.check(AudioQueueAllocateBuffer(queue, UInt32(sampleRate * Self.pieceSeconds) * UInt32(bytesPerFrame), &buffer))
            if let buffer {
                try Self.check(AudioQueueEnqueueBuffer(queue, buffer, 0, nil))
            }
        }
        var isMetering: UInt32 = 1
        AudioQueueSetProperty(queue, kAudioQueueProperty_EnableLevelMetering, &isMetering, UInt32(MemoryLayout<UInt32>.size))
    }

    deinit {
        if let queue {
            AudioQueueDispose(queue, true)
        }
    }

    func start() throws {
        guard let queue else { return }
        try Self.check(AudioQueueStart(queue, nil))
    }

    /// Closes the microphone and completes the file. Returns how many seconds of audio it holds.
    func stop() -> Double {
        if let queue {
            AudioQueueStop(queue, true)
            // Stopping hands over the last pieces; let them reach the file before it is closed.
            audioQueue.sync {}
            AudioQueueDispose(queue, true)
        }
        queue = nil
        return lock.withLock {
            do {
                try file.finish()
            } catch {
                Self.log.error("Could not complete the recording: \(error.localizedDescription, privacy: .public)")
            }
            return Double(file.audioBytes / bytesPerFrame) / sampleRate
        }
    }

    /// The smoothed level macOS keeps for level displays. It falls slowly after speech ends.
    func averagePower() -> Float? {
        guard let queue else { return nil }
        // One entry per channel is required, so ask how much room that takes.
        var size: UInt32 = 0
        guard AudioQueueGetPropertySize(queue, kAudioQueueProperty_CurrentLevelMeterDB, &size) == noErr else { return nil }
        var meters = [AudioQueueLevelMeterState](
            repeating: AudioQueueLevelMeterState(),
            count: Int(size) / MemoryLayout<AudioQueueLevelMeterState>.stride
        )
        guard AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentLevelMeterDB, &meters, &size) == noErr else { return nil }
        return meters.first?.mAveragePower
    }

    /// The level of every piece recorded since the last call, measured on the audio itself.
    func takeLevelReadings() -> [AudioLevelReading] {
        lock.withLock {
            defer { newLevels.removeAll(keepingCapacity: true) }
            return newLevels
        }
    }

    private func receive(_ buffer: AudioQueueBuffer, startedAt start: AudioTimeStamp) {
        let audio = Data(bytes: buffer.mAudioData, count: Int(buffer.mAudioDataByteSize))
        guard !audio.isEmpty else { return }
        let seconds = Double(audio.count / bytesPerFrame) / sampleRate
        let endTime = start.mFlags.contains(.hostTimeValid)
            ? AVAudioTime.seconds(forHostTime: start.mHostTime) + seconds
            : ProcessInfo.processInfo.systemUptime
        let reading = AudioLevelReading(decibels: Self.decibels(of: audio), endTime: endTime)

        lock.withLock {
            newLevels.append(reading)
            do {
                try file.append(audio)
            } catch {
                if !writeFailed {
                    Self.log.error("Could not save audio: \(error.localizedDescription, privacy: .public)")
                }
                writeFailed = true
            }
        }
    }

    /// The loudness of 16-bit audio: 0 for the loudest possible signal, -160 for silence.
    static func decibels(of audio: Data) -> Float {
        let meanSquare = audio.withUnsafeBytes { bytes in
            let samples = bytes.bindMemory(to: Int16.self)
            let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
            return sum / Double(max(samples.count, 1))
        }
        return Float(max(-160, 20 * log10(meanSquare.squareRoot() / 32768)))
    }

    private static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
