//
//  MTPBackend.swift
//  DroidBridge
//
//  Abstraction over the real libmtp connection (and the debug demo backend).
//

import Foundation

protocol MTPBackend: Sendable {
    /// True when the device is connected in PTP / "Photo transfer" mode.
    /// Photo mode is treated as read-only in the UI.
    var isPhotoMode: Bool { get }

    func fetchDeviceInfo() async throws -> MTPDeviceInfo
    func fetchStorages() async throws -> [MTPStorage]
    func list(storageID: UInt32, parentID: UInt32) async throws -> [MTPItem]
    /// Device-provided thumbnail for an image, when the phone supports it.
    func thumbnail(for item: MTPItem) async throws -> Data?
    func download(item: MTPItem, to url: URL, tracker: ProgressTracker?) async throws
    func upload(
        fileURL: URL,
        destinationName: String,
        location: RemoteLocation,
        tracker: ProgressTracker?
    ) async throws
    func createFolder(name: String, location: RemoteLocation) async throws -> UInt32
    func delete(items: [MTPItem]) async throws
    func rename(itemID: UInt32, newName: String) async throws
    /// A cheap round-trip used to detect unplugged devices.
    func ping() async throws
    func close() async
}
