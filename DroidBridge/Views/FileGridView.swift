//
//  FileGridView.swift
//  DroidBridge
//
//  Finder-like icon grid built on NSCollectionView. Shares the browser model's
//  selection and offers the same open / download / drag / drop actions as the
//  list view.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FileGridView: NSViewRepresentable {
    let items: [MTPItem]
    @Binding var selection: Set<UInt32>
    let isReadOnly: Bool
    let thumbnails: ThumbnailStore

    let onOpen: (MTPItem) -> Void
    let onDownload: ([MTPItem]) -> Void
    let onRename: (MTPItem) -> Void
    let onRequestDelete: ([MTPItem]) -> Void
    let onNewFolder: () -> Void
    let onRefresh: () -> Void
    let onDropURLs: ([URL]) -> Void
    let onDropReadOnly: () -> Void
    let promiseDownload: (MTPItem, URL, @escaping (Error?) -> Void) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let collectionView = FileGridCollectionView()
        coordinator.collectionView = collectionView

        let layout = NSCollectionViewGridLayout()
        layout.minimumItemSize = NSSize(width: 100, height: 124)
        layout.maximumItemSize = NSSize(width: 100, height: 124)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 12
        layout.margins = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)

        collectionView.collectionViewLayout = layout
        collectionView.dataSource = coordinator
        collectionView.delegate = coordinator
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.allowsEmptySelection = true
        collectionView.backgroundColors = [.textBackgroundColor]
        collectionView.register(
            FileGridItem.self,
            forItemWithIdentifier: FileGridItem.identifier
        )
        collectionView.setDraggingSourceOperationMask(.copy, forLocal: false)
        collectionView.registerForDraggedTypes([.fileURL])

        collectionView.doubleClickHandler = { [weak coordinator] index in
            coordinator?.openItem(at: index)
        }
        collectionView.menuProvider = { [weak coordinator] index in
            coordinator?.contextMenu(forItemAt: index)
        }
        collectionView.keyHandler = { [weak coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }

        coordinator.refresh(in: collectionView, items: items, reload: true)
        coordinator.syncSelection(in: collectionView)

        let scrollView = FileGridScrollView()
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.borderType = .noBorder
        scrollView.acceptsFileDrop = !isReadOnly
        scrollView.onFileDrop = { urls in onDropURLs(urls) }
        scrollView.onReadOnlyDrop = { onDropReadOnly() }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let collectionView = scrollView.documentView as? FileGridCollectionView else {
            return
        }
        if let fileScrollView = scrollView as? FileDropScrollView {
            fileScrollView.acceptsFileDrop = !isReadOnly
            fileScrollView.onFileDrop = { urls in onDropURLs(urls) }
            fileScrollView.onReadOnlyDrop = { onDropReadOnly() }
        }
        context.coordinator.parent = self
        let itemsChanged = items != context.coordinator.loadedItems
        if itemsChanged {
            thumbnails.cancelPending()
        }
        context.coordinator.refresh(
            in: collectionView,
            items: items,
            reload: itemsChanged
        )
        context.coordinator.syncSelection(in: collectionView)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.parent.thumbnails.cancelPending()
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSFilePromiseProviderDelegate {
        var parent: FileGridView
        weak var collectionView: FileGridCollectionView?
        private(set) var loadedItems: [MTPItem] = []

        private var isSyncingSelection = false
        private var promiseItems: [ObjectIdentifier: MTPItem] = [:]

        init(_ parent: FileGridView) {
            self.parent = parent
            super.init()
        }

        func refresh(in collectionView: NSCollectionView, items: [MTPItem], reload: Bool) {
            loadedItems = items
            if reload {
                collectionView.reloadData()
            }
        }

        func syncSelection(in collectionView: NSCollectionView) {
            let desired = Set(
                loadedItems.indices
                    .filter { parent.selection.contains(loadedItems[$0].id) }
                    .map { IndexPath(item: $0, section: 0) }
            )
            guard collectionView.selectionIndexPaths != desired else { return }

            isSyncingSelection = true
            collectionView.selectionIndexPaths = desired
            isSyncingSelection = false
        }

        // MARK: Data source

        func numberOfSections(in collectionView: NSCollectionView) -> Int {
            1
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            loadedItems.count
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            itemForRepresentedObjectAt indexPath: IndexPath
        ) -> NSCollectionViewItem {
            let gridItem = collectionView.makeItem(
                withIdentifier: FileGridItem.identifier,
                for: indexPath
            )
            if let cell = gridItem as? FileGridItem,
               indexPath.item >= 0,
               indexPath.item < loadedItems.count {
                cell.configure(
                    with: loadedItems[indexPath.item],
                    thumbnailStore: parent.thumbnails
                )
            }
            return gridItem
        }

        // MARK: Selection

        func collectionView(
            _ collectionView: NSCollectionView,
            didSelectItemsAt indexPaths: Set<IndexPath>
        ) {
            guard !isSyncingSelection else { return }
            updateSelection(from: collectionView)
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            didDeselectItemsAt indexPaths: Set<IndexPath>
        ) {
            guard !isSyncingSelection else { return }
            updateSelection(from: collectionView)
        }

        private func updateSelection(from collectionView: NSCollectionView) {
            let ids = Set(
                collectionView.selectionIndexPaths.compactMap { indexPath -> UInt32? in
                    indexPath.item < loadedItems.count ? loadedItems[indexPath.item].id : nil
                }
            )
            if parent.selection != ids {
                parent.selection = ids
            }
        }

        // MARK: Drag source

        func collectionView(
            _ collectionView: NSCollectionView,
            pasteboardWriterForItemAt indexPath: IndexPath
        ) -> NSPasteboardWriting? {
            guard indexPath.item >= 0, indexPath.item < loadedItems.count else { return nil }
            let item = loadedItems[indexPath.item]
            guard !item.isFolder else { return nil }

            let type = item.fileExtension.isEmpty
                ? UTType.data
                : (UTType(filenameExtension: item.fileExtension) ?? .data)
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            provider.userInfo = item
            promiseItems[ObjectIdentifier(provider)] = item
            return provider
        }

        // MARK: Drop target

        func collectionView(
            _ collectionView: NSCollectionView,
            validateDrop draggingInfo: NSDraggingInfo,
            proposedIndex proposedDropIndex: UnsafeMutablePointer<Int>,
            dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>
        ) -> NSDragOperation {
            let urls = fileURLs(from: draggingInfo)
            guard !urls.isEmpty else { return [] }
            guard !parent.isReadOnly else {
                parent.onDropReadOnly()
                return []
            }
            proposedDropOperation.pointee = .on
            return .copy
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            acceptDrop draggingInfo: NSDraggingInfo,
            index: Int,
            dropOperation: NSCollectionView.DropOperation
        ) -> Bool {
            let urls = fileURLs(from: draggingInfo)
            guard !urls.isEmpty else { return false }
            parent.onDropURLs(urls)
            return true
        }

        private func fileURLs(from info: NSDraggingInfo) -> [URL] {
            let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
            let objects = info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: options
            ) as? [NSURL] ?? []
            return objects.map { $0 as URL }
        }

        // MARK: File promises

        func filePromiseProvider(
            _ filePromiseProvider: NSFilePromiseProvider,
            fileNameForType fileType: String
        ) -> String {
            promiseItem(for: filePromiseProvider)?.name ?? L("文件")
        }

        func filePromiseProvider(
            _ filePromiseProvider: NSFilePromiseProvider,
            writePromiseTo url: URL,
            completionHandler: @escaping (Error?) -> Void
        ) {
            guard let item = promiseItem(for: filePromiseProvider) else {
                completionHandler(MTPError.operationFailed(L("无法读取要拖出的文件。")))
                return
            }
            promiseItems.removeValue(forKey: ObjectIdentifier(filePromiseProvider))
            parent.promiseDownload(item, url, completionHandler)
        }

        private func promiseItem(for provider: NSFilePromiseProvider) -> MTPItem? {
            if let item = provider.userInfo as? MTPItem {
                return item
            }
            return promiseItems[ObjectIdentifier(provider)]
        }

        // MARK: Open / keyboard

        func openItem(at index: Int) {
            guard index >= 0, index < loadedItems.count else { return }
            parent.onOpen(loadedItems[index])
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            let selected = selectedItems()

            if event.modifierFlags.contains(.command), event.keyCode == 125 { // Cmd+Down
                if selected.count == 1 { parent.onOpen(selected[0]) }
                return true
            }

            switch event.keyCode {
            case 51, 117: // Delete / Forward Delete
                if parent.isReadOnly { return true }
                guard !selected.isEmpty else { return false }
                parent.onRequestDelete(selected)
                return true

            case 36: // Return
                guard !selected.isEmpty else { return false }
                if selected.count == 1 { parent.onOpen(selected[0]) }
                return true

            default:
                return false
            }
        }

        // MARK: Context menu

        func contextMenu(forItemAt index: Int) -> NSMenu? {
            let clicked: MTPItem? = (index >= 0 && index < loadedItems.count)
                ? loadedItems[index]
                : nil
            let selected = selectedItems()
            let menu = NSMenu()
            menu.autoenablesItems = false

            if clicked != nil {
                let open = NSMenuItem(
                    title: L("打开"),
                    action: #selector(menuOpen(_:)),
                    keyEquivalent: ""
                )
                open.target = self
                menu.addItem(open)
                menu.addItem(.separator())
            }

            let download = NSMenuItem(
                title: L("下载…"),
                action: #selector(menuDownload(_:)),
                keyEquivalent: ""
            )
            download.target = self
            download.isEnabled = !selected.isEmpty
            menu.addItem(download)

            if !parent.isReadOnly {
                let rename = NSMenuItem(
                    title: L("重命名…"),
                    action: #selector(menuRename(_:)),
                    keyEquivalent: ""
                )
                rename.target = self
                rename.isEnabled = selected.count == 1
                menu.addItem(rename)

                let delete = NSMenuItem(
                    title: L("删除"),
                    action: #selector(menuDelete(_:)),
                    keyEquivalent: ""
                )
                delete.target = self
                delete.isEnabled = !selected.isEmpty
                menu.addItem(delete)

                menu.addItem(.separator())

                let newFolder = NSMenuItem(
                    title: L("新建文件夹"),
                    action: #selector(menuNewFolder(_:)),
                    keyEquivalent: ""
                )
                newFolder.target = self
                menu.addItem(newFolder)
            } else {
                menu.addItem(.separator())
            }

            let refresh = NSMenuItem(
                title: L("刷新"),
                action: #selector(menuRefresh(_:)),
                keyEquivalent: ""
            )
            refresh.target = self
            menu.addItem(refresh)

            return menu
        }

        private func selectedItems() -> [MTPItem] {
            guard let collectionView else { return [] }
            return collectionView.selectionIndexPaths.compactMap { indexPath in
                indexPath.item < loadedItems.count ? loadedItems[indexPath.item] : nil
            }
        }

        @objc private func menuOpen(_ sender: Any?) {
            guard let item = selectedItems().first else { return }
            parent.onOpen(item)
        }

        @objc private func menuDownload(_ sender: Any?) {
            let selected = selectedItems()
            guard !selected.isEmpty else { return }
            parent.onDownload(selected)
        }

        @objc private func menuRename(_ sender: Any?) {
            let selected = selectedItems()
            guard selected.count == 1, let item = selected.first else { return }
            parent.onRename(item)
        }

        @objc private func menuDelete(_ sender: Any?) {
            let selected = selectedItems()
            guard !selected.isEmpty else { return }
            parent.onRequestDelete(selected)
        }

        @objc private func menuNewFolder(_ sender: Any?) {
            parent.onNewFolder()
        }

        @objc private func menuRefresh(_ sender: Any?) {
            parent.onRefresh()
        }
    }
}

