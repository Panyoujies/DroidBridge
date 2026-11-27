//
//  DroidBridgeApp.swift
//  DroidBridge
//

import SwiftUI

@main
struct DroidBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var deviceManager = DeviceManager()
    @StateObject private var browser = FileBrowserModel()
    @StateObject private var transfers = TransferCenter()
    @StateObject private var thumbnails = ThumbnailStore()

    var body: some Scene {
        Window("DroidBridge", id: "main") {
            ContentView()
                .environmentObject(deviceManager)
                .environmentObject(browser)
                .environmentObject(transfers)
                .environmentObject(thumbnails)
                .background(
                    WindowSizingController(isConnected: deviceManager.isConnected)
                )
                .frame(
                    minWidth: deviceManager.isConnected ? 980 : 420,
                    idealWidth: deviceManager.isConnected ? 980 : 420,
                    maxWidth: .infinity,
                    minHeight: deviceManager.isConnected ? 580 : 520,
                    idealHeight: 720,
                    maxHeight: .infinity
                )
        }
        .defaultSize(width: 420, height: 720)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            AppCommands(
                device: deviceManager,
                browser: browser,
                transfers: transfers
            )
        }
    }
}
