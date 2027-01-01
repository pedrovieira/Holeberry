import Foundation
import Testing

@testable import HoleberryCore

@Suite("Live command runner")
struct LiveCommandRunnerTests {
  @Test("Run returns the exit code and error text")
  func runReturnsExitCodeAndErrorText() async throws {
    let result = try await LiveCommandRunner().run(
      URL(fileURLWithPath: "/bin/sh"),
      arguments: ["-c", "echo no >&2; exit 3"]
    )

    #expect(result.exitCode == 3)
    #expect(result.errorText.trimmingCharacters(in: .whitespacesAndNewlines) == "no")
  }

  @Test("Large standard error output does not block")
  func largeStandardErrorDoesNotBlock() async throws {
    let result = try await LiveCommandRunner().run(
      URL(fileURLWithPath: "/bin/sh"),
      arguments: [
        "-c",
        "/usr/bin/head -c 200000 /dev/zero | /usr/bin/tr '\\000' x >&2; exit 4"
      ]
    )

    #expect(result.exitCode == 4)
    #expect(result.errorText.utf8.count == 200_000)
  }

  @Test("A missing executable throws")
  func missingExecutableThrows() async {
    let runner = LiveCommandRunner()
    let executable = URL(fileURLWithPath: "/nonexistent/HoleberryMissingCommand")

    await #expect(throws: (any Error).self) {
      _ = try await runner.run(executable, arguments: [])
    }
  }
}
