import Foundation

/// The path of the Unix socket used by the `holeberry` command.
public enum AgentSocketLocation {
  public static func path(home: URL, isDebugBuild: Bool) -> String {
    home.appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Application Support", isDirectory: true)
      .appendingPathComponent("Holeberry", isDirectory: true)
      .appendingPathComponent(isDebugBuild ? "agent-debug.sock" : "agent.sock")
      .path
  }
}
