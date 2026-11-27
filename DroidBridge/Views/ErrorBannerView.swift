//
//  ErrorBannerView.swift
//  DroidBridge
//

import SwiftUI

struct ErrorBannerView: View {
    let message: String
    var onRetry: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12, weight: .semibold))

            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(3)
                .textSelection(.enabled)

            Spacer(minLength: 8)

            if let onRetry {
                Button("重试", action: onRetry)
                    .controlSize(.small)
            }

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("关闭")
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.orange.opacity(0.18))
                .frame(height: 1)
        }
    }
}
