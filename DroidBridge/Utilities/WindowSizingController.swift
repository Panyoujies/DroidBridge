//
//  WindowSizingController.swift
//  DroidBridge
//
//  Keeps the waiting screen compact and expands the window for the browser.
//

import AppKit
import SwiftUI

struct WindowSizingController: NSViewRepresentable {
    let isConnected: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WindowObservingView {
        let view = WindowObservingView()
        let coordinator = context.coordinator
        coordinator.isConnected = isConnected
        view.onWindowChange = { window in
            coordinator.scheduleApply(window: window)
        }
        return view
    }

    func updateNSView(_ nsView: WindowObservingView, context: Context) {
        context.coordinator.isConnected = isConnected
        context.coordinator.scheduleApply(window: nsView.window)
    }

    final class Coordinator {
        var isConnected = false

        private let waitingWidth: CGFloat = 420
        private let waitingMinWidth: CGFloat = 420
        private let waitingMinHeight: CGFloat = 520
        private let connectedMinWidth: CGFloat = 940
        private let connectedMinHeight: CGFloat = 580
        private let defaultConnectedWidth: CGFloat = 980

        private weak var window: NSWindow?
        private var lastIsConnected: Bool?
        private var fullWidth: CGFloat = 0
        private var applyScheduled = false

        /// Never resize the NSWindow from inside SwiftUI's layout/rendering
        /// pass. Doing so asks NSHostingView to lay out reentrantly.
        func scheduleApply(window: NSWindow?) {
            guard window != nil, !applyScheduled else { return }
            applyScheduled = true

            DispatchQueue.main.async { [weak self, weak window] in
                guard let self else { return }
                self.applyScheduled = false
                self.apply(isConnected: self.isConnected, window: window)
            }
        }

        func apply(isConnected: Bool, window: NSWindow?) {
            guard let window else { return }

            if self.window !== window {
                self.window = window
                self.lastIsConnected = nil
            }

            // Remember a restored wide window when the app opens already
            // connected. A restored waiting frame should not become the
            // preferred browsing width; use the design's 1080pt default.
            if lastIsConnected == nil, isConnected, fullWidth == 0,
               window.frame.width >= connectedMinWidth {
                fullWidth = max(defaultConnectedWidth, window.frame.width)
            }

            guard lastIsConnected != isConnected else {
                updateMinSize(for: window, connected: isConnected)
                return
            }

            let animate = lastIsConnected != nil

            if isConnected {
                let target = fullWidth > 0
                    ? max(connectedMinWidth, fullWidth)
                    : defaultConnectedWidth
                resize(window, width: target, animate: animate)
                updateMinSize(for: window, connected: true)
            } else {
                if lastIsConnected == true, window.frame.width >= connectedMinWidth {
                    fullWidth = max(defaultConnectedWidth, window.frame.width)
                }
                updateMinSize(for: window, connected: false)
                resize(window, width: waitingWidth, animate: animate)
                scheduleWaitingResize(for: window)
            }

            lastIsConnected = isConnected
        }

        /// NSWindow may restore its autosaved frame just after the first
        /// layout pass. Re-apply the compact width once the window has settled.
        private func scheduleWaitingResize(for window: NSWindow) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak window] in
                guard let self,
                      let window,
                      !self.isConnected else {
                    return
                }
                self.updateMinSize(for: window, connected: false)
                self.resize(window, width: self.waitingWidth, animate: true)
            }
        }

        private func updateMinSize(for window: NSWindow, connected: Bool) {
            let size = connected
                ? NSSize(width: connectedMinWidth, height: connectedMinHeight)
                : NSSize(width: waitingMinWidth, height: waitingMinHeight)

            if abs(window.contentMinSize.width - size.width) > 0.5
                || abs(window.contentMinSize.height - size.height) > 0.5 {
                window.contentMinSize = size
            }
        }

        private func resize(_ window: NSWindow, width: CGFloat, animate: Bool) {
            var target = max(width, window.contentMinSize.width)
            if let screen = window.screen {
                target = min(
                    target,
                    max(window.contentMinSize.width, screen.visibleFrame.width - 24)
                )
            }

            var frame = window.frame
            guard abs(frame.width - target) > 0.5 else { return }

            let centerX = frame.midX
            let top = frame.maxY
            frame.size.width = target
            frame.origin.x = centerX - target / 2
            frame.origin.y = top - frame.height

            if let screen = window.screen {
                frame = window.constrainFrameRect(frame, to: screen)
            }

            window.setFrame(frame, display: true, animate: animate)
        }
    }
}

final class WindowObservingView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}
