import AppKit
import SwiftUI

private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ComposerNSTextView: NSTextView {
    weak var placeholderLabel: NSTextField?

    override func setMarkedText(
        _ string: Any,
        selectedRange: NSRange,
        replacementRange: NSRange
    ) {
        super.setMarkedText(
            string,
            selectedRange: selectedRange,
            replacementRange: replacementRange
        )
        updatePlaceholder()
    }

    override func unmarkText() {
        super.unmarkText()
        updatePlaceholder()
    }

    override func didChangeText() {
        super.didChangeText()
        updatePlaceholder()
    }

    func updatePlaceholder() {
        placeholderLabel?.isHidden = !(string.isEmpty && !hasMarkedText())
    }
}

struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont = .systemFont(ofSize: 12.5)
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true

        let textView = ComposerNSTextView(frame: scroll.contentView.bounds)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(
            width: scroll.contentSize.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView

        textView.delegate = context.coordinator
        textView.string = text
        textView.font = font
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 0, height: 1)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.setAccessibilityLabel("输入消息")

        let placeholder = PassthroughLabel(
            labelWithString: "输入消息，可粘贴图片/文件；回车发送，Shift+回车换行"
        )
        placeholder.font = .systemFont(ofSize: 11)
        placeholder.textColor = .tertiaryLabelColor
        placeholder.isBordered = false
        placeholder.drawsBackground = false
        placeholder.isEditable = false
        placeholder.isSelectable = false
        placeholder.frame = NSRect(
            x: 0,
            y: 2,
            width: max(textView.bounds.width - 4, 120),
            height: 16
        )
        placeholder.autoresizingMask = [.width]
        textView.addSubview(placeholder)
        textView.placeholderLabel = placeholder

        context.coordinator.textView = textView
        textView.updatePlaceholder()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? NSTextView else { return }
        textView.font = font
        textView.textColor = .labelColor
        // Never touch the NSTextView while an IME composition is marked,
        // otherwise the candidate session is cancelled.
        guard !textView.hasMarkedText(), textView.string != text else { return }
        let selection = textView.selectedRange()
        textView.string = text
        let length = text.utf16.count
        textView.setSelectedRange(
            NSRange(location: min(selection.location, length), length: 0)
        )
        (textView as? ComposerNSTextView)?.updatePlaceholder()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var textView: NSTextView?

        init(_ parent: ComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else {
                return false
            }
            // During IME composition Return commits the candidate; Shift+Return
            // inserts a newline. Both must fall through to the native handler.
            if textView.hasMarkedText() { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                return false
            }
            parent.onSubmit()
            return true
        }
    }
}
