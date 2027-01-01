# Holeberry command protocol

`holeberry` is a command line program. It asks the running Holeberry app for information or for an action. It talks to the app through one Unix socket connection per command.

## Command line

```
holeberry servers         [--json]
holeberry status          [--server <id>] [--json]
holeberry stats           [--server <id>] [--json]
holeberry blocked         [--server <id>] [--limit <n>] [--json]
holeberry clients         [--server <id>] [--json]
holeberry pause           [--server <id>] (--for <duration> | --indefinitely) [--json]
holeberry resume          [--server <id>] [--json]
holeberry unblock <domain> [--server <id>] (--for <duration> | --permanently) [--json]
holeberry gravity update  [--server <id>] [--json]
holeberry --help
holeberry <command> --help
holeberry --version
```

Flags come after the command name, in any order. `--json` is accepted by every command.

- `--server <id>` takes a UUID. The text must have the form `8-4-4-4-12` hex digits, in either letter case. Keep the text exactly as typed in the request. The app compares server IDs without regard to letter case. Any other text is a usage error. `servers` does not take `--server`.
- `--limit <n>` is for `blocked` only. It is an integer from 1 to 100. The default is 20.
- `--for <duration>` is for `pause` and `unblock` only. A duration has `h`, `m` and `s` parts, in that order, each at most once. A part is decimal digits followed by its unit. The total must be from 1 second to 24 hours (86400 seconds). Examples: `30s`, `90m`, `1h30m`, `24h`, `86400s`.
- `--indefinitely` is for `pause` only. `--permanently` is for `unblock` only.
- `pause` and `unblock` need exactly one of the duration flag and the no-end flag. Neither, or both, is a usage error.
- `unblock` needs exactly one `<domain>` argument. Keep the domain text unchanged, including non-ASCII letters, quotes and backslashes.
- Arguments that make the request line longer than 65536 bytes are a usage error.
- `--help` and `--version` work without the running app. `--version` prints `holeberry <version>` and a newline. `<version>` is `MARKETING_VERSION` from `project.yml`, for example `holeberry 1.6.0`.
- `--help` prints usage help. It must contain this text, ignoring line wrapping: `Holeberry treats all your Pi-hole servers as one. Run commands without --server unless the user asks about one specific server.` It must also say that agents can see server addresses, blocked domains and device names.

Help describes every command, argument and flag. The layout is free, but these texts are fixed:

| Item | Text |
| --- | --- |
| `servers` | `List your Pi-hole servers and their IDs` |
| `status` | `Show whether blocking is active` |
| `stats` | `Show query totals for about the last 24 hours` |
| `blocked` | `Show the domains blocked in the last hour` |
| `clients` | `Show query counts for each device, for about the last 24 hours` |
| `pause` | `Pause all blocking` |
| `resume` | `Resume blocking` |
| `unblock` | `Allow one domain` |
| `gravity` | `Manage Gravity, the blocklists of Pi-hole` |
| `gravity update` | `Start a Gravity update, which can take 15 minutes` |
| `<domain>` | `Exact domain name, such as example.com` |
| `--server` | `Use one server only, by its ID from "holeberry servers"` |
| `--for` | `How long, such as 30s, 20m or 1h30m, up to 24h` |
| `--indefinitely` | `No end time` |
| `--permanently` | `No end time` |
| `--limit` | `Number of domains, from 1 to 100` |
| `--json` | `Print the result as JSON` |

A usage error exits with code 64. It prints nothing on stdout and a message on stderr. It does not connect to the socket and sends nothing.

## Request

One connection carries one request and one reply. Each is one line of UTF-8 JSON that ends with one newline.

Every request has `version`: integer 1, and `command`: one of the names below.

| Command | `command` value | Other fields |
| --- | --- | --- |
| `servers` | `servers` | none |
| `status` | `status` | `serverID`? |
| `stats` | `stats` | `serverID`? |
| `blocked` | `blocked` | `serverID`?, `limit` |
| `clients` | `clients` | `serverID`? |
| `pause` | `pause` | `serverID`?, and exactly one of `seconds` or `noEnd` |
| `resume` | `resume` | `serverID`? |
| `unblock` | `unblock` | `serverID`?, `domain`, and exactly one of `seconds` or `noEnd` |
| `gravity update` | `updateGravity` | `serverID`? |

