//
//  SystemCameraHelper.swift
//  DroidBridge
//
//  macOS can hand PTP/MTP devices to the system camera daemon, which keeps
//  libmtp from claiming the USB interface. We only terminate it when the user
//  explicitly asks us to, from the connection error UI.
//

import Foundation

enum SystemCameraHelper {
    private static let processNames = ["ptpcamerad", "PTPCamera"]

    static var isRunning: Bool {
        processNames.contains(where: isProcessRunning)
    }

    static func terminateAll() {
        for name in processNames {
            // ptpcamerad ignores SIGTERM; SIGKILL reliably releases the PTP
            // interface. launchd may relaunch it, so callers should retry
            // immediately.
            _ = run("/usr/bin/pkill", ["-9", "-x", name])
        }
    }

    private static func isProcessRunning(_ name: String) -> Bool {
        run("/usr/bin/pgrep", ["-x", name]) == 0
    }

    @discardableResult
    private static func run(_ executable: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}
