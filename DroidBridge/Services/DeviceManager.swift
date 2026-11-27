//
//  DeviceManager.swift
//  DroidBridge
//
//  Detects MTP devices, owns the active backend and keeps the UI's device and
//  storage snapshot up to date.
//

import AppKit
import Combine
import Foundation

@MainActor
final class DeviceManager: ObservableObject {
    enum Phase: Equatable {
        case searching
        case connecting
        case connected
    }

    @Published private(set) var phase: Phase = .searching
    @Published private(set) var deviceInfo: MTPDeviceInfo?
    @Published private(set) var storages: [MTPStorage] = []
    @Published private(set) var sessionID = UUID()
    @Published private(set) var lastError: String?
    @Published private(set) var statusMessage = L("正在查找设备…")
    @Published private(set) var androidFileTransferRunning = false
    @Published private(set) var systemCameraServiceRunning = false
    @Published private(set) var isPhotoMode = false
    @Published private(set) var isDemo = false

    private(set) var backend: (any MTPBackend)?

    private var monitorTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var connectingTask: Task<Void, Never>?
    private var isConnecting = false
    private var started = false
    private var lastAndroidFileTransferCheck = Date.distantPast

    var isConnected: Bool {
        phase == .connected && backend != nil
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true

        #if DEBUG
        if ProcessInfo.processInfo.environment["DROIDBRIDGE_DEMO"] == "1" {
            startDemo()
            return
        }
        #endif

        refreshAndroidFileTransferStatus()
        startMonitor()
    }

    func shutdown() {
        monitorTask?.cancel()
        heartbeatTask?.cancel()
        connectingTask?.cancel()
        let oldBackend = backend
        backend = nil
        if let oldBackend {
            Task { await oldBackend.close() }
        }
    }

