#!/usr/bin/env bash
# Builds the signed app bundle for Google Play. See docs/RELEASE.md.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "error: $1" >&2; exit 1; }

# Release with the Flutter that CI tested. Newer ones can need other build tools.
pinned=$(sed -nE 's/^ *flutter-version: *//p' .github/workflows/ci.yml | sort -u)
actual=$(flutter --version --machine | python3 -c 'import json, sys; print(json.load(sys.stdin)["frameworkVersion"])')
[[ "$actual" == "$pinned" ]] || fail "this is Flutter $actual but CI tests with $pinned. Put a $pinned checkout first on PATH (docs/RELEASE.md)."

[[ -f android/key.properties ]] || fail "android/key.properties is missing (docs/RELEASE.md, 'Upload key')."
[[ -f android/app/google-services.json ]] || fail "android/app/google-services.json is missing."

# The Web client id (client_type 3) is what Google sign-in needs as its audience.
client_id=$(python3 - <<'PY'
import json
data = json.load(open("android/app/google-services.json"))
ids = {o["client_id"] for c in data["client"] for o in c.get("oauth_client", []) if o.get("client_type") == 3}
print(ids.pop() if len(ids) == 1 else "")
PY
)
[[ -n "$client_id" ]] || fail "google-services.json has no Web client id, so Google sign-in would fail. Enable Google in Firebase Auth, add the signing fingerprints, and download the file again."

flutter pub get
flutter build appbundle --release --dart-define=GOOGLE_SERVER_CLIENT_ID="$client_id"
tool/check_release_manifest.sh

bundle=build/app/outputs/bundle/release/app-release.aab
jarsigner -verify "$bundle" 2>&1 | grep -q "jar verified" || fail "$bundle is not signed."
echo "Ready to upload: $bundle ($(grep '^version:' pubspec.yaml))"
