#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n scripts/build.sh
bash -n scripts/manage.sh
bash -n scripts/package.sh
TOKENBAR_LANGUAGE=en swift test -c release -Xswiftc -warnings-as-errors
TOKENBAR_LANGUAGE=zh swift test -c release --skip-build
scripts/build.sh
