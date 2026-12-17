#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(dirname -- "$script_dir")"
data_dir="${DATA_DIR:-$(dirname -- "$repo_dir")/data}"
python_bin="${PYTHON_BIN:-python3}"

"$python_bin" -c 'import modelscope' 2>/dev/null ||     "$python_bin" -m pip install --index-url "${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}" modelscope

"$python_bin" - "$data_dir" <<'PY'
import sys
from pathlib import Path
from modelscope import dataset_snapshot_download

root = Path(sys.argv[1]).resolve()
for repo, name in [("AI-ModelScope/gsm8k", "gsm8k"),
                   ("AI-ModelScope/gpqa_diamond", "gpqa_diamond")]:
    dest = root / name
    print(f"Downloading {repo} into {dest}", flush=True)
    dataset_snapshot_download(dataset_id=repo, local_dir=str(dest))
    print(f"Ready: {dest}", flush=True)
PY
