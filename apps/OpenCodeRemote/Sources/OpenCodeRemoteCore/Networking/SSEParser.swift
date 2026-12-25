import Foundation

public struct RawSSEFrame: Equatable, Sendable {
    public var id: String?
    public var event: String?
    public var data: String

    public init(id: String? = nil, event: String? = nil, data: String) {
        self.id = id
        self.event = event
        self.data = data
    }
}

public struct OpenCodeServerEvent: Equatable, Sendable {
    public let id: String?
    public let type: String
    public let directory: String?
    public let data: [String: JSONValue]

    public var sessionID: String? {
        data["sessionID"]?.stringValue
    }
}

/// Byte-level UTF-8 line accumulator that preserves empty lines (`\n\n` / `\r\n\r\n`)
/// unlike Foundation's `AsyncBytes.lines` on macOS 13 which omits empty subsequences.
public struct SSEByteLineAccumulator: Sendable {
    private var lineBuffer: [UInt8] = []
    private var sawCR = false

    public init() {}

    public mutating func append(_ byte: UInt8) -> String? {
        if byte == 0x0D { // \r
            sawCR = true
            return emitLine()
        }
        if byte == 0x0A { // \n
            if sawCR {
                sawCR = false
                return nil
            }
            return emitLine()
        }
        sawCR = false
        lineBuffer.append(byte)
        return nil
    }

    private mutating func emitLine() -> String {
        defer { lineBuffer.removeAll(keepingCapacity: true) }
        return String(decoding: lineBuffer, as: UTF8.self)
    }
}

/// Incremental WHATWG Server-Sent Events frame parser.
public struct SSEFrameParser: Sendable {
    private var currentId: String?
    private var currentEvent: String?
    private var dataLines: [String] = []
    public private(set) var lastEventId: String?

    public init() {}

    /// Feeds one line (without trailing `\r` or `\n`). Returns a completed frame when an empty line is encountered.
    public mutating func feedLine(_ line: String) -> RawSSEFrame? {
        if line.isEmpty {
            guard !dataLines.isEmpty else {
                currentEvent = nil
                return nil
            }
            let joined = dataLines.joined(separator: "\n")
            let frame = RawSSEFrame(id: currentId ?? lastEventId, event: currentEvent, data: joined)
            if let id = currentId {
                lastEventId = id
            }
            currentId = nil
            currentEvent = nil
            dataLines.removeAll(keepingCapacity: true)
            return frame
        }

        if line.hasPrefix(":") {
            // Comment / heartbeat frame
            return nil
        }

        let field: Substring
        let value: Substring
        if let colonIndex = line.firstIndex(of: ":") {
            field = line[..<colonIndex]
            let afterColon = line.index(after: colonIndex)
            if afterColon < line.endIndex && line[afterColon] == " " {
                value = line[line.index(after: afterColon)...]
            } else {
                value = line[afterColon...]
            }
        } else {
            field = line[...]
            value = ""
        }

        switch field {
        case "event":
            currentEvent = String(value)
        case "data":
            dataLines.append(String(value))
        case "id":
            let v = String(value)
            if !v.contains("\0") {
                currentId = v
            }
        default:
            break
        }
        return nil
    }

    public static func decodeServerEvent(from frame: RawSSEFrame) -> OpenCodeServerEvent? {
        guard let rawData = frame.data.data(using: .utf8),
              let root = try? JSONDecoder().decode(JSONValue.self, from: rawData),
              let obj = root.objectValue else {
            return nil
        }
        let type = obj["type"]?.stringValue ?? frame.event ?? "unknown"
        let id = obj["id"]?.stringValue ?? frame.id
        let directory = obj["location"]?["directory"]?.stringValue
        let payload = obj["data"]?.objectValue ?? obj
        return OpenCodeServerEvent(id: id, type: type, directory: directory, data: payload)
    }
}
