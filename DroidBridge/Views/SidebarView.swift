//
//  SidebarView.swift
//  DroidBridge
//

import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var device: DeviceManager
    @EnvironmentObject private var browser: FileBrowserModel

    var body: some View {
        List {
            Section {
                DeviceCard()
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            Section("存储") {
                if device.storages.isEmpty {
                    Label("没有可用的存储", systemImage: "externaldrive.badge.questionmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(device.storages) { storage in
                        let isSelected = storage.id == browser.storageID

                        Button {
                            browser.openStorage(storage)
                        } label: {
                            StorageRow(
                                storage: storage,
                                isPrimary: storage.id == device.storages.first?.id,
                                isSelected: isSelected
                            )
                            .padding(.horizontal, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            sidebarFooter
        }
    }

    private var sidebarFooter: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                Image(systemName: device.isPhotoMode ? "photo" : "hand.draw")
                    .font(.system(size: 10))
                Text(L(device.isPhotoMode ? "照片模式（只读）：拖出文件即可下载" : "将文件拖入窗口即可上传"))
                    .font(.system(size: 10.5))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .background(.bar)
    }
}

// MARK: - Device card

private struct DeviceCard: View {
    @EnvironmentObject private var device: DeviceManager

    private var deviceSubtitle: String {
        if device.isDemo { return L("演示模式") }
        if device.isPhotoMode { return L("照片模式 · 已连接") }
        return L("已连接 · %@", device.deviceInfo?.subtitle ?? "MTP")
    }

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                Image(systemName: device.isPhotoMode ? "photo.on.rectangle" : "iphone")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.tint)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text(device.deviceInfo?.displayName ?? L("Android 设备"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text(deviceSubtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if device.isDemo {
                Text("DEMO")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.12), in: Capsule())
            }
        }
        .padding(9)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

// MARK: - Storage row

private struct StorageRow: View {
    let storage: MTPStorage
    let isPrimary: Bool
    let isSelected: Bool

    private var usageColor: Color {
        if storage.usedFraction >= 0.9 { return .red }
        if storage.usedFraction >= 0.75 { return .orange }
        return .accentColor
    }

    private var barColor: Color {
        if isSelected && storage.usedFraction < 0.75 { return .white }
        return usageColor
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isPrimary ? "internaldrive.fill" : "externaldrive.fill")
                .font(.system(size: 15))
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 5) {
                Text(storage.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)

                if storage.totalCapacity > 0 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(
                                    isSelected
                                        ? Color.white.opacity(0.25)
                                        : Color.primary.opacity(0.09)
                                )
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(3, proxy.size.width * storage.usedFraction))
                        }
                    }
                    .frame(height: 3)

                    Text(L("%@ 可用 · 共 %@", Formatters.bytes(storage.freeSpace), Formatters.bytes(storage.totalCapacity)))
                        .font(.system(size: 9.5))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.78) : Color.secondary)
                        .lineLimit(1)
                } else {
                    Text(storage.volumeIdentifier.isEmpty ? L("MTP 存储") : storage.volumeIdentifier)
                        .font(.system(size: 9.5))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.78) : Color.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
    }
}
