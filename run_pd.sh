#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MODEL_PATH="${MODEL_PATH:-/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8}"
PREFILL_HOST="${PREFILL_HOST:-127.0.0.1}"
DECODE_HOST="${DECODE_HOST:-127.0.0.1}"
ROUTER_HOST="${ROUTER_HOST:-127.0.0.1}"
PREFILL_PORT="${PREFILL_PORT:-30000}"
DECODE_PORT="${DECODE_PORT:-30002}"
ROUTER_PORT="${ROUTER_PORT:-8000}"

PREFILL_NCCL_PORT="${PREFILL_NCCL_PORT:-29501}"
DECODE_NCCL_PORT="${DECODE_NCCL_PORT:-29502}"
BOOTSTRAP_PORT="${BOOTSTRAP_PORT:-8998}"

# Ascend 950/A5 的 MoE 集合通信配置。可通过环境变量覆盖 JSON，便于回退
# 到 fullmesh 或切换 Prefill 的通信路径。
MOE_ASCEND_OPS_CONFIG="${MOE_ASCEND_OPS_CONFIG:-}"
if [[ -z "$MOE_ASCEND_OPS_CONFIG" ]]; then
  MOE_ASCEND_OPS_CONFIG='{"prefill":"alltoallv","decode":"low_latency","ll_dispatch_alg":"ccu","ll_combine_alg":"ccu"}'
fi

# P、D 共用的运行环境。
setup_worker_env() {
  source "${RUN_DIR:-$SCRIPT_DIR}/env.sh"

  export SGLANG_ENABLE_JIT_DEEPGEMM=False
  export SGLANG_OPT_DEEPGEMM_HC_PRENORM=False
  export SGLANG_OPT_USE_TILELANG_MHC_PRE=False
  export SGLANG_OPT_USE_TILELANG_MHC_POST=False
  unset ASCEND_LAUNCH_BLOCKING
  export SGLANG_TORCH_PROFILER_DIR="$1"
  export SGLANG_PROFILE_WITH_STACK=False
  export SGLANG_PROFILE_RECORD_SHAPES=True
  export SGLANG_ASCEND_FLASH_KDA=1 #kda开关
  export HCCL_SOCKET_IFNAME=lo
  export GLOO_SOCKET_IFNAME=lo
  # CANN 9.2/Ascend 950 的 CCU 调度模式；只对支持 CCU 的 A5 生效。
  export HCCL_OP_EXPANSION_MODE="${HCCL_OP_EXPANSION_MODE:-CCU_SCHED}"
  echo "A5 CCU: HCCL_OP_EXPANSION_MODE=${HCCL_OP_EXPANSION_MODE}, MOE_ASCEND_OPS_CONFIG=${MOE_ASCEND_OPS_CONFIG}"
}

# P、D 共用的 SGLang 参数。传输和角色参数由各模式通过 "$@" 补充。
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
    --moe-a2a-backend ascend_ops \
    --moe-ascend-ops-config "$MOE_ASCEND_OPS_CONFIG" \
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

# 真实 PD 模式共用的 KV 传输参数；纯模式不使用。
PD_TRANSFER_ARGS=(
  --disaggregation-transfer-backend mooncake
  --disaggregation-ib-device mlx5_bond_2
  --disaggregation-bootstrap-port "$BOOTSTRAP_PORT"
)

# Prefill 专用参数。纯 P 使用普通单服务模式，请求需限制为 1 个输出 token。
run_prefill() {
  local chunk=16384 max_running=32
  local -a disaggregation_args=()

  if [[ "$MODE" == prefill ]]; then
    disaggregation_args=(--disaggregation-mode prefill "${PD_TRANSFER_ARGS[@]}")
  fi

  export ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-0,1,2,3}"
  setup_worker_env "${PROFILE_ROOT:-/home/glm/output/prefill/profile}"

  launch_worker ${chunk} ${max_running} \
    --ep-size 1 \
    "${disaggregation_args[@]}" \
    --mem-fraction-static 0.85 \
    --nccl-port "${PREFILL_NCCL_PORT}" \
    --enable-prefill-cp --attn-cp-size 4 --cp-strategy interleave \
    --host "${PREFILL_HOST}" \
    --port "${PREFILL_PORT}"
}

# Decode 专用参数。纯 D 使用 fake KV 传输，默认复用 0–3 号卡。
run_decode() {
  local chunk=16384 max_running=48
  local default_devices=4,5,6,7
  local -a disaggregation_args=(--disaggregation-mode decode)

  if [[ "$MODE" == pure-decode ]]; then
    default_devices=0,1,2,3
    disaggregation_args+=(--disaggregation-transfer-backend fake)
  else
    disaggregation_args+=("${PD_TRANSFER_ARGS[@]}")
  fi

  export ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-$default_devices}"
  setup_worker_env "${PROFILE_ROOT:-/home/glm/output/decode/profile}"

  launch_worker ${chunk} ${max_running} \
    "${disaggregation_args[@]}" \
    --mem-fraction-static 0.90 \
    --nccl-port "${DECODE_NCCL_PORT}" \
    --host "${DECODE_HOST}" \
    --port "${DECODE_PORT:-30002}"
}

# Router 的 Worker 地址按 Prefill、Decode 顺序填写。
run_router() {
  exec sgl-router \
      --model-id GLM-5.3-Flash \
      --no-tokenizer \
      --worker-urls "http://${PREFILL_HOST}:${PREFILL_PORT}" "http://${DECODE_HOST}:${DECODE_PORT}" \
      --host "${ROUTER_HOST}" \
      --port "${ROUTER_PORT}"
}

usage() {
  echo "用法: bash $0 {prefill|decode|router|pure-prefill|pure-decode} [--no-mtp]"
  echo "纯 P 请求需设置 max_tokens=1；纯 D 请求需提供 fake bootstrap 字段。"
}

if (( $# < 1 || $# > 2 )); then
  usage >&2
  exit 2
fi

MODE="$1"
ENABLE_MTP=1

if (( $# == 2 )); then
  if [[ "$2" == "--no-mtp" ]]; then
    ENABLE_MTP=0
  else
    usage >&2
    exit 2
  fi
fi

# 根据开关构造 MTP 参数
if (( ENABLE_MTP )); then
  MTP_ARGS=(
    --speculative-draft-model-path "$MODEL_PATH"
    --speculative-draft-kv-cache-dtype bf16
    --speculative-algorithm NEXTN
    --speculative-num-steps 5
    --speculative-eagle-topk 1
    --speculative-num-draft-tokens 6
    --speculative-moe-a2a-backend ascend_ops
  )
  echo "MTP: ENABLED"
else
  MTP_ARGS=()
  echo "MTP: DISABLED"
fi

case "$MODE" in
  prefill|pure-prefill) run_prefill ;;
  decode|pure-decode) run_decode ;;
  router) run_router ;;
  -h|--help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac