//
//  SpinningIndicator.swift
//  DroidBridge
//
//  A lightweight indeterminate spinner. SwiftUI's circular ProgressView is
//  backed by NSProgressIndicator on macOS and can emit intrinsic-size layout
//  warnings in narrow/compact rows, so keep this indicator pure SwiftUI.
//

import SwiftUI

struct SpinningIndicator: View {
    var size: CGFloat = 12
    var color: Color = .secondary

    @State private var isSpinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(
                color,
                style: StrokeStyle(lineWidth: max(1.2, size * 0.12), lineCap: .round)
            )
            .frame(width: size, height: size)
            .rotationEffect(.degrees(isSpinning ? 360 : 0))
            .animation(
                .linear(duration: 0.8).repeatForever(autoreverses: false),
                value: isSpinning
            )
            .onAppear { isSpinning = true }
            .accessibilityHidden(true)
    }
}
