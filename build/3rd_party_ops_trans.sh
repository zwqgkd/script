#!/usr/bin/env bash
set -euo pipefail

# Run on the host with network access.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/../../ops-transformer" && pwd -P)"

bash "$ROOT/scripts/download_3rd_party.sh"
python3 -m pip download --only-binary=:all: --python-version 3.12 \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  --dest "$ROOT/third_party/wheels" 'setuptools>=40.8.0' wheel
