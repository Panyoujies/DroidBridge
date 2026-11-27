//
//  MTPConnection.swift
//  DroidBridge
//
//  libmtp-backed implementation. Every libmtp call is funneled through a single
//  serial queue because the library is not thread-safe for a given device.
//

import Darwin
import Foundation

private enum MTPRuntime {
    private static let initializeOnce: Void = {
        let debugEnabled = ProcessInfo.processInfo.environment["DROIDBRIDGE_MTP_DEBUG"] == "1"
        LIBMTP_Set_Debug(debugEnabled ? 3 : 0)
        LIBMTP_Init()
    }()

    static func initialize() {
        _ = initializeOnce
    }
}

private let mtpQueue = DispatchQueue(label: "com.bomaos.DroidBridge.mtp", qos: .userInitiated)

final class MTPConnection: MTPBackend, @unchecked Sendable {
    private typealias DevicePointer = UnsafeMutablePointer<LIBMTP_mtpdevice_struct>

    private var device: DevicePointer?
    private var closed = false

    let isPhotoMode: Bool

    private init(device: DevicePointer, isPhotoMode: Bool) {
        self.device = device
        self.isPhotoMode = isPhotoMode
    }

    // MARK: - Opening / closing

    static func openFirstAvailableDevice() async -> Result<MTPConnection, MTPError> {
        await withCheckedContinuation { continuation in
            mtpQueue.async {
                MTPRuntime.initialize()

                var rawDevices: UnsafeMutablePointer<LIBMTP_raw_device_t>?
                var count: Int32 = 0
                let detectResult = LIBMTP_Detect_Raw_Devices(&rawDevices, &count)

                defer {
                    if let rawDevices {
                        free(rawDevices)
                    }
                }

                if detectResult == LIBMTP_ERROR_NO_DEVICE_ATTACHED || count <= 0 {
                    // libmtp deliberately ignores generic PTP cameras. Android's
                    // "Photo transfer" mode is exactly that, so try our fallback.
                    continuation.resume(returning: Self.openFirstPTPDevice())
                    return
                }

                guard detectResult == LIBMTP_ERROR_NONE, let rawDevices else {
                    continuation.resume(
                        returning: .failure(
                            .deviceUnavailable(L("无法枚举 USB 设备。请重新插拔手机后重试。"))
                        )
                    )
                    return
                }

                var openedDevice: DevicePointer?
                for index in 0..<Int(count) {
                    let rawDevice = rawDevices.advanced(by: index)
                    if let candidate = LIBMTP_Open_Raw_Device_Uncached(rawDevice) {
                        openedDevice = candidate
                        break
                    }
                }

                guard let openedDevice else {
                    continuation.resume(
                        returning: .failure(
                            .deviceUnavailable(
                                L("无法打开设备。它可能正在被“Android File Transfer”或 macOS 相机服务占用，请退出占用程序后重试。")
                            )
                        )
                    )
                    return
                }

                continuation.resume(
                    returning: .success(MTPConnection(device: openedDevice, isPhotoMode: false))
                )
            }
        }
    }

