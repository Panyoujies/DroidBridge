//
//  BreadcrumbBar.swift
//  DroidBridge
//

import SwiftUI

struct BreadcrumbBar: View {
    @EnvironmentObject private var browser: FileBrowserModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(browser.path.indices), id: \.self) { index in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 1)
                        }
                        breadcrumb(for: browser.path[index], at: index)
                    }
                }
                .padding(.horizontal, 12)
            }

            Spacer(minLength: 0)

            if browser.isRefreshing {
                SpinningIndicator(size: 10)
                    .padding(.trailing, 12)
            }
        }
        .frame(height: 34)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.55))
                .frame(height: 1)
        }
    }

    private func breadcrumb(for component: FileBrowserModel.PathComponent, at index: Int) -> some View {
        let isLast = index == browser.path.count - 1

        return Button {
            browser.openPathComponent(at: index)
        } label: {
            HStack(spacing: 5) {
                if index == 0 {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(component.name)
                    .font(.system(size: 11.5, weight: isLast ? .semibold : .regular))
                    .foregroundStyle(isLast ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                isLast ? Color.primary.opacity(0.06) : Color.clear,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLast || browser.isMutating)
        .help(Text(isLast ? component.name : L("前往“%@”", component.name)))
    }
}
