#!/usr/bin/env bash
# Runs a pinned command line tool in its official Linux image, the same on CI
# and on a Mac with Docker.
# Usage: scripts/ci/tool.sh <swiftlint|swift-format|shellcheck|xcodegen> [arguments]
# Run from the repository root.
set -euo pipefail

SWIFTLINT_IMAGE=ghcr.io/realm/swiftlint:0.65.1@sha256:f47e083201e47a136cda5ae847595bfe00226c444ca226fa74fa5dc648a9b057
SHELLCHECK_IMAGE=koalaman/shellcheck:v0.12.0@sha256:58f379f5dc85dd049c9795f66706745f7cf9c8638f5149f4a5b87c0d42de4149
# Keep this version equal to the swift-format version in the Xcode of the xcode-27 runner.
SWIFT_IMAGE=swift:6.4.4-noble@sha256:bebbd782deedca01bba833c13bc9c59fdedfe021d6ef297d257e2ea316998a64
XCODEGEN_COMMIT=9a5e725b6f576216344d5d8f90e3ecab26672501 # 2.49.1

run_docker() {
  docker run --rm -v "$PWD:$PWD" -w "$PWD" "$@"
}

usage() {
  echo "usage: scripts/ci/tool.sh <swiftlint|swift-format|shellcheck|xcodegen> [arguments]" >&2
  exit 2
}

[[ $# -ge 1 ]] || usage
tool=$1
shift

case "$tool" in
  swiftlint) run_docker "$SWIFTLINT_IMAGE" "$@" ;;
  swift-format) run_docker "$SWIFT_IMAGE" swift-format "$@" ;;
  shellcheck) run_docker "$SHELLCHECK_IMAGE" "$@" ;;
  xcodegen)
    # XcodeGen publishes no Linux binary, so build it from source.
    xcodegen_dir=".build/XcodeGen-$XCODEGEN_COMMIT"
    if [[ ! -x "$xcodegen_dir/.build/release/xcodegen" ]]; then
      git init --quiet "$xcodegen_dir"
      git -C "$xcodegen_dir" fetch --quiet --depth 1 https://github.com/yonaskolb/XcodeGen "$XCODEGEN_COMMIT"
      git -C "$xcodegen_dir" checkout --quiet FETCH_HEAD
      run_docker "$SWIFT_IMAGE" swift build --package-path "$xcodegen_dir" -c release --product xcodegen --force-resolved-versions
    fi
    # XcodeGen stops when USER is not set.
    run_docker -e USER=root -e HOLEBERRY_TEAM_ID -e HOLEBERRY_CODE_SIGN_IDENTITY \
      "$SWIFT_IMAGE" "$xcodegen_dir/.build/release/xcodegen" "$@"
    ;;
  *) usage ;;
esac
