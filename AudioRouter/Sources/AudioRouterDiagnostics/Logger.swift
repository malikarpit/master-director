import Foundation
import os.log
import AudioRouterCore

public enum LogCategory: String, Sendable {
    case hal = "HAL"
    case tap = "Tap"
    case aggregate = "Aggregate"
    case engine = "Engine"
    case graph = "Graph"
    case runtime = "Runtime"
    case tcc = "TCC"
    case automation = "Automation"
}

public enum LogLevel: String, Sendable, Comparable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"

    private var priority: Int {
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warning: return 2
        case .error: return 3
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.priority < rhs.priority
    }
}

public enum LogTier: String, Sendable, Comparable, CaseIterable {
    case normal = "NORMAL"
    case debug = "DEBUG"
    case trace = "TRACE"

    private var priority: Int {
        switch self {
        case .normal: return 0
        case .debug: return 1
        case .trace: return 2
        }
    }

    public static func < (lhs: LogTier, rhs: LogTier) -> Bool {
        lhs.priority < rhs.priority
    }
}

public struct LogEntry: Sendable, Identifiable {
    public let id = UUID()
    public let timestamp = Date()
    public let category: LogCategory
    public let level: LogLevel
    public let message: String
}

public actor AudioRouterLogger {
    public static let shared = AudioRouterLogger()

    private let subsystem = "com.audiorouter"
    private var osLoggers: [LogCategory: os.Logger] = [:]
    private var buffer: [LogEntry] = []
    private let maxBufferSize = 500
    private var activeTier: LogTier = .normal

    public init(activeTier: LogTier = .normal) {
        self.activeTier = activeTier
        for cat in [LogCategory.hal, .tap, .aggregate, .engine, .graph, .runtime, .tcc, .automation] {
            osLoggers[cat] = os.Logger(subsystem: subsystem, category: cat.rawValue)
        }
    }

    public func setActiveTier(_ tier: LogTier) {
        self.activeTier = tier
    }

    public func currentActiveTier() -> LogTier {
        self.activeTier
    }

    public func clear() {
        buffer.removeAll()
    }

    public func log(_ level: LogLevel, category: LogCategory, message: String) {
        // Gate 16: Tiered Logging Enforcement
        // Normal tier: logs info, warning, error (suppresses debug)
        // Debug tier: logs debug, info, warning, error
        // Trace tier: logs all
        if activeTier == .normal && level == .debug {
            return
        }

        // Gate 17: Automatic Privacy Redaction
        let sanitizedMessage = PrivacyRedactor.redactString(message)

        let entry = LogEntry(category: category, level: level, message: sanitizedMessage)
        buffer.append(entry)
        if buffer.count > maxBufferSize {
            buffer.removeFirst(buffer.count - maxBufferSize)
        }

        let logger = osLoggers[category]
        switch level {
        case .debug:
            logger?.debug("\(sanitizedMessage, privacy: .public)")
        case .info:
            logger?.info("\(sanitizedMessage, privacy: .public)")
        case .warning:
            logger?.warning("\(sanitizedMessage, privacy: .public)")
        case .error:
            logger?.error("\(sanitizedMessage, privacy: .public)")
        }
    }

    public func recentEntries(limit: Int = 100) -> [LogEntry] {
        Array(buffer.suffix(limit))
    }
}

import OSLog

public extension os.Logger {
    static var audio: os.Logger {
        os.Logger(subsystem: "com.audiorouter", category: "Audio")
    }
    static var engine: os.Logger {
        os.Logger(subsystem: "com.audiorouter", category: "Engine")
    }
}
