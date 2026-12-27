# Contributing to Holeberry

Holeberry is an independent, open-source project. Bug reports, feature requests, and pull requests are welcome.

## Report a bug

- Choose the [🐞 Bug report](https://github.com/pedrovieira/Holeberry/issues/new?template=1-bug_report.yml) form.
- Report one problem per issue.
- Give your Holeberry version (Holeberry → Settings → About), your macOS version, and your Pi-hole version.
- Give the steps to reproduce, what happened, and what you expected.
- Remove server addresses, tokens, and passwords from logs before you paste them.
- For browser tab problems, give the browser name and version, and say whether Holeberry has Automation permission (Safari, Orion, Chromium browsers) or Files & Folders access (Firefox-based browsers on macOS 27 and later).
- Write in English.

## Request a feature

- Choose the [✨ Feature request](https://github.com/pedrovieira/Holeberry/issues/new?template=2-feature_request.yml) form.
- Describe the problem and the solution you want.
- To support an existing request, add a 👍 reaction to it instead of a "+1" comment. We use 👍 counts to decide what to build.
- For a new DNS provider, use the DNS provider form below.

## Request browser support

- Choose the [🌐 New browser support](https://github.com/pedrovieira/Holeberry/issues/new?template=3-browser_support.yml) form.
- The form lists the browsers Holeberry supports now.
- If a request for your browser already exists, add a 👍 to it.

## Request a DNS provider

- Choose the [🧩 New DNS provider](https://github.com/pedrovieira/Holeberry/issues/new?template=4-dns_provider.yml) form.
- Holeberry supports Pi-hole only. For problems with Holeberry and Pi-hole, use the bug report form.
- If a request for your provider already exists, add a 👍 to it.

## Build and test

- Building the app needs Xcode 27 or later (it uses the macOS 27 SDK). The `HoleberryCore` package alone needs a Swift 6.2 or later toolchain.
- The project uses [XcodeGen](https://github.com/yonaskolb/XcodeGen). If you change `project.yml`, regenerate the project with the command under [Pull requests](#pull-requests).
- The app target has pre-build scripts that run [SwiftLint](https://github.com/realm/SwiftLint) and `swift-format` in strict mode. If they are not installed, the build warns. If they find a violation, the build fails.
- Run the core tests with `cd Packages/HoleberryCore && swift test`.
- Run the app and widget tests with `just app-test` (needs Xcode, no signing certificate). `just test-all` runs the core, app, and widget tests, but not the integration support tests, which `swift test` also runs.
- Run `just` at the repository root to list the test commands. For tests against a real Pi-hole, read the [integration test guide](Packages/HoleberryCore/Tests/HoleberryCoreIntegrationTests/README.md) (needs a Docker-compatible container runtime and `just`).

## Pull requests

- Open an issue first for large changes. Small fixes can go straight to a PR.
- PRs target `main`.
- Read [CLAUDE.md](CLAUDE.md) before you build (AGENTS.md is the same file). It contains the setup, commands, architecture, and test rules.
- AI-assisted contributions are welcome. Disclose AI assistance in the PR description, including the tool and model used.
- Keep business logic in `Packages/HoleberryCore`. UI stays in `Sources/Holeberry`.
- Do not edit `Holeberry.xcodeproj` by hand. After you add or remove files, run `HOLEBERRY_TEAM_ID=5UN5GTF749 HOLEBERRY_CODE_SIGN_IDENTITY="Apple Development" xcodegen generate` and commit the regenerated project.
- Run the tests and lint checks in CLAUDE.md before you push. `just test-all` runs all unit tests.

Translations: this guide is English only. zh-CN and ja versions are pending.
