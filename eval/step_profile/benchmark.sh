#!/usr/bin/env bash
# Step 1: keep inference traffic running before starting the profiler.
set -euo pipefail

PROFILE_MODE="${PROFILE_MODE:-single}"
MODEL_NAME="${MODEL_NAME:-GLM-5.3-Flash}"
TOKENIZER_PATH="${TOKENIZER_PATH:-${MODEL_PATH:-/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8}}"
SERVER_BASE="${SERVER_BASE:-}"
SGLANG_ADMIN_API_KEY="${SGLANG_ADMIN_API_KEY:-glm}"
TOTAL_INPUT_LEN="${TOTAL_INPUT_LEN:-26500}"
TARGET_PREFIX_PERCENT="${TARGET_PREFIX_PERCENT:-65}"
CACHE_PAGE_SIZE="${CACHE_PAGE_SIZE:-128}"
DATASET_SEED="${DATASET_SEED:-20261119}"
REQUEST_NUM="${REQUEST_NUM:-1000}"
PARALLEL="${PARALLEL:-1}"
RATE="${RATE:--1}"
READ_TIMEOUT="${READ_TIMEOUT:-1800}"
RESULT_ROOT="${RESULT_ROOT:-./evalscope_outputs/step_profile}"
case "$PROFILE_MODE" in
    single) 
        SERVER_BASE="${SERVER_BASE:-http://127.0.0.1:8003}"
        OUTPUT_LEN="${OUTPUT_LEN:-10}" 
        ;;
    prefill) 
        SERVER_BASE="${SERVER_BASE:-http://127.0.0.1:30000}"
        OUTPUT_LEN="${OUTPUT_LEN:-1}"
        ;;
    decode)
        SERVER_BASE="${SERVER_BASE:-http://127.0.0.1:30002}"
        OUTPUT_LEN="${OUTPUT_LEN:-10}"
        ;;
    *) echo "ERROR: PROFILE_MODE must be single, prefill, or decode." >&2; exit 2 ;;
esac
SERVER_BASE="${SERVER_BASE%/}"

