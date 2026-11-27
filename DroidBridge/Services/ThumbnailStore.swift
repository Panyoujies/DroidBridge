//
//  ThumbnailStore.swift
//  DroidBridge
//
//  Asynchronous, best-effort image thumbnails for the icon grid.
//

import AppKit
import Combine
import Foundation

/// Loads and caches device-provided image thumbnails. Thumbnail requests share
/// the MTP serial queue with browsing and transfers, so they are debounced,
/// deduplicated and limited to a couple of concurrent device calls.
@MainActor
final class ThumbnailStore: ObservableObject {
    private struct Key: Hashable {
        let storageID: UInt32
        let itemID: UInt32
        let size: UInt64
        let modificationStamp: Int
    }

    private actor Gate {
        private var permits: Int
        private var waiters: [CheckedContinuation<Void, Never>] = []

        init(permits: Int) {
            self.permits = permits
        }

        func acquire() async {
            if permits > 0 {
                permits -= 1
                return
            }
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }

        func release() {
            if waiters.isEmpty {
                permits += 1
            } else {
                waiters.removeFirst().resume()
            }
        }
    }

    private weak var deviceManager: DeviceManager?
    private let gate = Gate(permits: 2)
    private let maxCachedImages = 240
    private var cache: [Key: NSImage] = [:]
    private var cacheOrder: [Key] = []
    private var failed: Set<Key> = []
    private var tasks: [Key: Task<Void, Never>] = [:]
    private var generation = 0
    private var fallbackCount = 0
    private var deviceThumbnailSuccesses = 0
    private var deviceThumbnailFailures = 0
    private let maxFallbackCount = 12

    func configure(deviceManager: DeviceManager) {
        self.deviceManager = deviceManager
    }

    /// Clears all work when a new device session starts.
    func reset() {
        generation += 1
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        cache.removeAll()
        cacheOrder.removeAll()
        failed.removeAll()
        fallbackCount = 0
        deviceThumbnailSuccesses = 0
        deviceThumbnailFailures = 0
    }

    /// Cancels queued work when navigating away, but keeps completed thumbnails.
    func cancelPending() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
    }

    func cachedImage(for item: MTPItem) -> NSImage? {
        guard Self.canHaveThumbnail(item) else { return nil }
        let itemKey = key(for: item)
        guard let image = cache[itemKey] else { return nil }
        touch(itemKey)
        return image
    }

    func image(for item: MTPItem) async -> NSImage? {
        guard Self.canHaveThumbnail(item) else { return nil }

        let itemKey = key(for: item)
        if let image = cache[itemKey] {
            touch(itemKey)
            return image
        }
        if failed.contains(itemKey) { return nil }
        if let existing = tasks[itemKey] {
            await existing.value
            return cache[itemKey]
        }
        guard let deviceManager, deviceManager.isConnected else { return nil }

        let currentGeneration = generation
        let gate = self.gate
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }

            // Avoid firing a request for cells that only flash on screen while
            // the user is scrolling quickly.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled,
                  self.generation == currentGeneration else {
                return
            }

            await gate.acquire()
            if Task.isCancelled || self.generation != currentGeneration {
                await gate.release()
                return
            }

            let deviceData = await deviceManager.thumbnail(for: item)
            guard !Task.isCancelled,
                  self.generation == currentGeneration else {
                await gate.release()
                return
            }

            var data = deviceData
            if data != nil {
                self.deviceThumbnailSuccesses += 1
            } else {
                self.deviceThumbnailFailures += 1
                if self.canUseFallback {
                    self.fallbackCount += 1
                    #if DEBUG
                    NSLog("DroidBridge thumbnail fallback: \(item.name) size=\(item.size)")
                    #endif
                    data = await deviceManager.thumbnailSourceData(for: item)
                }
            }
            await gate.release()

            guard !Task.isCancelled,
                  self.generation == currentGeneration else {
                return
            }

            guard let data else {
                #if DEBUG
                NSLog("DroidBridge thumbnail unavailable: \(item.name) size=\(item.size)")
                #endif
                if self.generation == currentGeneration {
                    self.failed.insert(itemKey)
                    self.tasks.removeValue(forKey: itemKey)
                }
                return
            }

            guard let image = Self.makeThumbnail(from: data) else {
                #if DEBUG
                NSLog("DroidBridge thumbnail decode failed: \(item.name) bytes=\(data.count)")
                #endif
                if self.generation == currentGeneration {
                    self.failed.insert(itemKey)
                    self.tasks.removeValue(forKey: itemKey)
                }
                return
            }

            if self.generation == currentGeneration {
                self.store(image, for: itemKey)
                self.tasks.removeValue(forKey: itemKey)
            }
        }
        tasks[itemKey] = task
        await task.value
        return cache[itemKey]
    }

    static func canHaveThumbnail(_ item: MTPItem) -> Bool {
        guard !item.isFolder else { return false }
        return thumbnailExtensions.contains(item.fileExtension)
    }

    private var canUseFallback: Bool {
        guard fallbackCount < maxFallbackCount else { return false }
        // If the device has supplied no thumbnails at all, downloading a few
        // originals is still useful, but an MTP stack that rejects every
        // thumbnail request should not trigger a folder-wide download.
        return deviceThumbnailSuccesses > 0 || deviceThumbnailFailures <= 3
    }

    private static let thumbnailExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "gif", "bmp", "tif", "tiff",
        "heic", "heif", "webp", "avif"
    ]

    private func key(for item: MTPItem) -> Key {
        Key(
            storageID: item.storageID,
            itemID: item.id,
            size: item.size,
            modificationStamp: item.modificationDate.map {
                Int($0.timeIntervalSince1970)
            } ?? 0
        )
    }

    private func touch(_ key: Key) {
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
    }

    private func store(_ image: NSImage, for key: Key) {
        cache[key] = image
        touch(key)
        while cacheOrder.count > maxCachedImages {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private static func makeThumbnail(from data: Data) -> NSImage? {
        guard let source = NSImage(data: data) else { return nil }
        let sourceSize = source.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }

        // The grid draws into a 64 pt well; 160 px keeps it sharp on Retina
        // while keeping the decoded cache comfortably small.
        let maxSide: CGFloat = 160
        let scale = min(1, maxSide / max(sourceSize.width, sourceSize.height))
        let targetSize = NSSize(
            width: max(1, (sourceSize.width * scale).rounded()),
            height: max(1, (sourceSize.height * scale).rounded())
        )

        let result = NSImage(size: targetSize)
        result.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: .zero,
            operation: .copy,
            fraction: 1
        )
        result.unlockFocus()
        return result
    }
}
