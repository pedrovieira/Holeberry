import HoleberryCoreTestSupport
import Testing

@MainActor
@Suite("TrackingTaskSpawner")
struct TrackingTaskSpawnerTests {
  @Test("idle with no tasks returns")
  func idleWithoutTasks() async {
    let spawner = TrackingTaskSpawner()

    await spawner.waitUntilIdle()

    #expect(spawner.spawnCount == 0)
  }

  @Test("awaits a spawned task")
  func awaitsSpawnedTask() async {
    let spawner = TrackingTaskSpawner()
    let flag = CompletionFlag()

    spawner.spawn {
      await Task.yield()
      flag.isSet = true
    }
    await spawner.waitUntilIdle()

    #expect(flag.isSet)
    #expect(spawner.spawnCount == 1)
  }

  @Test("awaits a task spawned by another spawned task")
  func awaitsNestedTask() async {
    let spawner = TrackingTaskSpawner()
    let flag = CompletionFlag()

    spawner.spawn {
      spawner.spawn {
        await Task.yield()
        flag.isSet = true
      }
    }
    await spawner.waitUntilIdle()

    #expect(flag.isSet)
    #expect(spawner.spawnCount == 2)
  }

  @Test("counts spawned tasks")
  func countsSpawnedTasks() async {
    let spawner = TrackingTaskSpawner()

    spawner.spawn {}
    spawner.spawn {}

    #expect(spawner.spawnCount == 2)
  }

  private final class CompletionFlag {
    var isSet = false
  }
}
