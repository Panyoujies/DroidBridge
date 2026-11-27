//
//  MTPModels.swift
//  DroidBridge
//
//  Value types shared between the MTP layer and the UI.
//

import Foundation

// MARK: - Items

struct MTPItem: Identifiable, Hashable, Sendable {
    /// The MTP object handle.
    let id: UInt32
    let parentID: UInt32
    let storageID: UInt32
    let name: String
    let size: UInt64
    let modificationDate: Date?
    let isFolder: Bool
    let fileExtension: String

    /// libmtp uses 0xFFFFFFFF for the root of a storage.
    static let rootID = UInt32.max

    init(
        id: UInt32,
        parentID: UInt32,
        storageID: UInt32,
        name: String,
        size: UInt64,
        modificationDate: Date?,
        isFolder: Bool
    ) {
        self.id = id
        self.parentID = parentID
        self.storageID = storageID
        self.name = name
        self.size = size
        self.modificationDate = modificationDate
        self.isFolder = isFolder
        self.fileExtension = isFolder ? "" : (name as NSString).pathExtension.lowercased()
    }

    var kindDescription: String {
        if isFolder { return L("文件夹") }
        if fileExtension.isEmpty { return L("文件") }
        return L("%@ 文件", fileExtension.uppercased())
    }
}

// MARK: - Storages

struct MTPStorage: Identifiable, Hashable, Sendable {
    let id: UInt32
    let name: String
    let volumeIdentifier: String
    let totalCapacity: UInt64
    let freeSpace: UInt64

    var usedSpace: UInt64 {
        totalCapacity > freeSpace ? totalCapacity - freeSpace : 0
    }

    var usedFraction: Double {
        guard totalCapacity > 0 else { return 0 }
        return min(max(Double(usedSpace) / Double(totalCapacity), 0), 1)
    }
}

// MARK: - Device

struct MTPDeviceInfo: Equatable, Sendable {
    let manufacturer: String
    let model: String
    let serialNumber: String
    let friendlyName: String

    var displayName: String {
        if !friendlyName.isEmpty { return friendlyName }

        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let vendor = manufacturer.trimmingCharacters(in: .whitespacesAndNewlines)

        if !modelName.isEmpty {
            if vendor.isEmpty || modelName.localizedCaseInsensitiveContains(vendor) {
                return modelName
            }
            return "\(vendor) \(modelName)"
        }
        return vendor.isEmpty ? L("Android 设备") : vendor
    }

    var subtitle: String {
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let vendor = manufacturer.trimmingCharacters(in: .whitespacesAndNewlines)

        if modelName.isEmpty { return vendor.isEmpty ? "MTP" : vendor }
        if vendor.isEmpty || modelName.localizedCaseInsensitiveContains(vendor) {
            return modelName
        }
        return "\(vendor) · \(modelName)"
    }
}

// MARK: - Locations

/// Identifies a folder on a specific storage. `folderID == MTPItem.rootID` is the storage root.
struct RemoteLocation: Equatable, Sendable {
    var storageID: UInt32
    var folderID: UInt32

    var isRoot: Bool { folderID == MTPItem.rootID }
}

// MARK: - Sorting

enum FileSortField: String, CaseIterable, Sendable {
    case name
    case dateModified
    case size
}

// MARK: - Errors

enum MTPError: LocalizedError, Equatable, Sendable {
    case noDevice
    case deviceUnavailable(String)
    case disconnected
    case cancelled
    case operationFailed(String)
    case invalidName(String)

    var errorDescription: String? {
        switch self {
        case .noDevice:
            return L("未检测到 Android 设备")
        case .deviceUnavailable(let detail):
            return detail.isEmpty ? L("无法打开设备") : detail
        case .disconnected:
            return L("与设备的连接已断开")
        case .cancelled:
            return L("操作已取消")
        case .operationFailed(let detail):
            return detail.isEmpty ? L("操作失败") : detail
        case .invalidName(let detail):
            return detail
        }
    }

    var isDisconnection: Bool {
        switch self {
        case .disconnected, .noDevice:
            return true
        default:
            return false
        }
    }
}
