//
//  FileIconProvider.swift
//  DroidBridge
//

import AppKit
import UniformTypeIdentifiers

@MainActor
final class FileIconProvider {
    static let shared = FileIconProvider()

    private let cache = NSCache<NSString, NSImage>()

    private init() {}

    func icon(for item: MTPItem) -> NSImage {
        let key: NSString
        if item.isFolder {
            key = "__folder__"
        } else if item.fileExtension.isEmpty {
            key = "__document__"
        } else {
            key = item.fileExtension as NSString
        }

        if let cached = cache.object(forKey: key) {
            return cached
        }

        let icon: NSImage
        if item.isFolder {
            icon = NSWorkspace.shared.icon(for: .folder)
        } else if item.fileExtension.isEmpty {
            icon = NSWorkspace.shared.icon(for: .data)
        } else {
            let type = UTType(filenameExtension: item.fileExtension) ?? .data
            icon = NSWorkspace.shared.icon(for: type)
        }

        cache.setObject(icon, forKey: key)
        return icon
    }
}
