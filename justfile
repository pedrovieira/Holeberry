# Project test commands. Run `just` to list them.
set shell := ["bash", "-euo", "pipefail", "-c"]

integration := "Packages/HoleberryCore/Tests/HoleberryCoreIntegrationTests"
compose := "docker compose --file " + integration + "/Containers/compose.yml"

default:
    @just --list
    @echo
    @echo "Tip: run one Pi-hole lane (v5, v5-legacy, v6, v6-open) instead of all four:"
    @echo "  just integration-up v5"
    @echo "  just integration-test v5"
    @echo "  just integration-down"

# Run core unit tests without requiring Docker.
test:
    swift test --package-path Packages/HoleberryCore --filter HoleberryCoreTests

# Run the app and widget test bundles, unsigned. Needs Xcode; no signing certificate.
app-test:
    #!/usr/bin/env bash
    set -euo pipefail

    # The unsigned test app has the same bundle ID as the signed app. If macOS
    # picks the test app, the widget cannot load its settings and shows sample data.
    app="$PWD/.build/xcode/Build/Products/Debug/Holeberry.app"
    lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    trap '"$lsregister" -u "$app" >/dev/null 2>&1 || true' EXIT

    xcodebuild test -project Holeberry.xcodeproj -scheme Holeberry -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" -derivedDataPath .build/xcode

# Update the app and widget String Catalogs from the source code.
strings:
    #!/usr/bin/env bash
    set -euo pipefail

    rm -rf .build/strings

    # The unsigned app has the same bundle ID as the signed app. Remove the
    # build from Launch Services so macOS keeps opening the signed app.
    app="$PWD/.build/strings/Build/Products/Debug/Holeberry.app"
    lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    trap '"$lsregister" -u "$app" >/dev/null 2>&1 || true' EXIT

    xcodebuild -project Holeberry.xcodeproj -scheme Holeberry -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" -derivedDataPath .build/strings build

    objects="$PWD/.build/strings/Build/Intermediates.noindex/Holeberry.build/Debug"
    xcrun xcstringstool sync Sources/Holeberry/Resources/Localizable.xcstrings --stringsdata "$objects/Holeberry.build/Objects-normal/$(uname -m)/"*.stringsdata
    xcrun xcstringstool sync Sources/HoleberryWidgets/Resources/Localizable.xcstrings --stringsdata "$objects/HoleberryWidgets.build/Objects-normal/$(uname -m)/"*.stringsdata

# Run core unit tests, then the app and widget test bundles.
test-all: test app-test

# Build the command, run its Rust unit tests, and run the command tests.
cli-test:
    #!/usr/bin/env bash
    set -euo pipefail

    cli/build.sh test

    toolchain="$PWD/cli/build/toolchain"
    export RUSTUP_HOME="$toolchain/rustup"
    export CARGO_HOME="$toolchain/cargo"
    export PATH="$CARGO_HOME/bin:$PATH"
    export MACOSX_DEPLOYMENT_TARGET="14.0"

    version=$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' "$PWD/project.yml" | head -n 1)
    if [[ -z "$version" ]]; then
      echo "MARKETING_VERSION not found in project.yml" >&2
      exit 1
    fi
    export HOLEBERRY_VERSION="$version"

    (cd cli/rust && "$CARGO_HOME/bin/cargo" test --locked)
    (cd cli/rust && "$CARGO_HOME/bin/cargo" test --locked --features test-build)

    if [[ "$(uname -m)" == "x86_64" ]]; then
      arches=(x86_64)
    else
      arches=(arm64 x86_64)
    fi
    for arch in "${arches[@]}"; do
      python3 cli/tests/run.py cli/build/test/holeberry --arch "$arch"
    done

# Build and check the release command. The signature check needs a certificate and stays separate.
cli-build:
    cli/build.sh release
    python3 cli/tests/check_release.py cli/build/release/holeberry --min-macos 14.0

