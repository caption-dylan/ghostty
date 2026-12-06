import AppKit
import SwiftUI

/// Center the title independently of the left-side dismissal control.
struct SSHDialogHeader: View {
    let title: String
    let disabled: Bool
    let close: () -> Void

    init(_ title: String, disabled: Bool = false, close: @escaping () -> Void) {
        self.title = title
        self.disabled = disabled
        self.close = close
    }

    var body: some View {
        ZStack {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .padding(.horizontal, 34)
                .frame(maxWidth: .infinity)
            HStack {
                SSHIcon("xmark", "Close", action: close)
                    .keyboardShortcut(.cancelAction)
                    .disabled(disabled)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 32)
    }
}

/// Ghostty's terminal bindings customize the global Edit menu. Give native text
/// responders their usual editing shortcuts before the menu consumes those keys.
/// Terminal surfaces are not NSTextView and remain on the existing keybind path.
@MainActor
enum SSHTextEditing {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
                  let window = event.window ?? NSApp.keyWindow,
                  let editor = window.firstResponder as? NSTextView,
                  let key = event.charactersIgnoringModifiers?.lowercased() else { return event }
            let selector: Selector
            switch key {
            case "c": selector = #selector(NSText.copy(_:))
            case "v": selector = #selector(NSText.paste(_:))
            case "x": selector = #selector(NSText.cut(_:))
            case "a": selector = #selector(NSText.selectAll(_:))
            default: return event
            }
            // Preserve AppKit's secure-field protections by using its own actions.
            return editor.tryToPerform(selector, with: nil) ? nil : event
        }
    }
}
