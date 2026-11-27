//
//  TransferCenter.swift
//  DroidBridge
//
//  A serialised, observable transfer queue for downloads and uploads.
//

import AppKit
import Combine
import Foundation

@MainActor
final class TransferCenter: ObservableObject {
    enum Payload {
        case download(items: [MTPItem], destination: URL, exactFile: Bool)
        case upload(urls: [URL], location: RemoteLocation)
    }

    @Published private(set) var tasks: [TransferTask] = []
    @Published var isPopoverPresented = false

    private weak var deviceManager: DeviceManager?
    private weak var browser: FileBrowserModel?
    private var workerTask: Task<Void, Never>?
    private let lastDirectoryDefaultsKey = "DroidBridge.LastTransferDirectory"
    private var taskObservers: [UUID: AnyCancellable] = [:]
    private var previewTasksInFlight: Set<String> = []

    private var previewCacheDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DroidBridgePreviews", isDirectory: true)
    }

    init() {
        Self.purgeOldPreviewCache()
    }

    var activeTasks: [TransferTask] {
        tasks.filter { $0.state.isActive }
    }

    var hasActiveTasks: Bool {
        !activeTasks.isEmpty
    }

    var hasUnfinishedFailures: Bool {
        tasks.contains { task in
            if case .failed = task.state { return true }
            return false
        }
    }

    var overallFraction: Double {
        activeTasks.first?.fraction ?? 0
    }

    func configure(deviceManager: DeviceManager, browser: FileBrowserModel) {
        self.deviceManager = deviceManager
        self.browser = browser
    }

    // MARK: - Prompting

    func promptDownload(items: [MTPItem]) {
        guard !items.isEmpty, deviceManager?.isConnected == true else { return }

        if items.count == 1, let item = items.first, !item.isFolder {
            let panel = NSSavePanel()
            panel.title = L("下载文件")
            panel.prompt = L("下载")
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            panel.nameFieldStringValue = Self.sanitizeLocalName(item.name)
            panel.directoryURL = lastDirectory

            guard panel.runModal() == .OK, let url = panel.url else { return }
            rememberDirectory(url.deletingLastPathComponent())
            enqueueDownload(items: items, destination: url, exactFile: true, completion: nil)
            return
        }

        let panel = NSOpenPanel()
        panel.title = L("选择下载位置")
        panel.prompt = L("选择")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = lastDirectory

        guard panel.runModal() == .OK, let url = panel.url else { return }
        rememberDirectory(url)
        enqueueDownload(items: items, destination: url, exactFile: false, completion: nil)
    }

    func promptUpload(to location: RemoteLocation) {
        guard deviceManager?.isConnected == true, deviceManager?.isPhotoMode != true else { return }

        let panel = NSOpenPanel()
        panel.title = L("选择要上传的文件")
        panel.prompt = L("上传")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.directoryURL = lastDirectory

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        if let first = panel.urls.first {
            rememberDirectory(first.hasDirectoryPath ? first : first.deletingLastPathComponent())
        }
        enqueueUpload(urls: panel.urls, location: location)
    }

    func uploadDropped(urls: [URL], to location: RemoteLocation) {
        guard !urls.isEmpty,
              deviceManager?.isConnected == true,
              deviceManager?.isPhotoMode != true else {
            return
        }
        enqueueUpload(urls: urls, location: location)
    }

    /// Used by the file-promise drag source in the AppKit table.
    func downloadForPromise(item: MTPItem, to url: URL, completion: @escaping (Error?) -> Void) {
        guard deviceManager?.isConnected == true else {
            completion(MTPError.disconnected)
            return
        }
        guard !item.isFolder else {
            completion(MTPError.operationFailed(L("无法直接拖出文件夹，请使用“下载”按钮。")))
            return
        }
        enqueueDownload(items: [item], destination: url, exactFile: true, completion: completion)
    }

    /// Downloads a remote file into a local preview cache and opens it with the
    /// default macOS application (Preview, QuickTime Player, Pages, …).
    func preview(item: MTPItem) {
        guard let deviceManager, deviceManager.isConnected else { return }

        let session = deviceManager.sessionID.uuidString
        let stamp = item.modificationDate.map { String(Int($0.timeIntervalSince1970)) } ?? "0"
        let key = "\(session)/\(item.id)-\(stamp)-\(item.size)"
        let directory = previewCacheDirectory.appendingPathComponent(key, isDirectory: true)
        let destination = directory.appendingPathComponent(Self.sanitizeLocalName(item.name))

        if FileManager.default.fileExists(atPath: destination.path) {
            openPreview(at: destination, item: item)
            return
        }

        guard !previewTasksInFlight.contains(key) else { return }
        previewTasksInFlight.insert(key)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        enqueueDownload(
            items: [item],
            destination: destination,
            exactFile: true,
            completion: { [weak self] error in
                guard let self else { return }
                self.previewTasksInFlight.remove(key)
                if let error {
                    NSLog("DroidBridge preview failed: \(error.localizedDescription)")
                    self.browser?.errorMessage = L("无法打开“%@”：%@", item.name, error.localizedDescription)
                } else {
                    self.openPreview(at: destination, item: item)
                }
            },
            detailOverride: L("正在打开…")
        )
    }

    private func openPreview(at url: URL, item: MTPItem) {
        // MTP sources can carry odd permission bits; downloaded documents
        // should never be executable in the preview cache.
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: url.path
        )

        let opened = NSWorkspace.shared.open(url)
        NSLog("DroidBridge preview open \(opened ? "succeeded" : "failed"): \(url.path)")
        if !opened {
            browser?.errorMessage = L("已下载“%@”，但没有可打开此类型文件的应用。", item.name)
        }
    }

    private static func purgeOldPreviewCache() {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("DroidBridgePreviews", isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else {
            return
        }

        let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
        for entry in entries {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))
                .flatMap(\.contentModificationDate) ?? .distantPast
            if modified < cutoff {
                try? fileManager.removeItem(at: entry)
            }
        }
    }

    // MARK: - Enqueueing

    private func enqueueDownload(
        items: [MTPItem],
        destination: URL,
        exactFile: Bool,
        completion: ((Error?) -> Void)?,
        detailOverride: String? = nil
    ) {
        let title: String
        if items.count == 1, let only = items.first {
            title = only.name
        } else {
            title = L("%ld 个项目", items.count)
        }

        let detail: String
        if let detailOverride {
            detail = detailOverride
        } else if exactFile, items.count == 1 {
            let folderName = destination.deletingLastPathComponent().lastPathComponent
            detail = L("保存到 %@", folderName.isEmpty ? L("所选位置") : folderName)
        } else {
            let folderName = destination.lastPathComponent
            detail = L("保存到 %@", folderName.isEmpty ? L("所选位置") : folderName)
        }

        let task = TransferTask(
            kind: .download,
            title: title,
            detail: detail,
            destination: destination,
            payload: .download(items: items, destination: destination, exactFile: exactFile),
            completion: completion
        )
        append(task)
    }

    private func enqueueUpload(urls: [URL], location: RemoteLocation) {
        let title: String
        if urls.count == 1, let only = urls.first {
            title = only.lastPathComponent
        } else {
            title = L("%ld 个项目", urls.count)
        }

        let detail = browser?.path.map(\.name).joined(separator: " / ") ?? L("Android 设备")
        let task = TransferTask(
            kind: .upload,
            title: title,
            detail: detail,
            destination: nil,
            payload: .upload(urls: urls, location: location),
            completion: nil
        )
        append(task)
    }

    private func append(_ task: TransferTask) {
        taskObservers[task.id] = task.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        tasks.append(task)

        // Keep a little history, but don't grow without bound.
        let finished = tasks.filter { $0.state.isFinished }
        if finished.count > 40 {
            let overflow = finished.count - 40
            let idsToRemove = Set(finished.prefix(overflow).map(\.id))
            tasks.removeAll { idsToRemove.contains($0.id) && $0.state.isFinished }
        }

        pruneTaskObservers()
        pump()
    }

    private func pruneTaskObservers() {
        let liveIDs = Set(tasks.map(\.id))
        taskObservers = taskObservers.filter { liveIDs.contains($0.key) }
    }

    func cancel(_ task: TransferTask) {
        guard task.state.isActive else { return }
        task.requestCancel()
        if case .cancelled = task.state {
            let completion = task.takeCompletion()
            completion?(MTPError.cancelled)
        }
    }

    func clearFinished() {
        tasks.removeAll { $0.state.isFinished }
        pruneTaskObservers()
    }

    // MARK: - Worker

    private func pump() {
        guard workerTask == nil else { return }
        workerTask = Task { [weak self] in
            guard let self else { return }
            while let next = self.tasks.first(where: { $0.state == .queued }) {
                await self.execute(next)
            }
            self.workerTask = nil
        }
    }

    private func execute(_ task: TransferTask) async {
        guard task.state == .queued else { return }
        task.begin()

        var uploadLocation: RemoteLocation?
        if case let .upload(_, location) = task.payload {
            uploadLocation = location
        }

        do {
            switch task.payload {
            case let .download(items, destination, exactFile):
                try await performDownload(
                    task: task,
                    items: items,
                    destination: destination,
                    exactFile: exactFile
                )
            case let .upload(urls, location):
                try await performUpload(task: task, urls: urls, location: location)
            }

            if task.isCancelRequested {
                task.markCancelled()
                finish(task, error: MTPError.cancelled)
            } else {
                task.markCompleted()
                finish(task, error: nil)
            }
        } catch is CancellationError {
            task.markCancelled()
            finish(task, error: MTPError.cancelled)
        } catch let error as MTPError where error == .cancelled {
            task.markCancelled()
            finish(task, error: error)
        } catch {
            task.markFailed(error.localizedDescription)
            finish(task, error: error)
        }

        // Even a failed or cancelled upload may have created folders or files,
        // so refresh the list rather than leaving stale content on screen.
        if let uploadLocation, let deviceManager, deviceManager.isConnected {
            await deviceManager.refreshStorages()
            browser?.refreshAfterExternalChange(in: uploadLocation)
        }
    }

    private func finish(_ task: TransferTask, error: Error?) {
        task.currentTracker = nil
        let completion = task.takeCompletion()
        completion?(error)
    }

    // MARK: - Download execution

    private struct PlannedDownload {
        let item: MTPItem
        let destination: URL
    }

    private func performDownload(
        task: TransferTask,
        items: [MTPItem],
        destination: URL,
        exactFile: Bool
    ) async throws {
        guard let deviceManager else { throw MTPError.disconnected }

        task.setStatus(L("正在准备下载…"))
        let (plans, totalBytes) = try await planDownloads(
            task: task,
            items: items,
            destination: destination,
            exactFile: exactFile
        )

        guard !plans.isEmpty else {
            if task.isCancelRequested { throw MTPError.cancelled }
            throw MTPError.operationFailed(L("没有可下载的文件。"))
        }

        let meter = AggregateProgressMeter(
            task: task,
            totalBytes: totalBytes,
            totalFiles: plans.count
        )
        task.updateProgress(completed: 0, total: totalBytes)

        for (index, plan) in plans.enumerated() {
            if task.isCancelRequested { throw MTPError.cancelled }

            try FileManager.default.createDirectory(
                at: plan.destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            task.setStatus(L("正在下载 %ld/%ld · %@", index + 1, plans.count, plan.item.name))
            let tracker = meter.makeTracker(fileSize: plan.item.size)
            task.currentTracker = tracker
            defer { task.currentTracker = nil }

            try await deviceManager.download(
                item: plan.item,
                to: plan.destination,
                tracker: tracker
            )

            let actualSize = (try? FileManager.default.attributesOfItem(
                atPath: plan.destination.path
            )[.size] as? NSNumber)?.uint64Value
            meter.fileFinished(bytes: max(plan.item.size, actualSize ?? 0))
        }

        task.updateProgress(completed: totalBytes, total: totalBytes)
        task.updateFraction(1)
        task.setStatus(L("下载完成"))
    }

    private func planDownloads(
        task: TransferTask,
        items: [MTPItem],
        destination: URL,
        exactFile: Bool
    ) async throws -> ([PlannedDownload], UInt64) {
        guard let deviceManager else { throw MTPError.disconnected }

        if exactFile, items.count == 1, let item = items.first, !item.isFolder {
            return ([PlannedDownload(item: item, destination: destination)], item.size)
        }

        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        var plans: [PlannedDownload] = []
        var totalBytes: UInt64 = 0
        var usedPaths = Set<String>()

        func uniqueDestination(named rawName: String, in directory: URL) -> URL {
            let name = Self.sanitizeLocalName(rawName)
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            var candidate = name
            var counter = 2

            while true {
                let url = directory.appendingPathComponent(candidate)
                if !FileManager.default.fileExists(atPath: url.path), !usedPaths.contains(url.path) {
                    usedPaths.insert(url.path)
                    return url
                }
                candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
                counter += 1
            }
        }

        func collect(item: MTPItem, into directory: URL) async throws {
            if task.isCancelRequested { throw MTPError.cancelled }

            // Photo mode exposes hidden cache entries; don't drag those along
            // when downloading a whole folder.
            if deviceManager.isPhotoMode && item.name.hasPrefix(".") {
                return
            }

            if item.isFolder {
                let folderURL = uniqueDestination(named: item.name, in: directory)
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                let children = try await deviceManager.list(
                    storageID: item.storageID,
                    parentID: item.id
                )
                for child in children {
                    try await collect(item: child, into: folderURL)
                }
            } else {
                let fileURL = uniqueDestination(named: item.name, in: directory)
                plans.append(PlannedDownload(item: item, destination: fileURL))
                let (sum, overflow) = totalBytes.addingReportingOverflow(item.size)
                totalBytes = overflow ? UInt64.max : sum
            }
        }

        for item in items {
            try await collect(item: item, into: destination)
        }

        return (plans, totalBytes)
    }

    // MARK: - Upload execution

    private final class UploadDirectory {
        let name: String
        let url: URL
        var files: [URL] = []
        var subdirectories: [UploadDirectory] = []

        init(name: String, url: URL) {
            self.name = name
            self.url = url
        }
    }

    private struct UploadPlan {
        var files: [URL] = []
        var directories: [UploadDirectory] = []
        var totalBytes: UInt64 = 0
        var totalFiles: Int = 0
    }

    private func performUpload(
        task: TransferTask,
        urls: [URL],
        location: RemoteLocation
    ) async throws {
        guard let deviceManager else { throw MTPError.disconnected }
        guard !deviceManager.isPhotoMode else {
            throw MTPError.operationFailed(L("照片传输模式为只读，不支持上传。"))
        }

        task.setStatus(L("正在准备上传…"))
        var plan = UploadPlan()

        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                continue
            }
            if isDirectory.boolValue {
                let node = try scanDirectory(url, plan: &plan)
                plan.directories.append(node)
            } else {
                plan.files.append(url)
                plan.totalFiles += 1
                plan.totalBytes += Self.fileSize(url)
            }
        }

        guard plan.totalFiles > 0 || !plan.directories.isEmpty else {
            throw MTPError.operationFailed(L("没有可上传的文件。"))
        }

        let meter = AggregateProgressMeter(
            task: task,
            totalBytes: plan.totalBytes,
            totalFiles: plan.totalFiles
        )
        task.updateProgress(completed: 0, total: plan.totalBytes)

        var index = 0
        for file in plan.files {
            if task.isCancelRequested { throw MTPError.cancelled }
            index += 1
            try await uploadFile(
                file,
                to: location,
                task: task,
                meter: meter,
                index: index,
                total: plan.totalFiles
            )
        }

        for directory in plan.directories {
            if task.isCancelRequested { throw MTPError.cancelled }
            try await uploadDirectory(
                directory,
                to: location,
                task: task,
                deviceManager: deviceManager,
                meter: meter,
                index: &index,
                total: plan.totalFiles
            )
        }

        task.updateFraction(1)
        task.setStatus(L("上传完成"))
    }

    private func scanDirectory(_ url: URL, plan: inout UploadPlan) throws -> UploadDirectory {
        let node = UploadDirectory(name: url.lastPathComponent, url: url)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        let entries = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: []
        )

        for entry in entries {
            let name = entry.lastPathComponent
            if Self.shouldSkipLocalEntry(name) { continue }

            let values = try? entry.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { continue }

            if values?.isDirectory == true {
                node.subdirectories.append(try scanDirectory(entry, plan: &plan))
            } else if values?.isRegularFile == true {
                node.files.append(entry)
                plan.totalFiles += 1
                plan.totalBytes += Self.fileSize(entry)
            }
        }

        return node
    }

    private func uploadDirectory(
        _ directory: UploadDirectory,
        to parent: RemoteLocation,
        task: TransferTask,
        deviceManager: DeviceManager,
        meter: AggregateProgressMeter,
        index: inout Int,
        total: Int
    ) async throws {
        if task.isCancelRequested { throw MTPError.cancelled }

        let children = try await deviceManager.list(
            storageID: parent.storageID,
            parentID: parent.folderID
        )

        let destinationLocation: RemoteLocation
        if let existing = children.first(where: { $0.isFolder && $0.name == directory.name }) {
            destinationLocation = RemoteLocation(storageID: parent.storageID, folderID: existing.id)
        } else {
            let newID = try await deviceManager.createFolder(
                name: directory.name,
                location: parent
            )
            destinationLocation = RemoteLocation(storageID: parent.storageID, folderID: newID)
        }

        for file in directory.files {
            if task.isCancelRequested { throw MTPError.cancelled }
            index += 1
            try await uploadFile(
                file,
                to: destinationLocation,
                task: task,
                meter: meter,
                index: index,
                total: total
            )
        }

        for subdirectory in directory.subdirectories {
            if task.isCancelRequested { throw MTPError.cancelled }
            try await uploadDirectory(
                subdirectory,
                to: destinationLocation,
                task: task,
                deviceManager: deviceManager,
                meter: meter,
                index: &index,
                total: total
            )
        }
    }

    private func uploadFile(
        _ file: URL,
        to location: RemoteLocation,
        task: TransferTask,
        meter: AggregateProgressMeter,
        index: Int,
        total: Int
    ) async throws {
        guard let deviceManager else { throw MTPError.disconnected }

        let size = Self.fileSize(file)
        task.setStatus(L("正在上传 %ld/%ld · %@", index, total, file.lastPathComponent))
        let tracker = meter.makeTracker(fileSize: size)
        task.currentTracker = tracker
        defer { task.currentTracker = nil }

        try await deviceManager.upload(
            fileURL: file,
            destinationName: file.lastPathComponent,
            location: location,
            tracker: tracker
        )

        meter.fileFinished(bytes: size)
    }

    // MARK: - Helpers

    private var lastDirectory: URL {
        if let path = UserDefaults.standard.string(forKey: lastDirectoryDefaultsKey) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    private func rememberDirectory(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: lastDirectoryDefaultsKey)
    }

    private static func fileSize(_ url: URL) -> UInt64 {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return 0
        }
        return UInt64(max(size, 0))
    }

    private static func sanitizeLocalName(_ name: String) -> String {
        var result = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if result.isEmpty || result == "." || result == ".." {
            result = L("未命名项目")
        }
        return result
    }

    private static func shouldSkipLocalEntry(_ name: String) -> Bool {
        name == ".DS_Store"
            || name.hasPrefix("._")
            || name == ".Spotlight-V100"
            || name == ".Trashes"
            || name == ".fseventsd"
            || name == ".TemporaryItems"
    }
}