# Start one Pi-hole lane or all of them, wait for HTTP, and seed gravity where needed.
integration-up lane="all":
    #!/usr/bin/env bash
    set -euo pipefail

    lane="{{ lane }}"
    case "$lane" in
      v5|v5-legacy|v6|v6-open|all) ;;
      *)
        echo "Unknown lane: $lane. Valid lanes: v5, v5-legacy, v6, v6-open, all." >&2
        exit 1
        ;;
    esac

    if ! command -v docker >/dev/null 2>&1; then
      echo "The Docker CLI is required; install it and configure a Docker-compatible container runtime" >&2
      exit 1
    fi

    # The TLS lane reads one active PEM from a host directory. The
    # certificates are generated when the v6 lane starts.
    tls_dir="$PWD/{{ integration }}/Containers/tls"

    generate_tls_certificate() {
      local name="$1"
      local pem="$tls_dir/$name.pem"
      if [[ -f "$pem" ]]; then
        return 0
      fi
      local key="$tls_dir/$name.key"
      local certificate="$tls_dir/$name.crt"
      openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
        -keyout "$key" -out "$certificate" \
        -days 3650 -nodes -subj "/CN=pi.hole" \
        -addext "subjectAltName=IP:127.0.0.1,DNS:localhost" || return 1
      # Pi-hole v6 expects the certificate and its private key in one PEM file.
      cat "$certificate" "$key" >"$pem" || return 1
      rm -f "$certificate" "$key"
    }

    wait_for_http() {
      local base="$1"
      for _ in $(seq 1 180); do
        if curl -s --connect-timeout 2 --max-time 5 -o /dev/null "$base/admin/api.php?version"; then
          return 0
        fi
        sleep 1
      done
      echo "Pi-hole did not answer at $base" >&2
      return 1
    }

    wait_for_https() {
      local base="$1"
      for _ in $(seq 1 180); do
        # The generated certificate is self-signed; -k skips verification.
        if curl -sk --connect-timeout 2 --max-time 5 -o /dev/null "$base/api/info/login"; then
          return 0
        fi
        sleep 1
      done
      echo "Pi-hole did not answer over HTTPS at $base" >&2
      return 1
    }

    seed_v5_gravity() {
      local service="$1"
      # Replace the default blocklists with the local fixture.
      {{ compose }} exec -T "$service" sqlite3 /etc/pihole/gravity.db <<'SQL' || return 1
    UPDATE adlist SET enabled = 0;
    DELETE FROM adlist WHERE address = 'http://fixture:8080/hosts';
    INSERT INTO adlist (address, enabled, comment)
    VALUES ('http://fixture:8080/hosts', 1, 'holeberry integration fixture');
    SQL
      {{ compose }} exec -T "$service" pihole -g || return 1
      {{ compose }} exec -T "$service" pihole restartdns || return 1
    }

    seed_v6_gravity() {
      local service="$1"
      {{ compose }} exec -T "$service" pihole-FTL sqlite3 /etc/pihole/gravity.db <<'SQL' || return 1
    UPDATE adlist SET enabled = 0;
    INSERT INTO adlist (address, enabled, comment)
    VALUES ('http://fixture:8080/hosts', 1, 'holeberry integration fixture')
    ON CONFLICT(address, type) DO UPDATE SET enabled = 1, comment = excluded.comment;
    SQL
      {{ compose }} exec -T "$service" pihole -g || return 1
    }

    lane_services() {
      case "$1" in
        v5) echo pihole-v5 ;;
        v5-legacy) echo pihole-v5-legacy ;;
        # The v6 scenarios include the TLS certificate tests and the 2FA login
        # tests, so this lane starts the dedicated containers as well.
        v6) echo "pihole-v6 pihole-v6-tls pihole-v6-2fa" ;;
        v6-open) echo pihole-v6-open ;;
      esac
    }

    start_lane() {
      case "$1" in
        v6)
          # FTL reads tls.pem only at startup. Always start from cert-a and
          # restart the TLS container, because a crashed rotation test can
          # leave cert-b loaded in a running container.
          mkdir -p "$tls_dir" || return 1
          generate_tls_certificate cert-a || return 1
          generate_tls_certificate cert-b || return 1
          cp "$tls_dir/cert-a.pem" "$tls_dir/tls.pem" || return 1
          {{ compose }} up -d $(lane_services v6) || return 1
          {{ compose }} restart pihole-v6-tls || return 1
          ;;
        *)
          {{ compose }} up -d $(lane_services "$1")
          ;;
      esac
    }

    lane_port() {
      case "$1" in
        v5) echo 18085 ;;
        v5-legacy) echo 18088 ;;
        v6) echo "18086 18089 18090" ;;
        v6-open) echo 18087 ;;
      esac
    }

    seed_lane() {
      case "$1" in
        v5|v5-legacy) seed_v5_gravity "pihole-$1" ;;
        v6)
          seed_v6_gravity pihole-v6 || return 1
          seed_v6_gravity pihole-v6-tls
          ;;
        v6-open) seed_v6_gravity pihole-v6-open ;;
      esac
    }

    if [[ "$lane" == "all" ]]; then
      lanes=(v5 v5-legacy v6 v6-open)
    else
      lanes=("$lane")
    fi

    failed=()
    started=()
    ready=()
    for current_lane in "${lanes[@]}"; do
      if ! start_lane "$current_lane"; then
        echo "Lane $current_lane failed at start" >&2
        failed+=("$current_lane")
        continue
      fi
      started+=("$current_lane")
    done

    for current_lane in ${started[@]+"${started[@]}"}; do
      lane_started=true
      for port in $(lane_port "$current_lane"); do
        if ! wait_for_http "http://127.0.0.1:$port"; then
          lane_started=false
          break
        fi
      done
      # The v6 lane's TLS container must also answer before the TLS tests run.
      if [[ "$lane_started" == true && "$current_lane" == "v6" ]] \
        && ! wait_for_https "https://127.0.0.1:18444"; then
        lane_started=false
      fi
      if [[ "$lane_started" != true ]]; then
        echo "Lane $current_lane failed at wait" >&2
        failed+=("$current_lane")
        continue
      fi
      if ! seed_lane "$current_lane"; then
        echo "Lane $current_lane failed at seed" >&2
        failed+=("$current_lane")
        continue
      fi
      ready+=("$current_lane")
    done

    if [[ ${#failed[@]} -gt 0 ]]; then
      echo "Failed lanes: ${failed[*]}" >&2
      if [[ ${#ready[@]} -gt 0 ]]; then
        echo "Ready lanes: ${ready[*]}" >&2
        echo "Test a ready lane with: just integration-test <lane>" >&2
      else
        echo "No lane is ready." >&2
      fi
      exit 1
    fi

    if [[ "$lane" == "all" ]]; then
      cat <<'EOF'
    Pi-hole integration containers are ready.
      v5:        http://127.0.0.1:18085
      v5-legacy: http://127.0.0.1:18088 (password: holeberry-integration)
      v6:        http://127.0.0.1:18086, https://127.0.0.1:18444 (password: holeberry-integration), http://127.0.0.1:18090 (2FA)
      v6-open:   http://127.0.0.1:18087 (password: none)
    Run the suite:
      just integration-test
    Stop and remove the containers and volumes:
      just integration-down
    EOF
    else
      echo "Pi-hole integration container is ready."
      case "$lane" in
        v5) echo "  v5:        http://127.0.0.1:18085" ;;
        v5-legacy) echo "  v5-legacy: http://127.0.0.1:18088 (password: holeberry-integration)" ;;
        v6) echo "  v6:        http://127.0.0.1:18086, https://127.0.0.1:18444 (password: holeberry-integration), http://127.0.0.1:18090 (2FA)" ;;
        v6-open) echo "  v6-open:   http://127.0.0.1:18087 (password: none)" ;;
      esac
      echo "Run the suite:"
      echo "  just integration-test $lane"
      echo "Stop and remove the containers and volumes:"
      echo "  just integration-down"
    fi

# Run the opt-in cases against the running containers.
integration-test lane="all":
    TZ=UTC HOLEBERRY_INTEGRATION=1 HOLEBERRY_INTEGRATION_TARGETS='{{ lane }}' swift test --package-path Packages/HoleberryCore --filter HoleberryCoreIntegrationTests

# Remove this integration project's containers, network, and volumes.
integration-down:
    {{ compose }} down --volumes --remove-orphans
