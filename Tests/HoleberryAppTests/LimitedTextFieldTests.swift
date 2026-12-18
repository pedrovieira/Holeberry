import Foundation
import Testing

@MainActor
@Suite("Limited text field caret range")
struct LimitedTextFieldTests {
  @Test("caret lands at the end of ASCII text")
  func caretAtEndOfASCIIText() {
    let text = "abcde"
    let range = LimitedTextField.caretRangeAtEnd(of: text)

    #expect(range.location == text.count)
    #expect(range.location == 5)
    #expect(range.length == 0)
  }

  @Test("caret lands after twenty emoji")
  func caretAtEndOfEmojiText() {
    let text = String(repeating: "😀", count: 20)

    #expect(LimitedTextField.caretRangeAtEnd(of: text).location == 40)
  }

  @Test("caret lands at the UTF-16 end of joined and flag characters")
  func caretAtEndOfJoinedAndFlagCharacters() {
    let text = "👨‍👩‍👧" + "🇵🇹"

    #expect(LimitedTextField.caretRangeAtEnd(of: text).location == (text as NSString).length)
  }

  @Test("caret lands at zero for empty text")
  func caretAtStartOfEmptyText() {
    #expect(LimitedTextField.caretRangeAtEnd(of: "").location == 0)
  }
}
