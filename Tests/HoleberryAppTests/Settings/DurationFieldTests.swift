import AppKit
import Foundation
import Testing

@MainActor
@Suite("Duration field")
struct DurationFieldTests {
  private func keyEvent(characters: String, keyCode: UInt16) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
      )
    )
  }

  @Test(arguments: [
    (UInt16(36), DurationField.KeyEvent.confirm),
    (UInt16(53), DurationField.KeyEvent.cancel),
    (UInt16(123), DurationField.KeyEvent.arrowLeft),
    (UInt16(124), DurationField.KeyEvent.arrowRight),
    (UInt16(125), DurationField.KeyEvent.arrowDown),
    (UInt16(126), DurationField.KeyEvent.arrowUp)
  ])
  func mapsControlKeys(keyCode: UInt16, expected: DurationField.KeyEvent) {
    #expect(DurationField.keyEvent(keyCode: keyCode, characters: nil) == expected)
  }

  @Test func mapsDigitCharactersAndPassesOthersThrough() {
    #expect(DurationField.keyEvent(keyCode: 0, characters: "7") == .digit(7))
    #expect(DurationField.keyEvent(keyCode: 0, characters: "a") == .passthrough)
    #expect(DurationField.keyEvent(keyCode: 0, characters: nil) == .passthrough)
    #expect(DurationField.keyEvent(keyCode: 0, characters: "12") == .passthrough)
  }

  @Test func typingMinutesDigitsUpdatesDurationAndCallsOnChange() throws {
    var current = Date(timeIntervalSinceReferenceDate: 0)
    let field = DurationField(initialDuration: 3601) { current }
    var changes: [TimeInterval] = []
    field.onChange = { changes.append($0) }

    field.keyDown(with: try keyEvent(characters: "1", keyCode: 18))
    current = Date(timeIntervalSinceReferenceDate: 0.5)
    field.keyDown(with: try keyEvent(characters: "5", keyCode: 23))

    #expect(field.duration == 4501)
    #expect(changes == [3661, 4501])
  }

  @Test func typingDigitAlreadyShownStillCallsOnChange() throws {
    let field = DurationField(initialDuration: 300) {
      Date(timeIntervalSinceReferenceDate: 0)
    }
    var changes: [TimeInterval] = []
    field.onChange = { changes.append($0) }

    field.keyDown(with: try keyEvent(characters: "5", keyCode: 23))

    #expect(field.duration == 300)
    #expect(changes == [300])
  }

  @Test func typingDigitAfterLongPauseStartsNewMinuteBuffer() throws {
    var current = Date(timeIntervalSinceReferenceDate: 0)
    let field = DurationField(initialDuration: 0) { current }
    var changes: [TimeInterval] = []
    field.onChange = { changes.append($0) }

    field.keyDown(with: try keyEvent(characters: "1", keyCode: 18))
    current = Date(timeIntervalSinceReferenceDate: 1.2001)
    field.keyDown(with: try keyEvent(characters: "5", keyCode: 23))

    #expect(field.duration == 300)
    #expect(changes == [60, 300])
  }
}
