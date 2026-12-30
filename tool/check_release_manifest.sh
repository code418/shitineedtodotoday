#!/usr/bin/env bash
# Fails if the last release build's merged manifest has something Play or our
# privacy policy says it shouldn't. Plugins can add permissions on any upgrade.
set -euo pipefail
cd "$(dirname "$0")/.."

manifest=$(find build/app/intermediates/merged_manifests/release -name AndroidManifest.xml | head -n1)
[[ -n "$manifest" ]] || { echo "No release manifest: build a release first." >&2; exit 1; }

failed=0
for banned in AD_ID ACCESS_ADSERVICES 'android:debuggable="true"' 'android:allowBackup="true"'; do
  if grep -n "$banned" "$manifest"; then
    echo "Release manifest must not contain: $banned" >&2
    failed=1
  fi
done
exit "$failed"
