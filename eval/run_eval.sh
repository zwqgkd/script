#!/usr/bin/env bash
set -euo pipefail

HOST=127.0.0.1
PORT=30000
MODEL_PATH="${MODEL_PATH:-/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8}"
API_KEY=EMPTY
EVAL_BATCH_SIZE=16
TEMPERATURE=1.0
TOP_P=0.95
# gpqa_diamond: 131072
# gsm8k: 8192
MAX_TOKENS=8192
STREAM=true
RETRIES=2
SEED=20261119
DATASET=gsm8k
WORK_DIR=/home/z00951383/output/evalscope

# reference: https://evalscope.readthedocs.io/zh-cn/latest/get_started/parameters.html
exec evalscope eval \
  --model "${MODEL_PATH}" \
  --api-url "http://${HOST}:${PORT}/v1" \
  --api-key "${API_KEY}" \
  --eval-type openai_api \
  --eval-batch-size "${EVAL_BATCH_SIZE}" \
  --generation-config temperature=${TEMPERATURE},top_p=${TOP_P},max_tokens=${MAX_TOKENS},timeout=${TIMEOUT:-60},retries=${RETRIES},stream=${STREAM} \
  --seed "${SEED}" \
  --datasets "${DATASET}" \
  --dataset-args '{
    "gsm8k": {
      "filters": {"remove_until":"</think>"}
    }
  }' \
  --work-dir "${WORK_DIR}"
