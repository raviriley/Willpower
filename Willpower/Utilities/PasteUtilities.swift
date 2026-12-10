import AppKit
import SwiftUI

extension View {
    func onPaste(into text: Binding<String>, perform action: @escaping () -> Void) -> some View {
        modifier(PasteModifier(text: text, action: action))
    }
}

private struct PasteModifier: ViewModifier {
    @Binding var text: String
    let action: () -> Void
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
            .onChange(of: text) { _, newText in
                defer { pastedText = nil }
                if newText == pastedText {
                    action()
                }
            }
    }
}
