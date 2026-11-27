//
//  FileBrowserView.swift
//  DroidBridge
//

import AppKit
import SwiftUI

enum FileViewMode: String {
    case list
    case grid
}

struct FileBrowserView: View {
    @EnvironmentObject private var device: DeviceManager
    @EnvironmentObject private var browser: FileBrowserModel
    @EnvironmentObject private var transfers: TransferCenter
    @EnvironmentObject private var thumbnails: ThumbnailStore

    @AppStorage("DroidBridgeFileViewMode") private var viewModeRaw = FileViewMode.list.rawValue
    @State private var newFolderName = ""
    @State private var renameName = ""
    @State private var renameTarget: MTPItem?
    @State private var deleteTarget: [MTPItem] = []

    private var viewMode: FileViewMode {
        FileViewMode(rawValue: viewModeRaw) ?? .list
    }

    private var hasLocation: Bool {
        browser.currentLocation != nil
    }

    private var isReadOnly: Bool {
        device.isPhotoMode
    }

    private var isRenamePresented: Binding<Bool> {
        Binding(
            get: { browser.itemPendingRename != nil },
            set: { presented in
                if !presented { browser.itemPendingRename = nil }
            }
        )
    }

    private var isDeletePresented: Binding<Bool> {
        Binding(
            get: { browser.pendingDeletion != nil },
            set: { presented in
                if !presented { browser.pendingDeletion = nil }
            }
        )
    }

    private var deleteTitle: String {
        if deleteTarget.count == 1, let item = deleteTarget.first {
            return L("删除“%@”？", item.name)
        }
        return L("删除 %ld 个项目？", deleteTarget.count)
    }

    private var deleteMessage: String {
        if deleteTarget.contains(where: \.isFolder) {
            return L("文件夹及其中的所有内容都将被永久删除。此操作无法撤销。")
        }
        return L("所选项目将被永久删除。此操作无法撤销。")
    }

