#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n scripts/build.sh
bash -n scripts/manage.sh
swift test -c release -Xswiftc -warnings-as-errors
scripts/build.sh
