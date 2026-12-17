#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(dirname -- "$script_dir")"
data_dir="${DATA_DIR:-$(dirname -- "$repo_dir")/data}"
python_bin="${PYTHON_BIN:-python3}"

"$python_bin" - "$data_dir" "${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}" <<'PY'
import subprocess
import sys
from pathlib import Path


def has_data(dest):
    for path in dest.rglob("*"):
        if any(part.startswith(".") for part in path.relative_to(dest).parts):
            continue
        if path.suffix in {".parquet", ".jsonl", ".csv", ".arrow", ".zip"} and path.is_file() and path.stat().st_size:
            return True
    return False


root = Path(sys.argv[1]).resolve()
for repo, name in [("AI-ModelScope/gsm8k", "gsm8k"),
                   ("AI-ModelScope/gpqa_diamond", "gpqa_diamond")]:
    dest = root / name
    pending = root / f".{name}.downloading"
    if not pending.exists() and has_data(dest):
        print(f"Skipping {repo} (data found in {dest})", flush=True)
        continue

    try:
        import modelscope
    except ImportError:
        subprocess.check_call([sys.executable, "-m", "pip", "install", "--index-url",
                               sys.argv[2], "modelscope"])
    from modelscope import dataset_snapshot_download

    print(f"Downloading {repo} into {dest}", flush=True)
    root.mkdir(parents=True, exist_ok=True)
    pending.touch()
    dataset_snapshot_download(dataset_id=repo, local_dir=str(dest))
    pending.unlink()
    print(f"Ready: {dest}", flush=True)
PY
