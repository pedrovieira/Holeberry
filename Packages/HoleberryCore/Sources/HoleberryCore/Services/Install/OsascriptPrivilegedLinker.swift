import Foundation

struct OsascriptPrivilegedLinker: PrivilegedLinking {
  private static let prompt = "Holeberry wants to change the holeberry command in /usr/local/bin."
  private static let osascriptURL = URL(fileURLWithPath: "/usr/bin/osascript")
  // osascript runs as a separate process because NSAppleScript must run on the
  // main thread, where an open password prompt would stop polling, the menu and
  // agent requests.
  private static let appleScript =
    "on run argv\n"
    + "  do shell script \"/bin/sh -c \" & quoted form of (item 1 of argv)"
    + " & \" sh \" & quoted form of (item 2 of argv)"
    + " & \" \" & quoted form of (item 3 of argv)"
    + " & \" \" & quoted form of (item 4 of argv)"
    + " with prompt (item 5 of argv) with administrator privileges\n"
    + "end run"

  static let createScript = """
    set -e
    /bin/mkdir -p "$(/usr/bin/dirname "$1")"
    if [ -L "$1" ]; then
      case "$(/usr/bin/readlink "$1")" in
        *"$3") /bin/rm "$1" ;;
      esac
    fi
    if [ -e "$1" ] || [ -L "$1" ]; then echo "Another file exists at $1" >&2; exit 1; fi
    /bin/ln -s "$2" "$1"
    """

  static let removeScript = """
    set -e
    if [ -L "$1" ]; then
      case "$(/usr/bin/readlink "$1")" in
        *"$3")
          /bin/rm "$1"
          exit 0
          ;;
        *)
          echo "Another file exists at $1" >&2
          exit 1
          ;;
      esac
    fi
    if [ -e "$1" ]; then echo "Another file exists at $1" >&2; exit 1; fi
    exit 0
    """

  private let runner: any CommandRunning

  init(runner: any CommandRunning = LiveCommandRunner()) {
    self.runner = runner
  }

  func createLink(_ link: ManagedLink) async throws(ManagedLinkError) {
    try await change(Self.createScript, link: link)
  }

  func removeLink(_ link: ManagedLink) async throws(ManagedLinkError) {
    try await change(Self.removeScript, link: link)
  }

  private func change(_ script: String, link: ManagedLink) async throws(ManagedLinkError) {
    let arguments = [
      "-e",
      Self.appleScript,
      script,
      link.location.path,
      link.target.path,
      link.ownedSuffix,
      Self.prompt
    ]
    let result: CommandResult
    do {
      result = try await runner.run(Self.osascriptURL, arguments: arguments)
    } catch {
      throw .failed(error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    guard result.exitCode == 0 else {
      let text = result.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
      if text.hasSuffix("(-128)") {
        throw .cancelled
      }
      throw .failed(text.isEmpty ? "osascript ended with code \(result.exitCode)." : text)
    }
  }
}
