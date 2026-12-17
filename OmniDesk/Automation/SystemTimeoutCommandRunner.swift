//
//  SystemTimeoutCommandRunner.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import Darwin

/// Thread-safe `Process` command runner using non-blocking `DispatchSource` pipe draining,
/// per-stream byte caps, and deterministic timeout termination so hanging CLI tools never wedge OmniDesk.
public nonisolated final class SystemTimeoutCommandRunner: TimeoutCommandRunning, Sendable {

    /// Default 256 KB buffer limit per output stream (`stdout` and `stderr`).
    public static let defaultMaxOutputBytesPerStream: Int = 256 * 1024

    public let maxOutputBytesPerStream: Int

    public init(maxOutputBytesPerStream: Int = SystemTimeoutCommandRunner.defaultMaxOutputBytesPerStream) {
        self.maxOutputBytesPerStream = max(1024, maxOutputBytesPerStream)
    }

    public func run(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval,
        toolNameForError: String
    ) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let trimmedExecutable = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedExecutable.isEmpty else {
            throw ConnectorError.invalidArguments(details: "Executable path cannot be empty.")
        }

        let effectiveTimeout = timeoutSeconds > 0 ? timeoutSeconds : 0.1
        let process = Process()
        process.executableURL = URL(fileURLWithPath: trimmedExecutable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        let drainGroup = DispatchGroup()
        let drainQueue = DispatchQueue.global(qos: .userInitiated)
        let stdoutCollector = PipeStreamCollector(
            fileHandle: stdoutPipe.fileHandleForReading,
            maxBytes: maxOutputBytesPerStream,
            group: drainGroup,
            queue: drainQueue
        )
        let stderrCollector = PipeStreamCollector(
            fileHandle: stderrPipe.fileHandleForReading,
            maxBytes: maxOutputBytesPerStream,
            group: drainGroup,
            queue: drainQueue
        )

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            stdoutCollector.cancel()
            stderrCollector.cancel()
            _ = drainGroup.wait(timeout: .now() + 0.5)
            throw ConnectorError.systemFailure(
                underlyingMessage: "Failed to launch '\(trimmedExecutable)': \(error.localizedDescription)"
            )
        }

        let waitResult = exitSemaphore.wait(timeout: .now() + effectiveTimeout)
        if waitResult == .timedOut {
            if process.isRunning {
                process.terminate()
                if exitSemaphore.wait(timeout: .now() + 0.35) == .timedOut && process.isRunning {
                    let pid = process.processIdentifier
                    if pid > 0 {
                        Darwin.kill(pid, SIGKILL)
                    }
                    _ = exitSemaphore.wait(timeout: .now() + 0.25)
                }
            }

            process.terminationHandler = nil
            stdoutCollector.cancel()
            stderrCollector.cancel()
            _ = drainGroup.wait(timeout: .now() + 0.5)

            throw ConnectorError.executionTimeout(
                toolName: toolNameForError,
                seconds: timeoutSeconds > 0 ? timeoutSeconds : effectiveTimeout
            )
        }

        process.waitUntilExit()
        process.terminationHandler = nil

        if drainGroup.wait(timeout: .now() + 1.0) == .timedOut {
            stdoutCollector.cancel()
            stderrCollector.cancel()
            _ = drainGroup.wait(timeout: .now() + 0.5)
        } else {
            stdoutCollector.cancel()
            stderrCollector.cancel()
            _ = drainGroup.wait(timeout: .now() + 0.2)
        }

        let stdout = String(decoding: stdoutCollector.snapshotData(), as: UTF8.self)
        let stderr = String(decoding: stderrCollector.snapshotData(), as: UTF8.self)
        return (process.terminationStatus, stdout, stderr)
    }
}

/// Lock-protected non-blocking `DispatchSourceRead` pipe accumulator closing the descriptor solely inside `setCancelHandler`.
private nonisolated final class PipeStreamCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let maxBytes: Int
    private let group: DispatchGroup
    private var fileHandle: FileHandle?
    private var source: DispatchSourceRead?
    private var isCancelled = false

    init(
        fileHandle: FileHandle,
        maxBytes: Int,
        group: DispatchGroup,
        queue: DispatchQueue
    ) {
        self.maxBytes = maxBytes
        self.group = group
        self.fileHandle = fileHandle
        self.buffer.reserveCapacity(min(maxBytes, 16 * 1024))

        let fd = fileHandle.fileDescriptor
        let currentFlags = Darwin.fcntl(fd, F_GETFL)
        if currentFlags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)
        }

        let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        self.source = readSource

        group.enter()

        readSource.setEventHandler { [weak self] in
            self?.drainAvailableBytes(fd: fd)
        }

        readSource.setCancelHandler { [weak self] in
            self?.finalizeOnCancel()
        }

        readSource.resume()
    }

    func cancel() {
        let sourceToCancel: DispatchSourceRead?
        lock.lock()
        if isCancelled {
            sourceToCancel = nil
        } else {
            isCancelled = true
            sourceToCancel = source
        }
        lock.unlock()

        sourceToCancel?.cancel()
    }

    func snapshotData() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    private func drainAvailableBytes(fd: Int32) {
        var scratch = [UInt8](repeating: 0, count: 16 * 1024)
        var reachedEnd = false

        while true {
            let bytesRead = Darwin.read(fd, &scratch, scratch.count)
            if bytesRead > 0 {
                appendBytes(scratch, count: bytesRead)
            } else if bytesRead == 0 {
                reachedEnd = true
                break
            } else {
                let err = Darwin.errno
                if err == EAGAIN || err == EWOULDBLOCK {
                    break
                }
                if err == EINTR {
                    continue
                }
                reachedEnd = true
                break
            }
        }

        if reachedEnd {
            cancel()
        }
    }

    private func appendBytes(_ bytes: [UInt8], count: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard buffer.count < maxBytes else { return }
        let remaining = maxBytes - buffer.count
        let toAppend = min(count, remaining)
        if toAppend > 0 {
            buffer.append(contentsOf: bytes[0..<toAppend])
        }
    }

    private func finalizeOnCancel() {
        lock.lock()
        let handle = fileHandle
        fileHandle = nil
        source = nil
        isCancelled = true
        lock.unlock()

        try? handle?.close()
        group.leave()
    }
}
