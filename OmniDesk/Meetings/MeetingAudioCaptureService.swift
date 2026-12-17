//
//  MeetingAudioCaptureService.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import AVFoundation
import CoreMedia
import CoreGraphics
import ScreenCaptureKit

/// Errors emitted while starting or running bot-free `ScreenCaptureKit` meeting capture.
public nonisolated enum MeetingAudioCaptureError: LocalizedError, Sendable, Equatable {
    case screenRecordingPermissionMissing
    case microphonePermissionMissing
    case noDisplayAvailable
    case alreadyCapturing

    public var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionMissing:
            return "Screen & System Audio Recording permission is required to capture call audio without bots. Enable OmniDesk in System Settings -> Privacy & Security."
        case .microphonePermissionMissing:
            return "Microphone permission is required to capture your side of the conversation."
        case .noDisplayAvailable:
            return "No active display found to attach ScreenCaptureKit audio stream."
        case .alreadyCapturing:
            return "A meeting audio capture session is already running."
        }
    }
}

/// Protocol abstracting dual-track (`remoteAudio` + `you`) capture for deterministic offline unit tests.
public nonisolated protocol MeetingAudioCapturing: Sendable {
    func setStreamFailureHandler(_ handler: (@Sendable (Error) -> Void)?)
    func startCapture(
        onChunk: @escaping @Sendable (MeetingAudioChunk) -> Void,
        onAudioLevel: @escaping @Sendable (Float) -> Void
    ) async throws
    func pauseCapture() async
    func resumeCapture() async
    func stopCapture() async -> [MeetingAudioChunk]
}

public extension MeetingAudioCapturing {
    func setStreamFailureHandler(_ handler: (@Sendable (Error) -> Void)?) {}
}

/// Accumulates PCM samples per speaker track and cuts 16 kHz mono windows on silence or duration bounds.
private nonisolated final class SpeakerTrackBuffer {
    let speaker: MeetingSpeakerSource
    var samples: [Float] = []
    var chunkStartOffset: TimeInterval = 0
    var lastActiveSpeechDate: Date?
    var hasDetectedSpeech: Bool = false

    static let targetSampleRate: Double = 16000.0
    static let maxChunkDurationSeconds: TimeInterval = 10.0
    static let minChunkDurationToFlushOnSilence: TimeInterval = 1.5
    static let silenceBoundarySeconds: TimeInterval = 1.1
    static let speechRMSThreshold: Float = 0.004

    init(speaker: MeetingSpeakerSource) {
        self.speaker = speaker
        self.samples.reserveCapacity(Int(Self.targetSampleRate * Self.maxChunkDurationSeconds) + 2048)
    }

    func append(samples newSamples: [Float], currentSessionOffset: TimeInterval, now: Date) -> MeetingAudioChunk? {
        guard !newSamples.isEmpty else { return nil }
        if samples.isEmpty {
            chunkStartOffset = max(0, currentSessionOffset - (Double(newSamples.count) / Self.targetSampleRate))
        }

        var sumSq: Float = 0
        for s in newSamples { sumSq += s * s }
        let rms = sqrt(sumSq / Float(newSamples.count))
        if rms > Self.speechRMSThreshold {
            hasDetectedSpeech = true
            lastActiveSpeechDate = now
        }

        // Prevent unbounded RAM allocation if a stream runs silently or pauses externally
        let hardCapSamples = Int(Self.targetSampleRate * 14.0)
        if samples.count + newSamples.count <= hardCapSamples {
            samples.append(contentsOf: newSamples)
        }

        let bufferedDuration = Double(samples.count) / Self.targetSampleRate
        if bufferedDuration >= Self.maxChunkDurationSeconds {
            return drainChunkIfSpeechPresent()
        }

        if hasDetectedSpeech,
           bufferedDuration >= Self.minChunkDurationToFlushOnSilence,
           let lastSpeech = lastActiveSpeechDate,
           now.timeIntervalSince(lastSpeech) >= Self.silenceBoundarySeconds {
            return drainChunkIfSpeechPresent()
        }

        return nil
    }

    func drainChunkIfSpeechPresent() -> MeetingAudioChunk? {
        defer {
            samples.removeAll(keepingCapacity: true)
            hasDetectedSpeech = false
            lastActiveSpeechDate = nil
        }

        let duration = Double(samples.count) / Self.targetSampleRate
        guard duration >= 0.35, hasDetectedSpeech else {
            return nil
        }
        return MeetingAudioChunk(
            speaker: speaker,
            samples: samples,
            startOffsetSeconds: chunkStartOffset,
            durationSeconds: duration
        )
    }
}