- `serverID` is the UUID text from `--server`, as typed. It is absent when `--server` is not given.
- `limit` is an integer from 1 to 100. It is always present for `blocked`, including the default value 20.
- `seconds` is the total number of seconds from `--for`, an integer from 1 to 86400.
- No end time is always written as `"noEnd": true`. Do not write `seconds` when `noEnd` is true. Do not write `noEnd` when `seconds` is present.
- `domain` is the text of the `<domain>` argument, unchanged.
- Key order in the JSON object does not matter. Unknown fields are not sent.

Examples:

```json
{"version":1,"command":"servers"}
{"version":1,"command":"status","serverID":"9b2D7C11-0000-4000-8000-00000000000A"}
{"version":1,"command":"stats"}
{"version":1,"command":"blocked","limit":20}
{"version":1,"command":"clients"}
{"version":1,"command":"pause","seconds":1200}
{"version":1,"command":"pause","noEnd":true,"serverID":"9B2D7C11-0000-4000-8000-000000000001"}
{"version":1,"command":"resume"}
{"version":1,"command":"unblock","domain":"example.com","seconds":600}
{"version":1,"command":"unblock","domain":"example.com","noEnd":true}
{"version":1,"command":"updateGravity"}
```

## Reply

The reply is one line of UTF-8 JSON that ends with one newline. It is a JSON object.

Common fields:

- `version`: integer 1.
- `ok`: boolean.
- When `ok` is true, `complete` is a boolean and `problems` is an array.
- Each item in `problems` is an object with string fields `server`, `serverID` and `message`, and boolean field `skipped`.
- When `ok` is false, `error` is an object with string fields `code` and `message`. Other fields are ignored when `ok` is false.

Fields for each command, next to the common fields when `ok` is true:

| Command | Fields |
| --- | --- |
| `servers` | `servers`: array of objects with string fields `id`, `label`, `type`, `url` and boolean fields `canUpdateGravity`, `canUnblockDomains` |
| `status` | `state`: one of `active`, `paused`, `pausedNoEnd`, `pausedUnknownEnd`, `partial`; `remainingSeconds`? (non-negative integer); `paused`: array of objects with string fields `server`, `serverID`, optional non-negative integer `remainingSeconds`, and boolean `noEnd` |
| `stats` | `window`: string; `queries`: non-negative integer; `blocked`: non-negative integer; `blockedPercentage`: number; `gravityLastUpdated`? (string) |
| `blocked` | `window`: string; `blocked`: array of objects with string fields `domain`, `lastBlocked`, `lastDevice` and non-negative integer `count` |
| `clients` | `window`: string; `clients`: array of objects with optional string `name`, string `ip`, non-negative integer `queries`, non-negative integer `blocked`, optional string `server` |
| `pause`, `resume`, `unblock`, `updateGravity` | `message`: string |

`?` means the field can be absent. `null` in an optional field means the same as absent. Any other value must have the stated type. Unknown fields in the reply and in its nested objects are ignored, so a later app can add fields. The app must not nest a reply more than 100 levels deep: a deeper reply can be `badReply`.

An array in place of an object, or an object in place of a string such as `state`, is a wrong type.

`state` describes the servers that answered, or the one server from `--server`:

| `state` | When |
| --- | --- |
| `active` | No server is paused |
| `partial` | At least one server is active and at least one is paused |
| `pausedNoEnd` | Every server is paused, and at least one has no end time |
| `pausedUnknownEnd` | Every server is paused, none is known to have no end time, and the time left of at least one is unknown |
| `paused` | Every server is paused with a known time left. `remainingSeconds` is the longest one |

`paused` lists every paused server in every state.

The app escapes U+007F to U+009F as `\u00XX` in JSON strings, because `--json` prints the line unchanged and a terminal can act on these characters.

Dates are ISO 8601 strings with the Mac's own UTC offset, for example `2026-12-28T14:03:11+01:00`.

A skipped server (`"skipped": true`) does not make `complete` false. The command uses the `complete` field as sent by the app.

Reply validation:

