#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MODEL_PATH="${MODEL_PATH:-/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8}"
PREFILL_HOST="${PREFILL_HOST:-127.0.0.1}"
DECODE_HOST="${DECODE_HOST:-127.0.0.1}"
ROUTER_HOST="${ROUTER_HOST:-127.0.0.1}"
PREFILL_PORT="${PREFILL_PORT:-30000}"
DECODE_PORT="${DECODE_PORT:-30002}"
ROUTER_PORT="${ROUTER_PORT:-8003}"

PREFILL_NCCL_PORT="${PREFILL_NCCL_PORT:-29501}"
DECODE_NCCL_PORT="${DECODE_NCCL_PORT:-29502}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8998}"

MODE="${1:-}"

# Set Prefill operator switches before MTP arguments are built.
if [[ "$MODE" == prefill || "$MODE" == pure-prefill ]]; then
  # Enable Ascend Flash KDA.
  export SGLANG_ASCEND_FLASH_KDA=1
  # OTT MegaMoE is enabled by default; set to 0 to disable it.
  export SGLANG_NPU_GLM_MEGA_MOE="${SGLANG_NPU_GLM_MEGA_MOE:-1}"
  # Hisi MegaMoE is disabled by default; set to 1 to enable it.
  export SGLANG_NPU_HISI_MEGA_MOE="${SGLANG_NPU_HISI_MEGA_MOE:-0}"
fi

# Runtime environment shared by Prefill and Decode.
setup_worker_env() {
  source "${RUN_DIR:-$SCRIPT_DIR}/env.sh"

  export SGLANG_ENABLE_JIT_DEEPGEMM=False
  export SGLANG_OPT_DEEPGEMM_HC_PRENORM=False
  export SGLANG_OPT_USE_TILELANG_MHC_PRE=False
  export SGLANG_OPT_USE_TILELANG_MHC_POST=False
  unset ASCEND_LAUNCH_BLOCKING
  export SGLANG_PROFILE_WITH_STACK=False
  export SGLANG_PROFILE_RECORD_SHAPES=True
  export HCCL_SOCKET_IFNAME=lo
  export GLOO_SOCKET_IFNAME=lo
}

# Build arguments from the MegaMoE switches; avoid comments inside continued commands.
setup_ott_megamoe_args() {
  OTT_MEGA_MOE_ARGS=()
  if [[ "${SGLANG_NPU_GLM_MEGA_MOE:-0}" == "1" ]]; then
    OTT_MEGA_MOE_ARGS=(
      --ep-size 4 
      --moe-a2a-backend ascend_ops
      --disable-shared-experts-fusion
      --enable-eplb
      --expert-distribution-recorder-mode stat
      --eplb-rebalance-num-iterations 64
      --expert-distribution-recorder-buffer-size 32
    )
  fi
}

setup_hisi_megamoe_args(){
  HISI_MEGA_MOE_ARGS=()
  if [[ "${SGLANG_NPU_HISI_MEGA_MOE:-0}" == "1" ]]; then
    HISI_MEGA_MOE_ARGS=(
      --moe-a2a-backend ascend_ops
      --moe-ascend-ops-config '{"prefill": "fused_op", "decode": "low_latency"}'
      --enable-eplb
      --expert-distribution-recorder-mode stat
      --eplb-rebalance-num-iterations 64
      --expert-distribution-recorder-buffer-size 32
    )
  fi
}

# Shared SGLang arguments. Each mode supplies transport and role arguments via "$@".
launch_worker() {
  local chunk="$1"
  local max_running="$2"
  shift 2

  exec python3 -m sglang.launch_server \
    --model-path "$MODEL_PATH" \
    --quantization modelslim --load-format auto \
    --device npu --attention-backend ascend --trust-remote-code \
    --served-model-name GLM-5.3-Flash \
    --tp-size 4 --pp-size 1 --nnodes 1 \
    --chunked-prefill-size ${chunk} --max-prefill-tokens ${chunk} \
    --max-running-requests ${max_running} \
    --page-size 128 --mamba-track-interval 512 \
    --mamba-radix-cache-strategy extra_buffer \
    --kv-cache-dtype fp8_e4m3 \
    "${MTP_ARGS[@]}" \
    --pre-warm-nccl --watchdog-timeout 1200 \
    --cuda-graph-bs-decode 1 2 4 8 \
    --enable-metrics --enable-cache-report \
    --random-seed 20261119 --reasoning-parser glm45 \
    --admin-api-key glm \
    "$@"
}

# KV transfer arguments shared by real PD modes; pure modes do not use them.
PD_TRANSFER_ARGS=(
  --disaggregation-transfer-backend mooncake
  --disaggregation-ib-device mlx5_bond_2
  --disaggregation-bootstrap-port "$BOOTSTRAP_PORT"
)

