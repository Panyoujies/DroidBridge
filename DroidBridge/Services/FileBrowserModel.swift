//
//  FileBrowserModel.swift
//  DroidBridge
//
//  Folder navigation, sorting, selection and mutations for the file browser.
//

import Foundation
import Combine

@MainActor
final class FileBrowserModel: ObservableObject {
    struct PathComponent: Identifiable, Hashable, Sendable {
        let id: UInt32
        let name: String
    }

    private struct FolderKey: Hashable {
        let storageID: UInt32
        let folderID: UInt32
    }

    @Published private(set) var items: [MTPItem] = []
    @Published var selection: Set<UInt32> = []
    @Published var searchText = ""

    @Published private(set) var path: [PathComponent] = []
    @Published private(set) var storageID: UInt32?
    @Published private(set) var storageName = ""

    @Published private(set) var isLoading = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var isMutating = false

    @Published var errorMessage: String?

    @Published private(set) var sortField: FileSortField = .name
    @Published private(set) var sortAscending = true

    @Published var wantsNewFolder = false
    @Published var itemPendingRename: MTPItem?
    @Published var pendingDeletion: [MTPItem]?

    private weak var deviceManager: DeviceManager?
    private weak var transferCenter: TransferCenter?

    private var cache: [FolderKey: [MTPItem]] = [:]
    private var loadTask: Task<Void, Never>?
    private var generation = 0
    private var lastDropSignature: String?
    private var lastDropTime = Date.distantPast

    // MARK: - Wiring

    func configure(deviceManager: DeviceManager, transferCenter: TransferCenter) {
        self.deviceManager = deviceManager
        self.transferCenter = transferCenter
    }

    /// Called initially and whenever a new device session starts.
    func deviceDidChange() {
        loadTask?.cancel()
        generation += 1
        cache.removeAll()
        items = []
        selection = []
        searchText = ""
        errorMessage = nil
        path = []
        storageID = nil
        storageName = ""
        isLoading = false
        isRefreshing = false
        isMutating = false
        wantsNewFolder = false
        itemPendingRename = nil
        pendingDeletion = nil

        guard let deviceManager, deviceManager.isConnected else { return }
        if let first = deviceManager.storages.first {
            openStorage(first, force: true)
        }
    }

    func storagesDidChange() {
        guard let deviceManager else { return }
        guard let currentID = storageID else { return }
        guard let storage = deviceManager.storages.first(where: { $0.id == currentID }) else {
            // The selected volume was removed.
            deviceDidChange()
            return
        }
        storageName = storage.name
        if let root = path.first, root.id == MTPItem.rootID {
            path[0] = PathComponent(id: MTPItem.rootID, name: storage.name)
        }
    }

    // MARK: - Derived state

    var currentLocation: RemoteLocation? {
        guard let storageID, let last = path.last else { return nil }
        return RemoteLocation(storageID: storageID, folderID: last.id)
    }

    var currentFolderName: String {
        path.last?.name ?? ""
    }

    var canGoUp: Bool {
        path.count > 1
    }

    var selectedItems: [MTPItem] {
        items.filter { selection.contains($0.id) }
    }

    var visibleItems: [MTPItem] {
        var result = items

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }

        result.sort(by: isOrderedBefore)