1. The line must be valid UTF-8 and valid JSON, and the top-level value must be an object.
2. Read `version` first. If it is an integer other than 1, the result is `versionMismatch` (exit 3). If it is missing or is not an integer, the result is `badReply` (exit 1).
3. `ok` must be present and be a boolean. Any other type is `badReply`.
4. If `ok` is false, `error` must be an object with string fields `code` and `message`. Missing or wrong types are `badReply`.
5. If `ok` is true, check `complete`, `problems`, every problem item, and every required or present optional field for the requested command. A missing required field or a wrong type is `badReply`, in text mode and with `--json` alike.

The line is checked before anything is printed. A wrong type gives `badReply` with `--json` too.

Examples:

```json
{"version":1,"ok":true,"complete":true,"problems":[],"servers":[{"id":"9B2D7C11-0000-4000-8000-000000000001","label":"Home","type":"Pi-hole v6","url":"https://192.168.1.2","canUpdateGravity":true,"canUnblockDomains":true}]}
{"version":1,"ok":true,"complete":true,"problems":[],"state":"partial","paused":[{"server":"Home","serverID":"9B2D7C11-0000-4000-8000-000000000001","remainingSeconds":720,"noEnd":false}]}
{"version":1,"ok":true,"complete":true,"problems":[],"window":"24h","queries":400,"blocked":100,"blockedPercentage":25.0,"gravityLastUpdated":"2026-12-20T03:14:25+01:00"}
{"version":1,"ok":true,"complete":true,"problems":[],"window":"1h","blocked":[{"domain":"ads.example.com","lastBlocked":"2026-12-28T14:03:11+01:00","count":42,"lastDevice":"LGwebOSTV.lan"}]}
{"version":1,"ok":true,"complete":true,"problems":[],"window":"24h","clients":[{"name":"LGwebOSTV.lan","ip":"192.168.1.40","queries":6240,"blocked":2410}]}
{"version":1,"ok":true,"complete":true,"problems":[],"message":"Blocking is paused."}
{"version":1,"ok":true,"complete":true,"problems":[],"message":"Blocking is resumed."}
{"version":1,"ok":true,"complete":true,"problems":[],"message":"Unblocked example.com."}
{"version":1,"ok":true,"complete":true,"problems":[],"message":"Gravity update started."}
{"version":1,"ok":false,"error":{"code":"accessOff","message":"Agent access is off. Turn it on in Holeberry Settings > AI."}}
```

## Exit codes

| Code | When |
| --- | --- |
| 0 | `ok` is true and `complete` is true |
| 1 | An error code not named below, including an unknown code; no reply in time; a reply that is not valid |
| 2 | `ok` is true and `complete` is false |
| 3 | Holeberry is not running, the system refused the connection, `versionMismatch`, or a signature check failed |
| 4 | `accessOff`, `actionNotAllowed`, or nothing listens while Holeberry runs |
| 64 | Wrong arguments |

App error codes and exit codes:

- `accessOff`, `actionNotAllowed`: exit 4.
- `versionMismatch`: exit 3.
- `gravityBusy`, `unknownServer`, `noServers`, `unsupported`, `invalidDomain`, `failed`, `badRequest`, and any unknown code: exit 1.

## Exact text output

Text output starts from the reply strings. Remove every control character first: U+0000 to U+001F, U+007F, and U+0080 to U+009F. Apply this to every string that comes from the reply, in stdout and stderr. Then print lines separated by newlines, with a newline after the last line.

Dates in text output show the first 16 characters of the ISO 8601 string, with the `T` at position 11 changed to a space. For example `2026-12-28T14:03:11+01:00` shows as `2026-12-28 14:03`. `gravityLastUpdated` and `lastBlocked` use this format.

A window string `<n>h` shows as `<n> hour` when n is 1, and `<n> hours` otherwise. For example `24h` shows as `24 hours`.

### Status

```
Blocking is active.
Blocking is paused. 20m left.
Blocking is paused with no end time.
Blocking is paused. Time left is unknown.
Blocking is partially active. Paused: Home (12m left).
```

State mapping:

- `active`: `Blocking is active.`
- `paused`: `Blocking is paused. <time> left.` when `remainingSeconds` is present. Without `remainingSeconds`: `Blocking is paused. Time left is unknown.`
- `pausedNoEnd`: `Blocking is paused with no end time.`
- `pausedUnknownEnd`: `Blocking is paused. Time left is unknown.`
- `partial`: `Blocking is partially active. Paused: ` followed by the paused entries joined with `, `, then `.`, for example `Paused: Home (12m left), Office (no end time).` with a third server active. An entry is `<server> (<time> left)` when `noEnd` is false and `remainingSeconds` is present, `<server> (no end time)` when `noEnd` is true, and `<server> (time left unknown)` when `noEnd` is false and `remainingSeconds` is missing.