    var body: some View {
        VStack(spacing: 0) {
            BreadcrumbBar()

            if let error = browser.errorMessage {
                ErrorBannerView(
                    message: error,
                    onRetry: { browser.reload() },
                    onDismiss: { browser.errorMessage = nil }
                )
            }

            ZStack {
                fileContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                overlayContent
            }
            .background(Color(nsColor: .textBackgroundColor))

            Divider()
            FileStatusBar()
        }
        .toolbar { toolbarContent }
        .alert("新建文件夹", isPresented: $browser.wantsNewFolder) {
            TextField("文件夹名称", text: $newFolderName)
            Button("取消", role: .cancel) {
                newFolderName = ""
            }
            Button("创建") {
                browser.createFolder(named: newFolderName)
                newFolderName = ""
            }
        } message: {
            Text(L("在“%@”中新建文件夹", browser.currentFolderName))
        }
        .onChange(of: browser.wantsNewFolder) { _, wants in
            if wants { newFolderName = "" }
        }
        .onChange(of: browser.itemPendingRename) { _, item in
            guard let item else { return }
            renameTarget = item
            renameName = item.name
        }
        .alert("重命名", isPresented: isRenamePresented) {
            TextField("名称", text: $renameName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let renameTarget {
                    browser.rename(renameTarget, to: renameName)
                }
            }
        } message: {
            Text(L("为“%@”输入新名称", renameTarget?.name ?? ""))
        }
        .onChange(of: browser.pendingDeletion) { _, items in
            guard let items else { return }
            deleteTarget = items
        }
        .alert(deleteTitle, isPresented: isDeletePresented) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                browser.delete(items: deleteTarget)
                deleteTarget = []
            }
        } message: {
            Text(deleteMessage)
        }
    }

    @ViewBuilder
    private var fileContent: some View {
        if viewMode == .grid {
            FileGridView(
                items: browser.visibleItems,
                selection: $browser.selection,
                isReadOnly: isReadOnly,
                thumbnails: thumbnails,
                onOpen: { browser.openItem($0) },
                onDownload: { transfers.promptDownload(items: $0) },
                onRename: { browser.itemPendingRename = $0 },
                onRequestDelete: { items in
                    browser.selection = Set(items.map(\.id))
                    deleteTarget = items
                    browser.pendingDeletion = items
                },
                onNewFolder: { browser.wantsNewFolder = true },
                onRefresh: { browser.reload() },
                onDropURLs: { browser.upload(urls: $0) },
                onDropReadOnly: {
                    browser.errorMessage = L("照片传输模式为只读，不支持上传。")
                },
                promiseDownload: { item, url, completion in
                    transfers.downloadForPromise(item: item, to: url, completion: completion)
                }
            )
        } else {
            FileTableView(
                items: browser.visibleItems,
                selection: $browser.selection,
                sortField: browser.sortField,
                sortAscending: browser.sortAscending,
                isReadOnly: isReadOnly,
                onOpen: { browser.openItem($0) },
                onSortChange: { field, ascending in
                    browser.setSort(field: field, ascending: ascending)
                },
                onDownload: { transfers.promptDownload(items: $0) },
                onRename: { browser.itemPendingRename = $0 },
                onRequestDelete: { items in
                    browser.selection = Set(items.map(\.id))
                    deleteTarget = items
                    browser.pendingDeletion = items
                },
                onNewFolder: { browser.wantsNewFolder = true },
                onRefresh: { browser.reload() },
                onDropURLs: { browser.upload(urls: $0) },
                onDropReadOnly: {
                    browser.errorMessage = L("照片传输模式为只读，不支持上传。")
                },
                promiseDownload: { item, url, completion in
                    transfers.downloadForPromise(item: item, to: url, completion: completion)
                }
            )
        }
    }

    // MARK: - Overlay

    @ViewBuilder
    private var overlayContent: some View {
        if browser.isLoading && browser.items.isEmpty {
            VStack(spacing: 10) {
                SpinningIndicator(size: 18)
                Text("正在读取…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .shadow(color: .black.opacity(0.10), radius: 18, y: 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        } else if !browser.isLoading, browser.visibleItems.isEmpty, browser.errorMessage == nil {
            emptyState
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: emptyStateIcon)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.tertiary)

            Text(emptyStateTitle)
                .font(.title3.weight(.medium))
                .foregroundStyle(.secondary)

            if let subtitle = emptyStateSubtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(40)
    }

    private var emptyStateIcon: String {
        if browser.path.isEmpty { return "externaldrive.badge.questionmark" }
        if !browser.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "magnifyingglass"
        }
        return "folder"
    }

    private var emptyStateTitle: String {
        if browser.path.isEmpty { return L("没有可用的存储") }
        if !browser.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L("没有匹配的项目")
        }
        return L("此文件夹为空")
    }

    private var emptyStateSubtitle: String? {
        if browser.path.isEmpty {
            return L("设备没有向系统报告可访问的存储。请解锁手机后重试。")
        }
        if !browser.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        if isReadOnly {
            return L("照片传输模式为只读，可将文件拖出窗口下载")
        }
        return L("将文件拖入此窗口即可上传")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                browser.goUp()
            } label: {
                Image(systemName: "chevron.backward")
            }
            .help("返回上一级 (⌘↑)")
            .disabled(!browser.canGoUp || browser.isMutating)

            Button {
                browser.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("刷新 (⌘R)")
            .disabled(!hasLocation || browser.isMutating)
        }

        ToolbarItem(placement: .primaryAction) {
            Picker("视图", selection: $viewModeRaw) {
                viewModeIcon(
                    named: NSImage.iconViewTemplateName,
                    fallbackSymbol: "square.grid.2x2"
                )
                .tag(FileViewMode.grid.rawValue)

                viewModeIcon(
                    named: NSImage.listViewTemplateName,
                    fallbackSymbol: "list.bullet"
                )
                .tag(FileViewMode.list.rawValue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("切换列表 / 图标视图")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if !isReadOnly {
                Button {
                    browser.uploadHere()
                } label: {
                    Label("上传", systemImage: "arrow.up.circle")
                }
                .labelStyle(.iconOnly)
                .help("上传文件… (⇧⌘U)")
                .disabled(!hasLocation || browser.isMutating)
            }

            Button {
                browser.downloadSelection()
            } label: {
                Label("下载", systemImage: "arrow.down.circle")
            }
            .labelStyle(.iconOnly)
            .help("下载所选项目… (⇧⌘D)")
            .disabled(browser.selection.isEmpty || browser.isMutating)

            if !isReadOnly {
                Button {
                    browser.wantsNewFolder = true
                } label: {
                    Label("新建文件夹", systemImage: "folder.badge.plus")
                }
                .labelStyle(.iconOnly)
                .help("新建文件夹 (⇧⌘N)")
                .disabled(!hasLocation || browser.isMutating)

                Button {
                    browser.requestDeleteSelection()
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .labelStyle(.iconOnly)
                .help("删除所选项目 (⌘⌫)")
                .disabled(browser.selection.isEmpty || browser.isMutating)
            }

            Menu {
                Menu("排序方式") {
                    sortOption(L("名称（升序）"), field: .name, ascending: true)
                    sortOption(L("名称（降序）"), field: .name, ascending: false)
                    Divider()
                    sortOption(L("修改日期（新→旧）"), field: .dateModified, ascending: false)
                    sortOption(L("修改日期（旧→新）"), field: .dateModified, ascending: true)
                    Divider()
                    sortOption(L("大小（小→大）"), field: .size, ascending: true)
                    sortOption(L("大小（大→小）"), field: .size, ascending: false)
                }
                .disabled(browser.visibleItems.isEmpty)

                Divider()

                if !isReadOnly {
                    Button("重命名…") {
                        browser.beginRenameSelection()
                    }
                    .disabled(browser.selection.count != 1 || browser.isMutating)

                    Divider()
                }

                Button("全选") {
                    browser.selection = Set(browser.visibleItems.map(\.id))
                }
                .disabled(browser.visibleItems.isEmpty)

                Button("取消选择") {
                    browser.selection.removeAll()
                }
                .disabled(browser.selection.isEmpty)

                Divider()

                Button("刷新") {
                    browser.reload()
                }
                .disabled(!hasLocation || browser.isMutating)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .help("更多操作")
        }
    }

    /// Uses AppKit's own Finder view-switcher artwork so the control matches
    /// the system's icon-view / list-view buttons.
    @ViewBuilder
    private func viewModeIcon(named name: NSImage.Name, fallbackSymbol: String) -> some View {
        Group {
            if let image = NSImage(named: name) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSymbol)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: 18, height: 18)
    }

    private func sortOption(
        _ title: String,
        field: FileSortField,
        ascending: Bool
    ) -> some View {
        let selected = browser.sortField == field && browser.sortAscending == ascending
        return Button {
            browser.setSort(field: field, ascending: ascending)
        } label: {
            if selected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}
