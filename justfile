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
    xcodebuild test -project Holeberry.xcodeproj -scheme Holeberry -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" -derivedDataPath .build/xcode

# Run core unit tests, then the app and widget test bundles.
test-all: test app-test

# Start one Pi-hole lane or all of them, wait for HTTP, and seed the local gravity fixture.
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

    lane_port() {
      case "$1" in
        v5) echo 18085 ;;
        v5-legacy) echo 18088 ;;
        v6) echo 18086 ;;
        v6-open) echo 18087 ;;
      esac
    }

    seed_lane() {
      case "$1" in
        v5|v5-legacy) seed_v5_gravity "pihole-$1" ;;
        v6|v6-open) seed_v6_gravity "pihole-$1" ;;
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
      if ! {{ compose }} up -d "pihole-$current_lane"; then
        echo "Lane $current_lane failed at start" >&2
        failed+=("$current_lane")
        continue
      fi
      started+=("$current_lane")
    done

    for current_lane in ${started[@]+"${started[@]}"}; do
      if ! wait_for_http "http://127.0.0.1:$(lane_port "$current_lane")"; then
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
      v6:        http://127.0.0.1:18086 (password: holeberry-integration)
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
        v6) echo "  v6:        http://127.0.0.1:18086 (password: holeberry-integration)" ;;
        v6-open) echo "  v6-open:   http://127.0.0.1:18087 (password: none)" ;;
      esac
      echo "Run the suite:"
      echo "  just integration-test $lane"
      echo "Stop and remove the containers and volumes:"
      echo "  just integration-down"
    fi

# Run the 31 opt-in cases against the running containers.
integration-test lane="all":
    TZ=UTC HOLEBERRY_INTEGRATION=1 HOLEBERRY_INTEGRATION_TARGETS='{{ lane }}' swift test --package-path Packages/HoleberryCore --filter HoleberryCoreIntegrationTests

# Remove this integration project's containers, network, and volumes.
integration-down:
    {{ compose }} down --volumes --remove-orphans
