//
//  ProgressTracker.swift
//  DroidBridge
//
//  Bridges libmtp's C progress callback into Swift and supports cancellation.
//

import Foundation

/// A small, thread-safe object passed to libmtp as the opaque progress context.
/// The C callback runs on the MTP serial queue; the UI handler is coalesced and
/// delivered on the main queue.
final class ProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var lastDelivery: CFTimeInterval = 0
    private let handler: @Sendable (UInt64, UInt64) -> Void

    init(handler: @escaping @Sendable (UInt64, UInt64) -> Void) {
        self.handler = handler
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    /// Called from the C progress callback. Returning non-zero cancels the transfer.
    func process(sent: UInt64, total: UInt64) -> Int32 {
        if isCancelled { return 1 }

        let now = CFAbsoluteTimeGetCurrent()
        if total > 0 && sent >= total {
            lastDelivery = now
            handler(sent, total)
        } else if now - lastDelivery >= 0.08 {
            lastDelivery = now
            handler(sent, total)
        }
        return 0
    }
}

/// The C trampoline handed to libmtp.
let mtpProgressCallback: @convention(c) (UInt64, UInt64, UnsafeRawPointer?) -> Int32 = { sent, total, context in
    guard let context else { return 0 }
    let tracker = Unmanaged<ProgressTracker>.fromOpaque(context).takeUnretainedValue()
    return tracker.process(sent: sent, total: total)
}
