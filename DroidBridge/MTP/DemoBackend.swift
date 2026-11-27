//
//  DemoBackend.swift
//  DroidBridge
//
//  Debug-only in-memory backend used to preview the UI without a phone.
//  Launch with DROIDBRIDGE_DEMO=1.
//

#if DEBUG
import Foundation

actor DemoBackend: MTPBackend {
    nonisolated var isPhotoMode: Bool { false }

    private struct Node {
        let id: UInt32
        let parentID: UInt32
        let storageID: UInt32
        var name: String
        let size: UInt64
        let modificationDate: Date
        let isFolder: Bool
    }

    private var nodes: [UInt32: Node] = [:]
    private var nextID: UInt32 = 1
    private let storages: [MTPStorage]
    private let info = MTPDeviceInfo(
        manufacturer: "Google",
        model: "Pixel 9 Pro",
        serialNumber: "DEMO-1234567890",
        friendlyName: "Pixel 9 Pro"
    )

    init() {
        let internalID: UInt32 = 0x10001
        let sdID: UInt32 = 0x20001

        storages = [
            MTPStorage(
                id: internalID,
                name: L("内部存储"),
                volumeIdentifier: "internal",
                totalCapacity: 128_000_000_000,
                freeSpace: 51_600_000_000
            ),
            MTPStorage(
                id: sdID,
                name: L("SD 卡"),
                volumeIdentifier: "sdcard",
                totalCapacity: 64_000_000_000,
                freeSpace: 41_800_000_000
            ),
        ]

        // Build the sample tree with local helpers. Calling the actor-isolated
        // helpers from a synchronous actor initializer would not be safe.
        var localNodes: [UInt32: Node] = [:]
        var localNextID: UInt32 = 1

        func makeNode(
            name: String,
            size: UInt64,
            storageID: UInt32,
            parentID: UInt32,
            isFolder: Bool,
            daysAgo: Int
        ) -> UInt32 {
            let id = localNextID
            localNextID += 1
            localNodes[id] = Node(
                id: id,
                parentID: parentID,
                storageID: storageID,
                name: name,
                size: size,
                modificationDate: Calendar.current.date(
                    byAdding: .day,
                    value: -daysAgo,
                    to: Date()
                ) ?? Date(),
                isFolder: isFolder
            )
            return id
        }

        @discardableResult
        func addFolder(
            name: String,
            storageID: UInt32,
            parentID: UInt32,
            daysAgo: Int
        ) -> UInt32 {
            makeNode(
                name: name,
                size: 0,
                storageID: storageID,
                parentID: parentID,
                isFolder: true,
                daysAgo: daysAgo
            )
        }

        @discardableResult
        func addFile(
            name: String,
            size: UInt64,
            storageID: UInt32,
            parentID: UInt32,
            daysAgo: Int
        ) -> UInt32 {
            makeNode(
                name: name,
                size: size,
                storageID: storageID,
                parentID: parentID,
                isFolder: false,
                daysAgo: daysAgo
            )
        }

        let root = MTPItem.rootID
        addFile(name: "欢迎使用 DroidBridge.txt", size: 2_180, storageID: internalID, parentID: root, daysAgo: 0)
        addFile(name: "使用说明.pdf", size: 348_000, storageID: internalID, parentID: root, daysAgo: 1)
        addFile(name: "手机备份_2026.zip", size: 1_240_000_000, storageID: internalID, parentID: root, daysAgo: 9)

        let dcim = addFolder(name: "DCIM", storageID: internalID, parentID: root, daysAgo: 2)
        let camera = addFolder(name: "Camera", storageID: internalID, parentID: dcim, daysAgo: 2)
        addFile(name: "IMG_20261125_093412.jpg", size: 5_248_000, storageID: internalID, parentID: camera, daysAgo: 1)
        addFile(name: "IMG_20261125_093418.jpg", size: 4_912_000, storageID: internalID, parentID: camera, daysAgo: 1)
        addFile(name: "IMG_20261122_181022.jpg", size: 6_120_000, storageID: internalID, parentID: camera, daysAgo: 4)
        addFile(name: "VID_20261120_201512.mp4", size: 186_400_000, storageID: internalID, parentID: camera, daysAgo: 6)

        let download = addFolder(name: "Download", storageID: internalID, parentID: root, daysAgo: 3)
        addFile(name: "微信图片_20261124.jpg", size: 2_180_000, storageID: internalID, parentID: download, daysAgo: 2)
        addFile(name: "项目计划书.pdf", size: 2_460_000, storageID: internalID, parentID: download, daysAgo: 3)
        addFile(name: "示例文档.docx", size: 356_000, storageID: internalID, parentID: download, daysAgo: 5)
        addFile(name: "DroidBridge.apk", size: 18_500_000, storageID: internalID, parentID: download, daysAgo: 7)

        let pictures = addFolder(name: "Pictures", storageID: internalID, parentID: root, daysAgo: 12)
        let screenshots = addFolder(name: "Screenshots", storageID: internalID, parentID: pictures, daysAgo: 12)
        addFile(name: "Screenshot_20261126_101522.png", size: 1_320_000, storageID: internalID, parentID: screenshots, daysAgo: 1)
        addFile(name: "Screenshot_20261119_074501.png", size: 980_000, storageID: internalID, parentID: screenshots, daysAgo: 7)

        let movies = addFolder(name: "Movies", storageID: internalID, parentID: root, daysAgo: 20)
        addFile(name: "旅行记录.mp4", size: 412_000_000, storageID: internalID, parentID: movies, daysAgo: 18)

        let music = addFolder(name: "Music", storageID: internalID, parentID: root, daysAgo: 30)
        addFile(name: "晴天.mp3", size: 8_420_000, storageID: internalID, parentID: music, daysAgo: 30)
        addFile(name: "夜曲.flac", size: 32_600_000, storageID: internalID, parentID: music, daysAgo: 30)

        let documents = addFolder(name: "Documents", storageID: internalID, parentID: root, daysAgo: 8)
        addFile(name: "会议记录.txt", size: 12_400, storageID: internalID, parentID: documents, daysAgo: 8)
        addFile(name: "预算表.xlsx", size: 720_000, storageID: internalID, parentID: documents, daysAgo: 14)

        let android = addFolder(name: "Android", storageID: internalID, parentID: root, daysAgo: 60)
        let data = addFolder(name: "data", storageID: internalID, parentID: android, daysAgo: 60)
        addFolder(name: "com.example.app", storageID: internalID, parentID: data, daysAgo: 60)

        let backups = addFolder(name: "备份", storageID: sdID, parentID: root, daysAgo: 15)
        addFile(name: "相册备份_20261101.zip", size: 2_860_000_000, storageID: sdID, parentID: backups, daysAgo: 25)
        addFile(name: "联系人.vcf", size: 48_000, storageID: sdID, parentID: backups, daysAgo: 15)

        let sdMovies = addFolder(name: "Movies", storageID: sdID, parentID: root, daysAgo: 40)
        addFile(name: "纪录片.mkv", size: 1_640_000_000, storageID: sdID, parentID: sdMovies, daysAgo: 40)

        nodes = localNodes
        nextID = localNextID
    }

    // MARK: - MTPBackend

    func fetchDeviceInfo() async throws -> MTPDeviceInfo {
        info
    }

    func fetchStorages() async throws -> [MTPStorage] {
        storages
    }

    func list(storageID: UInt32, parentID: UInt32) async throws -> [MTPItem] {
        let matching = nodes.values.filter {
            $0.storageID == storageID && $0.parentID == parentID
        }
        return matching.map {
            MTPItem(
                id: $0.id,
                parentID: $0.parentID,
                storageID: $0.storageID,
                name: $0.name,
                size: $0.size,
                modificationDate: $0.modificationDate,
                isFolder: $0.isFolder
            )
        }
    }

    func thumbnail(for item: MTPItem) async throws -> Data? {
        nil
    }

    func download(item: MTPItem, to url: URL, tracker: ProgressTracker?) async throws {
        guard nodes[item.id] != nil else {
            throw MTPError.operationFailed(L("演示文件不存在。"))
        }

        let total = max(item.size, 1)
        for step in 1...20 {
            try await Task.sleep(for: .milliseconds(35))
            if tracker?.isCancelled == true { throw MTPError.cancelled }
            _ = tracker?.process(sent: total * UInt64(step) / 20, total: total)
        }

        let placeholder = "这是 DroidBridge 演示模式生成的文件：\(item.name)\n"
        try placeholder.write(to: url, atomically: true, encoding: .utf8)
    }

    func upload(
        fileURL: URL,
        destinationName: String,
        location: RemoteLocation,
        tracker: ProgressTracker?
    ) async throws {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(UInt64.init) ?? 0
        let total = max(size, 1)

        for step in 1...10 {
            try await Task.sleep(for: .milliseconds(25))
            if tracker?.isCancelled == true { throw MTPError.cancelled }
            _ = tracker?.process(sent: total * UInt64(step) / 10, total: total)
        }

        let id = nextID
        nextID += 1
        nodes[id] = Node(
            id: id,
            parentID: location.isRoot ? MTPItem.rootID : location.folderID,
            storageID: location.storageID,
            name: destinationName,
            size: size,
            modificationDate: Date(),
            isFolder: false
        )
    }

    func createFolder(name: String, location: RemoteLocation) async throws -> UInt32 {
        let id = addFolder(
            name: name,
            storageID: location.storageID,
            parentID: location.isRoot ? MTPItem.rootID : location.folderID,
            daysAgo: 0
        )
        return id
    }

    func delete(items: [MTPItem]) async throws {
        for item in items {
            removeRecursively(id: item.id)
        }
    }

    func rename(itemID: UInt32, newName: String) async throws {
        guard var node = nodes[itemID] else {
            throw MTPError.operationFailed(L("项目不存在。"))
        }
        node.name = newName
        nodes[itemID] = node
    }

    func ping() async throws {
        try await Task.sleep(for: .milliseconds(10))
    }

    func close() async {}

    // MARK: - Sample tree helpers

    @discardableResult
    private func addFolder(
        name: String,
        storageID: UInt32,
        parentID: UInt32,
        daysAgo: Int
    ) -> UInt32 {
        let id = nextID
        nextID += 1
        nodes[id] = Node(
            id: id,
            parentID: parentID,
            storageID: storageID,
            name: name,
            size: 0,
            modificationDate: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date(),
            isFolder: true
        )
        return id
    }

    @discardableResult
    private func addFile(
        name: String,
        size: UInt64,
        storageID: UInt32,
        parentID: UInt32,
        daysAgo: Int
    ) -> UInt32 {
        let id = nextID
        nextID += 1
        nodes[id] = Node(
            id: id,
            parentID: parentID,
            storageID: storageID,
            name: name,
            size: size,
            modificationDate: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date(),
            isFolder: false
        )
        return id
    }

    private func removeRecursively(id: UInt32) {
        let childIDs = nodes.values.filter { $0.parentID == id }.map(\.id)
        for childID in childIDs {
            removeRecursively(id: childID)
        }
        nodes.removeValue(forKey: id)
    }
}
#endif