Time left:

- Under 60 seconds: `<n>s`. Examples: `1` -> `1s`, `45` -> `45s`, `59` -> `59s`.
- From 60 seconds: round up to whole minutes. Show `<m>m` when under one hour, and `<h>h` or `<h>h<m>m` when one hour or more. Examples: `60` -> `1m`, `61` -> `2m`, `720` -> `12m`, `1187` -> `20m`, `3600` -> `1h`, `5400` -> `1h30m`, `5401` -> `1h31m`.

### Stats

```
Queries in the last 24 hours: 400
Blocked: 100 (25.0%)
Gravity updated: 2026-12-20 03:14
```

The first line uses the window text. The percentage is `blockedPercentage` with one decimal place, then `%`. The third line is omitted when `gravityLastUpdated` is missing.

### Tables

Tables are left-aligned. There are two spaces between columns. Column width is counted in Unicode scalars and is at most 64. A longer cell is printed whole and moves the rest of its row to the right, so one long name cannot fill the memory with spaces. Do not put spaces at the end of a line. The header is a normal first row. There is no separator row.

| Command | Columns | When empty |
| --- | --- | --- |
| `servers` | `ID`, `NAME`, `TYPE`, `URL` | `No servers found.` |
| `blocked` | `LAST BLOCKED`, `COUNT`, `DOMAIN`, `DEVICE` | `Nothing was blocked in the last hour.` |
| `clients` | `NAME`, `IP`, `QUERIES`, `BLOCKED`, and `SERVER` only if a row has a `server` field | `No devices found. Pi-hole can be set to hide its devices.` |

`blocked` uses the date format for `LAST BLOCKED`. `COUNT` is the decimal integer.

`clients` prints `Last <window text>` on a line before its table. A missing `name` or `server` shows `-`. The `SERVER` column is omitted when no row has a `server` field; when it is present, a row without `server` shows `-`. When `clients` is empty, print only the empty message (no `Last ...` line).

### Actions

`pause`, `resume`, `unblock` and `gravity update` print their `message` on stdout.

### Problems and errors

When `ok` is true, print `problems` to stderr, one cleaned `message` per line, in reply order. The result lines still go to stdout.

When `ok` is false, print only the cleaned `error.message` on stderr. stdout is empty.

With `--json` and a valid reply, stdout is the reply line byte for byte, including unknown fields, spaces and the final newline. stderr is empty. The exit code is the same as in text mode.

With `--json`, a valid reply line is written even when it is an error reply with `ok: false`. The raw line is not rebuilt.

### Errors found by the command

| Code | Text | Exit |
| --- | --- | --- |
| `notRunning` | `Holeberry is not running. Open it with: open -a Holeberry` | 3 |
| `accessOff` | `Agent access is off. Turn it on in Holeberry Settings > AI.` | 4 |
| `connectionRefused` | `The system refused the connection. The agent's sandbox may block it.` | 3 |
| `untrustedApp` | `The program that answered is not Holeberry. Nothing was sent.` | 3 |
| `untrustedReply` | `The reply did not come from Holeberry. The result is unknown.` | 3 |
| `versionMismatch` | `Holeberry and this command are different versions. Restart Holeberry.` | 3 |
| `timedOut` | `Holeberry did not reply in time.` | 1 |
| `badReply` | `Holeberry sent a reply that this command cannot read.` | 1 |

In text mode, print the text on stderr and nothing on stdout. With `--json`, print this compact line on stdout and nothing on stderr:

```
{"version":1,"ok":false,"error":{"code":"<code>","message":"<text>"}}
```

The keys are in that order, there are no spaces, and the line ends with one newline.

`untrustedReply`, `timedOut` and `badReply` come after the request was sent. The app can have done the action, so the result of `pause`, `resume`, `unblock` and `gravity update` is unknown.

If stdout is closed early, for example in `holeberry clients | head -1`, the command must end without an abort or a trap, with empty stderr. Ending by `SIGPIPE` or with any exit code is allowed.

