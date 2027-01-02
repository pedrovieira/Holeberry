# CLI Reference

`holeberry` is a command line program. It asks the running Holeberry app for information or for an action. Holeberry treats all your Pi-hole servers as one. Run commands without `--server` unless you need one specific server.

This page is for users. [PROTOCOL.md](../cli/PROTOCOL.md) is the protocol contract for developers.

## Install

In Settings > AI, click `Install…` next to `Command line tool`. This creates the link `/usr/local/bin/holeberry` to the command in the app. macOS can ask for an administrator password. Holeberry must be running when you use the command.

## Agent access

Agent access is off by default. Turn it on with `Allow AI agents to use Holeberry` in Settings > AI.

Agents can see server addresses, statistics, blocked domains, and device names and IP addresses, and can send them to their AI provider.

When access is on, agents can always read. Each action needs its own switch as well:

| Action | Commands | Switch |
| --- | --- | --- |
| Read | `servers`, `status`, `stats`, `blocked`, `clients` | None (main switch only) |
| Pause and resume blocking | `pause`, `resume` | `Pause and resume blocking` |
| Unblock domains | `unblock` | `Unblock domains` |
| Update Gravity | `gravity update` | `Update Gravity` |

## Commands

Flags come after the command name, in any order. The `gravity` group command only selects a subcommand.

### `holeberry servers`

List your Pi-hole servers and their IDs. This command does not accept `--server`.

```text
holeberry servers [--json]
```

| Flag | Description |
| --- | --- |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry servers --json
```

### `holeberry status`

Show whether blocking is active.

```text
holeberry status [--server <id>] [--json]
```

| Flag | Description |
| --- | --- |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry status --server 9b2d7c11-0000-4000-8000-000000000001
```

### `holeberry stats`

Show query totals for about the last 24 hours.

```text
holeberry stats [--server <id>] [--json]
```

| Flag | Description |
| --- | --- |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry stats --json
```

### `holeberry blocked`

Show the domains blocked in the last hour.

```text
holeberry blocked [--server <id>] [--limit <n>] [--json]
```

| Flag | Description |
| --- | --- |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--limit <n>` | Number of domains, from 1 to 100 [default: 20] |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry blocked --limit 50 --json
```

### `holeberry clients`

Show query counts for each device, for about the last 24 hours.

```text
holeberry clients [--server <id>] [--json]
```

| Flag | Description |
| --- | --- |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry clients --json
```

### `holeberry pause`

Pause all blocking. Give exactly one of `--for <duration>` and `--indefinitely`.

```text
holeberry pause [--server <id>] (--for <duration> | --indefinitely) [--json]
```

| Flag | Description |
| --- | --- |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--for <duration>` | How long, such as `30s`, `20m` or `1h30m`, up to `24h` |
| `--indefinitely` | No end time |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry pause --for 20m --json
```

### `holeberry resume`

Resume blocking.

```text
holeberry resume [--server <id>] [--json]
```

| Flag | Description |
| --- | --- |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry resume --json
```

### `holeberry unblock`

Allow one domain. Give exactly one of `--for <duration>` and `--permanently`.

```text
holeberry unblock <domain> [--server <id>] (--for <duration> | --permanently) [--json]
```

| Argument or flag | Description |
| --- | --- |
| `<domain>` | Exact domain name, such as `example.com` |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--for <duration>` | How long, such as `30s`, `20m` or `1h30m`, up to `24h` |
| `--permanently` | No end time |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry unblock example.com --for 20m --json
```

### `holeberry gravity`

Manage Gravity, the blocklists of Pi-hole. The only action subcommand is `update`.

```text
holeberry gravity <command>
```

| Command | Description |
| --- | --- |
| `update` | Start a Gravity update, which can take 15 minutes |
| `help` | Print help for a subcommand |

Example:

```bash
holeberry gravity update --json
```

### `holeberry gravity update`

Start a Gravity update, which can take 15 minutes. The command returns when the update starts. Holeberry notifies you when the update ends.

```text
holeberry gravity update [--server <id>] [--json]
```

| Flag | Description |
| --- | --- |
| `--server <id>` | Use one server only, by its ID from `holeberry servers` |
| `--json` | Print the result as JSON |

Example:

```bash
holeberry gravity update --server 9b2d7c11-0000-4000-8000-000000000001 --json
```

## Help and version

`holeberry --help` and `holeberry help` list the commands. `holeberry <command> --help` and `holeberry help <command>` print help for one command. `-h` is a short form of `--help`. `holeberry --version` and `-V` print `holeberry <version>` and a newline. These commands work without the running app.

Examples:

```bash
holeberry blocked --help
holeberry --version
```

## Server IDs

`--server <id>` selects one server. Get the ID from `holeberry servers`. `servers` does not accept `--server`. Without `--server`, the command covers all servers.

## Durations

`--for <duration>` takes a duration with `h`, `m` and `s` parts, in that order. Each part is decimal digits followed by its unit, and each unit appears at most once. The total must be from 1 second to 24 hours (86400 seconds). Examples: `30s`, `20m`, `1h30m`, `24h`, `86400s`.

`pause` and `unblock` need exactly one of `--for` and the no-end flag. For `pause`, the no-end flag is `--indefinitely`. For `unblock`, it is `--permanently`. Neither flag or both flags is a usage error (exit 64).

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success. Servers that do not support the action can be skipped. |
| 1 | The action failed, or there was no valid reply in time. |
| 2 | The result covers only some servers. |
| 3 | Holeberry is not running, or the command and the app do not trust or match each other. |
| 4 | Agent access or this action is off in Settings > AI. |
| 64 | Wrong arguments, and nothing was sent. |
