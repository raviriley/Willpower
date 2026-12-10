//
//  PasteUtilities.swift
//  Willpower
//
//  Lets views react as soon as the user pastes into a text field.
//

import AppKit
import SwiftUI

extension View {
    /// Run an action after a paste (⌘V, Edit > Paste, Paste and Match Style, or the context menu)
    /// changes the text of a text field
    /// - Parameters:
    ///   - text: The binding the text field edits
    ///   - action: Called once the field shows the pasted text, so the action can change it
    func onPaste(into text: Binding<String>, perform action: @escaping () -> Void) -> some View {
        modifier(PasteModifier(text: text, action: action))
    }
}

private struct PasteModifier: ViewModifier {
    @Binding var text: String
    let action: () -> Void
    /// The field's text right after a paste command, until the field has displayed it
    @State private var pastedText: String?

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didSendActionNotification)) { notification in
                let pasteActions = [#selector(NSText.paste(_:)), #selector(NSTextView.pasteAsPlainText(_:))]
                guard let selector = (notification.userInfo?["MenuItem"] as? NSMenuItem)?.action,
                      pasteActions.contains(selector) else { return }
                // The field has already written the pasted text to the binding
                pastedText = text
            }
            // Acting here rather than on the notification lets SwiftUI display the pasted text
            // first; otherwise changes the action makes to `text` never reach the field.
            // A paste into another field leaves `text` unchanged, so it never matches here.
            .onChange(of: text) { _, newText in
                defer { pastedText = nil }
                if newText == pastedText {
                    action()
                }
            }
    }
}
