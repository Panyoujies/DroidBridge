//
//  DeviceWorkspaceView.swift
//  DroidBridge
//

import SwiftUI

struct DeviceWorkspaceView: View {
    @EnvironmentObject private var device: DeviceManager
    @EnvironmentObject private var browser: FileBrowserModel

    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var windowSubtitle: String {
        let name = device.deviceInfo?.displayName ?? ""
        guard device.isPhotoMode else { return name }
        return name.isEmpty ? L("照片模式") : L("%@ · 照片模式", name)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 226, ideal: 264, max: 320)
        } detail: {
            FileBrowserView()
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle("DroidBridge")
        .navigationSubtitle(windowSubtitle)
        .searchable(
            text: $browser.searchText,
            placement: .toolbar,
            prompt: "搜索当前文件夹"
        )
        .onChange(of: browser.searchText) { _, _ in
            browser.pruneSelectionToVisible()
        }
    }
}
