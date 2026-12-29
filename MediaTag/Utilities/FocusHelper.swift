//
//  FocusHelper.swift
//  MediaTag
//
//  Created by Phil on 12/12/2026.
//
//  Text input wrappers that select their entire contents on initial click-focus,
//  making it faster to overwrite existing tag values or "<varies>" placeholders.
//

import SwiftUI
import AppKit

// MARK: - Select-On-Click TextField

struct SelectOnClickTextField: View {
    
    let title: String
    @Binding var text: String
    
    @FocusState private var isFocused: Bool
    @State private var mouseUpMonitor: Any?
    @State private var hasSelectedOnEntry = false
    
    init(_ title: String = "", text: Binding<String>) {
        self.title = title
        self._text = text
    }
    
    var body: some View {
        TextField(title, text: $text)
            .focused($isFocused)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(isFocused ? 0.14 : 0.08))
            )
            .onChange(of: isFocused) { _, focused in
                removeMonitor()
                hasSelectedOnEntry = false
                guard focused else { return }
                
                // Focus changes on mouse-down, before AppKit places the caret on mouse-up
                // (which would wipe out an immediate selectAll). Wait for the matching
                // leftMouseUp and dispatch selectAll asynchronously so AppKit finishes first.
                mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
                    DispatchQueue.main.async {
                        guard isFocused, !hasSelectedOnEntry else { return }
                        hasSelectedOnEntry = true
                        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
                            textView.selectAll(nil)
                        }
                    }
                    removeMonitor()
                    return event
                }
            }
            .onDisappear {
                removeMonitor()
            }
    }
    
    private func removeMonitor() {
        if let monitor = mouseUpMonitor {
            NSEvent.removeMonitor(monitor)
            mouseUpMonitor = nil
        }
    }
}

// MARK: - Select-On-Click TextEditor

/// Multi-line counterpart to SelectOnClickTextField using the same deferred mouse-up select-all pattern.
struct SelectOnClickTextEditor: View {
    @Binding var text: String

    @FocusState private var isFocused: Bool
    @State private var mouseUpMonitor: Any?
    @State private var hasSelectedOnEntry = false

    init(text: Binding<String>) {
        self._text = text
    }

    var body: some View {
        TextEditor(text: $text)
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                removeMonitor()
                hasSelectedOnEntry = false
                guard focused else { return }

                mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
                    DispatchQueue.main.async {
                        guard isFocused, !hasSelectedOnEntry else { return }
                        hasSelectedOnEntry = true
                        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
                            textView.selectAll(nil)
                        }
                    }
                    removeMonitor()
                    return event
                }
            }
            .onDisappear {
                removeMonitor()
            }
    }

    private func removeMonitor() {
        if let monitor = mouseUpMonitor {
            NSEvent.removeMonitor(monitor)
            mouseUpMonitor = nil
        }
    }
}




