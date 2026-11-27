//
//  AndroidFileTransferHelper.swift
//  DroidBridge
//
//  Google's Android File Transfer installs a background agent that can grab the
//  MTP interface before DroidBridge gets a chance to. We only ever quit it when
//  the user explicitly asks us to.
//

import AppKit
import Foundation

@MainActor
enum AndroidFileTransferHelper {
    private static let bundleIdentifiers = [
        "com.google.android.mtpviewer",
        "com.google.android.mtpagent",
    ]

    static var runningApplications: [NSRunningApplication] {
        var apps = bundleIdentifiers.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0)
        }

        if apps.isEmpty {
            apps = NSWorkspace.shared.runningApplications.filter { app in
                if let identifier = app.bundleIdentifier,
                   identifier.hasPrefix("com.google.android.mtp") {
                    return true
                }
                return app.localizedName?.localizedCaseInsensitiveContains("Android File Transfer") ?? false
            }
        }

        var seen = Set<pid_t>()
        return apps.filter { seen.insert($0.processIdentifier).inserted && !$0.isTerminated }
    }

    static var isRunning: Bool {
        !runningApplications.isEmpty
    }

    /// Politely quits the app and its helper. Returns whether anything was running.
    @discardableResult
    static func terminateAll() -> Bool {
        let apps = runningApplications
        guard !apps.isEmpty else { return false }

        for app in apps {
            app.terminate()
        }

        // A helper that ignores the polite request should not keep the device hostage.
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            for app in apps where !app.isTerminated {
                app.forceTerminate()
            }
        }

        return true
    }
}
