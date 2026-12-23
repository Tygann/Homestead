#!/bin/bash
set -euo pipefail
# Explicit private test-only opt-in; no effect on release or other workflows.
[[ "${HOMESTEAD_STUDIO_POST_TEST:-}" == 1 && "${HOMESTEAD_MARKETING_CAPTURE:-}" == 1 ]] || exit 0
[[ "${CI_XCODE_CLOUD:-}" == TRUE && "${CI_BRANCH:-}" == arc/homestead-marketing-capture &&
   "${CI_XCODEBUILD_ACTION:-}" == test-without-building && "${CI_XCODEBUILD_EXIT_CODE:-}" == 0 ]] || exit 0
exec /usr/bin/python3 "$(cd "$(dirname "$0")" && pwd)/homestead_studio_post_test.py"
