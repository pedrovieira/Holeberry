import AppKit
import SwiftUI
import Testing

@MainActor
@Suite("Limited text field coordinator")
struct LimitedTextFieldCoordinatorTests {
  /// Holds the value the field's binding writes to.
  @MainActor
  private final class TextBox {
    var value = ""
  }

  private func makeCoordinator(
    maxLength: Int = 20,
    box: TextBox,
    commits: @escaping () -> Void = {}
  ) -> LimitedTextField.Coordinator {
    let field = LimitedTextField(
      text: Binding(get: { box.value }, set: { box.value = $0 }),
      maxLength: maxLength,
      onCommit: commits
    )
    return LimitedTextField.Coordinator(field)
  }

  private func change(_ text: String, in field: NSTextField) -> Notification {
    field.stringValue = text
    return Notification(name: NSControl.textDidChangeNotification, object: field)
  }

  @Test("typing past the limit truncates the field and the binding")
  func truncatesOverLimit() {
    let box = TextBox()
    let coordinator = makeCoordinator(box: box)
    let field = NSTextField()
    let typed = String(repeating: "a", count: 25)

    coordinator.controlTextDidChange(change(typed, in: field))

    #expect(field.stringValue == String(repeating: "a", count: 20))
    #expect(box.value == String(repeating: "a", count: 20))
  }

  @Test("text under the limit is kept and synced")
  func keepsTextUnderLimit() {
    let box = TextBox()
    let coordinator = makeCoordinator(box: box)
    let field = NSTextField()

    coordinator.controlTextDidChange(change("abcde", in: field))
    #expect(field.stringValue == "abcde")
    #expect(box.value == "abcde")
  }

  @Test("exactly the limit is kept and synced")
  func keepsTextAtLimit() {
    let box = TextBox()
    let coordinator = makeCoordinator(box: box)
    let field = NSTextField()
    let typed = String(repeating: "a", count: 20)

    coordinator.controlTextDidChange(change(typed, in: field))

    #expect(field.stringValue == typed)
    #expect(box.value == typed)
  }

  @Test("emoji are counted as characters")
  func truncatesEmoji() {
    let box = TextBox()
    let coordinator = makeCoordinator(box: box)
    let field = NSTextField()
    let typed = String(repeating: "😀", count: 25)

    coordinator.controlTextDidChange(change(typed, in: field))

    #expect(field.stringValue == String(repeating: "😀", count: 20))
    #expect(box.value == String(repeating: "😀", count: 20))
  }

  @Test("combined characters are counted as characters")
  func truncatesCombinedCharacters() {
    let box = TextBox()
    let coordinator = makeCoordinator(box: box)
    let field = NSTextField()
    let typed = String(repeating: "e\u{301}", count: 25)

    coordinator.controlTextDidChange(change(typed, in: field))

    #expect(field.stringValue == String(repeating: "e\u{301}", count: 20))
    #expect(box.value == String(repeating: "e\u{301}", count: 20))
  }

  @Test("cutting emoji past the limit puts the caret at the end of the text")
  func truncatingEmojiMovesCaretToEnd() throws {
    let box = TextBox()
    let coordinator = makeCoordinator(box: box)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    let field = NSTextField()
    window.contentView?.addSubview(field)
    _ = window.makeFirstResponder(field)
    _ = try #require(field.currentEditor())
    let typed = String(repeating: "😀", count: 25)

    coordinator.controlTextDidChange(change(typed, in: field))

    #expect(field.stringValue == String(repeating: "😀", count: 20))
    #expect(field.currentEditor()?.selectedRange == NSRange(location: 40, length: 0))
  }

  @Test("ending editing syncs the binding")
  func endEditingSyncsBinding() {
    let box = TextBox()
    let coordinator = makeCoordinator(box: box)
    let field = NSTextField()
    field.stringValue = "abc"

    coordinator.controlTextDidEndEditing(
      Notification(name: NSControl.textDidEndEditingNotification, object: field)
    )

    #expect(box.value == "abc")
  }

  @Test("Return commits and is consumed")
  func returnCommits() {
    let box = TextBox()
    var commits = 0
    let coordinator = makeCoordinator(box: box) { commits += 1 }

    let handled = coordinator.control(
      NSControl(),
      textView: NSTextView(),
      doCommandBy: #selector(NSResponder.insertNewline(_:))
    )

    #expect(handled)
    #expect(commits == 1)
  }

  @Test("any other command key passes through")
  func otherCommandsPassThrough() {
    let box = TextBox()
    var commits = 0
    let coordinator = makeCoordinator(box: box) { commits += 1 }

    let handled = coordinator.control(
      NSControl(),
      textView: NSTextView(),
      doCommandBy: #selector(NSResponder.cancelOperation(_:))
    )

    #expect(!handled)
    #expect(commits == 0)
  }
}
