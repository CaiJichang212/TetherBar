import Darwin
import Foundation
import SharedIPC

actor HelperIPCClient {
    static let defaultSocketPath = "/var/run/android-usb-mac.sock"

    private let socketPath: String
    private var activeFD: Int32 = -1
    private var receiveTask: Task<Void, Never>?
    private var eventContinuation: AsyncStream<HelperIPCClientEvent>.Continuation?

    private static let initialBackoff: Duration = .milliseconds(500)
    private static let maxBackoff: Duration = .seconds(10)

    init(socketPath: String = HelperIPCClient.defaultSocketPath) {
        self.socketPath = socketPath
    }

    func events() -> AsyncStream<HelperIPCClientEvent> {
        let (stream, continuation) = AsyncStream<HelperIPCClientEvent>.makeStream()
        eventContinuation?.finish()
        eventContinuation = continuation
        return stream
    }

    func start() {
        guard receiveTask == nil else { return }
        receiveTask = Task {
            await self.runLoop()
        }
    }

    func stop() {
        receiveTask?.cancel()
        receiveTask = nil
        closeActiveSocket()
        eventContinuation?.finish()
        eventContinuation = nil
    }

    @discardableResult
    func send(_ command: IPCCommand) async -> Bool {
        let fd = activeFD
        guard fd >= 0 else { return false }

        let envelope = IPCCommandEnvelope(command: command)
        let frame: Data
        do {
            frame = try IPCFraming.encodeFrame(envelope)
        } catch {
            return false
        }

        let wrote = await writeAll(fd: fd, data: frame)
        if !wrote {
            closeActiveSocket()
        }
        return wrote
    }

    private func runLoop() async {
        var backoff = Self.initialBackoff

        while !Task.isCancelled {
            guard let fd = Self.connectUnixSocket(path: socketPath) else {
                eventContinuation?.yield(.connectionStateChanged(false))
                try? await Task.sleep(for: backoff)
                backoff = Self.nextBackoff(from: backoff)
                continue
            }

            activeFD = fd
            backoff = Self.initialBackoff
            eventContinuation?.yield(.connectionStateChanged(true))

            _ = await send(.requestSnapshot)
            if let continuation = eventContinuation {
                await Self.readUntilDisconnectedOffActor(fd: fd, continuation: continuation)
            }

            if activeFD == fd {
                closeActiveSocket()
            } else {
                Darwin.close(fd)
            }
            eventContinuation?.yield(.connectionStateChanged(false))

            if !Task.isCancelled {
                try? await Task.sleep(for: Self.initialBackoff)
            }
        }
    }

    private nonisolated static func readUntilDisconnectedOffActor(
        fd: Int32,
        continuation: AsyncStream<HelperIPCClientEvent>.Continuation
    ) async {
        let shouldStop = StopFlag()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    var frameBuffer = IPCFrameBuffer()
                    var chunk = [UInt8](repeating: 0, count: 16_384)

                    while !shouldStop.isSet {
                        let ready = waitReadable(fd: fd, timeoutMs: 250)
                        if ready == 0 {
                            continue
                        }
                        if ready < 0 {
                            break
                        }

                        let bytesRead = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
                            guard let base = rawBuffer.baseAddress else { return -1 }
                            return Darwin.read(fd, base, rawBuffer.count)
                        }

                        if bytesRead == 0 {
                            break
                        }
                        if bytesRead < 0 {
                            if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
                                continue
                            }
                            break
                        }

                        frameBuffer.append(Data(chunk[0..<bytesRead]))
                        do {
                            let payloads = try frameBuffer.drainFrames()
                            for payload in payloads {
                                if let envelope = try? IPCFraming.decodePayload(IPCEventEnvelope.self, from: payload) {
                                    continuation.yield(.received(envelope.event))
                                }
                            }
                        } catch {
                            frameBuffer.clear()
                            break
                        }
                    }

                    done.resume()
                }
            }
        } onCancel: {
            shouldStop.set()
        }
    }

    private final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false

        var isSet: Bool {
            lock.lock()
            defer { lock.unlock() }
            return flag
        }

        func set() {
            lock.lock()
            flag = true
            lock.unlock()
        }
    }

    private func writeAll(fd: Int32, data: Data) async -> Bool {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return true }
            var totalWritten = 0
            while totalWritten < rawBuffer.count {
                let pointer = base.advanced(by: totalWritten)
                let remaining = rawBuffer.count - totalWritten
                let written = Darwin.send(fd, pointer, remaining, Self.MSG_NOSIGNAL_COMPAT)
                if written > 0 {
                    totalWritten += written
                } else if written < 0 && (errno == EINTR) {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    private func closeActiveSocket() {
        if activeFD >= 0 {
            Darwin.shutdown(activeFD, SHUT_RDWR)
            Darwin.close(activeFD)
            activeFD = -1
        }
    }

    private static let MSG_NOSIGNAL_COMPAT: Int32 = 0

    private static func nextBackoff(from current: Duration) -> Duration {
        let doubled = current * 2
        return doubled > maxBackoff ? maxBackoff : doubled
    }

    private static func waitReadable(fd: Int32, timeoutMs: Int32) -> Int32 {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while true {
            let result = Darwin.poll(&pfd, 1, timeoutMs)
            if result < 0 && errno == EINTR {
                continue
            }
            return result
        }
    }

    private static func connectUnixSocket(path: String) -> Int32? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathUTF8 = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard pathUTF8.count <= maxLen else {
            Darwin.close(fd)
            return nil
        }

        withUnsafeMutableBytes(of: &addr.sun_path) { sunPathBuffer in
            for (index, byte) in pathUTF8.enumerated() {
                sunPathBuffer[index] = byte
            }
            sunPathBuffer[pathUTF8.count] = 0
        }

        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connectResult = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard connectResult == 0 else {
            Darwin.close(fd)
            return nil
        }

        return fd
    }
}
