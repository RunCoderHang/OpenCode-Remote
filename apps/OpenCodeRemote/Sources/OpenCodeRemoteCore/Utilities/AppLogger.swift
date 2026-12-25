import Foundation
import os

public struct AppLogEntry: Identifiable, Codable, Equatable, Sendable {
    public enum Level: String, Codable, Sendable {
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"
    }

    public let id: UUID
    public let timestamp: Date
    public let level: Level
    public let category: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: Level, category: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }

    public var formattedLine: String {
        let iso = ISO8601DateFormatter().string(from: timestamp)
        return "[\(iso)] [\(level.rawValue)] [\(category)] \(message)"
    }
}

/// Structured ring-buffer logger + OSLog bridge for diagnostics & export (SET-07).
public final class AppLogger: @unchecked Sendable {
    public static let shared = AppLogger()

    private let lock = NSLock()
    private var entries: [AppLogEntry] = []
    private let maxEntries: Int
    private let osLogger = Logger(subsystem: "com.hang.OpenCodeRemote", category: "app")

    public init(maxEntries: Int = 1000) {
        self.maxEntries = maxEntries
    }

    public func info(_ category: String, _ message: String) {
        record(level: .info, category: category, message: message)
        osLogger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
    }

    public func warn(_ category: String, _ message: String) {
        record(level: .warning, category: category, message: message)
        osLogger.warning("[\(category, privacy: .public)] \(message, privacy: .public)")
    }

    public func error(_ category: String, _ message: String) {
        record(level: .error, category: category, message: message)
        osLogger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
    }

    private func record(level: AppLogEntry.Level, category: String, message: String) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(AppLogEntry(level: level, category: category, message: message))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public func recentEntries() -> [AppLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }

    public func exportText() -> String {
        let snap = recentEntries()
        if snap.isEmpty {
            return "# OpenCode Remote Diagnostics Log (empty)\n"
        }
        return snap.map(\.formattedLine).joined(separator: "\n") + "\n"
    }
}