        return result
    }

    /// A strict, stable ordering with folders first and a unique tie-breaker.
    private func isOrderedBefore(_ lhs: MTPItem, _ rhs: MTPItem) -> Bool {
        if lhs.isFolder != rhs.isFolder {
            return lhs.isFolder
        }

        let tieBreak = lhs.id < rhs.id

        switch sortField {
        case .name:
            let comparison = lhs.name.localizedStandardCompare(rhs.name)
            if comparison == .orderedSame { return tieBreak }
            return sortAscending
                ? comparison == .orderedAscending
                : comparison == .orderedDescending

        case .size:
            if lhs.size == rhs.size { return tieBreak }
            return sortAscending ? lhs.size < rhs.size : lhs.size > rhs.size

        case .dateModified:
            switch (lhs.modificationDate, rhs.modificationDate) {
            case let (left?, right?):
                if left == right { return tieBreak }
                return sortAscending ? left < right : left > right
            case (nil, nil):
                return tieBreak
            case (nil, _?):
                return false // Undated items stay last.
            case (_?, nil):
                return true
            }
        }
    }

    var totalItemCount: Int {
        items.count
    }

    var totalFileSize: UInt64 {
        items.reduce(0) { $0 + $1.size }
    }

    var statusSummary: String {
        let folders = items.filter(\.isFolder).count
        let files = items.count - folders
        if folders == 0 && files == 0 {
            return L("空文件夹")
        }
        if folders > 0 && files > 0 {
            return L("%ld 个文件夹，%ld 个文件", folders, files)
        }
        if folders > 0 {
            return L("%ld 个文件夹", folders)
        }
        return L("%ld 个文件", files)
    }

    var selectedSize: UInt64 {
        selectedItems.reduce(0) { $0 + $1.size }
    }

    // MARK: - Navigation

    func openStorage(_ storage: MTPStorage, force: Bool = false) {
        guard force || storageID != storage.id || path.isEmpty else { return }
        storageID = storage.id
        storageName = storage.name
        path = [PathComponent(id: MTPItem.rootID, name: storage.name)]
        selection = []
        searchText = ""
        errorMessage = nil
        load(folderID: MTPItem.rootID, preserveItems: false, forceRefresh: false)
    }

    func openFolder(_ item: MTPItem) {
        guard item.isFolder, isConnected else { return }
        path.append(PathComponent(id: item.id, name: item.name))
        selection = []
        searchText = ""
        errorMessage = nil
        load(folderID: item.id, preserveItems: false, forceRefresh: false)
    }

    func openPathComponent(at index: Int) {
        guard index >= 0, index < path.count - 1 else { return }
        guard isConnected else { return }
        path = Array(path.prefix(index + 1))
        selection = []
        searchText = ""
        errorMessage = nil
        if let component = path.last {
            load(folderID: component.id, preserveItems: false, forceRefresh: false)
        }
    }

    func goUp() {
        guard canGoUp, isConnected else { return }
        path.removeLast()
        selection = []
        searchText = ""
        errorMessage = nil
        if let component = path.last {
            load(folderID: component.id, preserveItems: false, forceRefresh: false)
        }
    }

    func openItem(_ item: MTPItem) {
        if item.isFolder {
            openFolder(item)
        } else {
            transferCenter?.preview(item: item)
        }
    }

    func reload() {
        guard let location = currentLocation, isConnected else { return }
        errorMessage = nil
        load(folderID: location.folderID, preserveItems: true, forceRefresh: true)
    }

    private var isConnected: Bool {
        deviceManager?.isConnected == true
    }

    var isPhotoMode: Bool {
        deviceManager?.isPhotoMode == true
    }

    private func load(folderID: UInt32, preserveItems: Bool, forceRefresh: Bool) {
        guard let storageID, let deviceManager else { return }

        let key = FolderKey(storageID: storageID, folderID: folderID)
        generation += 1
        let currentGeneration = generation
        loadTask?.cancel()

        let cached = forceRefresh ? nil : cache[key]
        if let cached {
            items = cached
        } else if !preserveItems {
            items = []
        }

        if items.isEmpty {
            isLoading = true
            isRefreshing = false
        } else {
            isLoading = false
            isRefreshing = true
        }

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await deviceManager.list(storageID: storageID, parentID: folderID)
                guard !Task.isCancelled, self.generation == currentGeneration else { return }

                // PTP photo mode exposes hidden cache/thumbnail entries on some
                // phones. Keep the browser focused on user-visible media.
                let displayed = self.isPhotoMode
                    ? fetched.filter { !$0.name.hasPrefix(".") }
                    : fetched

                self.cache[key] = displayed
                self.items = displayed
                self.selection = self.selection.intersection(Set(displayed.map(\.id)))
                self.errorMessage = nil
                #if DEBUG
                self.maybeRunDemoTransfer()
                #endif
            } catch is CancellationError {
                return
            } catch {
                guard self.generation == currentGeneration else { return }
                self.errorMessage = error.localizedDescription
            }

            if self.generation == currentGeneration {
                self.isLoading = false
                self.isRefreshing = false
            }
        }
    }

    // MARK: - Sorting & filtering

    func setSort(field: FileSortField, ascending: Bool) {
        sortField = field
        sortAscending = ascending
    }

    func pruneSelectionToVisible() {
        let visibleIDs = Set(visibleItems.map(\.id))
        selection = selection.intersection(visibleIDs)
    }

    // MARK: - Mutations

    func requestDeleteSelection() {
        guard !isPhotoMode else {
            errorMessage = L("照片传输模式为只读，仅支持下载。")
            return
        }
        let selected = selectedItems
        guard !selected.isEmpty, !isMutating else { return }
        pendingDeletion = selected
    }

    func cancelDeletion() {
        pendingDeletion = nil
    }

    func confirmDeletion() {
        guard let selected = pendingDeletion else { return }
        pendingDeletion = nil
        delete(items: selected)
    }

    func delete(items selected: [MTPItem]) {
        guard !isPhotoMode else {
            errorMessage = L("照片传输模式为只读，仅支持下载。")
            return
        }
        guard let deviceManager, !selected.isEmpty, !isMutating else { return }
        isMutating = true
        errorMessage = nil

        Task { [weak self] in
            guard let self else { return }
            do {
                try await deviceManager.delete(items: selected)
                self.selection.subtract(selected.map(\.id))
                self.isMutating = false
                await deviceManager.refreshStorages()
                self.reloadAfterMutation()
            } catch {
                self.isMutating = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func createFolder(named rawName: String) {
        guard !isPhotoMode else {
            errorMessage = L("照片传输模式为只读，不支持新建文件夹。")
            return
        }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = L("文件夹名称不能为空。")
            return
        }
        guard !name.contains("/") else {
            errorMessage = L("文件夹名称不能包含“/”。")
            return
        }
        guard let deviceManager, let location = currentLocation, !isMutating else { return }

        wantsNewFolder = false
        isMutating = true
        errorMessage = nil

        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await deviceManager.createFolder(name: name, location: location)
                self.isMutating = false
                await deviceManager.refreshStorages()
                self.reloadAfterMutation()
            } catch {
                self.isMutating = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func beginRenameSelection() {
        guard !isPhotoMode else {
            errorMessage = L("照片传输模式为只读，不支持重命名。")
            return
        }
        let selected = selectedItems
        guard selected.count == 1, !isMutating else { return }
        itemPendingRename = selected[0]
    }

    func cancelRename() {
        itemPendingRename = nil
    }

    func renamePending(to rawName: String) {
        guard let item = itemPendingRename else { return }
        itemPendingRename = nil
        rename(item, to: rawName)
    }

    func rename(_ item: MTPItem, to rawName: String) {
        guard !isPhotoMode else {
            errorMessage = L("照片传输模式为只读，不支持重命名。")
            return
        }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = L("名称不能为空。")
            return
        }
        guard !name.contains("/") else {
            errorMessage = L("名称不能包含“/”。")
            return
        }
        guard let deviceManager, !isMutating else { return }
        guard name != item.name else { return }

        isMutating = true
        errorMessage = nil

        Task { [weak self] in
            guard let self else { return }
            do {
                try await deviceManager.rename(itemID: item.id, newName: name)
                self.isMutating = false
                self.reloadAfterMutation()
            } catch {
                self.isMutating = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func reloadAfterMutation() {
        guard let location = currentLocation else { return }
        let key = FolderKey(storageID: location.storageID, folderID: location.folderID)
        cache.removeValue(forKey: key)
        load(folderID: location.folderID, preserveItems: true, forceRefresh: true)
    }

    // MARK: - Transfer helpers

    func downloadSelection() {
        let selected = selectedItems
        guard !selected.isEmpty else { return }
        transferCenter?.promptDownload(items: selected)
    }

    func uploadHere() {
        guard !isPhotoMode else {
            errorMessage = L("照片传输模式为只读，不支持上传。")
            return
        }
        guard let location = currentLocation else { return }
        transferCenter?.promptUpload(to: location)
    }

    func upload(urls: [URL]) {
        guard !isPhotoMode else {
            errorMessage = L("照片传输模式为只读，不支持上传。")
            return
        }
        guard !urls.isEmpty, let location = currentLocation else { return }

        // The AppKit table/grid and the window-wide SwiftUI drop target can
        // both receive the same drop. Accept it once.
        let paths = urls.map(\.standardizedFileURL.path).sorted()
        let signature = paths.joined(separator: "\u{0}")
            + "|\(location.storageID):\(location.folderID)"
        let now = Date()
        if signature == lastDropSignature,
           now.timeIntervalSince(lastDropTime) < 0.8 {
            return
        }
        lastDropSignature = signature
        lastDropTime = now

        transferCenter?.uploadDropped(urls: urls, to: location)
    }

    func refreshAfterExternalChange(in location: RemoteLocation) {
        guard self.storageID == location.storageID,
              let current = self.currentLocation,
              current.folderID == location.folderID else { return }
        reloadAfterMutation()
    }

    #if DEBUG
    /// Exercises the real transfer queue against the in-memory demo backend.
    /// Only runs in Debug builds with DROIDBRIDGE_DEMO_AUTOTRANSFER=1.
    private var didRunDemoTransfer = false
    private func maybeRunDemoTransfer() {
        guard !didRunDemoTransfer,
              deviceManager?.isDemo == true,
              ProcessInfo.processInfo.environment["DROIDBRIDGE_DEMO_AUTOTRANSFER"] == "1",
              let file = items.first(where: { !$0.isFolder }),
              let transferCenter else {
            return
        }
        didRunDemoTransfer = true

        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("DroidBridgeDemoTransfers", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(file.name)

        NSLog("DroidBridge smoke: downloading \(file.name) to \(destination.path)")
        transferCenter.downloadForPromise(item: file, to: destination) { [weak self] error in
            guard let self else { return }
            if let error {
                NSLog("DroidBridge smoke: download failed: \(error.localizedDescription)")
                return
            }
            NSLog("DroidBridge smoke: download succeeded")

            guard let location = self.currentLocation else { return }
            let uploadURL = directory.appendingPathComponent(
                "smoke-test-upload-\(Int(Date().timeIntervalSince1970)).txt"
            )
            try? "DroidBridge smoke test upload\n".write(
                to: uploadURL,
                atomically: true,
                encoding: .utf8
            )
            NSLog("DroidBridge smoke: uploading \(uploadURL.lastPathComponent)")
            self.transferCenter?.uploadDropped(urls: [uploadURL], to: location)
        }
    }
    #endif
}
