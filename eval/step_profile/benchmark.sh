#!/usr/bin/env bash
# Step 1: keep inference traffic running before starting the profiler.
set -euo pipefail

MODEL_NAME="${MODEL_NAME:-GLM-5.3-Flash}"
TOKENIZER_PATH="${TOKENIZER_PATH:-${MODEL_PATH:-/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8}}"
SERVER_BASE="${SERVER_BASE:-http://127.0.0.1:30000}"
TOTAL_INPUT_LEN="${TOTAL_INPUT_LEN:-26500}"
TARGET_PREFIX_PERCENT="${TARGET_PREFIX_PERCENT:-65}"
CACHE_PAGE_SIZE="${CACHE_PAGE_SIZE:-128}"
DATASET_SEED="${DATASET_SEED:-20261119}"
REQUEST_NUM="${REQUEST_NUM:-1000}"
PARALLEL="${PARALLEL:-1}"
RATE="${RATE:--1}"
READ_TIMEOUT="${READ_TIMEOUT:-1800}"
RESULT_ROOT="${RESULT_ROOT:-./evalscope_outputs/step_profile}"
OUTPUT_LEN="${OUTPUT_LEN:-1}"
EXTRA_ARGS="${EXTRA_ARGS:-}"
[[ -n "$EXTRA_ARGS" ]] || EXTRA_ARGS='{"ignore_eos":true}'
SERVER_BASE="${SERVER_BASE%/}"