// MARK: - Aggregate progress meter

/// Thread-safe by design: libmtp calls the progress trampoline on its own queue,
/// while the UI state is only touched on the main actor.
final class AggregateProgressMeter: @unchecked Sendable {
    private let lock = NSLock()
    private let task: TransferTask
    private let totalBytes: UInt64
    private let totalFiles: Int
    private var completedBytes: UInt64 = 0
    private var completedFiles: Int = 0

    init(task: TransferTask, totalBytes: UInt64, totalFiles: Int) {
        self.task = task
        self.totalBytes = totalBytes
        self.totalFiles = totalFiles
    }

    func makeTracker(fileSize: UInt64) -> ProgressTracker {
        let task = self.task
        let meter = self

        return ProgressTracker { sent, reportedTotal in
            let snapshot = meter.snapshot()
            let fileTotal = reportedTotal > 0 ? reportedTotal : fileSize
            let clampedSent = fileTotal > 0 ? min(sent, fileTotal) : sent
            let overall = snapshot.totalBytes > 0
                ? min(snapshot.completedBytes + clampedSent, snapshot.totalBytes)
                : 0

            Task { @MainActor in
                if snapshot.totalBytes > 0 {
                    task.updateProgress(completed: overall, total: snapshot.totalBytes)
                }
            }
        }
    }

