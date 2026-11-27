//
//  Localization.swift
//  DroidBridge
//
//  Keys are the Simplified Chinese source strings. SwiftUI literal Text,
//  Button and alert labels use the same keys automatically; this helper is
//  for computed strings, AppKit controls and format strings.
//

import Foundation

func L(_ key: String, _ arguments: CVarArg...) -> String {
    let format = NSLocalizedString(key, comment: "")
    guard !arguments.isEmpty else { return format }
    return String(format: format, locale: Locale.current, arguments: arguments)
}
