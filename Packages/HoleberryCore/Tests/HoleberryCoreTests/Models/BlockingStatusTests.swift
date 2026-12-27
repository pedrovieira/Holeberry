import Foundation
import Testing

@testable import HoleberryCore

@Suite("BlockingStatus")
struct BlockingStatusTests {
  @Test func equality() {
    #expect(BlockingStatus.disabled(.indefinite) == BlockingStatus.disabled(.indefinite))
    #expect(BlockingStatus.disabled(.remaining(30)) == BlockingStatus.disabled(.remaining(30)))
    #expect(BlockingStatus.disabled(.remaining(10)) != BlockingStatus.disabled(.remaining(30)))
    #expect(BlockingStatus.disabled(.indefinite) != BlockingStatus.disabled(.unknown))
    #expect(BlockingStatus.enabled != BlockingStatus.disabled(.unknown))
  }
}
