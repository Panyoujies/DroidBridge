//
//  FileDropScrollView.swift
//  DroidBridge
//
//  A scroll view that accepts file drops across the whole file list,
//  including the empty area below the rows.
//

import AppKit

class FileDropScrollView: NSScrollView {
    var acceptsFileDrop = false
    var onFileDrop: (([URL]) -> Void)?
    var onReadOnlyDrop: (() -> Void)?

    private var isDropHighlighted = false
    private var didReportReadOnly = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = fileURLs(from: sender)
        guard !urls.isEmpty else { return [] }

        guard acceptsFileDrop else {
            if !didReportReadOnly {
                didReportReadOnly = true
                onReadOnlyDrop?()
            }
            return []
        }

        setDropHighlight(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard acceptsFileDrop, !fileURLs(from: sender).isEmpty else {
            return []
        }
        setDropHighlight(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropHighlight(false)
        didReportReadOnly = false
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        acceptsFileDrop && !fileURLs(from: sender).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        setDropHighlight(false)
        didReportReadOnly = false

        let urls = fileURLs(from: sender)
        guard acceptsFileDrop, !urls.isEmpty else { return false }

        onFileDrop?(urls)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        setDropHighlight(false)
        didReportReadOnly = false
        super.concludeDragOperation(sender)
    }

    private func fileURLs(from info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        let objects = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: options
        ) as? [NSURL] ?? []
        return objects.map { $0 as URL }
    }

    private func setDropHighlight(_ highlighted: Bool) {
        guard isDropHighlighted != highlighted else { return }
        isDropHighlighted = highlighted

        wantsLayer = true
        layer?.borderWidth = highlighted ? 2 : 0
        layer?.borderColor = highlighted
            ? NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
            : nil
    }
}
