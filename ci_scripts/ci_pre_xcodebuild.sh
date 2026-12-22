#!/bin/bash
set -euo pipefail

# Never activate for normal verification, TestFlight, archive, or production.
[[ "${CI_XCODEBUILD_ACTION:-}" == test-without-building ]] || exit 0
[[ "${CI_WORKFLOW:-}" == 'Homestead Marketing Capture (Private)' ]] || exit 0
[[ "${HOMESTEAD_MARKETING_CAPTURE:-}" == 1 ]] || exit 0
: "${CI_TEST_DESTINATION_UDID:?Apple did not nominate a test destination}"
[[ "${CI_TEST_DESTINATION_RUNTIME:-}" == 'iOS 27.3' ]] || { echo 'Expected iOS 27.3.' >&2; exit 65; }

case "${CI_TEST_DESTINATION_DEVICE_TYPE:-}" in
  'iPhone 18 Pro') profile=iphone-18-pro ;;
  'iPad Pro 13-inch (M5)'|'iPad Pro 13-inch (M5) (12GB)'|'iPad Pro 13-inch (M5) (16GB)') profile=ipad-13-m5 ;;
  'iPhone Duo') profile="${HOMESTEAD_MARKETING_PROFILE:?Choose duo-outer or duo-inner}" ;;
  *) echo 'Unsupported Homestead marketing simulator model.' >&2; exit 65 ;;
esac
case "$profile" in iphone-18-pro|ipad-13-m5|duo-outer|duo-inner) ;; *) exit 65 ;; esac
here="$(cd "$(dirname "$0")" && pwd)"
log="$(mktemp -t homestead-marketing-capture)"
/usr/bin/nohup /usr/bin/python3 "$here/marketing_capture.py" bridge "$CI_TEST_DESTINATION_UDID"   --profile "$profile" --appearance "${HOMESTEAD_MARKETING_APPEARANCE:-both}" </dev/null >"$log" 2>&1 &
