//
//  MediaTagApp.swift
//  MediaTag
//
//  Created by Phil on 27/11/2026.
//

import SwiftUI

@main
struct MediaTagApp: App {
    @FocusedValue(\.saveAction) private var saveAction
    @FocusedValue(\.renumberAction) private var renumberAction
    @FocusedValue(\.showTagRenamer) private var showTagRenamer
    
    
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    saveAction?()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(saveAction == nil)
            }

            CommandMenu("Tracks") {
                Button("Renumber Track Numbers...") {
                    renumberAction?()
                }
                .disabled(renumberAction == nil)
            }
            
            CommandMenu("Tags") {
                Button("Format Tags with Pattern…") {
                    showTagRenamer?.wrappedValue = true
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(showTagRenamer == nil)
            }
        }
    }
}
