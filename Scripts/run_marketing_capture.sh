#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
profile="${1:?Usage: Scripts/run_marketing_capture.sh profile existing-output-parent [dark|light|both]}"
base="${2:?Supply a private existing output parent directory outside this checkout}"
appearance="${3:-both}"
work="$(mktemp -d "${base%/}/homestead-capture.XXXXXX")"
case "$profile" in
  iphone-18-pro) type=iPhone-18-Pro ;;
  ipad-13-m5) type=iPad-Pro-13-inch-M5-12GB ;;
  duo-outer|duo-inner) type=iPhone-Duo ;;
  *) echo 'Unknown profile' >&2; exit 64 ;;
esac
case "$appearance" in dark|light|both) ;; *) exit 64 ;; esac
[[ -z "$(git status --porcelain)" ]] || { echo 'Run from the clean exact capture commit' >&2; exit 65; }
umask 077
sim="$(xcrun simctl create 'Homestead Marketing Capture' "com.apple.CoreSimulator.SimDeviceType.$type"     com.apple.CoreSimulator.SimRuntime.iOS-27-3)"
bridge_pid=
cleanup() {
    [[ -z "$bridge_pid" ]] || kill "$bridge_pid" 2>/dev/null || true
    xcrun simctl shutdown "$sim" >/dev/null 2>&1 || true
    xcrun simctl delete "$sim" >/dev/null 2>&1 || true
}
trap cleanup EXIT
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b >"$work/boot.log" 2>&1
export TEST_RUNNER_HOMESTEAD_MARKETING_CAPTURE=1
export TEST_RUNNER_HOMESTEAD_MARKETING_PROFILE="$profile"
if [[ "$appearance" != both ]]; then export TEST_RUNNER_HOMESTEAD_MARKETING_APPEARANCE="$appearance"; fi
# Compile first; the bridge deadline is reserved for the actual test and capture.
derived="${HOMESTEAD_MARKETING_DERIVED_DATA:-$work/DerivedData}"
common=(-project Homestead.xcodeproj -scheme 'Homestead Marketing Capture' -destination "id=$sim"
    -derivedDataPath "$derived" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO)
echo "Private capture workspace: $work"
xcodebuild build-for-testing "${common[@]}" >"$work/build.log" 2>&1
python3 ci_scripts/marketing_capture.py bridge "$sim" --profile "$profile" --appearance "$appearance"     >"$work/bridge.log" 2>&1 &
bridge_pid=$!
xcodebuild test-without-building "${common[@]}" -resultBundlePath "$work/capture.xcresult" >"$work/test.log" 2>&1
wait "$bridge_pid"
bridge_pid=
python3 ci_scripts/marketing_capture.py export "$work/capture.xcresult" "$work/captures"     --sha "$(git rev-parse HEAD)" --profile "$profile" --appearance "$appearance"
echo "Verified private capture: $work/captures"
