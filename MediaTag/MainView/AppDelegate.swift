//
//  AppDelegate.swift
//  MediaTag
//
//  Created by Phil on 11/12/2026.
//
//  Bridges AppKit file-open events (e.g. Finder "Open With" or Dock drops)
//  into SwiftUI state via IncomingURLStore.
//

import AppKit

// MARK: - Application Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    let urlStore = IncomingURLStore()

    func application(_ application: NSApplication, open urls: [URL]) {
        // Normalize paths (resolving symlinks and relative segments) before deduplication downstream.
        let normalized = urls.map(\.standardizedFileURL)
        guard !normalized.isEmpty else { return }
        // Hop to the main actor since ContentView observes pendingURLs on the UI thread.
        Task { @MainActor in
            urlStore.pendingURLs.append(contentsOf: normalized)
            //let summary = normalized.map(\.path).joined(separator: "\n")
            //showMessage(title: "Received URLs (\(normalized.count))", message: summary)
        }
        
    }
}

// MARK: - Shared URL Queue

/// Observable buffer of file/folder URLs delivered by macOS before or after ContentView appears.
@Observable
final class IncomingURLStore {
    var pendingURLs: [URL] = []
}

// MARK: - Alert Helpers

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
