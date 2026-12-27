# Pi-hole integration tests

End-to-end tests for the production service layer against disposable Pi-hole v5,
pre-v5.18 v5, v6, dedicated v6 TLS, 2FA and redirect containers, and password-less
v6 containers. The container suite runs only when
`HOLEBERRY_INTEGRATION=1` is set, regardless of Docker availability. A plain
`swift test` compiles it and skips the container scenarios; support-helper tests
still run without Docker.

## Prerequisites

- macOS 14+ with a Swift 6.2 or later toolchain.
- Docker or a Docker-compatible container runtime, with the Docker CLI and
  Docker Compose installed and configured to connect to it.
- [just](https://just.systems/), installed with `brew install just`.
- About 2.5 GB of disk for the pinned Pi-hole images.

The containers are disposable. The v5, v5-legacy, v6 and v6 TLS lanes and the
2FA container use the public fixture password `holeberry-integration`; the 2FA
container also has a fixed app password and TOTP secret. The password-less v6
lane has no password. Do not reuse their volumes for a real Pi-hole.

## Commands

```bash
# Run from the repository root
# List the available commands
just

# Start all six Pi-hole containers, generate the TLS certificates, wait for
# HTTP (and HTTPS on the v6 lane, including the redirect service), and build
# gravity from the local fixture
just integration-up

# Start one lane only (v5, v5-legacy, v6 or v6-open); v6 also starts
# pihole-v6-tls, pihole-v6-2fa and tls-redirect
just integration-up v5

# Run the opt-in cases (TZ=UTC keeps v5 timestamps aligned with the containers)
just integration-test

# Run only one lane's cases
just integration-test v5

# Remove the containers, network and volumes
just integration-down
```

`lane` defaults to `all`. Each lane starts only its own containers; the `v6`
lane also starts `pihole-v6-tls`, `pihole-v6-2fa` and `tls-redirect`. The TLS
scenarios need the replaceable certificate, and the redirect scenario needs the
redirect service. The 2FA scenarios need a server with 2FA on. `pihole-v6-2fa`
has no fixture dependency because only logins are tested, and `tls-redirect`
has none because it serves no adlist. The other Pi-hole containers start the
fixture adlist server through `depends_on`.
The seed step rebuilds gravity from that fixture on the seeded containers.

| Lane | Service | Port | Seed |
| --- | --- | --- | --- |
| `v5` | `pihole-v5` | `18085` | `sqlite3` + `pihole -g` + `pihole restartdns` |
| `v5-legacy` | `pihole-v5-legacy` | `18088` | `sqlite3` + `pihole -g` + `pihole restartdns` |
| `v6` | `pihole-v6`, `pihole-v6-tls`, `pihole-v6-2fa`, `tls-redirect` | `18086`, `18089` (HTTP), `18444` (HTTPS), `18090` (2FA), `18445` (redirect) | `pihole-FTL sqlite3` + `pihole -g` on `pihole-v6` and `pihole-v6-tls`; no seed on `pihole-v6-2fa` and `tls-redirect` |
| `v6-open` | `pihole-v6-open` | `18087` | `pihole-FTL sqlite3` + `pihole -g` |
| `all` (default) | all seven | all seven | each lane's seed |

`swift test list` shows test functions, not lanes. Use `just --list` and this
README to discover the lanes.

The single `justfile` lives at the repository root. Recipes always run from that
directory, including when invoked from a subdirectory. `just test` runs only core
unit tests and does not require Docker.

`just integration-test v5` is equivalent to the following command from the repository root:

```bash
TZ=UTC HOLEBERRY_INTEGRATION=1 \
  HOLEBERRY_INTEGRATION_TARGETS='v5' \
  swift test \
  --package-path Packages/HoleberryCore \
  --filter HoleberryCoreIntegrationTests
```

The recipes set `HOLEBERRY_INTEGRATION_TARGETS` for you. Use it directly only to
debug a single lane. `swift test` without it runs every lane, and a plain
`swift test` still skips the container scenarios unless `HOLEBERRY_INTEGRATION=1`
is set. An unknown lane value fails the `Integration support` suite with the
list of valid lanes; it does not crash the runner.

Compose publishes fixed URLs: `http://127.0.0.1:18085` (v5),
`http://127.0.0.1:18088` (pre-v5.18 v5), `http://127.0.0.1:18086` (v6),
`http://127.0.0.1:18089` (TLS lane readiness), `https://127.0.0.1:18444` (v6,
self-signed generated certificate), `http://127.0.0.1:18090` (2FA),
`https://127.0.0.1:18445` (TLS redirect, same generated certificate) and
`http://127.0.0.1:18087` (password-less v6). These ports must be free before
running `just integration-up`.

`HOLEBERRY_V5_URL`, `HOLEBERRY_V5_LEGACY_URL`, `HOLEBERRY_V6_URL`,
`HOLEBERRY_V6_HTTPS_URL` and `HOLEBERRY_V6_OPEN_URL` override only
the Swift endpoints; they do not change Compose's published ports or
`just integration-up`'s readiness checks. Use them only with manual forwarding to the same
Compose containers, because CLI and DNS checks still run inside those containers.
The v5 token is read from each v5 container's `setupVars.conf`; the v6 password
is the fixture password in `Containers/compose.yml`; the password-less lane uses an empty
credential.

`ContainerCLI` resolves `docker` through `PATH` plus `/opt/homebrew/bin`,
`/usr/local/bin`, `~/.orbstack/bin` and `~/.docker/bin`, so Xcode test runs with
a minimal environment can still find it.

## What the tests cover

Shared scenarios run against all four targets. The `close` and `query count
history` scenarios run against authenticated and password-less v6. Session
recovery runs against authenticated v6. The TLS certificate scenarios run
against the dedicated TLS lane, and the TLS redirect scenario runs against its
redirect container. The 2FA login scenarios run against the dedicated 2FA
container. The credential scenarios and the v5 disable-timer
scenarios run against both v5 lanes. The v6 disable-timer scenario runs against
both v6 lanes. The browser-history scenarios run against all four targets.

| Scenario | Prerequisites | Assertions |
| --- | --- | --- |
| `detection` | `dig example.com` for query-log data | Version detection, enabled blocking, positive summary count, wrong credential cannot add a domain; the password-less lane asserts `isPasswordless` instead |
| `close` (v6 only) | Container-local admin observer: `GET /api/auth/sessions` | Login creates one app session; `close` revokes the app's API session and preserves pre-existing sessions. Password-less v6 creates no session. The observer's own session is excluded. |
| `revoked v6 session recovers automatically` (authenticated v6 only) | Revoke the app session through an independent admin-authenticated `DELETE /api/auth/session/{id}` | The same service recovers without an explicit login, creates one replacement session, preserves pre-existing sessions and reuses the replacement on the next request |
| `v5 wrong token is unauthorized` (both v5 lanes) | Wrong token; `status` is not auth-gated on Web < v5.18 | On `v5`, `checkStatus()` throws `.unauthorized`; on `v5-legacy` it succeeds and reports enabled, documenting the ungated endpoint (PED-8). The full `addServer` path throws `.unauthorized` on both and persists no server or credential |
| `v5 credential probe rejects a wrong token` (both v5 lanes) | Wrong token | The production `verifyCredential()` probe (`getQueryTypes`, auth-gated on every v5 web version) throws `.unauthorized` |
| `valid v5 credential adds the server` (both v5 lanes) | Token from the container's `setupVars.conf` | `addServer` succeeds, stores one v5 server and one credential; deleting the server clears both |
| `v5 re-authentication verifies the token` (both v5 lanes) | A saved server | `verifyCredential(id:credential:)` returns `false` for the valid token and throws `.unauthorized` for a wrong token, without changing the saved server or credential |
| `domains` | CLI: allow, deny, IDN and regex entries | Exact lists contain the seeded entries; regex stays out of them; add with comment, duplicate add, delete twice; the CLI lists agree after add and delete |
| `blocking` | CLI deny entries | DNS oracle: a denied domain resolves to `0.0.0.0` while blocking is enabled, stops doing so while disabled, and does so again after enable and after a 10-second timed disable |
| `managed unblock` | CLI deny for `unblock.holeberry.test`; Compose maps it to `192.0.2.123` locally | DNS changes from blocked to the exact local IP during a 20-second allowance, then back to blocked after expiry; the ownership comment and local record exist, then disappear with the allowance; a pre-existing allowance keeps its comment |
| `query and gravity` | Fixture adlist from `just integration-up`; `dig gravity.holeberry.test` | Summary counts, gravity-blocked domain in the query log, matching and excluded client filters on v5 and v6, v5 reports `.unsupported`, v6 gravity update restores a removed fixture row and DNS blocking |
| `recent blocked reports the query time` | `dig gravity.holeberry.test` | The v5 and v6 recent-blocked list returns the gravity domain at its real query time, inside a window that ends at request time (as the menu poller uses) |
| `recent blocked lists deny entries` | `dig example.com`; CLI deny entry for a unique domain | The deny domain resolves to `0.0.0.0` and appears in recent blocked; `example.com` is absent from the same result list |
| `top blocked domains` | CLI deny entry for a unique domain | The deny domain resolves to `0.0.0.0` and appears in the top blocked domains list with a count of at least 1; counts never increase down the returned list |
| `query count history` (v6 only) | `dig example.com`; `dig gravity.holeberry.test` | Both totals go up after the test's own queries; slot timestamps are oldest first with no duplicates, there are at most 145 slots, and `totalBlocked` never exceeds `totalQueries` in any slot. v5 is left out because it can hide a new query from the history for up to 5 minutes |
| `v6 HTTPS` (v6 only) | Generated `cert-a.pem` served by `pihole-v6-tls` on `18444`; `FTLCONF_debug_api` on that container | The probe returns a 64-character lowercase hex fingerprint that matches `cert-a.pem`; a matching pin accepts `/api/info/login`; a wrong or missing pin is rejected; `addServer` stores the confirmed pin and `verifyCredential` succeeds; rotating to `cert-b.pem` rejects the old pin, probes the new fingerprint, and succeeds after `replaceTrust`; a real API request adds an `ACCESS:` line to `webserver.log` while a probe adds none; 20 consecutive probes return the same non-nil fingerprint |
| `v6 HTTPS redirect` (v6 only) | Generated `cert-a.pem` served by `tls-redirect` on `18445`; redirects to `https://localhost:18444` | `checkCertificate` pins `cert-a.pem` for `https://127.0.0.1:18445`; `addServer` throws `.tlsUntrusted(host: "localhost")` and stores no server |
| `2FA login` (v6 only) | `pihole-v6-2fa` with 2FA on; main password and fixed app password | The main password makes `addServer` throw `.totpRequired` and stores no server or credential; the app password adds the server and stores one credential, `verifyCredential` with the main password throws `.totpRequired` and with the app password returns `false`; a wrong password throws `.invalidCredentials` and stores no server |

The split is deliberate:

- **Seed** through the Pi-hole CLI (`pihole -w`, `pihole -b`, `pihole deny`,
  `pihole --regex`, `dig`).
- **Act** through the production factory and service, with a real ephemeral
  `URLSession`.
- **Assert** through the client for its read contract, and independently through
  DNS or the CLI list where correlated failures would otherwise hide a bug.

## How the fixtures work

`Containers/compose.yml` runs six Pi-hole containers plus two
`python:3.13-alpine` servers: one serves `Containers/fixtures/hosts`, which
contains `0.0.0.0 gravity.holeberry.test`, and the other is the TLS redirect
server on the v6 lane. `just integration-up` registers that URL as the only
enabled adlist and rebuilds gravity on every lane, so the gravity test does not
depend on public blocklists. DNS queries are generated inside the containers;
no DNS port is published.

### TLS lane

`pihole-v6-tls` is the only lane that serves a certificate the tests can replace.
`just integration-up` generates `Containers/tls/cert-a.pem` and `cert-b.pem` when
they are missing, each an EC P-256 self-signed certificate plus its private key,
valid for 10 years, with CN `pi.hole` and SAN `IP:127.0.0.1,DNS:localhost`. When
the `v6` lane starts, it copies `cert-a.pem` to the active `tls.pem` and restarts
`pihole-v6-tls`, so another lane never touches that container. FTL reads that
file through `FTLCONF_webserver_tls_cert=/etc/pihole-tls/tls.pem`. The directory
is git-ignored, so no private key is committed.

`tls-redirect` is a `python:3.13-alpine` container that runs
`Containers/redirect/redirect.py`. It mounts `Containers/tls` read-only at
`/tls` and loads `/tls/cert-a.pem`, so it serves the generated `cert-a` for
`127.0.0.1` on `127.0.0.1:18445`. Every GET and POST gets a 302
with `Location: https://localhost:18444` plus the request path and query, and
`Content-Length: 0`. The redirect scenario pins `cert-a.pem` for
`https://127.0.0.1:18445`, adds it as a server, and expects
`ServerError.tlsUntrusted(host: "localhost")`, because the redirect target's
certificate is not trusted for `localhost`. Like the exact-fingerprint and
rotation scenarios, it runs only when `HOLEBERRY_V6_HTTPS_URL` is not set.

The rotation scenario copies `cert-b.pem` over `tls.pem`, restarts
`pihole-v6-tls` through Docker Compose, and polls the certificate probe for up to
90 seconds until it reports the new fingerprint. The test restores `cert-a.pem`
and restarts again at the end, including when an assertion fails. The exact
fingerprint and rotation scenarios skip, rather than fail, when
`HOLEBERRY_V6_HTTPS_URL` overrides the endpoint, because the generated files
describe the local lane only.

Compose also adds `unblock.holeberry.test` to each container's `/etc/hosts` with
the fixed answer `192.0.2.123`. The managed-unblock test denies that domain, then
temporarily allows it. It requires that exact IP while allowed, so an empty DNS
answer or an upstream failure cannot count as a successful unblock. Re-run
`just integration-up` after changing Compose so existing containers get this entry.

Session inspection and revocation use container-local `curl` requests authenticated
with the container's fixture admin password. FTL 6.9 returns HTTP 403 for these
operations when authenticated with Pi-hole's CLI password. The independent observer
logs out even if a request fails, and HTTP failures are reported before JSON decoding.
The password-less lane needs no observer session. FTL can reuse numeric session IDs,
so the test verifies absence after revocation and one replacement after recovery
rather than requiring a different numeric ID.

To prove that the v6 API actually rebuilds gravity, the test removes only
`gravity.holeberry.test` from the compiled `gravity` table and verifies its
absence through SQLite. The source adlist stays intact. After the API update,
the row must exist again and DNS must block the domain. A no-op update fails
even if DNS has a cached blocked answer. If the check fails, the test attempts
a CLI gravity rebuild to repair the shared fixture before reporting the failure.

The password-less lane uses `FTLCONF_webserver_api_password: ""`; an empty
string is a real empty password, while omitting the key means unset. Its
`/api/auth` response reports `"message":"no password set"`.

All containers, the network and the six volumes use the fixed Compose project
`holeberry-integration`. `just integration-down` removes only that project.

### 2FA container

`pihole-v6-2fa` runs Pi-hole v6 with 2FA on. The main password and TOTP secret
are fixed public fixtures. The app password hash is also a fixed fixture; it
belongs to `IntegrationEnvironment.v6TwoFactorAppPassword`. The container has
no gravity seed and no `fixture` dependency, because the tests only log in. Its
URL is fixed and has no override key.

## Limitations

- `v5-legacy` pins Pi-hole Web v5.17 (`pihole/pihole:2022.11.2`), where `api.php?status`
  answers for any token. Production `verifyCredential()` probes the auth-gated
  `getQueryTypes` endpoint instead, so the wrong-token add and re-authentication
  cases still reject it.
- v5 uses a static API token and has no server-side API session to revoke, so the `close` scenario runs on v6 only.
- The suite is serialized: blocking state, lists and gravity are shared server
  state.
- v5's web API ignores the `client` filter in `getRecentBlocked`; the production
  service filters by client locally. The client-filter checks run on every version.
- `getRecentBlocked` lists gravity, regex and denylist blocks, with their CNAME
  forms, and leaves out upstream blocks.
- CI does not run this suite yet. The core package imports AppKit, Carbon and
  Keychain, so it cannot build on a Linux runner with GitHub service
  containers.
- `just integration-up` pulls new images only when the pinned tags are absent. Update the tags in
  `Containers/compose.yml` deliberately.

This technical note is English-only; translations are pending.
