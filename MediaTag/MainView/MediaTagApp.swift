//
//  MediaTagApp.swift
//  MediaTag
//
//  Created by Phil on 27/11/2026.
//

import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static var flac: UTType {
        UTType(filenameExtension: "flac", conformingTo: .audio) ?? .audio
    }
}

extension UTType {
    static var m4a: UTType {
        UTType(filenameExtension: "m4a", conformingTo: .audio) ?? .audio
    }
}

extension Notification.Name {
    static let openAudioFiles = Notification.Name("MediaTag.openAudioFiles")
}

@MainActor
@Observable
final class InspectorState {
    var existingArtworkSize: CGSize?
}

@main
struct MediaTagApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    
    //@State private var urlStore = IncomingURLStore()
    @State private var inspectorState = InspectorState()
    
    @FocusedValue(\.saveAction) private var saveAction
    @FocusedValue(\.renumberAction) private var renumberAction
    @FocusedValue(\.showTagRenamer) private var showTagRenamer
    @FocusedValue(\.undoTrackEdit) private var undoTrackEdit
    @FocusedValue(\.redoTrackEdit) private var redoTrackEdit
    @FocusedValue(\.canUndoTrackEdit) private var canUndo
    @FocusedValue(\.canRedoTrackEdit) private var canRedo
    
    
    static func openFilesPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Audio Files"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.mp3, .flac, .m4a, .audio, .folder]

        guard panel.runModal() == .OK else { return }

        NotificationCenter.default.post(
            name: .openAudioFiles,
            object: nil,
            userInfo: ["urls": panel.urls]
        )
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView(urlStore: appDelegate.urlStore)
                .environment(inspectorState)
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
                    MediaTagApp.openFilesPanel()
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
            
            CommandMenu("Tags") {
                Button("Renumber Track Numbers...") {
                    renumberAction?()
                }
                .disabled(renumberAction == nil)
   
                Button("Format Tags with Pattern…") {
                    showTagRenamer?.wrappedValue = true
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(showTagRenamer == nil)
                .help("Open the tag renamer for multiple edits to all selected files")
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
}



