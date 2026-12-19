//
//  AppDelegate.swift
//  MediaTag
//
//  Created by Phil on 11/12/2026.
//

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let urlStore = IncomingURLStore()

    func application(_ application: NSApplication, open urls: [URL]) {
        let normalized = urls.map(\.standardizedFileURL)
        guard !normalized.isEmpty else { return }
        Task { @MainActor in
            urlStore.pendingURLs.append(contentsOf: normalized)
            //let summary = normalized.map(\.path).joined(separator: "\n")
            //showMessage(title: "Received URLs (\(normalized.count))", message: summary)
        }
        
    }
}

@Observable
final class IncomingURLStore {
    var pendingURLs: [URL] = []
}

extension AppDelegate {
    @MainActor
    func showMessage(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