// MARK: - Collection view

final class FileGridCollectionView: NSCollectionView {
    var doubleClickHandler: ((Int) -> Void)?
    var menuProvider: ((Int) -> NSMenu?)?
    var keyHandler: ((NSEvent) -> Bool)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, let indexPath = indexPathForItem(at: point) {
            window?.makeFirstResponder(self)
            selectItems(at: Set([indexPath]), scrollPosition: [])
            doubleClickHandler?(indexPath.item)
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let indexPath = indexPathForItem(at: point)

        if let indexPath, !selectionIndexPaths.contains(indexPath) {
            selectItems(at: Set([indexPath]), scrollPosition: [])
        }

        return menuProvider?(indexPath?.item ?? -1) ?? super.menu(for: event)
    }

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }
}

final class FileGridScrollView: FileDropScrollView {
    override func layout() {
        super.layout()
        guard let documentView else { return }
        let availableWidth = contentView.bounds.width
        guard availableWidth > 0 else { return }

        if abs(documentView.frame.width - availableWidth) > 0.5 {
            var frame = documentView.frame
            frame.size.width = availableWidth
            documentView.frame = frame
            // Recompute the centered section insets after the collection view
            // gets its real width (the first layout pass can run at width 0).
            (documentView as? NSCollectionView)?.collectionViewLayout?.invalidateLayout()
        }
    }
}

