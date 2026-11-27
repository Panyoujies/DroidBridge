//
//  TransfersView.swift
//  DroidBridge
//

import AppKit
import SwiftUI

struct FileStatusBar: View {
    @EnvironmentObject private var device: DeviceManager
    @EnvironmentObject private var browser: FileBrowserModel

    private var storage: MTPStorage? {
        guard let id = browser.storageID else { return nil }
        return device.storages.first { $0.id == id }
    }

    var body: some View {
        HStack(spacing: 8) {
            if browser.isMutating {
                SpinningIndicator(size: 10)
                Text("正在处理…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text(browser.statusSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                if let storage, storage.totalCapacity > 0 {
                    Text("·")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text(L("%@ 可用", Formatters.bytes(storage.freeSpace)))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            if device.isPhotoMode {
                Label("照片模式", systemImage: "camera.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if !browser.selection.isEmpty {
                Text(L("已选择 %ld 项", browser.selection.count))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            TransferStatusButton()
        }
        .padding(.horizontal, 13)
        .frame(height: 28)
        .background(.bar)
    }
}

struct TransferStatusButton: View {
    @EnvironmentObject private var transfers: TransferCenter

    var body: some View {
        if !transfers.tasks.isEmpty {
            Button {
                transfers.isPopoverPresented.toggle()
            } label: {
                HStack(spacing: 6) {
                    if let active = transfers.activeTasks.first {
                        ProgressView(value: active.fraction)
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .frame(width: 46)
                        Text(activeCountLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else if transfers.hasUnfinishedFailures {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                        Text("传输")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text("传输")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("查看传输")
            .popover(isPresented: $transfers.isPopoverPresented, arrowEdge: .bottom) {
                TransfersPopoverView()
                    .environmentObject(transfers)
            }
        }
    }

    private var activeCountLabel: String {
        let count = transfers.activeTasks.count
        if count <= 1 {
            return L("传输中 %@", Formatters.percentage(transfers.overallFraction))
        }
        return L("传输中 %ld 项", count)
    }
}

struct TransfersPopoverView: View {
    @EnvironmentObject private var transfers: TransferCenter

    private var activeTasks: [TransferTask] {
        transfers.activeTasks
    }

    private var finishedTasks: [TransferTask] {
        transfers.tasks.filter { $0.state.isFinished }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("传输")
                    .font(.headline)
                Spacer()
                if !finishedTasks.isEmpty {
                    Button("清除记录") {
                        transfers.clearFinished()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    if !activeTasks.isEmpty {
                        sectionHeader(L("进行中"), count: activeTasks.count)
                        ForEach(activeTasks) { task in
                            TransferRow(task: task)
                        }
                    }

                    if !finishedTasks.isEmpty {
                        sectionHeader(L("最近"), count: finishedTasks.count)
                        ForEach(Array(finishedTasks.reversed())) { task in
                            TransferRow(task: task)
                        }
                    }
                }
            }
            .frame(height: scrollHeight)
        }
        .frame(width: 410)
    }

    /// Give the scroll view a concrete height so a popover doesn't collapse
    /// and clip the last row. Long histories still scroll within the cap.
    private var scrollHeight: CGFloat {
        let rowCount = activeTasks.count + finishedTasks.count
        let sectionCount = (activeTasks.isEmpty ? 0 : 1) + (finishedTasks.isEmpty ? 0 : 1)
        let estimate = CGFloat(rowCount) * 100 + CGFloat(sectionCount) * 30 + 20
        return min(max(estimate, 130), 390)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

private struct TransferRow: View {
    @ObservedObject var task: TransferTask
    @EnvironmentObject private var transfers: TransferCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: task.kind.iconName)
                    .font(.system(size: 17))
                    .foregroundStyle(iconColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(task.detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)
                stateLabel
            }

            if task.state.isActive {
                ProgressView(value: task.fraction)
                    .progressViewStyle(.linear)
                    .controlSize(.small)

                HStack {
                    Text(progressText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("取消") {
                        transfers.cancel(task)
                    }
                    .buttonStyle(.link)
                    .font(.caption2)
                }
            } else if case .failed(let message) = task.state {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            } else if task.state == .completed,
                      task.kind == .download,
                      let destination = task.destination {
                HStack(spacing: 8) {
                    Text(task.statusDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([destination])
                    }
                    .buttonStyle(.link)
                    .font(.caption2)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.4))
                .frame(height: 1)
                .padding(.leading, 40)
        }
    }

    private var iconColor: Color {
        switch task.state {
        case .failed: return .red
        case .cancelled: return .secondary
        default: return .accentColor
        }
    }

    @ViewBuilder
    private var stateLabel: some View {
        switch task.state {
        case .queued:
            Text("等待中")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .running:
            Text(Formatters.percentage(task.fraction))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.green)
        case .cancelled:
            Text("已取消")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .failed:
            Text("失败")
                .font(.caption2)
                .foregroundStyle(.red)
        }
    }

    private var progressText: String {
        if task.totalBytes > 0 {
            return "\(Formatters.bytes(task.completedBytes)) / \(Formatters.bytes(task.totalBytes))"
        }
        if task.fraction > 0 {
            return Formatters.percentage(task.fraction)
        }
        return task.statusDetail
    }
}
