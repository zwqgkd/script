#!/usr/bin/env bash
set -euo pipefail

# Run on the host with network access.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
WORKSPACE="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
ROOT="$WORKSPACE/ops-nn"
DOWNLOAD_DIR="$ROOT/scripts/tools/cann_3rd_lib_path_download"

# The upstream downloader reads cann-cmake through third_party.
mkdir -p "$ROOT/third_party" "$DOWNLOAD_DIR"
if [[ ! -e "$ROOT/third_party/cann-cmake" && ! -L "$ROOT/third_party/cann-cmake" ]]; then
  ln -s "$DOWNLOAD_DIR/cann-cmake" "$ROOT/third_party/cann-cmake"
fi
python3 "$ROOT/scripts/tools/third_lib_download.py"

python3 -m pip download --only-binary=:all: --python-version 3.12 \
  --index-url https://pypi.tuna.tsinghua.edu.cn/simple \
  --dest "$ROOT/third_party/wheels" -r "$ROOT/requirements.txt" \
  'scipy==1.14.1' build packaging setuptools wheel
