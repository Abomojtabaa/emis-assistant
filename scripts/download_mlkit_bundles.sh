#!/usr/bin/env bash
set -euo pipefail

VERSION="9.0.3"
DEST="${1:-${RUNNER_TEMP:-/tmp}/mlkit-bundles}"
BASE_URL="https://github.com/d-date/google-mlkit-swiftpm/releases/download/${VERSION}"
BUNDLES=(
  "MLKitSegmentationSelfieResources.bundle"
  "MLKitSegmentationCommonResources.bundle"
  "MLKitXenoResources.bundle"
)

mkdir -p "$DEST"
for bundle in "${BUNDLES[@]}"; do
  archive="$DEST/${bundle}.zip"
  target="$DEST/$bundle"
  rm -rf "$target" "$archive"
  echo "Downloading $bundle from google-mlkit-swiftpm v$VERSION"
  curl --fail --location --retry 3 --retry-delay 2 --silent --show-error \
    "$BASE_URL/$bundle.zip" --output "$archive"
  unzip -tq "$archive"
  unzip -q "$archive" -d "$DEST"
  test -d "$target"
  rm -f "$archive"
done

echo "All required ML Kit resource bundles downloaded and validated."