## Limits

- Request: one UTF-8 JSON line ending in one newline, at most 65536 bytes including the newline.
- Reply line: at most 4 MiB (4194304 bytes), including the newline. Extra bytes after the first newline are ignored.
- Time: 100 seconds in total for sending the request and reading the whole reply, not per read or write. The limit starts when sending starts.
- Duration: 1 second to 24 hours (86400 seconds).
- `--limit`: 1 to 100, default 20.

## Order of steps

1. Parse the arguments. `--help` and `--version` end here with no connection. Usage errors end here with exit 64 and no connection.
2. Connect to the socket. Release builds use `~/Library/Application Support/Holeberry/agent.sock`. Resolve the home directory from the user database when `HOME` is not set. If no home directory can be found, end with `notRunning` (exit 3).
   - If connect fails with `ENOENT` or `ECONNREFUSED`, nothing is listening. Look for a process with the name `Holeberry` of the same user, using `libproc`. If found, end with `accessOff` (exit 4). If not found, end with `notRunning` (exit 3).
   - Any other connect error ends with `connectionRefused` (exit 3).
3. Release builds check the app before sending anything. The peer must have the same user ID and a valid code signature with identifier `me.pedrovieira.holeberry` and the command's own team ID. If the command has no team ID, or any check fails, end with `untrustedApp` (exit 3). Nothing is sent before this check passes. Keep the peer's audit token for step 6. Test builds skip this check.
4. Send the request as one line ending in one newline. `SIGPIPE` must not stop the command.
5. Read until the first newline, up to the time and size limits. If a send or read fails after connect (EOF, reset, closed socket), end with `badReply` (exit 1). If the time limit is reached, end with `timedOut` (exit 1). If no newline arrives within 4 MiB, end with `badReply` (exit 1).
6. Release builds read the peer's audit token again, before they look at the reply. If it cannot be read, or differs from the token of step 3, end with `untrustedReply` (exit 3) and print nothing from the reply. Test builds skip this check.
7. Check the reply as described above, then print the result and exit with the code from the tables.

The audit token names the process that used the socket last. These checks refuse other users and programs that only listen on the socket, but they do not stop every program of the same user. A process keeps its process ID when it becomes another program, so such a program can prepare the socket and then become the real Holeberry. It can then:

- Read the request. The request holds no secret: a command name, a server ID, a domain and a duration.
- Send a false reply, if it writes the reply first and becomes Holeberry before the check of step 3. For that, it must win a race: all of this must happen between connect and step 3, for example because it paused the command there. Step 6 refuses a reply that another process writes later.

This limit is accepted: a program of the same user can also replace the command itself.

The command ignores `SIGPIPE` for socket writes.

The app's check of the command has the same limit. A program of the same user can send a request and then become the real command before the app checks it, or share its socket with the real command. The app then accepts the request. A second check after the read does not stop the first case, because the audit token does not change between the two checks. This limit is accepted: any program of the same user can also run the real command, and the app checks the user's permission settings for each request.

## Rules for the app

- Keep the connection open after the reply, until the command closes it or 5 seconds pass. Without this, step 6 cannot read the token.
- Listen with a queue of `SOMAXCONN`. macOS answers `ECONNREFUSED` when the queue is full, and the command then reports `accessOff`.
- Hold at most 32 connections open. Close any further connection at once, without a reply.
- Refuse a request line longer than 65536 bytes with `badRequest`.
- Send no action result before the action is done, except for `updateGravity`, which replies when the update starts.

## Test-build variables

A test build reads these environment variables. Release builds ignore them and must not contain their names.

- `HOLEBERRY_TEST_SOCKET`: path of the socket to connect to, which replaces the default path. The default path of a test build is `~/Library/Application Support/Holeberry/agent-debug.sock`, the socket of a Debug build of the app.
- `HOLEBERRY_TEST_PROCESS`: process name to look for when nothing listens, instead of `Holeberry`.
- `HOLEBERRY_TEST_TIMEOUT_MS`: reply time limit in milliseconds, instead of 100000.

The choice is fixed when the command is compiled. A release build has no test override and always checks the app signature. When only the installed app runs, a test build can report that agent access is off although it is on in that app, because the test build does not connect to `agent.sock`.
