#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="${OPS_TRANSFORMER_ROOT:-$(cd -- "$SCRIPT_DIR/../../ops-transformer" && pwd -P)}"
CACHE="$ROOT/third_party"
UPSTREAM="$ROOT/scripts/download_3rd_party.sh"
[[ -f "$UPSTREAM" ]] || {
  echo "Missing $UPSTREAM; check out the KDA branch first." >&2
  exit 1
}

bash "$UPSTREAM" --cann_3rd_lib_path="$CACHE"

# Python packages needed by the offline wheel build.
python3 -m pip download --only-binary=:all: --python-version 3.12 \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  --dest "$CACHE/wheels" 'setuptools>=40.8.0' wheel build packaging
