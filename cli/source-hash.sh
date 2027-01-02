#!/usr/bin/env bash
# Prints one SHA-256 for the content and relative paths of cli/rust files.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
rust_dir="$script_dir/rust"

(
  cd "$rust_dir"
  find . \( -path './target' -o -name '.DS_Store' \) -prune -o -type f -print |
    LC_ALL=C sort |
    while IFS= read -r file; do
      printf '%s\n' "${file#./}"
      shasum -a 256 "$file" | awk '{print $1}'
    done |
    shasum -a 256 | awk '{print $1}'
)
