//
//  MediaTagApp.swift
//  MediaTag
//
//  Created by Phil on 27/11/2026.
//

import SwiftUI
import UniformTypeIdentifiers


extension Notification.Name {
    static let openAudioFiles = Notification.Name("MediaTag.openAudioFiles")
}


@main
struct MediaTagApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    
    @State private var urlStore = IncomingURLStore()
    
    @FocusedValue(\.saveAction) private var saveAction
    @FocusedValue(\.renumberAction) private var renumberAction
    @FocusedValue(\.showTagRenamer) private var showTagRenamer
    @FocusedValue(\.undoTrackEdit) private var undoTrackEdit
    @FocusedValue(\.redoTrackEdit) private var redoTrackEdit
    @FocusedValue(\.canUndoTrackEdit) private var canUndo
    @FocusedValue(\.canRedoTrackEdit) private var canRedo
    
    var body: some Scene {
        WindowGroup {
            ContentView(urlStore: appDelegate.urlStore)
        }
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    saveAction?()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(saveAction == nil)
            }
            
            CommandGroup(after: .newItem) {
                Button("Open Audio Files…") {
                    openFilesPanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Tag Change") {
                    undoTrackEdit?()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!(canUndo ?? false))
                
                Button("Redo Tag Change") {
                    redoTrackEdit?()
                }
                .keyboardShortcut("z", modifiers: [.shift, .command])
                .disabled(!(canRedo ?? false))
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
            
            HelpCommands()

        }
        
        Window("MediaTag User Guide", id: "help-window") {
            UserGuideView()
        }
        .defaultSize(width: 720, height: 560)
    }
    
    
    private struct HelpCommands: Commands {
        @Environment(\.openWindow) private var openWindow

        var body: some Commands {
            CommandGroup(replacing: .help) {
                Button("MediaTag User Guide") {
                    openWindow(id: "help-window")
                }
                .keyboardShortcut("?", modifiers: [.command, .shift])
            }
        }
    }
    
    private func openFilesPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Audio Files"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true // set to false if you only want individual files
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.mp3, .audio, .folder] // adjust to match what your importer accepts
        
        guard panel.runModal() == .OK else { return }
        
        NotificationCenter.default.post(
            name: .openAudioFiles,
            object: nil,
            userInfo: ["urls": panel.urls]
        )
    }
}


