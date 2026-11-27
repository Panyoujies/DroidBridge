//
//  FileTableView.swift
//  DroidBridge
//
//  A Finder-like AppKit table: native selection, sortable columns, drag-out
//  via file promises and drag-in uploads.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FileTableView: NSViewRepresentable {
    let items: [MTPItem]
    @Binding var selection: Set<UInt32>
    let sortField: FileSortField
    let sortAscending: Bool
    /// Photo transfer (PTP) sessions are read-only: downloads are supported,
    /// uploads and other mutations are not.
    let isReadOnly: Bool

    let onOpen: (MTPItem) -> Void
    let onSortChange: (FileSortField, Bool) -> Void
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
        let tableView = FileListTableView()
        let coordinator = context.coordinator
        coordinator.tableView = tableView

        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnSelection = false
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.style = .fullWidth
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.gridStyleMask = []
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.backgroundColor = .textBackgroundColor
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.doubleAction = #selector(Coordinator.doubleClickedRow(_:))
        tableView.target = coordinator
        tableView.menuProvider = { [weak coordinator] row in
            coordinator?.contextMenu(forRow: row)
        }
        tableView.keyHandler = { [weak coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }
        tableView.headerView = NSTableHeaderView()

        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("NameColumn"))
        nameColumn.title = L("名称")
        nameColumn.minWidth = 180
        nameColumn.width = 380
        nameColumn.resizingMask = .autoresizingMask
        nameColumn.sortDescriptorPrototype = NSSortDescriptor(
            key: FileSortField.name.rawValue,
            ascending: true
        )
        tableView.addTableColumn(nameColumn)

        let dateColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("DateColumn"))
        dateColumn.title = L("修改日期")
        dateColumn.minWidth = 130
        dateColumn.width = 165
        dateColumn.resizingMask = []
        dateColumn.sortDescriptorPrototype = NSSortDescriptor(
            key: FileSortField.dateModified.rawValue,
            ascending: true
        )
        tableView.addTableColumn(dateColumn)

        let sizeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SizeColumn"))
        sizeColumn.title = L("大小")
        sizeColumn.minWidth = 70
        sizeColumn.width = 95
        sizeColumn.resizingMask = []
        sizeColumn.headerCell.alignment = .right
        sizeColumn.sortDescriptorPrototype = NSSortDescriptor(
            key: FileSortField.size.rawValue,
            ascending: true
        )
        tableView.addTableColumn(sizeColumn)

        coordinator.refresh(in: tableView, items: items, reload: true)
        coordinator.syncSortDescriptor(in: tableView)
        coordinator.syncSelection(in: tableView)

        let scrollView = FileTableScrollView()
        scrollView.documentView = tableView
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
        guard let tableView = scrollView.documentView as? FileListTableView else { return }
        if let fileScrollView = scrollView as? FileDropScrollView {
            fileScrollView.acceptsFileDrop = !isReadOnly
            fileScrollView.onFileDrop = { urls in onDropURLs(urls) }
            fileScrollView.onReadOnlyDrop = { onDropReadOnly() }
        }
        context.coordinator.parent = self
        context.coordinator.refresh(in: tableView, items: items, reload: items != context.coordinator.loadedItems)
        context.coordinator.syncSortDescriptor(in: tableView)
        context.coordinator.syncSelection(in: tableView)
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSFilePromiseProviderDelegate {
        var parent: FileTableView
        weak var tableView: FileListTableView?
        private(set) var loadedItems: [MTPItem] = []

        private var isSyncingSelection = false
        private var isSyncingSort = false
        /// Fallback association for file promises if `userInfo` is lost.
        private var promiseItems: [ObjectIdentifier: MTPItem] = [:]

        init(_ parent: FileTableView) {
            self.parent = parent
            super.init()
        }

        func refresh(in tableView: NSTableView, items: [MTPItem], reload: Bool) {
            loadedItems = items
            if reload {
                tableView.reloadData()
            }
        }

        func syncSelection(in tableView: NSTableView) {
            let desired = IndexSet(
                parent.items.indices.filter { parent.selection.contains(parent.items[$0].id) }
            )
            guard tableView.selectedRowIndexes != desired else { return }

            isSyncingSelection = true
            tableView.selectRowIndexes(desired, byExtendingSelection: false)
            isSyncingSelection = false
        }

        func syncSortDescriptor(in tableView: NSTableView) {
            let desiredKey = parent.sortField.rawValue
            if let current = tableView.sortDescriptors.first,
               current.key == desiredKey,
               current.ascending == parent.sortAscending {
                return
            }

            isSyncingSort = true
            tableView.sortDescriptors = [
                NSSortDescriptor(key: desiredKey, ascending: parent.sortAscending)
            ]
            isSyncingSort = false
        }

        // MARK: Data source

        func numberOfRows(in tableView: NSTableView) -> Int {
            loadedItems.count
        }

        func tableView(
            _ tableView: NSTableView,
            viewFor tableColumn: NSTableColumn?,
            row: Int
        ) -> NSView? {
            guard row >= 0, row < loadedItems.count else { return nil }
            let item = loadedItems[row]

            switch tableColumn?.identifier.rawValue {
            case "NameColumn":
                let cell = nameCell(in: tableView)
                cell.textField?.stringValue = item.name
                cell.textField?.toolTip = item.name
                cell.imageView?.image = FileIconProvider.shared.icon(for: item)
                cell.toolTip = item.name
                return cell

            case "DateColumn":
                let cell = textCell(
                    in: tableView,
                    identifier: "DateCell",
                    alignment: .left,
                    secondary: true
                )
                cell.textField?.stringValue = Formatters.date(item.modificationDate)
                cell.toolTip = item.modificationDate.map { Formatters.date($0) }
                return cell

            case "SizeColumn":
                let cell = textCell(
                    in: tableView,
                    identifier: "SizeCell",
                    alignment: .right,
                    secondary: true
                )
                cell.textField?.stringValue = item.isFolder ? "—" : Formatters.bytes(item.size)
                cell.toolTip = item.isFolder ? L("文件夹") : Formatters.bytes(item.size)
                return cell

            default:
                return nil
            }
        }

        func tableView(
            _ tableView: NSTableView,
            pasteboardWriterForRow row: Int
        ) -> NSPasteboardWriting? {
            guard row >= 0, row < loadedItems.count else { return nil }
            let item = loadedItems[row]
            guard !item.isFolder else { return nil }

            let type = item.fileExtension.isEmpty
                ? UTType.data
                : (UTType(filenameExtension: item.fileExtension) ?? .data)

            // Do not subclass NSFilePromiseProvider: AppKit's initializer
            // re-enters [self init], which traps for Swift subclasses.
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            provider.userInfo = item
            promiseItems[ObjectIdentifier(provider)] = item
            return provider
        }

        // MARK: Delegate

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tableView = notification.object as? NSTableView else {
                return
            }

            var ids = Set<UInt32>()
            for index in tableView.selectedRowIndexes where index < loadedItems.count {
                ids.insert(loadedItems[index].id)
            }
            if parent.selection != ids {
                parent.selection = ids
            }
        }

        func tableView(
            _ tableView: NSTableView,
            sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]
        ) {
            guard !isSyncingSort, let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key,
                  let field = FileSortField(rawValue: key) else {
                return
            }
            if field != parent.sortField || descriptor.ascending != parent.sortAscending {
                parent.onSortChange(field, descriptor.ascending)
            }
        }

        // MARK: Drag & drop

        func tableView(
            _ tableView: NSTableView,
            validateDrop info: NSDraggingInfo,
            proposedRow row: Int,
            proposedDropOperation dropOperation: NSTableView.DropOperation
        ) -> NSDragOperation {
            let urls = fileURLs(from: info)
            guard !urls.isEmpty else { return [] }
            guard !parent.isReadOnly else {
                parent.onDropReadOnly()
                return []
            }
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }

        func tableView(
            _ tableView: NSTableView,
            acceptDrop info: NSDraggingInfo,
            row: Int,
            dropOperation: NSTableView.DropOperation
        ) -> Bool {
            let urls = fileURLs(from: info)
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

        // MARK: Menu & keyboard

        @objc func doubleClickedRow(_ sender: Any?) {
            guard let tableView, tableView.clickedRow >= 0,
                  tableView.clickedRow < loadedItems.count else { return }
            parent.onOpen(loadedItems[tableView.clickedRow])
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            let selected = selectedItems()

            if event.modifierFlags.contains(.command), event.keyCode == 125 { // Cmd+Down
                if selected.count == 1 {
                    parent.onOpen(selected[0])
                }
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
                if selected.count == 1 {
                    parent.onOpen(selected[0])
                }
                return true

            default:
                return false
            }
        }

        func contextMenu(forRow row: Int) -> NSMenu? {
            let selected = selectedItems()
            let clicked: MTPItem? = {
                guard row >= 0, row < loadedItems.count else { return nil }
                return loadedItems[row]
            }()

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

        @objc private func menuOpen(_ sender: Any?) {
            guard let item = selectedItems().first else { return }
            parent.onOpen(item)
        }

        private func selectedItems() -> [MTPItem] {
            guard let tableView else { return [] }
            return tableView.selectedRowIndexes.compactMap {
                $0 < loadedItems.count ? loadedItems[$0] : nil
            }
        }

        @objc private func menuDownload(_ sender: Any?) {
            let selected = selectedItems()
            guard !selected.isEmpty else { return }
            parent.onDownload(selected)
        }

        @objc private func menuRename(_ sender: Any?) {
            guard selectedItems().count == 1, let item = selectedItems().first else { return }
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

        // MARK: Cells

        private func nameCell(in tableView: NSTableView) -> NSTableCellView {
            let identifier = NSUserInterfaceItemIdentifier("NameCell")
            if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
                return existing
            }

            let cell = NSTableCellView()
            cell.identifier = identifier

            let imageView = NSImageView()
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleProportionallyDown
            cell.addSubview(imageView)
            cell.imageView = imageView

            let textField = NSTextField(labelWithString: "")
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.font = .systemFont(ofSize: 13)
            textField.lineBreakMode = .byTruncatingMiddle
            textField.maximumNumberOfLines = 1
            textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cell.addSubview(textField)
            cell.textField = textField

            NSLayoutConstraint.activate([
                imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 9),
                imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 18),
                imageView.heightAnchor.constraint(equalToConstant: 18),
                textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 7),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -7),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])

            return cell
        }

        private func textCell(
            in tableView: NSTableView,
            identifier: String,
            alignment: NSTextAlignment,
            secondary: Bool
        ) -> NSTableCellView {
            let identifier = NSUserInterfaceItemIdentifier(identifier)
            if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
                return existing
            }

            let cell = NSTableCellView()
            cell.identifier = identifier

            let textField = NSTextField(labelWithString: "")
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.font = secondary
                ? .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
                : .systemFont(ofSize: 13)
            textField.textColor = secondary ? .secondaryLabelColor : .labelColor
            textField.alignment = alignment
            textField.lineBreakMode = .byTruncatingTail
            textField.maximumNumberOfLines = 1
            cell.addSubview(textField)
            cell.textField = textField

            let leading = alignment == .right ? 4.0 : 10.0
            let trailing = alignment == .right ? 12.0 : 4.0
            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -trailing),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])

            return cell
        }
    }
}

