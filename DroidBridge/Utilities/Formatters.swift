//
//  Formatters.swift
//  DroidBridge
//

import Foundation

enum Formatters {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    private static let lock = NSLock()

    static func bytes(_ value: UInt64) -> String {
        lock.lock()
        defer { lock.unlock() }
        let clamped = min(value, UInt64(Int64.max))
        return byteFormatter.string(fromByteCount: Int64(clamped))
    }

    static func date(_ date: Date?) -> String {
        guard let date else { return "—" }
        lock.lock()
        defer { lock.unlock() }
        return dateFormatter.string(from: date)
    }

    static func percentage(_ fraction: Double) -> String {
        let clamped = min(max(fraction, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    static func abbreviatedPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
