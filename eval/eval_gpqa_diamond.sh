#!/usr/bin/env bash
set -euo pipefail

HOST="${HOST:-127.0.0.1}"
PORT="${PORT:-30003}"
MODEL_NAME="${MODEL_NAME:-GLM-5.3-Flash}"
API_KEY="${API_KEY:-EMPTY}"
EVAL_BATCH_SIZE="${EVAL_BATCH_SIZE:-16}"
TEMPERATURE="${TEMPERATURE:-1.0}"
TOP_P="${TOP_P:-0.95}"
MAX_TOKENS="${MAX_TOKENS:-131072}"
STREAM="${STREAM:-true}"
RETRIES="${RETRIES:-2}"
SEED="${SEED:-20261119}"
DATASET=gpqa_diamond
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="${DATA_DIR:-$(dirname -- "$(dirname -- "$SCRIPT_DIR")")/data}"
WORK_DIR="${WORK_DIR:-/mnt/output/evalscope}"
DATASET_ARGS=$(python3 - "$DATASET" "$DATA_DIR/$DATASET" <<'PYTHON'
import json
import sys
print(json.dumps({sys.argv[1]: {
    "dataset_id": sys.argv[2],
    "filters": {"remove_until": "</think>"}
}}))
PYTHON
)

# reference: https://evalscope.readthedocs.io/zh-cn/latest/get_started/parameters.html
exec evalscope eval \
  --model "${MODEL_NAME}" \
  --api-url "http://${HOST}:${PORT}/v1" \
  --api-key "${API_KEY}" \
  --eval-type openai_api \
  --eval-batch-size "${EVAL_BATCH_SIZE}" \
  --generation-config temperature=${TEMPERATURE},top_p=${TOP_P},max_tokens=${MAX_TOKENS},timeout=${TIMEOUT:-1800},retries=${RETRIES},stream=${STREAM} \
  --seed "${SEED}" \
  --datasets "${DATASET}" \
  --dataset-args "$DATASET_ARGS" \
  --work-dir "${WORK_DIR}"
