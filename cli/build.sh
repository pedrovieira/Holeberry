#!/usr/bin/env bash
# Builds holeberry: cli/build.sh <release|test>
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <release|test>" >&2
  exit 2
fi

kind=$1

case "$kind" in
  release | test) ;;
  *)
    echo "unknown build kind: $kind" >&2
    exit 2
    ;;
esac

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
rust_dir="$script_dir/rust"
repo_root=$(cd "$script_dir/.." && pwd)
build_root="$script_dir/build"
toolchain_dir="$build_root/toolchain"
export RUSTUP_HOME="$toolchain_dir/rustup"
export CARGO_HOME="$toolchain_dir/cargo"
export PATH="$CARGO_HOME/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET="14.0"

version=$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' "$repo_root/project.yml" | head -n 1)
if [[ -z "$version" ]]; then
  echo "MARKETING_VERSION not found in project.yml" >&2
  exit 1
fi
export HOLEBERRY_VERSION="$version"

install_toolchain() {
  mkdir -p "$toolchain_dir"
  if [[ ! -x "$CARGO_HOME/bin/rustup" ]]; then
    local host target base_url rustup_init sha_file expected actual
    host=$(uname -m)
    case "$host" in
      arm64) target="aarch64-apple-darwin" ;;
      x86_64) target="x86_64-apple-darwin" ;;
      *)
        echo "unsupported host architecture: $host" >&2
        exit 1
        ;;
    esac
    base_url="https://static.rust-lang.org/rustup/dist/$target"
    rustup_init="$toolchain_dir/rustup-init"
    sha_file="$toolchain_dir/rustup-init.sha256"
    curl --proto '=https' --tlsv1.2 --fail --location --silent --show-error \
      "$base_url/rustup-init" --output "$rustup_init"
    curl --proto '=https' --tlsv1.2 --fail --location --silent --show-error \
      "$base_url/rustup-init.sha256" --output "$sha_file"
    expected=$(awk '{print $1}' "$sha_file")
    actual=$(shasum -a 256 "$rustup_init" | awk '{print $1}')
    if [[ -z "$expected" || "$expected" != "$actual" ]]; then
      rm -f "$rustup_init" "$sha_file"
      echo "rustup-init checksum mismatch" >&2
      exit 1
    fi
    chmod +x "$rustup_init"
    RUSTUP_INIT_SKIP_PATH_CHECK=yes \
      "$rustup_init" --no-modify-path --profile minimal --default-toolchain none -y
    rm -f "$rustup_init" "$sha_file"
  fi

  (cd "$rust_dir" && "$CARGO_HOME/bin/rustup" install --no-self-update)
}

install_toolchain

cargo="$CARGO_HOME/bin/cargo"
manifest="$rust_dir/Cargo.toml"
build_args=(build --locked --release --manifest-path "$manifest")
if [[ "$kind" == "test" ]]; then
  build_args+=(--features test-build)
fi

pids=()
for target in aarch64-apple-darwin x86_64-apple-darwin; do
  (cd "$rust_dir" && CARGO_TARGET_DIR="$build_root/target/$kind/$target" \
    "$cargo" "${build_args[@]}" --target "$target") &
  pids+=("$!")
done

status=0
for pid in "${pids[@]}"; do
  if ! wait "$pid"; then
    status=1
  fi
done
if [[ $status -ne 0 ]]; then
  echo "cargo build failed" >&2
  exit 1
fi

arm_binary="$build_root/target/$kind/aarch64-apple-darwin/aarch64-apple-darwin/release/holeberry"
x86_binary="$build_root/target/$kind/x86_64-apple-darwin/x86_64-apple-darwin/release/holeberry"
output_dir="$build_root/$kind"
mkdir -p "$output_dir"
lipo -create -output "$output_dir/holeberry" "$arm_binary" "$x86_binary"
codesign --force --sign - --identifier me.pedrovieira.holeberry.cli "$output_dir/holeberry"