usage() {
    cat <<EOF
Usage: bash $0 [--help]
Run a sustained EvalScope workload, then start profiling in another terminal.

Current settings (environment variables):
  PROFILE_MODE           ${PROFILE_MODE} (single | prefill | decode)
  SERVER_BASE            ${SERVER_BASE} (inference endpoint; Router for real PD)
  MODEL_NAME             ${MODEL_NAME}
  TOKENIZER_PATH         ${TOKENIZER_PATH}
  TOTAL_INPUT_LEN        ${TOTAL_INPUT_LEN} (prefix + new input)
  TARGET_PREFIX_PERCENT  ${TARGET_PREFIX_PERCENT} (0-99)
  CACHE_PAGE_SIZE        ${CACHE_PAGE_SIZE}
  OUTPUT_LEN             ${OUTPUT_LEN} (must be 1 in prefill mode)
  REQUEST_NUM            ${REQUEST_NUM}
  PARALLEL               ${PARALLEL}
  RATE                   ${RATE} (requests/s; -1 means unlimited)
  DATASET_SEED           ${DATASET_SEED}
  READ_TIMEOUT           ${READ_TIMEOUT}
  RESULT_ROOT            ${RESULT_ROOT}
  SGLANG_ADMIN_API_KEY   used for /server_info in prefill/decode (default: glm)

EvalScope sends 5 warmup requests before the measured requests.
Shared-prefix traffic warms the cache over time. Fake decode does not reuse
a real prefix cache. This script does not call the profiler API.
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
if [[ "$PROFILE_MODE" == prefill && "$OUTPUT_LEN" != 1 ]]; then
    echo "ERROR: prefill mode requires OUTPUT_LEN=1." >&2; exit 2
fi
if [[ "$PROFILE_MODE" == decode ]] && (( OUTPUT_LEN < 2 )); then
    echo "ERROR: decode mode requires OUTPUT_LEN >= 2." >&2; exit 2
fi
PREFIX_LENGTH=$(( (TOTAL_INPUT_LEN * TARGET_PREFIX_PERCENT + CACHE_PAGE_SIZE * 50) / (CACHE_PAGE_SIZE * 100) * CACHE_PAGE_SIZE ))
if (( TARGET_PREFIX_PERCENT > 0 && (PREFIX_LENGTH <= 0 || PREFIX_LENGTH >= TOTAL_INPUT_LEN) )); then
    echo "ERROR: aligned prefix length must be between 1 and TOTAL_INPUT_LEN - 1." >&2; exit 2
fi
INPUT_LEN=$((TOTAL_INPUT_LEN - PREFIX_LENGTH))
for command_name in evalscope python3 curl mktemp; do
    command -v "$command_name" >/dev/null || { echo "ERROR: missing command: $command_name" >&2; exit 1; }
done
[[ -d "$TOKENIZER_PATH" ]] || { echo "ERROR: tokenizer directory not found: $TOKENIZER_PATH" >&2; exit 1; }
PERF_HELP=$(evalscope perf --help 2>&1)
for option in --tokenize-prompt --no-test-connection --warmup-num --prefix-length --extra-args --rate --stream; do
    [[ "$PERF_HELP" == *"$option"* ]] || { echo "ERROR: EvalScope does not support $option" >&2; exit 1; }
done

# Fake decode needs bootstrap fields; other modes can use a Worker or PD Router.
EXTRA_ARGS='{"ignore_eos":true}'
if [[ "$PROFILE_MODE" == decode ]]; then
    EXTRA_ARGS='{"bootstrap_host":"2.2.2.2","bootstrap_room":0,"ignore_eos":true}'
fi
if [[ "$PROFILE_MODE" != single ]]; then
    SERVER_INFO=$(curl --noproxy '*' --fail --silent --show-error --max-time 30 \
        -H "Authorization: Bearer ${SGLANG_ADMIN_API_KEY}" "${SERVER_BASE}/server_info")
    python3 - "$SERVER_INFO" "$PROFILE_MODE" "$PREFIX_LENGTH" <<'PY'
import json
import sys

try:
    info = json.loads(sys.argv[1])
    args = info.get("server_args", info)
    if not isinstance(args, dict):
        raise ValueError("server_args is not an object")
except (TypeError, ValueError, AttributeError) as exc:
    sys.exit(f"ERROR: invalid /server_info response: {exc}")
mode = args.get("disaggregation_mode")
if sys.argv[2] == "decode":
    if mode != "decode" or args.get("disaggregation_transfer_backend") != "fake":
        sys.exit("ERROR: decode mode requires a direct connection to a decode + fake Worker.")
else:
    if mode not in (None, "null"):
        sys.exit("ERROR: prefill mode requires a regular single-service Worker.")
    if int(sys.argv[3]) > 0 and args.get("disable_radix_cache") is True:
        sys.exit("ERROR: shared-prefix traffic requires Radix Cache; remove --disable-radix-cache or set TARGET_PREFIX_PERCENT=0.")
PY
fi
mkdir -p "$RESULT_ROOT"
OUTPUT_DIR=$(mktemp -d "${RESULT_ROOT%/}/${MODEL_NAME}_${PROFILE_MODE}_in${TOTAL_INPUT_LEN}_prefix${PREFIX_LENGTH}_out${OUTPUT_LEN}_rate${RATE}_$(date +%Y%m%d_%H%M%S).XXXXXX")
RATE_LABEL="${RATE} requests/s"
[[ "$RATE" == -1 ]] && RATE_LABEL="unlimited"
echo "Benchmark configuration"
printf '  %-16s %s\n' \
    "Mode" "$PROFILE_MODE" \
    "Endpoint" "${SERVER_BASE}/v1/completions" \
    "Model" "$MODEL_NAME" \
    "Tokenizer" "$TOKENIZER_PATH" \
    "Input" "${TOTAL_INPUT_LEN} tokens (${PREFIX_LENGTH} shared prefix + ${INPUT_LEN} new)" \
    "Output" "${OUTPUT_LEN} tokens/request" \
    "Requests" "${REQUEST_NUM} measured + 5 warmup" \
    "Concurrency" "$PARALLEL" \
    "Request rate" "$RATE_LABEL" \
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
    --outputs-dir "$OUTPUT_DIR" --name "${MODEL_NAME}_${PROFILE_MODE}_benchmark"