// MARK: - Scroll view

/// NSScrollView does not automatically match the table's width to its clip
/// view. Without this, the fixed-size date/size columns get clipped at smaller
/// window widths instead of the name column shrinking.
final class FileTableScrollView: FileDropScrollView {
    override func layout() {
        super.layout()

        guard let tableView = documentView as? NSTableView else { return }
        let availableWidth = contentView.bounds.width
        guard availableWidth > 0 else { return }

        if abs(tableView.frame.width - availableWidth) > 0.5 {
            var frame = tableView.frame
            frame.size.width = availableWidth
            tableView.frame = frame
        }
    }
}

// MARK: - Table subclass

final class FileListTableView: NSTableView {
    var menuProvider: ((Int) -> NSMenu?)?
    var keyHandler: ((NSEvent) -> Bool)?

    override func layout() {
        super.layout()
        fitNameColumnToClipView()
    }

    /// The table's frame can be wider than the clip view because its columns
    /// define a preferred width. Shrink the flexible name column so the fixed
    /// date/size columns stay visible at narrow window sizes.
    private func fitNameColumnToClipView() {
        guard tableColumns.count >= 3, let clipView = superview else { return }

        let fixedWidth = tableColumns[1].width + tableColumns[2].width
        let spacing = intercellSpacing.width * CGFloat(tableColumns.count - 1)
        let available = clipView.bounds.width - fixedWidth - spacing
        guard available > 0 else { return }

        let nameWidth = max(tableColumns[0].minWidth, available)
        if abs(tableColumns[0].width - nameWidth) > 0.5 {
            tableColumns[0].width = nameWidth
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)

        if clickedRow >= 0, !selectedRowIndexes.contains(clickedRow) {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        }

        return menuProvider?(clickedRow) ?? super.menu(for: event)
    }

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingEntered(sender)
        if !operation.isEmpty {
            setDropHighlight(true)
        }
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropHighlight(false)
        super.draggingExited(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        setDropHighlight(false)
        super.concludeDragOperation(sender)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setDropHighlight(false)
        super.draggingEnded(sender)
    }

    private func setDropHighlight(_ highlighted: Bool) {
        wantsLayer = true
        layer?.borderWidth = highlighted ? 2 : 0
        layer?.borderColor = highlighted
            ? NSColor.controlAccentColor.withAlphaComponent(0.75).cgColor
            : nil
    }
}

