import CRNDISBridge
import Darwin
import Dispatch
import Foundation
import SharedIPC

/// Unix Domain Socket IPC server powered by `launch_activate_socket("ipc")` and
/// `verify_peer_credentials(clientFD, &uid)` on every accepted connection.
///
/// All mutable state is strictly confined to the serial `queue` passed at init.
public final class HelperIPCServer: @unchecked Sendable {
    public static let defaultSocketName = "ipc"
    public static var productionSocketPath: String { IPCConstants.socketPath }
    public static let defaultDevSocketPath = "/tmp/android-usb-mac-dev.sock"

    private final class ClientSession {
        let fd: Int32
        let uid: UInt32
        var readSource: DispatchSourceRead
        var frameBuffer = IPCFrameBuffer()

        init(fd: Int32, uid: UInt32, readSource: DispatchSourceRead) {
            self.fd = fd
            self.uid = uid
            self.readSource = readSource
        }
    }

    private let queue: DispatchQueue
    private let socketName: String
    private let devSocketPath: String
    private let onCommand: @Sendable (Int32, IPCCommandEnvelope) -> Void
    private let onClientConnected: @Sendable (Int32) -> Void

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int32: ClientSession] = [:]
    private var isUsingDevSocket = false

    public init(
        queue: DispatchQueue,
        socketName: String = HelperIPCServer.defaultSocketName,
        devSocketPath: String = HelperIPCServer.defaultDevSocketPath,
        onCommand: @escaping @Sendable (Int32, IPCCommandEnvelope) -> Void,
        onClientConnected: @escaping @Sendable (Int32) -> Void
    ) {
        self.queue = queue
        self.socketName = socketName
        self.devSocketPath = devSocketPath
        self.onCommand = onCommand
        self.onClientConnected = onClientConnected
    }

    public var hasActiveClients: Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        return !clients.isEmpty
    }

    public func start() -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard acceptSource == nil else { return true }

        var activatedFD: Int32 = -1
        let rc = socketName.withCString { cName in
            ipc_activate_launchd_socket(cName, &activatedFD)
        }

        let fd: Int32
        if rc == 0, activatedFD >= 0 {
            fd = activatedFD
            isUsingDevSocket = false
        } else {
            #if DEBUG
            if let fallbackFD = createDevListenSocket(path: devSocketPath) {
                fd = fallbackFD
                isUsingDevSocket = true
            } else {
                return false
            }
            #else
            return false
            #endif
        }

        setNonBlocking(fd)
        self.listenFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingClients()
        }
        source.setCancelHandler { [fd] in
            Darwin.close(fd)
        }
        self.acceptSource = source
        source.resume()
        return true
    }

    public func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        for (_, session) in clients {
            session.readSource.cancel()
        }
        clients.removeAll()

        if let acceptSource {
            acceptSource.cancel()
            self.acceptSource = nil
        } else if listenFD >= 0 {
            Darwin.close(listenFD)
        }
        listenFD = -1

        if isUsingDevSocket {
            Darwin.unlink(devSocketPath)
            isUsingDevSocket = false
        }
    }

    public func broadcast(_ event: IPCEvent) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let frame = try? IPCFraming.encodeFrame(IPCEventEnvelope(event: event)) else {
            return
        }
        var failedFDs: [Int32] = []
        for (fd, _) in clients {
            if !writeAllNonBlocking(fd: fd, data: frame) {
                failedFDs.append(fd)
            }
        }
        for fd in failedFDs {
            disconnectClient(fd: fd)
        }
    }

    public func send(_ event: IPCEvent, to clientFD: Int32) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard clients[clientFD] != nil,
              let frame = try? IPCFraming.encodeFrame(IPCEventEnvelope(event: event))
        else {
            return
        }
        if !writeAllNonBlocking(fd: clientFD, data: frame) {
            disconnectClient(fd: clientFD)
        }
    }

    private func acceptPendingClients() {
        while true {
            var addr = sockaddr_un()
            var addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.accept(listenFD, saPtr, &addrLen)
                }
            }
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                break
            }

            var peerUID: UInt32 = 0
            let authRC = verify_peer_credentials(clientFD, &peerUID)
            guard authRC == 0 else {
                Darwin.close(clientFD)
                continue
            }

            var noSigPipe: Int32 = 1
            _ = Darwin.setsockopt(
                clientFD,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &noSigPipe,
                socklen_t(MemoryLayout<Int32>.size)
            )

            setNonBlocking(clientFD)
            let readSource = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: queue)
            let session = ClientSession(fd: clientFD, uid: peerUID, readSource: readSource)
            clients[clientFD] = session

            readSource.setEventHandler { [weak self] in
                self?.readFromClient(fd: clientFD)
            }
            readSource.setCancelHandler { [clientFD] in
                Darwin.close(clientFD)
            }
            readSource.resume()
            onClientConnected(clientFD)
        }
    }

    private func readFromClient(fd: Int32) {
        guard let session = clients[fd] else { return }
        var temp = [UInt8](repeating: 0, count: 16_384)

        while true {
            let bytesRead = temp.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress, raw.count)
            }
            if bytesRead > 0 {
                session.frameBuffer.append(Data(temp[0..<bytesRead]))
            } else if bytesRead == 0 {
                disconnectClient(fd: fd)
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                disconnectClient(fd: fd)
                return
            }
        }

        do {
            let payloads = try session.frameBuffer.drainFrames()
            for payload in payloads {
                let envelope = try IPCFraming.decodePayload(IPCCommandEnvelope.self, from: payload)
                onCommand(fd, envelope)
            }
        } catch {
            disconnectClient(fd: fd)
        }
    }

    private func disconnectClient(fd: Int32) {
        guard let session = clients.removeValue(forKey: fd) else { return }
        session.readSource.cancel()
    }

    private func writeAllNonBlocking(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var totalSent = 0
            var retries = 0
            while totalSent < raw.count {
                let sent = Darwin.send(fd, base.advanced(by: totalSent), raw.count - totalSent, MSG_NOSIGNAL)
                if sent > 0 {
                    totalSent += sent
                    retries = 0
                } else if sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) && retries < 20 {
                    retries += 1
                    usleep(1_000)
                } else {
                    return false
                }
            }
            return true
        }
    }

    #if DEBUG
    private func createDevListenSocket(path: String) -> Int32? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        Darwin.unlink(path)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = path.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            Darwin.close(fd)
            return nil
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                _ = pathBytes.withUnsafeBufferPointer { src in
                    memcpy(dest, src.baseAddress, src.count)
                }
            }
        }

        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRC == 0, Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            return nil
        }
        return fd
    }
    #endif

    private func setNonBlocking(_ fd: Int32) {
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }
}