    func fileFinished(bytes: UInt64) {
        lock.lock()
        completedBytes += bytes
        completedFiles += 1
        let bytes = completedBytes
        let files = completedFiles
        lock.unlock()

        let fraction: Double
        if totalBytes > 0 {
            fraction = min(Double(bytes) / Double(totalBytes), 1)
        } else if totalFiles > 0 {
            fraction = min(Double(files) / Double(totalFiles), 1)
        } else {
            fraction = 1
        }

        let task = self.task
        let total = totalBytes
        Task { @MainActor in
            task.updateProgress(completed: bytes, total: total)
            task.updateFraction(fraction)
        }
    }

    private func snapshot() -> (completedBytes: UInt64, totalBytes: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        return (completedBytes, totalBytes)
    }
}

// MARK: - Transfer task

@MainActor
final class TransferTask: ObservableObject, Identifiable {
    enum Kind {
        case download
        case upload

        var label: String {
            switch self {
            case .download: return L("下载")
            case .upload: return L("上传")
            }
        }

        var iconName: String {
            switch self {
            case .download: return "arrow.down.circle.fill"
            case .upload: return "arrow.up.circle.fill"
            }
        }
    }

    enum State: Equatable {
        case queued
        case running
        case completed
        case cancelled
        case failed(String)

