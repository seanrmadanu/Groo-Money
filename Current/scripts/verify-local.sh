#!/bin/bash
# Fixture-only verification. Does not deploy or contact production providers.
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
artifact_dir="${TENDER_VERIFY_OUTPUT:-$project_dir/../output/local-verification}"
mkdir -p "$artifact_dir"
export TMPDIR="${TENDER_TEST_TMPDIR:-/private/tmp}"
cd "$project_dir"
swift test --scratch-path "$TMPDIR/tender-local-verification" > "$artifact_dir/core.log" 2>&1
(cd backend && npm test) > "$artifact_dir/backend.log" 2>&1
if [[ "${1:-}" == "--simulator" ]]; then
    : "${TENDER_TEST_SIMULATOR:?Set TENDER_TEST_SIMULATOR to a disposable simulator UUID}"
    xcodebuild -project Tender.xcodeproj -scheme Tender \
      -destination "platform=iOS Simulator,id=$TENDER_TEST_SIMULATOR" \
      -derivedDataPath "$TMPDIR/tender-local-native-verification" \
      -only-testing:TenderServiceTests test > "$artifact_dir/native.log" 2>&1
fi
printf 'Verification passed. Logs: %s\n' "$artifact_dir"