/// Native bot-free dual-track capture using `ScreenCaptureKit` (`.audio` system output + `.microphone` input).
public nonisolated final class ScreenCaptureKitMeetingAudioCapture: NSObject, MeetingAudioCapturing, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {

    private let lock = NSLock()
    private var stream: SCStream?
    private var isPaused: Bool = false
    private var sessionStartDate: Date?
    private var chunkHandler: (@Sendable (MeetingAudioChunk) -> Void)?
    private var levelHandler: (@Sendable (Float) -> Void)?

    private var remoteTrack = SpeakerTrackBuffer(speaker: .remoteAudio)
    private var localTrack = SpeakerTrackBuffer(speaker: .you)

    private let systemAudioQueue = DispatchQueue(label: "com.omnidesk.meeting.audio", qos: .userInitiated)
    private let microphoneQueue = DispatchQueue(label: "com.omnidesk.meeting.mic", qos: .userInitiated)

    public override init() {
        super.init()
    }

    private var lastLevelEmitTime: Date = .distantPast
    private var streamFailureHandler: (@Sendable (Error) -> Void)?

    public func setStreamFailureHandler(_ handler: (@Sendable (Error) -> Void)?) {
        lock.withLock {
            streamFailureHandler = handler
        }
    }

    private func isCaptureRunning() -> Bool {
        lock.withLock { stream != nil }
    }

    private func installActiveStream(
        _ newStream: SCStream,
        onChunk: @escaping @Sendable (MeetingAudioChunk) -> Void,
        onAudioLevel: @escaping @Sendable (Float) -> Void
    ) {
        lock.withLock {
            self.stream = newStream
            self.isPaused = false
            self.sessionStartDate = Date()
            self.chunkHandler = onChunk
            self.levelHandler = onAudioLevel
            self.remoteTrack = SpeakerTrackBuffer(speaker: .remoteAudio)
            self.localTrack = SpeakerTrackBuffer(speaker: .you)
        }
    }

    private func setCapturePaused(_ paused: Bool) {
        lock.withLock {
            isPaused = paused
        }
    }

    private func detachStreamAndDrainTracks() -> (SCStream?, MeetingAudioChunk?, MeetingAudioChunk?) {
        lock.withLock {
            let activeStream = stream
            stream = nil
            isPaused = false
            let remainingRemote = remoteTrack.drainChunkIfSpeechPresent()
            let remainingLocal = localTrack.drainChunkIfSpeechPresent()
            chunkHandler = nil
            levelHandler = nil
            streamFailureHandler = nil
            sessionStartDate = nil
            lastLevelEmitTime = .distantPast
            return (activeStream, remainingRemote, remainingLocal)
        }
    }

    public func startCapture(
        onChunk: @escaping @Sendable (MeetingAudioChunk) -> Void,
        onAudioLevel: @escaping @Sendable (Float) -> Void
    ) async throws {
        guard !isCaptureRunning() else {
            throw MeetingAudioCaptureError.alreadyCapturing
        }

        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            throw MeetingAudioCaptureError.screenRecordingPermissionMissing
        }

        if #available(macOS 14.0, *) {
            if AVAudioApplication.shared.recordPermission == .denied {
                throw MeetingAudioCaptureError.microphonePermissionMissing
            }
            if AVAudioApplication.shared.recordPermission == .undetermined {
                let granted = await AVAudioApplication.requestRecordPermission()
                if !granted {
                    throw MeetingAudioCaptureError.microphonePermissionMissing
                }
            }
        }

        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = shareable.displays.first else {
            throw MeetingAudioCaptureError.noDisplayAvailable
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 1
        // Minimal 2x2 video config minimizes GPU/memory footprint during audio-focused meeting capture.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        if #available(macOS 15.0, *) {
            config.captureMicrophone = true
        }

        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: systemAudioQueue)
        if #available(macOS 15.0, *) {
            try newStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: microphoneQueue)
        }

        installActiveStream(newStream, onChunk: onChunk, onAudioLevel: onAudioLevel)

        do {
            try await newStream.startCapture()
        } catch {
            _ = detachStreamAndDrainTracks()
            throw error
        }
    }

    public func pauseCapture() async {
        setCapturePaused(true)
    }

    public func resumeCapture() async {
        setCapturePaused(false)
    }

    public func stopCapture() async -> [MeetingAudioChunk] {
        let (activeStream, remainingRemote, remainingLocal) = detachStreamAndDrainTracks()

        if let activeStream {
            try? await activeStream.stopCapture()
        }

        return [remainingRemote, remainingLocal]
            .compactMap { $0 }
            .sorted { $0.startOffsetSeconds < $1.startOffsetSeconds }
    }

    // MARK: - SCStreamOutput & SCStreamDelegate

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }

        let speaker: MeetingSpeakerSource
        if #available(macOS 15.0, *) {
            switch type {
            case .audio:
                speaker = .remoteAudio
            case .microphone:
                speaker = .you
            default:
                return
            }
        } else {
            guard type == .audio else { return }
            speaker = .remoteAudio
        }

        let resampled = Self.extract16kHzMonoSamples(from: sampleBuffer)
        guard !resampled.isEmpty else { return }

        let rms = Self.computeRMS(resampled)
        let now = Date()

        lock.lock()
        guard !isPaused, self.stream != nil else {
            lock.unlock()
            return
        }
        let start = sessionStartDate ?? now
        let offset = max(0, now.timeIntervalSince(start))
        let handler = chunkHandler
        let shouldEmitLevel = now.timeIntervalSince(lastLevelEmitTime) >= 0.066
        if shouldEmitLevel {
            lastLevelEmitTime = now
        }
        let lvlHandler = shouldEmitLevel ? levelHandler : nil
        let emittedChunk: MeetingAudioChunk?
        if speaker == .remoteAudio {
            emittedChunk = remoteTrack.append(samples: resampled, currentSessionOffset: offset, now: now)
        } else {
            emittedChunk = localTrack.append(samples: resampled, currentSessionOffset: offset, now: now)
        }
        lock.unlock()

        lvlHandler?(rms)
        if let emittedChunk {
            handler?(emittedChunk)
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        print("⚠️ [MeetingAudioCapture] SCStream stopped: \(error.localizedDescription)")
        let failureCallback: (@Sendable (Error) -> Void)? = lock.withLock {
            let cb = streamFailureHandler
            streamFailureHandler = nil
            self.stream = nil
            isPaused = false
            chunkHandler = nil
            levelHandler = nil
            sessionStartDate = nil
            lastLevelEmitTime = .distantPast
            return cb
        }
        failureCallback?(error)
    }

    // MARK: - Pure PCM Conversion Helpers

    /// Converts incoming `CMSampleBuffer` PCM frames (Float32 or Int16, mono or multi-channel, any sample rate) into 16 kHz mono `[Float]`.
    public static func extract16kHzMonoSamples(from sampleBuffer: CMSampleBuffer) -> [Float] {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return []
        }

        let asbd = asbdPtr.pointee
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0, asbd.mSampleRate > 0 else { return [] }

        var blockBuffer: CMBlockBuffer?
        let maxBuffers = max(1, Int(asbd.mChannelsPerFrame))
        let listSize = MemoryLayout<AudioBufferList>.size + (maxBuffers - 1) * MemoryLayout<AudioBuffer>.size
        let rawListMemory = UnsafeMutableRawPointer.allocate(
            byteCount: listSize,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawListMemory.deallocate() }
        let ablPtr = rawListMemory.assumingMemoryBound(to: AudioBufferList.self)

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: listSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return [] }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isSignedInt = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = max(1, Int(asbd.mChannelsPerFrame))

        var monoSamples = [Float](repeating: 0, count: frameCount)

        if isFloat && asbd.mBitsPerChannel == 32 {
            if isNonInterleaved || buffers.count > 1 {
                let activeChannels = min(buffers.count, channels)
                for ch in 0..<activeChannels {
                    guard let ptr = buffers[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let chFrames = min(frameCount, Int(buffers[ch].mDataByteSize) / MemoryLayout<Float>.size)
                    let scale = 1.0 / Float(activeChannels)
                    for i in 0..<chFrames {
                        monoSamples[i] += ptr[i] * scale
                    }
                }
            } else if let first = buffers.first, let ptr = first.mData?.assumingMemoryBound(to: Float.self) {
                let totalFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                let availableFrames = min(frameCount, totalFloats / channels)
                let scale = 1.0 / Float(channels)
                for i in 0..<availableFrames {
                    var sum: Float = 0
                    for ch in 0..<channels {
                        sum += ptr[i * channels + ch]
                    }
                    monoSamples[i] = sum * scale
                }
            }
        } else if isSignedInt && asbd.mBitsPerChannel == 16 {
            let norm: Float = 1.0 / Float(Int16.max)
            if isNonInterleaved || buffers.count > 1 {
                let activeChannels = min(buffers.count, channels)
                for ch in 0..<activeChannels {
                    guard let ptr = buffers[ch].mData?.assumingMemoryBound(to: Int16.self) else { continue }
                    let chFrames = min(frameCount, Int(buffers[ch].mDataByteSize) / MemoryLayout<Int16>.size)
                    let scale = norm / Float(activeChannels)
                    for i in 0..<chFrames {
                        monoSamples[i] += Float(ptr[i]) * scale
                    }
                }
            } else if let first = buffers.first, let ptr = first.mData?.assumingMemoryBound(to: Int16.self) {
                let totalInts = Int(first.mDataByteSize) / MemoryLayout<Int16>.size
                let availableFrames = min(frameCount, totalInts / channels)
                let scale = norm / Float(channels)
                for i in 0..<availableFrames {
                    var sum: Float = 0
                    for ch in 0..<channels {
                        sum += Float(ptr[i * channels + ch])
                    }
                    monoSamples[i] = sum * scale
                }
            }
        } else {
            return []
        }

        return resampleTo16kHz(samples: monoSamples, inputRate: asbd.mSampleRate)
    }

    public static func resampleTo16kHz(samples: [Float], inputRate: Double) -> [Float] {
        guard !samples.isEmpty, inputRate > 0 else { return [] }
        let targetRate = 16_000.0
        if abs(inputRate - targetRate) < 1.0 {
            return samples
        }
        let ratio = inputRate / targetRate
        let outputCount = max(1, Int(Double(samples.count) / ratio))
        var out = [Float]()
        out.reserveCapacity(outputCount)
        for i in 0..<outputCount {
            let exactIdx = Double(i) * ratio
            let lo = min(Int(exactIdx), samples.count - 1)
            let hi = min(lo + 1, samples.count - 1)
            let frac = Float(exactIdx - Double(lo))
            out.append(samples[lo] + (samples[hi] - samples[lo]) * frac)
        }
        return out
    }

    private static func computeRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return min(1.0, sqrt(sum / Float(samples.count)) * 4.0)
    }
}