    /// Enumerates PTP / Still Image interfaces that libmtp's normal detection
    /// ignores, then opens the first one as a photo-mode session.
    private static func openFirstPTPDevice() -> Result<MTPConnection, MTPError> {
        var rawDevices: UnsafeMutablePointer<LIBMTP_raw_device_t>?
        var count: Int32 = 0
        let detectResult = DBDDetectPTPDevices(&rawDevices, &count)

        defer {
            if let rawDevices {
                free(rawDevices)
            }
        }

        guard detectResult == 0, count > 0, let rawDevices else {
            return .failure(.noDevice)
        }

        // macOS starts ptpcamerad for any PTP camera and it claims the USB
        // interface. A transfer utility has to take the device over; retry a
        // few times right after stopping the daemon so launchd cannot win the
        // race before the session is established.
        var stoppedCameraService = false

        for attempt in 0..<10 {
            if attempt > 0 {
                guard SystemCameraHelper.isRunning else {
                    break
                }
                SystemCameraHelper.terminateAll()
                stoppedCameraService = true
                Thread.sleep(forTimeInterval: 0.03)
            }

            for index in 0..<Int(count) {
                let rawDevice = rawDevices.advanced(by: index)
                if let openedDevice = LIBMTP_Open_Raw_Device_Uncached(rawDevice) {
                    return .success(MTPConnection(device: openedDevice, isPhotoMode: true))
                }
            }

            if !SystemCameraHelper.isRunning {
                break
            }
        }

        let message: String
        if stoppedCameraService {
            message = L("检测到照片传输（PTP）设备，但仍无法打开。请关闭“图像捕捉/照片”应用或重新插拔手机后重试。")
        } else {
            message = L("检测到照片传输（PTP）设备，但无法打开。请关闭占用设备的“图像捕捉/照片”应用后重试。")
        }
        return .failure(.deviceUnavailable(message))
    }