// MARK: - Grid item

final class FileGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("FileGridItem")

    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var thumbnailTask: Task<Void, Never>?
    private var representedItemID: UInt32?

    override func loadView() {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 8
        container.layer?.borderWidth = 0

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.isEditable = false
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 4
        iconView.layer?.masksToBounds = true
        container.addSubview(iconView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 11)
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.cell?.wraps = true
        nameLabel.cell?.isScrollable = false
        nameLabel.isEditable = false
        nameLabel.isSelectable = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        container.addSubview(nameLabel)

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.maximumNumberOfLines = 1
        detailLabel.isEditable = false
        detailLabel.isSelectable = false
        container.addSubview(detailLabel)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            iconView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64),

            nameLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 6),
            nameLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 7),
            nameLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -7),
            nameLabel.heightAnchor.constraint(equalToConstant: 28),

            detailLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            detailLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 7),
            detailLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -7),
        ])

        view = container
        imageView = iconView
        textField = nameLabel
    }

    func configure(with item: MTPItem, thumbnailStore: ThumbnailStore) {
        _ = view // Ensure the view is loaded.

        thumbnailTask?.cancel()
        thumbnailTask = nil
        representedItemID = item.id

        nameLabel.stringValue = item.name
        detailLabel.stringValue = item.isFolder
            ? L("文件夹")
            : Formatters.bytes(item.size)

        var tooltip = "\(item.name)\n\(item.kindDescription)"
        if !item.isFolder {
            tooltip += "\n\(Formatters.bytes(item.size))"
        }
        if let date = item.modificationDate {
            tooltip += "\n\(Formatters.date(date))"
        }
        view.toolTip = tooltip
        view.setAccessibilityLabel(item.name)
        updateSelectionAppearance()

        if let thumbnail = thumbnailStore.cachedImage(for: item) {
            iconView.image = thumbnail
            return
        }

        iconView.image = FileIconProvider.shared.icon(for: item)
        guard ThumbnailStore.canHaveThumbnail(item) else { return }

        let itemID = item.id
        thumbnailTask = Task { @MainActor [weak self] in
            // Let quick scrolling settle before consuming the MTP queue.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            guard let image = await thumbnailStore.image(for: item) else { return }
            guard !Task.isCancelled,
                  let self,
                  self.representedItemID == itemID else {
                return
            }
            self.iconView.image = image
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        representedItemID = nil
        iconView.image = nil
    }

    override var isSelected: Bool {
        didSet { updateSelectionAppearance() }
    }

    private func updateSelectionAppearance() {
        guard isViewLoaded else { return }
        if isSelected {
            view.layer?.backgroundColor = NSColor.controlAccentColor
                .withAlphaComponent(0.16)
                .cgColor
            view.layer?.borderWidth = 1
            view.layer?.borderColor = NSColor.controlAccentColor
                .withAlphaComponent(0.38)
                .cgColor
        } else {
            view.layer?.backgroundColor = NSColor.clear.cgColor
            view.layer?.borderWidth = 0
            view.layer?.borderColor = nil
        }
    }
}
