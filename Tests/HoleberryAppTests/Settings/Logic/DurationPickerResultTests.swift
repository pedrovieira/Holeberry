import Foundation
import Testing

@Suite("DurationPickerResult")
struct DurationPickerResultTests {
  @Test func confirmedPositiveSecondsReturnsDuration() {
    #expect(DurationPickerResult.duration(confirmed: true, seconds: 300) == 300)
  }

  @Test func confirmedZeroSecondsReturnsNil() {
    #expect(DurationPickerResult.duration(confirmed: true, seconds: 0) == nil)
  }

  @Test func cancelledPositiveSecondsReturnsNil() {
    #expect(DurationPickerResult.duration(confirmed: false, seconds: 300) == nil)
  }
}