        var isActive: Bool {
            switch self {
            case .queued, .running: return true
            default: return false
            }
        }

        var isFinished: Bool {
            !isActive
        }
    }

    let id = UUID()
    let kind: Kind
    let title: String
    let detail: String
    let destination: URL?
    let payload: TransferCenter.Payload

    @Published private(set) var state: State = .queued
    @Published private(set) var fraction: Double = 0
    @Published private(set) var completedBytes: UInt64 = 0
    @Published private(set) var totalBytes: UInt64 = 0
    @Published private(set) var statusDetail = L("等待传输")

    fileprivate var currentTracker: ProgressTracker?
    private(set) var isCancelRequested = false
    private var completion: ((Error?) -> Void)?

    init(
        kind: Kind,
        title: String,
        detail: String,
        destination: URL?,
        payload: TransferCenter.Payload,
        completion: ((Error?) -> Void)?
    ) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.destination = destination
        self.payload = payload
        self.completion = completion
    }

    func begin() {
        state = .running
        statusDetail = L("正在准备…")
    }

    func requestCancel() {
        isCancelRequested = true
        currentTracker?.cancel()
        if state == .queued {
            state = .cancelled
            statusDetail = L("已取消")
        } else if state == .running {
            statusDetail = L("正在取消…")
        }
    }

    func markCompleted() {
        state = .completed
        fraction = 1
        statusDetail = L("已完成")
    }

    func markCancelled() {
        state = .cancelled
        statusDetail = L("已取消")
    }

    func markFailed(_ message: String) {
        state = .failed(message)
        statusDetail = message
    }

    func setStatus(_ text: String) {
        guard state == .running else { return }
        statusDetail = text
    }

    func updateProgress(completed: UInt64, total: UInt64) {
        completedBytes = max(completedBytes, completed)
        if total > 0 {
            totalBytes = total
            fraction = max(fraction, min(Double(completedBytes) / Double(total), 1))
        }
    }

    func updateFraction(_ value: Double) {
        fraction = max(fraction, min(max(value, 0), 1))
    }

    func takeCompletion() -> ((Error?) -> Void)? {
        defer { completion = nil }
        return completion
    }
}
