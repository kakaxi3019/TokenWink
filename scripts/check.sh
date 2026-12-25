#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep the local suite and the individual GitHub Actions steps in sync.
check_stage() {
  case "$1" in
    test-en)
      bash -n scripts/build.sh
      bash -n scripts/manage.sh
      bash -n scripts/package.sh
      bash -n scripts/check-ui.sh
      bash -n scripts/check-exports.sh
      TOKENWINK_LANGUAGE=en swift test -c release -Xswiftc -warnings-as-errors
      ;;
    test-zh) TOKENWINK_LANGUAGE=zh swift test -c release --skip-build ;;
    build) scripts/build.sh ;;
    *) echo "Unknown check stage: $1" >&2; exit 2 ;;
  esac
}

if [[ $# -eq 0 ]]; then set -- test-en test-zh build; fi
for stage in "$@"; do check_stage "$stage"; done
