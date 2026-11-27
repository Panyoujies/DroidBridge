//
//  NoDeviceView.swift
//  DroidBridge
//

import SwiftUI

struct NoDeviceView: View {
    @EnvironmentObject private var device: DeviceManager

    @State private var pulse = false

    var body: some View {
        ZStack {
            background

            GeometryReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    contentColumn
                        .padding(.horizontal, 32)
                        .padding(.vertical, 36)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: proxy.size.height,
                            alignment: .center
                        )
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private var contentColumn: some View {
        VStack(spacing: 19) {
            illustration

            VStack(spacing: 7) {
                Text(title)
                    .font(.system(size: 26, weight: .semibold))
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                statusPill
                    .padding(.top, 2)
            }

            actions

            contextualFeedback

            Text("仍然无法连接？尝试更换 USB 数据线或端口。\n支持文件传输（MTP）与照片传输（PTP），无需开启 USB 调试。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .frame(maxWidth: 420)
    }

    @ViewBuilder
    private var contextualFeedback: some View {
        if device.androidFileTransferRunning
            || device.systemCameraServiceRunning
            || device.lastError != nil {
            VStack(spacing: 10) {
                if device.androidFileTransferRunning {
                    androidFileTransferCard
                } else if device.systemCameraServiceRunning {
                    systemCameraCard
                }

                if let error = device.lastError {
                    errorCard(error)
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Background & hero

    private var background: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(
                colors: [Color.accentColor.opacity(0.12), .clear],
                center: UnitPoint(x: 0.5, y: 0.02),
                startRadius: 10,
                endRadius: 380
            )
            RadialGradient(
                colors: [Color.accentColor.opacity(0.055), .clear],
                center: UnitPoint(x: 0.5, y: 1.02),
                startRadius: 10,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }

    private var illustration: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.accentColor.opacity(0.12), lineWidth: 1)
                .frame(width: 270, height: 270)
                .scaleEffect(pulse ? 1.04 : 0.97)
                .opacity(pulse ? 0.45 : 0.8)

            HStack(spacing: 22) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.primary)

                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.tint)

                Image(systemName: "iphone")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(.tint)
            }
            .symbolRenderingMode(.hierarchical)
            .padding(.horizontal, 32)
            .padding(.vertical, 23)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.11), radius: 24, y: 11)
            .overlay(alignment: .topTrailing) {
                Text("USB · MTP / PTP")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.thinMaterial, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                    }
                    .offset(x: -17, y: -10)
            }
        }
        .frame(height: 200)
    }

    private var title: String {
        device.phase == .connecting
            ? L("正在连接设备…")
            : L("未检测到 Android 设备")
    }

    private var subtitle: String {
        L("使用 USB 数据线连接手机，并在手机上选择“文件传输 / MTP”或“照片传输 / PTP”模式。")
    }

    private var statusPill: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(device.lastError == nil ? Color.accentColor : Color.orange)
                .frame(width: 6, height: 6)
                .opacity(pulse ? 0.45 : 1)

            Text(device.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    // MARK: - Conflict / error

    private var androidFileTransferCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 14))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 6) {
                Text("检测到 Android File Transfer 正在运行")
                    .font(.callout.weight(.semibold))

                Text("Google 的传输工具会在手机连接时占用设备。退出它之后，DroidBridge 才能访问手机存储。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    device.quitAndroidFileTransferAndRetry()
                } label: {
                    Label("退出 Android File Transfer 并连接", systemImage: "xmark.circle")
                }
                .controlSize(.small)
                .padding(.top, 1)
            }

            Spacer(minLength: 0)
        }
        .padding(13)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.16), lineWidth: 1)
        }
    }

    private var systemCameraCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "camera.fill")
                .foregroundStyle(.blue)
                .font(.system(size: 14))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 6) {
                Text("macOS 相机服务正在占用设备")
                    .font(.callout.weight(.semibold))

                Text("照片传输（PTP）模式需要独占设备。请退出系统相机服务（ptpcamerad），或关闭正在使用设备的“图像捕捉/照片”应用后重试。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    device.quitSystemCameraServiceAndRetry()
                } label: {
                    Label("退出系统相机服务并重试", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .padding(.top, 1)
            }

            Spacer(minLength: 0)
        }
        .padding(13)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.blue.opacity(0.14), lineWidth: 1)
        }
    }

    private func errorCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
                .font(.system(size: 14))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text("连接失败")
                    .font(.callout.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 8)

            Button {
                device.dismissError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("关闭")
        }
        .padding(13)
        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.red.opacity(0.14), lineWidth: 1)
        }
    }

    // MARK: - Actions

    private var actions: some View {
        Button {
            device.retry()
        } label: {
            HStack(spacing: 6) {
                if device.phase == .connecting {
                    SpinningIndicator(size: 11, color: .white)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
                Text(L(device.phase == .connecting ? "正在连接…" : "重新扫描"))
            }
            .frame(minWidth: 96)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(device.phase == .connecting)
    }
}