# Prefill-specific arguments. Pure Prefill runs as a standalone server; limit requests to 1 output token.
run_prefill() {
  local chunk=16384 max_running=16
  local -a disaggregation_args=() megamoe_args=()

  if [[ "$MODE" == prefill ]]; then
    disaggregation_args=(--disaggregation-mode prefill "${PD_TRANSFER_ARGS[@]}")
  fi

  export ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-0,1,2,3}"
  setup_worker_env

  # Build MegaMoE arguments for the prefill worker.
  setup_ott_megamoe_args
  setup_hisi_megamoe_args
  if [[ "${SGLANG_NPU_HISI_MEGA_MOE:-0}" == "1" ]]; then
    megamoe_args=("${HISI_MEGA_MOE_ARGS[@]}")
  elif [[ "${SGLANG_NPU_GLM_MEGA_MOE:-0}" == "1" ]]; then
    megamoe_args=("${OTT_MEGA_MOE_ARGS[@]}")
  fi

  launch_worker ${chunk} ${max_running} \
    "${disaggregation_args[@]}" \
    "${megamoe_args[@]}" \
    --moe-dense-tp-size 1 \
    --kda-o-proj-tp-size 1 \
    --mem-fraction-static 0.85 \
    --nccl-port "${PREFILL_NCCL_PORT}" \
    --enable-prefill-cp --attn-cp-size 4 --cp-strategy interleave \
    --host "${PREFILL_HOST}" \
    --port "${PREFILL_PORT}"
}

# Decode-specific arguments. Pure Decode uses fake KV transfer and defaults to devices 0–3.
run_decode() {
  local chunk=16384 max_running=16
  local default_devices=4,5,6,7
  local -a disaggregation_args=(--disaggregation-mode decode)

  if [[ "$MODE" == pure-decode ]]; then
    default_devices=0,1,2,3
    disaggregation_args+=(--disaggregation-transfer-backend fake)
  else
    disaggregation_args+=("${PD_TRANSFER_ARGS[@]}")
  fi

  export ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-$default_devices}"
  setup_worker_env

  launch_worker ${chunk} ${max_running} \
    "${disaggregation_args[@]}" \
    --mem-fraction-static 0.88 \
    --nccl-port "${DECODE_NCCL_PORT}" \
    --host "${DECODE_HOST}" \
    --port "${DECODE_PORT:-30002}"
}

# Specify Router worker URLs in Prefill, then Decode order.
run_router() {
  exec sgl-router \
      --model-id GLM-5.3-Flash \
      --no-tokenizer \
      --worker-urls "http://${PREFILL_HOST}:${PREFILL_PORT}" "http://${DECODE_HOST}:${DECODE_PORT}" \
      --host "${ROUTER_HOST}" \
      --port "${ROUTER_PORT}"
}

usage() {
  printf 'Usage: bash %s <mode> [--no-mtp]\n\n' "${0##*/}"
  cat <<'EOF'
Modes:
  prefill       Start the Prefill worker in real PD-disaggregation mode (Mooncake transfer).
  decode        Start the Decode worker in real PD-disaggregation mode (Mooncake transfer).
  router        Start sgl-router and route requests to the Prefill and Decode workers.
  pure-prefill  Start a standalone Prefill worker without PD transfer; set max_tokens=1.
  pure-decode   Start a Decode worker with fake KV transfer; provide fake bootstrap fields.

Options:
  --no-mtp      Disable MTP (speculative decoding) for worker modes; enabled by default.
  -h, --help    Show this help.

Environment variables (defaults are shown in parentheses):
  MODEL_PATH                 Model directory
                             (/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8)
  PREFILL_HOST / DECODE_HOST / ROUTER_HOST
                             Service bind addresses (127.0.0.1)
  PREFILL_PORT / DECODE_PORT / ROUTER_PORT
                             Service ports (30000 / 30002 / 8003)
  PREFILL_NCCL_PORT          Prefill NCCL port (29501)
  DECODE_NCCL_PORT           Decode NCCL port (29502)
  BOOTSTRAP_PORT             Mooncake bootstrap port (8998)
  ASCEND_RT_VISIBLE_DEVICES  NPU device IDs; defaults: Prefill 0,1,2,3,
                             Decode 4,5,6,7, pure-decode 0,1,2,3.
  RUN_DIR                    Directory containing env.sh; defaults to the script directory.

Prefill operator switches:
  SGLANG_ASCEND_FLASH_KDA    Always enabled for Prefill.
  SGLANG_NPU_GLM_MEGA_MOE    OTT MegaMoE; enabled by default (1); set to 0 to disable.
  SGLANG_NPU_HISI_MEGA_MOE   Hisi MegaMoE; disabled by default (0); set to 1 to enable.
  If both OTT and Hisi are enabled, Hisi takes precedence.

Real PD mode requires starting Prefill, Decode, and Router separately.
Services bind to localhost by default.
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if (( $# < 1 || $# > 2 )); then
  usage >&2
  exit 2
fi

ENABLE_MTP=1

if (( $# == 2 )); then
  if [[ "$2" == "--no-mtp" ]]; then
    ENABLE_MTP=0
  else
    usage >&2
    exit 2
  fi
fi

# Build MTP arguments based on the switches.
if (( ENABLE_MTP )); then
  MTP_ARGS=(
    --speculative-draft-model-path "$MODEL_PATH"
    --speculative-draft-kv-cache-dtype bf16
    --speculative-algorithm NEXTN
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
  )
  if [[ "${SGLANG_NPU_HISI_MEGA_MOE:-0}" == "1" ]]; then
    MTP_ARGS+=(--speculative-moe-a2a-backend ascend_ops)
  fi
  echo "MTP: ENABLED"
else
  MTP_ARGS=()
  echo "MTP: DISABLED"
fi

case "$MODE" in
  prefill|pure-prefill) run_prefill ;;
  decode|pure-decode) run_decode ;;
  router) run_router ;;
  *)
    usage >&2
    exit 2
    ;;
esac
