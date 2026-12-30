#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
export SOURCE=$PWD
tmp=$(mktemp -d)
export PACKAGES="${SMH_PACKAGES:-$tmp/packages}"
id=$(xcrun simctl create SendMyHealth-ProgressTests com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max)
cleanup() {
  if [[ -n ${server:-} ]]; then kill "$server" 2>/dev/null || true; fi
  xcrun simctl shutdown "$id" >/dev/null 2>&1 || true
  xcrun simctl delete "$id"
  rm -rf -- "$tmp"
}
trap cleanup EXIT
xcrun simctl boot "$id"
args=(-scheme SendMyHealth -destination "id=$id" -parallel-testing-enabled NO
  -clonedSourcePackagesDirPath "$PACKAGES" -disableAutomaticPackageResolution
  -derivedDataPath "$tmp/dd")
xcodebuild "${args[@]}" build-for-testing
xcrun simctl bootstatus "$id" -b
xcrun simctl install "$id" "$tmp/dd/Build/Products/Debug-iphonesimulator/SendMyHealth.app"
xcrun simctl addmedia "$id" CI/pair.png
mkdir -p "$tmp/build/checks"
echo "$id" > "$tmp/build/checks/qrdevice"
(cd "$tmp"; zsh "$SOURCE/CI/fixtures.zsh")
(cd "$tmp"; exec python3 "$SOURCE/CI/server.py") &
server=$!
for i in {1..40}; do
  [[ -f "$tmp/build/checks/tls/pid" ]] && break
  kill -0 "$server"
  sleep 0.25
done
test -f "$tmp/build/checks/tls/pid"
xcodebuild "${args[@]}" test-without-building -resultBundlePath "${SMH_RESULTS:-$tmp/tests.xcresult}"
