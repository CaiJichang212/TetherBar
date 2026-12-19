import Foundation

public enum IPCFramingError: Error, Sendable, Equatable {
    case payloadTooLarge(Int)
    case invalidFrameLength(Int)
    case encodingFailed(String)
    case decodingFailed(String)
}

public enum IPCFraming {
    public static let headerSize: Int = 4
    public static let maxFrameSize: Int = 1_048_576 // 1 MiB

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encodeFrame<T: Encodable>(_ value: T) throws -> Data {
        let payload: Data
        do {
            payload = try makeEncoder().encode(value)
        } catch {
            throw IPCFramingError.encodingFailed(error.localizedDescription)
        }
        return try wrapPayload(payload)
    }

    public static func wrapPayload(_ payload: Data) throws -> Data {
        let length = payload.count
        guard length > 0 else {
            throw IPCFramingError.invalidFrameLength(length)
        }
        guard length <= maxFrameSize else {
            throw IPCFramingError.payloadTooLarge(length)
        }

        var frame = Data(capacity: headerSize + length)
        var beLength = UInt32(length).bigEndian
        withUnsafeBytes(of: &beLength) { headerBytes in
            frame.append(contentsOf: headerBytes)
        }
        frame.append(payload)
        return frame
    }

    public static func decodePayload<T: Decodable>(_ type: T.Type, from payload: Data) throws -> T {
        guard payload.count <= maxFrameSize else {
            throw IPCFramingError.payloadTooLarge(payload.count)
        }
        do {
            return try makeDecoder().decode(type, from: payload)
        } catch {
            throw IPCFramingError.decodingFailed(error.localizedDescription)
        }
    }
}

public struct IPCFrameBuffer: Sendable, Equatable {
    private var buffer = Data()

    public init() {}

    public var bufferedByteCount: Int {
        buffer.count
    }

    public mutating func append(_ chunk: Data) {
        if !chunk.isEmpty {
            buffer.append(chunk)
        }
    }

    public mutating func clear() {
        buffer.removeAll(keepingCapacity: false)
    }

    public mutating func nextFrame() throws -> Data? {
        guard buffer.count >= IPCFraming.headerSize else {
            return nil
        }

        let start = buffer.startIndex
        let b0 = UInt32(buffer[start])
        let b1 = UInt32(buffer[buffer.index(start, offsetBy: 1)])
        let b2 = UInt32(buffer[buffer.index(start, offsetBy: 2)])
        let b3 = UInt32(buffer[buffer.index(start, offsetBy: 3)])
        let frameLength = Int((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)

        guard frameLength > 0 else {
            buffer.removeAll(keepingCapacity: false)
            throw IPCFramingError.invalidFrameLength(frameLength)
        }
        guard frameLength <= IPCFraming.maxFrameSize else {
            buffer.removeAll(keepingCapacity: false)
            throw IPCFramingError.payloadTooLarge(frameLength)
        }

        let totalLength = IPCFraming.headerSize + frameLength
        guard buffer.count >= totalLength else {
            return nil
        }

        let payloadStart = buffer.index(start, offsetBy: IPCFraming.headerSize)
        let payloadEnd = buffer.index(start, offsetBy: totalLength)
        let payload = Data(buffer[payloadStart..<payloadEnd])
        buffer.removeSubrange(start..<payloadEnd)
        return payload
    }

    public mutating func drainFrames() throws -> [Data] {
        var frames: [Data] = []
        while let frame = try nextFrame() {
            frames.append(frame)
        }
        return frames
    }
}