usage() {
    cat <<EOF
Usage: bash $0 [--help]
Run a sustained EvalScope workload, then start profiling in another terminal.

Current settings (environment variables):
  SERVER_BASE            ${SERVER_BASE} (inference endpoint; Router for real PD)
  MODEL_NAME             ${MODEL_NAME}
  TOKENIZER_PATH         ${TOKENIZER_PATH}
  TOTAL_INPUT_LEN        ${TOTAL_INPUT_LEN} (prefix + new input)
  TARGET_PREFIX_PERCENT  ${TARGET_PREFIX_PERCENT} (0-99)
  CACHE_PAGE_SIZE        ${CACHE_PAGE_SIZE}
  OUTPUT_LEN             ${OUTPUT_LEN}
  EXTRA_ARGS             ${EXTRA_ARGS} (JSON request fields)
  REQUEST_NUM            ${REQUEST_NUM}
  PARALLEL               ${PARALLEL}
  RATE                   ${RATE} (requests/s; -1 means unlimited)
  DATASET_SEED           ${DATASET_SEED}
  READ_TIMEOUT           ${READ_TIMEOUT}
  RESULT_ROOT            ${RESULT_ROOT}
EvalScope sends 5 warmup requests before the measured requests.
Shared-prefix traffic warms the cache over time. This script does not call
the profiler API.
EOF
}
if (( $# > 0 )); then
    if (( $# == 1 )) && [[ "$1" == -h || "$1" == --help ]]; then
        usage; exit 0
    fi
    usage >&2; exit 2
fi
for name in TOTAL_INPUT_LEN CACHE_PAGE_SIZE OUTPUT_LEN REQUEST_NUM PARALLEL READ_TIMEOUT; do
    if [[ ! "${!name}" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR: ${name} must be a positive integer." >&2; exit 2
    fi
done
for name in TARGET_PREFIX_PERCENT DATASET_SEED; do
    if [[ ! "${!name}" =~ ^(0|[1-9][0-9]*)$ ]]; then
        echo "ERROR: ${name} must be a non-negative integer." >&2; exit 2
    fi
done
if (( TARGET_PREFIX_PERCENT >= 100 )); then
    echo "ERROR: TARGET_PREFIX_PERCENT must be between 0 and 99." >&2; exit 2
fi
python3 - "$RATE" <<'PY'
import math
import sys

try:
    rate = float(sys.argv[1])
except ValueError:
    sys.exit("ERROR: RATE must be positive (requests/s) or -1 (unlimited).")
if not math.isfinite(rate) or (rate != -1 and rate <= 0):
    sys.exit("ERROR: RATE must be positive (requests/s) or -1 (unlimited).")
PY
PREFIX_LENGTH=$(( (TOTAL_INPUT_LEN * TARGET_PREFIX_PERCENT + CACHE_PAGE_SIZE * 50) / (CACHE_PAGE_SIZE * 100) * CACHE_PAGE_SIZE ))
if (( TARGET_PREFIX_PERCENT > 0 && (PREFIX_LENGTH <= 0 || PREFIX_LENGTH >= TOTAL_INPUT_LEN) )); then
    echo "ERROR: aligned prefix length must be between 1 and TOTAL_INPUT_LEN - 1." >&2; exit 2
fi
INPUT_LEN=$((TOTAL_INPUT_LEN - PREFIX_LENGTH))
for command_name in evalscope python3 mktemp; do
    command -v "$command_name" >/dev/null || { echo "ERROR: missing command: $command_name" >&2; exit 1; }
done
[[ -d "$TOKENIZER_PATH" ]] || { echo "ERROR: tokenizer directory not found: $TOKENIZER_PATH" >&2; exit 1; }
PERF_HELP=$(evalscope perf --help 2>&1)
for option in --tokenize-prompt --no-test-connection --warmup-num --prefix-length --extra-args --rate --stream; do
    [[ "$PERF_HELP" == *"$option"* ]] || { echo "ERROR: EvalScope does not support $option" >&2; exit 1; }
done

python3 - "$EXTRA_ARGS" <<'PY'
import json
import sys

try:
    args = json.loads(sys.argv[1])
    if not isinstance(args, dict):
        raise ValueError("expected a JSON object")
except ValueError as exc:
    sys.exit(f"ERROR: EXTRA_ARGS must be a JSON object: {exc}")
PY
mkdir -p "$RESULT_ROOT"
OUTPUT_DIR=$(mktemp -d "${RESULT_ROOT%/}/${MODEL_NAME}_in${TOTAL_INPUT_LEN}_prefix${PREFIX_LENGTH}_out${OUTPUT_LEN}_rate${RATE}_$(date +%Y%m%d_%H%M%S).XXXXXX")
RATE_LABEL="${RATE} requests/s"
[[ "$RATE" == -1 ]] && RATE_LABEL="unlimited"
echo "Benchmark configuration"
printf '  %-16s %s\n' \
    "Endpoint" "${SERVER_BASE}/v1/completions" \
    "Model" "$MODEL_NAME" \
    "Tokenizer" "$TOKENIZER_PATH" \
    "Input" "${TOTAL_INPUT_LEN} tokens (${PREFIX_LENGTH} shared prefix + ${INPUT_LEN} new)" \
    "Output" "${OUTPUT_LEN} tokens/request" \
    "Requests" "${REQUEST_NUM} measured + 5 warmup" \
    "Concurrency" "$PARALLEL" \
    "Request rate" "$RATE_LABEL" \
    "Extra args" "$EXTRA_ARGS" \
    "Results" "$OUTPUT_DIR"
echo "Start start_profile.sh in another terminal after inference requests begin."
exec evalscope perf \
    --url "${SERVER_BASE}/v1/completions" --api openai --model "$MODEL_NAME" \
    --dataset random --tokenizer-path "$TOKENIZER_PATH" --tokenize-prompt \
    --no-test-connection --warmup-num 5 \
    --number "$REQUEST_NUM" --parallel "$PARALLEL" --rate "$RATE" \
    --prefix-length "$PREFIX_LENGTH" \
    --min-prompt-length "$INPUT_LEN" --max-prompt-length "$INPUT_LEN" \
    --min-tokens "$OUTPUT_LEN" --max-tokens "$OUTPUT_LEN" \
    --temperature 0 --seed "$DATASET_SEED" --stream \
    --extra-args "$EXTRA_ARGS" --read-timeout "$READ_TIMEOUT" \
    --outputs-dir "$OUTPUT_DIR" --name "${MODEL_NAME}_benchmark"