    func close() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            mtpQueue.async {
                guard !self.closed else {
                    continuation.resume()
                    return
                }
                self.closed = true
                if let device = self.device {
                    LIBMTP_Clear_Errorstack(device)
                    LIBMTP_Release_Device(device)
                    self.device = nil
                }
                continuation.resume()
            }
        }
    }

    // MARK: - Device information

    func fetchDeviceInfo() async throws -> MTPDeviceInfo {
        try await withDevice { device in
            let info = MTPDeviceInfo(
                manufacturer: Self.takeString(LIBMTP_Get_Manufacturername(device)),
                model: Self.takeString(LIBMTP_Get_Modelname(device)),
                serialNumber: Self.takeString(LIBMTP_Get_Serialnumber(device)),
                friendlyName: Self.takeString(LIBMTP_Get_Friendlyname(device))
            )
            return info
        }
    }

    func fetchStorages() async throws -> [MTPStorage] {
        try await withDevice { device in
            Self.clearErrors(device)
            let result = LIBMTP_Get_Storage(device, LIBMTP_STORAGE_SORTBY_NOTSORTED)
            guard result == 0 else {
                let detail = Self.collectErrors(device, clear: true)
                throw MTPError.operationFailed(
                    detail.map { L("无法读取存储信息：%@", $0) } ?? L("无法读取存储信息")
                )
            }

            var storages: [MTPStorage] = []
            var cursor = device.pointee.storage
            var index = 1

            while let node = cursor {
                let storage = node.pointee
                let description = storage.StorageDescription
                    .map { String(cString: $0) }?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let volume = storage.VolumeIdentifier
                    .map { String(cString: $0) }?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                let name: String
                if !description.isEmpty {
                    name = description
                } else if !volume.isEmpty {
                    name = volume
                } else {
                    name = L("存储 %ld", index)
                }

                storages.append(
                    MTPStorage(
                        id: storage.id,
                        name: name,
                        volumeIdentifier: volume,
                        totalCapacity: storage.MaxCapacity,
                        freeSpace: storage.FreeSpaceInBytes
                    )
                )

                cursor = storage.next
                index += 1
            }

            return storages
        }
    }

    func ping() async throws {
        _ = try await fetchStorages()
    }

    // MARK: - Listing

    func list(storageID: UInt32, parentID: UInt32) async throws -> [MTPItem] {
        try await withDevice { device in
            try Self.fetchItems(device: device, storageID: storageID, parentID: parentID)
        }
    }

    func thumbnail(for item: MTPItem) async throws -> Data? {
        try await withDevice { device in
            Self.clearErrors(device)
            var bytes: UnsafeMutablePointer<UInt8>?
            var size: UInt32 = 0
            let result = LIBMTP_Get_Thumbnail(device, item.id, &bytes, &size)
            defer {
                if let bytes {
                    free(bytes)
                }
            }

            guard result == 0,
                  let bytes,
                  size > 0,
                  size <= 8 * 1024 * 1024 else {
                // Thumbnails are optional. Some MTP implementations reject
                // this PTP-level request; clear the error stack so it cannot
                // leak into the next file operation.
                _ = Self.collectErrors(device, clear: true)
                return nil
            }

            return Data(bytes: bytes, count: Int(size))
        }
    }

    // MARK: - Transfers

    func download(item: MTPItem, to url: URL, tracker: ProgressTracker?) async throws {
        try await withDevice { device in
            if tracker?.isCancelled == true { throw MTPError.cancelled }

            Self.clearErrors(device)
            let path = url.path
            let context = tracker.map { Unmanaged.passUnretained($0).toOpaque() }
            let callback: LIBMTP_progressfunc_t? = tracker == nil ? nil : mtpProgressCallback

            let result = LIBMTP_Get_File_To_File(device, item.id, path, callback, context)
            if result != 0 {
                if tracker?.isCancelled == true {
                    try? FileManager.default.removeItem(at: url)
                    throw MTPError.cancelled
                }
                let detail = Self.collectErrors(device, clear: true)
                try? FileManager.default.removeItem(at: url)
                throw MTPError.operationFailed(
                    detail.map { L("下载“%@”失败：%@", item.name, $0) }
                        ?? L("下载“%@”失败", item.name)
                )
            }

            guard FileManager.default.fileExists(atPath: path) else {
                throw MTPError.operationFailed(
                    L("下载“%@”失败：设备没有返回文件内容。", item.name)
                )
            }

            // MTP has no Unix permission bits; libmtp may create the local
            // file with its process umask (sometimes leaving execute bits).
            // Downloaded documents should be ordinary user-readable files.
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o644],
                ofItemAtPath: path
            )

            if let date = item.modificationDate {
                try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
            }
        }
    }

    func upload(
        fileURL: URL,
        destinationName: String,
        location: RemoteLocation,
        tracker: ProgressTracker?
    ) async throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let modificationDate = (attributes[.modificationDate] as? Date) ?? Date()

        try await withDevice { device in
            if tracker?.isCancelled == true { throw MTPError.cancelled }

            Self.clearErrors(device)
            guard let file = LIBMTP_new_file_t() else {
                throw MTPError.operationFailed(L("无法创建 MTP 文件对象"))
            }
            defer { LIBMTP_destroy_file_t(file) }

            guard let duplicatedName = strdup(destinationName) else {
                throw MTPError.operationFailed(L("文件名无效"))
            }
            file.pointee.filename = duplicatedName
            file.pointee.filesize = size
            file.pointee.filetype = MTPFileTypeResolver.fileType(for: destinationName)
            // libmtp documents 0 as "root" for uploads, while the listing API uses 0xFFFFFFFF.
            file.pointee.parent_id = location.isRoot ? 0 : location.folderID
            file.pointee.storage_id = location.storageID
            file.pointee.modificationdate = time_t(modificationDate.timeIntervalSince1970)

            let context = tracker.map { Unmanaged.passUnretained($0).toOpaque() }
            let callback: LIBMTP_progressfunc_t? = tracker == nil ? nil : mtpProgressCallback

            let result = LIBMTP_Send_File_From_File(
                device,
                fileURL.path,
                file,
                callback,
                context
            )

            if result != 0 {
                if tracker?.isCancelled == true { throw MTPError.cancelled }
                let detail = Self.collectErrors(device, clear: true)
                throw MTPError.operationFailed(
                    detail.map { L("上传“%@”失败：%@", destinationName, $0) }
                        ?? L("上传“%@”失败", destinationName)
                )
            }
        }
    }

    // MARK: - Mutations

    func createFolder(name: String, location: RemoteLocation) async throws -> UInt32 {
        try Self.validateObjectName(name, allowSlash: false)

        return try await withDevice { device in
            Self.clearErrors(device)
            guard let cName = strdup(name) else {
                throw MTPError.invalidName(L("文件夹名称无效"))
            }
            defer { free(cName) }

            let newID = LIBMTP_Create_Folder(
                device,
                cName,
                location.folderID,
                location.storageID
            )

            guard newID != 0 else {
                let detail = Self.collectErrors(device, clear: true)
                throw MTPError.operationFailed(
                    detail.map { L("无法新建文件夹：%@", $0) } ?? L("无法新建文件夹")
                )
            }
            return newID
        }
    }

    func delete(items: [MTPItem]) async throws {
        try await withDevice { device in
            Self.clearErrors(device)
            var failures: [String] = []

            func deleteRecursively(_ item: MTPItem) {
                if item.isFolder {
                    do {
                        let children = try Self.fetchItems(
                            device: device,
                            storageID: item.storageID,
                            parentID: item.id
                        )
                        for child in children {
                            deleteRecursively(child)
                        }
                    } catch {
                        failures.append(
                            L(
                                "无法读取文件夹“%@”的内容：%@",
                                item.name,
                                error.localizedDescription
                            )
                        )
                        return
                    }
                }

                Self.clearErrors(device)
                if LIBMTP_Delete_Object(device, item.id) != 0 {
                    let detail = Self.collectErrors(device, clear: true)
                    failures.append(
                        L("无法删除“%@”", item.name)
                            + (detail.map { ": \($0)" } ?? "")
                    )
                }
            }

            for item in items {
                deleteRecursively(item)
            }

            if !failures.isEmpty {
                throw MTPError.operationFailed(failures.joined(separator: "\n"))
            }
        }
    }

    func rename(itemID: UInt32, newName: String) async throws {
        try Self.validateObjectName(newName, allowSlash: false)

        try await withDevice { device in
            Self.clearErrors(device)
            guard let cName = strdup(newName) else {
                throw MTPError.invalidName(L("名称无效"))
            }
            defer { free(cName) }

            if LIBMTP_Set_Object_Filename(device, itemID, cName) != 0 {
                let detail = Self.collectErrors(device, clear: true)
                throw MTPError.operationFailed(
                    detail.map { L("重命名失败：%@", $0) } ?? L("重命名失败")
                )
            }
        }
    }

    // MARK: - Queueing

    private func withDevice<T: Sendable>(
        _ body: @escaping @Sendable (DevicePointer) throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            mtpQueue.async {
                guard !self.closed, let device = self.device else {
                    continuation.resume(throwing: MTPError.disconnected)
                    return
                }
                do {
                    let value = try body(device)
                    continuation.resume(returning: value)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - libmtp helpers

    private static func fetchItems(
        device: DevicePointer,
        storageID: UInt32,
        parentID: UInt32
    ) throws -> [MTPItem] {
        clearErrors(device)
        guard let head = LIBMTP_Get_Files_And_Folders(device, storageID, parentID) else {
            // libmtp returns NULL both for an empty folder and for errors — the
            // error stack is what tells them apart.
            if let detail = collectErrors(device, clear: true) {
                throw MTPError.operationFailed(L("无法读取文件夹：%@", detail))
            }
            return []
        }

        defer { destroyFileList(head) }

        var items: [MTPItem] = []
        var cursor: UnsafeMutablePointer<LIBMTP_file_t>? = head

        while let node = cursor {
            let file = node.pointee
            let rawName = file.filename.map { String(cString: $0) } ?? ""
            let name = rawName.isEmpty ? L("未命名项目") : rawName
            let isFolder = file.filetype == LIBMTP_FILETYPE_FOLDER
            let modified: Date? = file.modificationdate > 0
                ? Date(timeIntervalSince1970: TimeInterval(file.modificationdate))
                : nil

            items.append(
                MTPItem(
                    id: file.item_id,
                    parentID: file.parent_id,
                    storageID: file.storage_id == 0 ? storageID : file.storage_id,
                    name: name,
                    size: file.filesize,
                    modificationDate: modified,
                    isFolder: isFolder
                )
            )
            cursor = file.next
        }

        return items
    }

    private static func destroyFileList(_ head: UnsafeMutablePointer<LIBMTP_file_t>) {
        var cursor: UnsafeMutablePointer<LIBMTP_file_t>? = head
        while let node = cursor {
            let next = node.pointee.next
            LIBMTP_destroy_file_t(node)
            cursor = next
        }
    }

    private static func takeString(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer else { return "" }
        defer { LIBMTP_FreeMemory(pointer) }
        return String(cString: pointer).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func clearErrors(_ device: DevicePointer) {
        LIBMTP_Clear_Errorstack(device)
    }

    private static func collectErrors(_ device: DevicePointer, clear: Bool) -> String? {
        guard let head = LIBMTP_Get_Errorstack(device) else { return nil }

        var messages: [String] = []
        var cursor: UnsafeMutablePointer<LIBMTP_error_t>? = head
        while let node = cursor {
            let entry = node.pointee
            if let text = entry.error_text {
                let message = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
                if !message.isEmpty {
                    messages.append(message)
                }
            }
            cursor = entry.next
        }

        if clear {
            LIBMTP_Clear_Errorstack(device)
        }
        return messages.isEmpty ? nil : messages.joined(separator: "; ")
    }

    private static func validateObjectName(_ name: String, allowSlash: Bool) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MTPError.invalidName(L("名称不能为空"))
        }
        if !allowSlash && trimmed.contains("/") {
            throw MTPError.invalidName(L("名称不能包含“/”"))
        }
        if trimmed == "." || trimmed == ".." {
            throw MTPError.invalidName(L("名称无效"))
        }
    }
}

// MARK: - MTP file types

enum MTPFileTypeResolver {
    static func fileType(for fileName: String) -> LIBMTP_filetype_t {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "wav": return LIBMTP_FILETYPE_WAV
        case "mp3": return LIBMTP_FILETYPE_MP3
        case "wma": return LIBMTP_FILETYPE_WMA
        case "ogg", "oga": return LIBMTP_FILETYPE_OGG
        case "flac": return LIBMTP_FILETYPE_FLAC
        case "aac": return LIBMTP_FILETYPE_AAC
        case "m4a": return LIBMTP_FILETYPE_M4A
        case "mp2": return LIBMTP_FILETYPE_MP2
        case "mp4", "m4v": return LIBMTP_FILETYPE_MP4
        case "mov": return LIBMTP_FILETYPE_QT
        case "avi": return LIBMTP_FILETYPE_AVI
        case "mpeg", "mpg": return LIBMTP_FILETYPE_MPEG
        case "wmv": return LIBMTP_FILETYPE_WMV
        case "asf": return LIBMTP_FILETYPE_ASF
        case "jpg", "jpeg": return LIBMTP_FILETYPE_JPEG
        case "jfif": return LIBMTP_FILETYPE_JFIF
        case "tif", "tiff": return LIBMTP_FILETYPE_TIFF
        case "bmp": return LIBMTP_FILETYPE_BMP
        case "gif": return LIBMTP_FILETYPE_GIF
        case "png": return LIBMTP_FILETYPE_PNG
        case "jp2": return LIBMTP_FILETYPE_JP2
        case "jpx": return LIBMTP_FILETYPE_JPX
        case "txt", "text", "md": return LIBMTP_FILETYPE_TEXT
        case "html", "htm": return LIBMTP_FILETYPE_HTML
        case "xml": return LIBMTP_FILETYPE_XML
        case "doc": return LIBMTP_FILETYPE_DOC
        case "xls": return LIBMTP_FILETYPE_XLS
        case "ppt": return LIBMTP_FILETYPE_PPT
        case "ics": return LIBMTP_FILETYPE_VCALENDAR2
        case "vcf": return LIBMTP_FILETYPE_VCARD3
        case "exe": return LIBMTP_FILETYPE_WINEXEC
        default: return LIBMTP_FILETYPE_UNKNOWN
        }
    }
}