    private func startMonitor() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.phase == .searching, !self.isConnecting {
                    await self.attemptConnect(userInitiated: false)
                }
                try? await Task.sleep(for: .seconds(2.5))
            }
        }
    }

    // MARK: - Connection

    func dismissError() {
        lastError = nil
    }

    func retry() {
        refreshAndroidFileTransferStatus()
        guard phase != .connected else {
            Task { await refreshStorages() }
            return
        }
        connectingTask?.cancel()
        connectingTask = Task { [weak self] in
            await self?.attemptConnect(userInitiated: true)
        }
    }

    func quitAndroidFileTransferAndRetry() {
        AndroidFileTransferHelper.terminateAll()
        androidFileTransferRunning = false
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.1))
            guard let self else { return }
            self.refreshAndroidFileTransferStatus()
            self.retry()
        }
    }

    func quitSystemCameraServiceAndRetry() {
        SystemCameraHelper.terminateAll()
        systemCameraServiceRunning = false
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self else { return }
            self.systemCameraServiceRunning = SystemCameraHelper.isRunning
            self.retry()
        }
    }

    private func attemptConnect(userInitiated: Bool) async {
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }

        refreshAndroidFileTransferStatusIfNeeded()

        if userInitiated {
            phase = .connecting
            statusMessage = L("正在连接设备…")
        }

        let result = await MTPConnection.openFirstAvailableDevice()

        switch result {
        case .failure(.noDevice):
            if phase != .searching {
                phase = .searching
            }
            isPhotoMode = false
            if userInitiated {
                lastError = nil
            }
            statusMessage = androidFileTransferRunning
                ? L("Android File Transfer 正在运行，可能占用设备")
                : L("正在查找设备…")

        case .failure(let error):
            phase = .searching
            isPhotoMode = false
            statusMessage = L("正在等待 Android 设备…")
            lastError = error.localizedDescription
            refreshAndroidFileTransferStatus()
            systemCameraServiceRunning = SystemCameraHelper.isRunning

        case .success(let connection):
            do {
                let info = try await connection.fetchDeviceInfo()
                let storages = try await connection.fetchStorages()

                guard !storages.isEmpty else {
                    await connection.close()
                    phase = .searching
                    statusMessage = L("正在等待 Android 设备…")
                    lastError = L("设备没有提供可访问的存储。请解锁手机，并选择“文件传输 / MTP”模式。")
                    return
                }

                backend = connection
                deviceInfo = info
                self.storages = storages
                isPhotoMode = connection.isPhotoMode
                sessionID = UUID()
                phase = .connected
                statusMessage = connection.isPhotoMode
                    ? L("已连接（照片模式）")
                    : L("已连接")
                lastError = nil
                systemCameraServiceRunning = false
                NSLog(
                    "DroidBridge connected: %@ (%@), photoMode=%@",
                    info.displayName,
                    info.model,
                    connection.isPhotoMode ? "yes" : "no"
                )
                startHeartbeat()
            } catch {
                await connection.close()
                phase = .searching
                statusMessage = L("正在等待 Android 设备…")
                lastError = L("无法读取设备信息：%@", error.localizedDescription)
            }
        }
    }

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        let session = sessionID
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard let self, self.sessionID == session, self.isConnected else { return }
                guard let backend = self.backend else { return }
                do {
                    let updated = try await backend.fetchStorages()
                    guard self.sessionID == session, self.isConnected else { return }
                    self.storages = updated
                    self.lastError = nil
                } catch {
                    guard self.sessionID == session else { return }
                    NSLog("DroidBridge heartbeat failed: \(error.localizedDescription)")
                    self.handleConnectionLoss(L("设备连接已断开。"))
                    return
                }
            }
        }
    }

    private func handleConnectionLoss(_ message: String?) {
        guard phase == .connected || backend != nil else { return }

        NSLog("DroidBridge connection lost: \(message ?? "no message")")
        heartbeatTask?.cancel()
        heartbeatTask = nil

        let oldBackend = backend
        backend = nil
        deviceInfo = nil
        storages = []
        isPhotoMode = false
        phase = .searching
        statusMessage = L("正在等待 Android 设备…")
        lastError = message ?? L("设备连接已断开。")
        sessionID = UUID()

        if let oldBackend {
            Task { await oldBackend.close() }
        }
    }

    // MARK: - Android File Transfer conflict

    private func refreshAndroidFileTransferStatusIfNeeded() {
        guard Date().timeIntervalSince(lastAndroidFileTransferCheck) > 4 else { return }
        refreshAndroidFileTransferStatus()
    }

    func refreshAndroidFileTransferStatus() {
        lastAndroidFileTransferCheck = Date()
        androidFileTransferRunning = AndroidFileTransferHelper.isRunning
    }

    // MARK: - Storage refresh

    func refreshStorages() async {
        guard let backend, isConnected else { return }
        do {
            let updated = try await backend.fetchStorages()
            guard isConnected else { return }
            storages = updated
        } catch {
            // Failures are handled by the heartbeat or the next device operation.
        }
    }

    // MARK: - Backend operations (with disconnect handling)

    func list(storageID: UInt32, parentID: UInt32) async throws -> [MTPItem] {
        try await perform { backend in
            try await backend.list(storageID: storageID, parentID: parentID)
        }
    }

    /// Thumbnail retrieval is best-effort: unsupported formats and MTP stacks
    /// must not surface errors or trigger a disconnect.
    func thumbnail(for item: MTPItem) async -> Data? {
        guard let backend, isConnected else { return nil }
        do {
            return try await backend.thumbnail(for: item)
        } catch {
            return nil
        }
    }

    /// Slow fallback for images whose PTP/MTP object has no embedded thumbnail.
    /// Downloads a bounded image into a private temporary folder, reads it and
    /// deletes it immediately. User-facing transfers are not involved.
    func thumbnailSourceData(for item: MTPItem) async -> Data? {
        guard let backend,
              isConnected,
              !item.isFolder,
              item.size > 0,
              item.size <= 16 * 1024 * 1024 else {
            return nil
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgeThumbnailSources", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = directory.appendingPathComponent("source")

        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try await backend.download(item: item, to: file, tracker: nil)
            let data = try Data(contentsOf: file)
            try? FileManager.default.removeItem(at: directory)
            return data
        } catch {
            try? FileManager.default.removeItem(at: directory)
            return nil
        }
    }

    func download(item: MTPItem, to url: URL, tracker: ProgressTracker?) async throws {
        try await perform { backend in
            try await backend.download(item: item, to: url, tracker: tracker)
        }
    }

    func upload(
        fileURL: URL,
        destinationName: String,
        location: RemoteLocation,
        tracker: ProgressTracker?
    ) async throws {
        try await perform { backend in
            try await backend.upload(
                fileURL: fileURL,
                destinationName: destinationName,
                location: location,
                tracker: tracker
            )
        }
    }

    func createFolder(name: String, location: RemoteLocation) async throws -> UInt32 {
        try await perform { backend in
            try await backend.createFolder(name: name, location: location)
        }
    }

    func delete(items: [MTPItem]) async throws {
        try await perform { backend in
            try await backend.delete(items: items)
        }
    }

    func rename(itemID: UInt32, newName: String) async throws {
        try await perform { backend in
            try await backend.rename(itemID: itemID, newName: newName)
        }
    }

    private func perform<T: Sendable>(
        _ operation: @escaping @Sendable (any MTPBackend) async throws -> T
    ) async throws -> T {
        guard let backend else { throw MTPError.disconnected }
        do {
            return try await operation(backend)
        } catch {
            handleOperationFailure(error)
            throw error
        }
    }

    private func handleOperationFailure(_ error: Error) {
        if let mtpError = error as? MTPError {
            if mtpError.isDisconnection {
                handleConnectionLoss(nil)
                return
            }
            if mtpError == .cancelled {
                return
            }
        }

        guard isConnected, let backend else { return }
        let session = sessionID

        // Some USB failures surface as generic operation errors. Verify the link
        // after a beat so a permanently unplugged device doesn't leave the UI stuck.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, self.sessionID == session, self.isConnected else { return }
            do {
                try await backend.ping()
            } catch {
                guard self.sessionID == session else { return }
                self.handleConnectionLoss(L("设备连接已断开。"))
            }
        }
    }

    // MARK: - Demo mode

    #if DEBUG
    private func startDemo() {
        isDemo = true
        statusMessage = L("演示模式")
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self else { return }
            let demo = DemoBackend()
            do {
                let info = try await demo.fetchDeviceInfo()
                let storages = try await demo.fetchStorages()
                self.backend = demo
                self.deviceInfo = info
                self.storages = storages
                self.sessionID = UUID()
                self.phase = .connected
                self.statusMessage = L("已连接（演示）")
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }
    #endif
}
