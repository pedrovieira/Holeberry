#!/usr/bin/env bash
# Copies the holeberry command into the app bundle.
set -euo pipefail

if [[ "$CONFIGURATION" == "Debug" ]]; then
  source_path="$SRCROOT/cli/build/test/holeberry"
  build_command="just cli-test"
else
  source_path="$SRCROOT/cli/build/release/holeberry"
  build_command="just cli-build"
fi

destination="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers/holeberry"
rm -f "$destination"
source_hash_path="$(dirname "$source_path")/source-hash"

usable=false
if [[ -f "$source_path" ]]; then
  if actual_version=$("$source_path" --version) \
    && [[ "$actual_version" == "holeberry $MARKETING_VERSION" ]]; then
    usable=true
  fi
fi

signed=false
if [[ "$CODE_SIGNING_ALLOWED" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
  signed=true
fi

if [[ "$usable" == true ]]; then
  current_hash=$("$SRCROOT/cli/source-hash.sh")
  built_hash=""
  if [[ -f "$source_hash_path" ]]; then
    built_hash=$(<"$source_hash_path")
  fi
  if [[ "$built_hash" != "$current_hash" ]]; then
    if [[ "$signed" == true && "$CONFIGURATION" != "Debug" ]]; then
      echo "error: The holeberry command is out of date. Run: $build_command" >&2
      exit 1
    fi
    echo "warning: The holeberry command is out of date. Run: $build_command" >&2
  fi
  mkdir -p "$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
  cp "$source_path" "$destination"
  chmod 0755 "$destination"
  if [[ "$signed" == true ]]; then
    codesign --force --options runtime --timestamp=none \
      --identifier me.pedrovieira.holeberry.cli \
      --sign "$EXPANDED_CODE_SIGN_IDENTITY" "$destination"
  fi
  exit 0
fi

if [[ "$signed" == true && "$CONFIGURATION" != "Debug" ]]; then
  echo "error: The holeberry command is missing or is not version $MARKETING_VERSION. Run: $build_command" >&2
  exit 1
fi

echo "warning: The holeberry command is missing or is not version $MARKETING_VERSION. Run: $build_command" >&2
exit 0
