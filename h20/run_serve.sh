#!/bin/bash
set -euo pipefail

PROFILE_ROOT=/home/z00951383/output/profile
MODEL_PATH=/home/weight/GLM-5.3-Flash
HOST=0.0.0.0
PORT=30000
CUDA_VISIBLE_DEVICES=0,1,2,3

usage() {
  echo "用法: bash $0 [mtp|--no-mtp]（默认开启 MTP）" >&2
  exit 2
}

(( $# <= 1 )) || usage

case "${1-mtp}" in
  mtp)
    spec_args=(
      --speculative-draft-model-path "${MODEL_PATH}"
      --speculative-draft-kv-cache-dtype bf16
      --speculative-algorithm EAGLE
      --speculative-num-steps 5
      --speculative-eagle-topk 1
      --speculative-num-draft-tokens 6
    )
    ;;
  --no-mtp)
    spec_args=()
    ;;
  *) usage ;;
esac

export HF_HUB_OFFLINE=1
export TRANSFORMERS_OFFLINE=1
export SGLANG_TORCH_PROFILER_DIR="${PROFILE_ROOT}"
export SGLANG_PROFILE_WITH_STACK=False
export SGLANG_PROFILE_RECORD_SHAPES=True
export CUDA_VISIBLE_DEVICES

exec sglang serve \
  --model-path "${MODEL_PATH}" \
  --tp-size 8 --pp-size 1 --nnodes 1 \
  --chunked-prefill-size 8192 --max-prefill-tokens 8192 \
  --mem-fraction-static 0.80 \
  --page-size 64 \
  --max-running-requests 50 \
  "${spec_args[@]}" \
  --pre-warm-nccl \
  --watchdog-timeout 1200 \
  --cuda-graph-max-bs-decode 50 \
  --moe-a2a-backend deepep --ep-size 8 --deepep-mode auto \
  --random-seed 20261118 \
  --reasoning-parser glm45 \
  --host "${HOST}" --port "${PORT}" \
  --served-model-name GLM-5.3-Flash
