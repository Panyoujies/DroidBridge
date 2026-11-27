//
//  ContentView.swift
//  DroidBridge
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var deviceManager: DeviceManager
    @EnvironmentObject private var browser: FileBrowserModel
    @EnvironmentObject private var transfers: TransferCenter
    @EnvironmentObject private var thumbnails: ThumbnailStore

    @State private var configured = false

    private var isConnected: Bool {
        deviceManager.phase == .connected
    }

    var body: some View {
        Group {
            if isConnected {
                DeviceWorkspaceView()
                    .transition(.opacity)
            } else {
                NoDeviceView()
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeInOut(duration: 0.22), value: isConnected)
        .task(id: deviceManager.sessionID) {
            thumbnails.configure(deviceManager: deviceManager)
            thumbnails.reset()
            if !configured {
                configured = true
                browser.configure(deviceManager: deviceManager, transferCenter: transfers)
                transfers.configure(deviceManager: deviceManager, browser: browser)
                deviceManager.start()
            }
            browser.deviceDidChange()
        }
        .onChange(of: deviceManager.storages) { _, _ in
            browser.storagesDidChange()
        }
    }
}
