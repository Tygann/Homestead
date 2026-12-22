#!/bin/bash
set -euo pipefail

# Never activate for normal verification, TestFlight, archive, or production.
[[ "${CI_XCODEBUILD_ACTION:-}" == test-without-building ]] || exit 0
case "${CI_WORKFLOW:-}" in
  'Marketing Matrix iPhone (Private)') profile=iphone-18-pro; appearance=both ;;
  'Marketing Matrix iPad (Private)') profile=ipad-13-m5; appearance=dark ;;
  'Marketing Matrix Duo Folded (Private)') profile=duo-outer; appearance=dark ;;
  'Marketing Matrix Duo Unfolded (Private)') profile=duo-inner; appearance=dark ;;
  *) exit 0 ;;
esac
[[ "${HOMESTEAD_MARKETING_CAPTURE:-}" == 1 ]] || exit 0

fail() { echo "$1" >&2; exit 65; }
[[ "${CI:-}" == TRUE ]] || fail 'Capture requires the Xcode Cloud CI environment.'
[[ "${CI_BRANCH:-}" == 'arc/homestead-marketing-capture' ]] || fail 'Capture requires the exact private marketing source branch.'
[[ "${CI_TEST_DESTINATION_UDID:-}" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]] ||
  fail 'Apple did not nominate a valid simulator UDID.'
[[ "${CI_TEST_DESTINATION_RUNTIME:-}" == 'iOS 27.3' ]] || fail 'Expected iOS 27.3.'
[[ "${HOMESTEAD_MARKETING_PROFILE:-}" == "$profile" ]] || fail 'Capture profile does not match the fixed workflow.'

case "$profile:${CI_TEST_DESTINATION_DEVICE_TYPE:-}" in
  'iphone-18-pro:iPhone 18 Pro'|'ipad-13-m5:iPad Pro 13-inch (M5)'|'ipad-13-m5:iPad Pro 13-inch (M5) (12GB)'|'ipad-13-m5:iPad Pro 13-inch (M5) (16GB)'|'duo-outer:iPhone Duo'|'duo-inner:iPhone Duo') ;;
  *) fail 'Simulator does not match the fixed capture profile.' ;;
esac

# XCTest captures both appearances only when the variable is absent.
# A literal "both" would be interpreted as one unsupported appearance.
if [[ "$appearance" == both ]]; then
  [[ ! "${HOMESTEAD_MARKETING_APPEARANCE+x}" ]] || fail 'Omit the iPhone appearance variable to capture both.'
else
  [[ "${HOMESTEAD_MARKETING_APPEARANCE:-}" == dark ]] || fail 'The fixed landscape/Duo capture requires dark appearance.'
fi

# Exercise the complete pre-test guard locally without starting a simulator.
if [[ "${1:-}" == --validate-only && "$#" == 1 ]]; then
  printf '%s %s\n' "$profile" "$appearance"
  exit 0
fi
[[ "$#" == 0 ]] || fail 'Unknown pre-test hook arguments.'

here="$(cd "$(dirname "$0")" && pwd)"
log="$(mktemp -t homestead-marketing-capture)"
/usr/bin/nohup /usr/bin/python3 "$here/marketing_capture.py" bridge "$CI_TEST_DESTINATION_UDID" --profile "$profile" --appearance "$appearance" </dev/null >"$log" 2>&1 &
