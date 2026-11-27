//
//  AppCommands.swift
//  DroidBridge
//

import AppKit
import SwiftUI

struct AppCommands: Commands {
    @ObservedObject var device: DeviceManager
    @ObservedObject var browser: FileBrowserModel
    @ObservedObject var transfers: TransferCenter

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L("新建文件夹…")) {
                browser.wantsNewFolder = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(!device.isConnected || browser.currentLocation == nil || device.isPhotoMode)
        }

        CommandGroup(after: .saveItem) {
            Divider()

            Button(L("上传文件…")) {
                browser.uploadHere()
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .disabled(!device.isConnected || browser.currentLocation == nil || device.isPhotoMode)

            Button(L("下载所选项目…")) {
                browser.downloadSelection()
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(browser.selection.isEmpty)

            Button(L("重命名…")) {
                browser.beginRenameSelection()
            }
            .disabled(browser.selection.count != 1 || device.isPhotoMode)

            Button(L("删除所选项目")) {
                browser.requestDeleteSelection()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(browser.selection.isEmpty || device.isPhotoMode)
        }

        CommandMenu(L("设备")) {
            Button(L("上一级")) {
                browser.goUp()
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(!browser.canGoUp)

            Button(L("刷新")) {
                browser.reload()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!device.isConnected)

            Divider()

            Button(L(device.isConnected ? "刷新存储信息" : "重新扫描设备")) {
                device.retry()
            }

            if device.androidFileTransferRunning {
                Button(L("退出 Android File Transfer 并重试")) {
                    device.quitAndroidFileTransferAndRetry()
                }
            }

            if device.systemCameraServiceRunning {
                Button(L("退出系统相机服务并重试")) {
                    device.quitSystemCameraServiceAndRetry()
                }
            }

            Divider()

            Button(L("清除传输记录")) {
                transfers.clearFinished()
            }
            .disabled(!transfers.tasks.contains(where: { $0.state.isFinished }))
        }

        CommandGroup(replacing: .help) {
            Button(L("连接帮助")) {
                showConnectionHelp()
            }
        }
    }

    private func showConnectionHelp() {
        let alert = NSAlert()
        alert.messageText = L("连接 Android 设备")
        alert.informativeText = L("""
        1. 使用支持数据传输的 USB 线连接手机与 Mac。
        2. 解锁手机，下拉通知栏，点击 USB 选项并选择“文件传输 / MTP”或“照片传输 / PTP”。
        3. 如果安装了 Android File Transfer，请退出它，它会占用设备。
        4. 照片传输模式需要独占 PTP 接口，DroidBridge 可能会退出系统相机服务（ptpcamerad）以连接设备。
        5. 照片传输模式为只读，支持浏览和下载，不支持上传/新建/重命名/删除。
        6. 如果仍然无法检测到设备，请更换数据线或 USB 端口后重试。
        """)
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("好"))
        alert.runModal()
    }
}
