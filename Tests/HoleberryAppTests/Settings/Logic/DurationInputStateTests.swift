import Foundation
import Testing

@Suite("DurationInputState")
struct DurationInputStateTests {
  private func time(_ seconds: TimeInterval) -> Date {
    Date(timeIntervalSinceReferenceDate: seconds)
  }

  @Test func initSplitsSecondsWithMinutesActive() {
    let state = DurationInputState(seconds: 300)
    #expect(state.values == [0, 5, 0])
    #expect(state.activeIndex == 1)
  }

  @Test func setSecondsUpdatesValuesWithoutChangingActiveIndex() {
    var state = DurationInputState(seconds: 300)
    state.select(2)
    state.setSeconds(3661)
    #expect(state.values == [1, 1, 1])
    #expect(state.activeIndex == 2)
  }

  @Test func moveActiveLeftAtStartStaysAtZeroAndClearsBuffer() {
    var state = DurationInputState(seconds: 0)
    state.select(0)
    state.typeDigit(1, now: time(0))
    #expect(state.values[0] == 1)
    state.moveActive(by: -1)
    #expect(state.activeIndex == 0)
    state.typeDigit(2, now: time(0.5))
    #expect(state.values == [2, 0, 0])
    #expect(state.activeIndex == 0)
  }

  @Test func moveActiveRightAtEndStaysAtTwoAndClearsBuffer() {
    var state = DurationInputState(seconds: 0)
    state.moveActive(by: 1)
    state.typeDigit(1, now: time(0))
    #expect(state.values[2] == 1)
    state.moveActive(by: 1)
    #expect(state.activeIndex == 2)
    state.typeDigit(5, now: time(0.5))
    #expect(state.values == [0, 0, 5])
    #expect(state.activeIndex == 2)
  }

  @Test func adjustWrapsMinutesAtZeroAndFiftyNine() {
    var from59 = DurationInputState(seconds: 59 * 60)
    from59.adjust(by: 1)
    #expect(from59.values == [0, 0, 0])

    var from0 = DurationInputState(seconds: 0)
    from0.adjust(by: -1)
    #expect(from0.values == [0, 59, 0])
  }

  @Test func adjustWrapsHoursAtZeroAndTwentyThree() {
    var from23 = DurationInputState(seconds: 23 * 3600)
    from23.select(0)
    from23.adjust(by: 1)
    #expect(from23.values == [0, 0, 0])

    var from0 = DurationInputState(seconds: 0)
    from0.select(0)
    from0.adjust(by: -1)
    #expect(from0.values == [23, 0, 0])
  }

  @Test func adjustHoursAboveTwentyThreeWrapsToZero() {
    var state = DurationInputState(seconds: 25 * 3600)
    state.select(0)
    #expect(state.values == [25, 0, 0])
    state.adjust(by: -1)
    #expect(state.values == [0, 0, 0])
  }

  @Test func adjustClearsTypingBuffer() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(1, now: time(0))
    state.adjust(by: 1)
    #expect(state.values[1] == 2)
    state.typeDigit(5, now: time(0.5))
    #expect(state.values[1] == 5)
    #expect(state.activeIndex == 1)
  }

  @Test func typingTwoMinuteDigitsSetsValueAndAdvancesToSeconds() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(1, now: time(0))
    #expect(state.values == [0, 1, 0])
    #expect(state.activeIndex == 1)
    state.typeDigit(5, now: time(0.5))
    #expect(state.values == [0, 15, 0])
    #expect(state.activeIndex == 2)
    state.typeDigit(2, now: time(0.6))
    #expect(state.values == [0, 15, 2])
    #expect(state.activeIndex == 2)
  }

  @Test func typingSingleLargeMinuteDigitAdvancesImmediately() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(7, now: time(0))
    #expect(state.values == [0, 7, 0])
    #expect(state.activeIndex == 2)
  }

  @Test func typingHourDigitTwoWaitsForSecondDigit() {
    var state = DurationInputState(seconds: 0)
    state.select(0)
    state.typeDigit(2, now: time(0))
    #expect(state.values == [2, 0, 0])
    #expect(state.activeIndex == 0)
  }

  @Test func typingHourDigitThreeAdvancesImmediately() {
    var state = DurationInputState(seconds: 0)
    state.select(0)
    state.typeDigit(3, now: time(0))
    #expect(state.values == [3, 0, 0])
    #expect(state.activeIndex == 1)
  }

  @Test func typingTwoDigitHoursCapsAtTwentyThree() {
    var state = DurationInputState(seconds: 0)
    state.select(0)
    state.typeDigit(2, now: time(0))
    state.typeDigit(9, now: time(0.5))
    #expect(state.values == [23, 0, 0])
    #expect(state.activeIndex == 1)
  }

  @Test func typingSecondDigitAtExactlyOnePointTwoSecondsKeepsBuffer() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(1, now: time(0))
    state.typeDigit(5, now: time(1.2))
    #expect(state.values == [0, 15, 0])
    #expect(state.activeIndex == 2)
  }

  @Test func typingSecondDigitAfterOnePointTwoSecondsResetsBuffer() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(1, now: time(0))
    state.typeDigit(5, now: time(1.2001))
    #expect(state.values == [0, 5, 0])
    #expect(state.activeIndex == 1)
  }

  @Test func typingSecondsSegmentStaysOnSecondsAndUsesThreeDigits() {
    var state = DurationInputState(seconds: 0)
    state.select(2)
    state.typeDigit(1, now: time(0))
    #expect(state.values[2] == 1)
    state.typeDigit(2, now: time(0.5))
    #expect(state.values[2] == 12)
    #expect(state.activeIndex == 2)
    state.typeDigit(3, now: time(0.6))
    #expect(state.values[2] == 3)
    #expect(state.activeIndex == 2)
  }

  @Test func clockMovingBackwardKeepsTypingBuffer() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(1, now: time(10))
    state.typeDigit(5, now: time(9))
    #expect(state.values == [0, 15, 0])
    #expect(state.activeIndex == 2)
  }

  @Test func selectingAnotherSegmentClearsTypingBuffer() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(1, now: time(0))
    state.select(2)
    state.typeDigit(2, now: time(0.5))
    #expect(state.values == [0, 1, 2])
    #expect(state.activeIndex == 2)
    state.typeDigit(5, now: time(0.6))
    #expect(state.values == [0, 1, 25])
  }

  @Test func selectingActiveSegmentClearsTypingBuffer() {
    var state = DurationInputState(seconds: 0)
    state.typeDigit(1, now: time(0))
    state.select(1)
    state.typeDigit(5, now: time(0.5))
    #expect(state.values == [0, 5, 0])
    #expect(state.activeIndex == 1)
  }
}
