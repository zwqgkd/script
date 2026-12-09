#!/bin/bash

set -euo pipefail

###############################################################################
# 模型与服务配置
###############################################################################

MODEL_NAME="GLM-5.3-Flash"

TOKENIZER_PATH="${TOKENIZER_PATH:-/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8}"

SERVER_BASE="http://127.0.0.1:8003"
BASE_URL="${SERVER_BASE}/v1/completions"
SGLANG_ADMIN_API_KEY="${SGLANG_ADMIN_API_KEY:-glm}"

###############################################################################
# Prefix Cache 配置
###############################################################################

# 目标共享 Prefix 比例
TARGET_PREFIX_PERCENT=65

# 必须与服务端 --page-size 保持一致。
#
# 默认：
#   --page-size 64
#
# 如果服务端不是64，可以覆盖：
#
#   CACHE_PAGE_SIZE=32 bash bench_cache_allcase.sh
#
CACHE_PAGE_SIZE="${CACHE_PAGE_SIZE:-128}"

# 固定随机种子
#
# Prefix prewarm 和正式测试使用相同 seed，
# 保证两个独立 EvalScope invocation 构造相同的共享 Prefix。
DATASET_SEED="${DATASET_SEED:-42}"

###############################################################################
# 公共测试配置
###############################################################################

# 每个 Rate 的正式请求数
REQUEST_NUM="${REQUEST_NUM:-200}"

# 每个 Case 的 Kernel / CUDA Graph 预热请求数
#
# 这些请求不用于正式 Prefix Cache 测试。
# Warmup 结束后会 flush cache。
WARMUP_NUM="${WARMUP_NUM:-5}"

# 每个 Rate 正式测试前，用一条请求把共享 Prefix 写入 Radix Cache
PREFIX_PREWARM_NUM=1

READ_TIMEOUT="${READ_TIMEOUT:-600}"

# 每个 Rate 结束后的等待时间
RATE_INTERVAL="${RATE_INTERVAL:-10}"

# 两个 Case 之间的等待时间
CASE_INTERVAL="${CASE_INTERVAL:-30}"

###############################################################################
# 测试 Case
#
# 格式：
#
#   总输入长度:输出长度
###############################################################################

TEST_CASES=(
    "16500:150"
    "26500:150"
)

###############################################################################
# Rate 与客户端并发配置
###############################################################################

declare -A RATE_PARALLEL=(
    ["0.3"]=50
    ["0.5"]=50
    ["0.7"]=50
    ["1.0"]=50
    ["1.2"]=50
    ["1.5"]=50
    # ["2.0"]=50
    # ["2.5"]=50
    # ["3.0"]=50
    # ["3.5"]=50
    # ["4.0"]=50
    # ["4.5"]=50
    # ["5.0"]=50
    # ["6.0"]=50
    # ["7.0"]=50
    # ["8.0"]=50
    # ["9.0"]=50
    # ["10.0"]=100
    # ["20.0"]=200
)

mapfile -t SORTED_RATES < <(
    printf '%s\n' "${!RATE_PARALLEL[@]}" |
        sort -g
)

###############################################################################
# 全局运行配置
###############################################################################

TIMESTAMP=$(date '+%Y%m%d_%H%M%S')

declare -a COMPLETED_OUTPUT_ROOTS=()

CURRENT_TMP_DIR=""

###############################################################################
# 本机地址绕过代理
###############################################################################

LOCAL_NO_PROXY="127.0.0.1,localhost,0.0.0.0,::1"

if [[ -n "${NO_PROXY:-}" ]]; then
    export NO_PROXY="${NO_PROXY},${LOCAL_NO_PROXY}"
else
    export NO_PROXY="${LOCAL_NO_PROXY}"
fi

export no_proxy="${NO_PROXY}"

###############################################################################
# 清理函数
###############################################################################

cleanup() {
    if [[ -n "${CURRENT_TMP_DIR}" ]]; then
        rm -rf -- "${CURRENT_TMP_DIR}" || true
    fi
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

###############################################################################
# 参数合法性检查
###############################################################################

validate_positive_integer() {
    local name="$1"
    local value="$2"

    if [[ ! "${value}" =~ ^[0-9]+$ ]] ||
       [[ "${value}" -le 0 ]]; then

        echo "ERROR: ${name} must be a positive integer." >&2
        echo "       Current value: ${value}" >&2
        exit 1
    fi
}

validate_positive_integer \
    "TARGET_PREFIX_PERCENT" \
    "${TARGET_PREFIX_PERCENT}"

validate_positive_integer \
    "CACHE_PAGE_SIZE" \
    "${CACHE_PAGE_SIZE}"

validate_positive_integer \
    "REQUEST_NUM" \
    "${REQUEST_NUM}"

validate_positive_integer \
    "WARMUP_NUM" \
    "${WARMUP_NUM}"

validate_positive_integer \
    "PREFIX_PREWARM_NUM" \
    "${PREFIX_PREWARM_NUM}"

validate_positive_integer \
    "READ_TIMEOUT" \
    "${READ_TIMEOUT}"

if [[ "${TARGET_PREFIX_PERCENT}" -ge 100 ]]; then
    echo "ERROR: TARGET_PREFIX_PERCENT must be < 100." >&2
    exit 1
fi

###############################################################################
# 计算 Prefix 长度
#
# 目标：
#
#   prefix_length / total_input ~= 65%
#
# 并按照 CACHE_PAGE_SIZE 四舍五入到最近的 page。
#
# 注意这里必须使用 Bash 算术扩展：
#
#   $(( ... ))
#
# 不能写成上一版错误的：
#
#   $(
#       (
#          ...
#       )
#   )
###############################################################################

calculate_prefix_length() {
    local total_input="$1"

    local prefix_pages
    local prefix_length

    prefix_pages=$(( \
        (
            total_input * TARGET_PREFIX_PERCENT
            + CACHE_PAGE_SIZE * 50
        )
        /
        (
            CACHE_PAGE_SIZE * 100
        )
    ))

    prefix_length=$(( \
        prefix_pages * CACHE_PAGE_SIZE \
    ))

    if [[ "${prefix_length}" -le 0 ]]; then
        echo "ERROR: Calculated prefix_length <= 0." >&2
        echo "       total_input=${total_input}" >&2
        exit 1
    fi

    if [[ "${prefix_length}" -ge "${total_input}" ]]; then
        echo "ERROR: Calculated prefix_length >= total_input." >&2
        echo "       total_input=${total_input}" >&2
        echo "       prefix_length=${prefix_length}" >&2
        exit 1
    fi

    echo "${prefix_length}"
}

###############################################################################
# 计算 Prefix 比例
###############################################################################

calculate_ratio() {
    local prefix_length="$1"
    local total_input="$2"

    awk \
        -v prefix="${prefix_length}" \
        -v total="${total_input}" \
        'BEGIN {
            printf "%.4f", prefix * 100.0 / total
        }'
}

###############################################################################
# 清空 SGLang Radix Cache
###############################################################################

flush_cache() {
    echo
    echo "Flushing SGLang Radix Cache..."

    local response

    response=$(
        curl \
            --noproxy '*' \
            --fail \
            --silent \
            --show-error \
            --max-time 120 \
            -X POST \
            -H "Authorization: Bearer ${SGLANG_ADMIN_API_KEY}" \
            "${SERVER_BASE}/flush_cache"
    )

    if [[ -n "${response}" ]]; then
        echo "${response}"
    fi

    echo "Radix Cache flushed."
}

###############################################################################
# 前置检查
###############################################################################

echo "Checking required commands..."

for command_name in \
    evalscope \
    curl \
    sort \
    grep \
    awk; do

    if ! command -v "${command_name}" >/dev/null 2>&1; then
        echo "ERROR: Required command was not found: ${command_name}" >&2
        exit 1
    fi
done

echo "Required command check passed."

###############################################################################
# Tokenizer 检查
###############################################################################

if [[ ! -d "${TOKENIZER_PATH}" ]]; then
    echo "ERROR: Tokenizer path does not exist:" >&2
    echo "       ${TOKENIZER_PATH}" >&2
    exit 1
fi

if [[ ! -f "${TOKENIZER_PATH}/tokenizer_config.json" ]]; then
    echo "WARNING: tokenizer_config.json was not found:" >&2
    echo "         ${TOKENIZER_PATH}/tokenizer_config.json" >&2
fi

###############################################################################
# EvalScope 参数检查
###############################################################################

EVALSCOPE_PERF_HELP=$(
    evalscope perf --help 2>&1 || true
)

if ! grep -q -- "--prefix-length" <<<"${EVALSCOPE_PERF_HELP}"; then
    echo "ERROR: Current EvalScope does not support --prefix-length." >&2
    exit 1
fi

if ! grep -q -- "--seed" <<<"${EVALSCOPE_PERF_HELP}"; then
    echo "ERROR: Current EvalScope does not support --seed." >&2
    echo "       Cannot guarantee identical Prefix between" >&2
    echo "       prewarm and formal run." >&2
    exit 1
fi

###############################################################################
# 启动信息
###############################################################################

echo
echo "=================================================="
echo "EvalScope version    : $(evalscope --version 2>/dev/null || echo unknown)"
echo "Model                : ${MODEL_NAME}"
echo "Tokenizer            : ${TOKENIZER_PATH}"
echo "Server               : ${SERVER_BASE}"
echo "Endpoint             : ${BASE_URL}"
echo "API type             : OpenAI Chat Completions"
echo "Prefix Cache         : enabled"
echo "Target prefix ratio  : ${TARGET_PREFIX_PERCENT}%"
echo "Cache page size      : ${CACHE_PAGE_SIZE}"
echo "Dataset seed         : ${DATASET_SEED}"
echo "Requests per rate    : ${REQUEST_NUM}"
echo "Kernel warmup/case   : ${WARMUP_NUM}"
echo "Prefix prewarm/rate  : ${PREFIX_PREWARM_NUM}"
echo "Read timeout         : ${READ_TIMEOUT}"
echo "Rate interval        : ${RATE_INTERVAL}s"
echo "Case interval        : ${CASE_INTERVAL}s"
echo "Case count           : ${#TEST_CASES[@]}"
echo "Cases                : ${TEST_CASES[*]}"
echo "Run timestamp        : ${TIMESTAMP}"
echo "=================================================="

###############################################################################
# 服务健康检查
###############################################################################

echo
echo "Checking server health..."

curl \
    --noproxy '*' \
    --fail \
    --silent \
    --show-error \
    --max-time 30 \
    "${SERVER_BASE}/health" >/dev/null

echo "Server health check passed."

echo
echo "Checking generation health..."

curl \
    --noproxy '*' \
    --fail \
    --silent \
    --show-error \
    --max-time 60 \
    "${SERVER_BASE}/health_generate" >/dev/null

echo "Generation health check passed."

###############################################################################
# 模型名检查
###############################################################################

echo
echo "Checking served model name..."

MODEL_INFO=$(
    curl \
        --noproxy '*' \
        --fail \
        --silent \
        --show-error \
        --max-time 60 \
        "${SERVER_BASE}/v1/models"
)

echo "${MODEL_INFO}"

if ! echo "${MODEL_INFO}" |
    grep -Eq "\"id\"[[:space:]]*:[[:space:]]*\"${MODEL_NAME}\""; then

    echo "ERROR: Model '${MODEL_NAME}' was not found in /v1/models." >&2
    exit 1
fi

echo "Served model name check passed."

###############################################################################
# 服务端 Prefix Cache 配置检查
###############################################################################

echo
echo "Checking server configuration..."
PREFILL_BASE=${PREFILL_BASE:-http://127.0.0.1:30000}

SERVER_INFO=$(
    curl \
        --noproxy '*' \
        --fail \
        --silent \
        --show-error \
        --max-time 30 \
        -H "Authorization: Bearer ${SGLANG_ADMIN_API_KEY}" \
        "${PREFILL_BASE}/server_info" || true
)

if [[ -n "${SERVER_INFO}" ]]; then

    if grep -Eq '"disable_radix_cache"[[:space:]]*:[[:space:]]*true' <<< "${SERVER_INFO}"; then

        echo "ERROR: Server has disable_radix_cache=true." >&2
        echo "       Restart SGLang without:" >&2
        echo "       --disable-radix-cache" >&2
        exit 1
    fi

    if grep -Eq '"disable_radix_cache"[[:space:]]*:[[:space:]]*false' <<< "${SERVER_INFO}"; then
        echo "Prefill prefix cache configuration check passed."
    else
        echo "WARNING: ${PREFILL_BASE}/server_info did not report disable_radix_cache." >&2
    fi

else

    echo "WARNING: ${PREFILL_BASE}/server_info is unavailable." >&2
    echo "         Make sure SGLang was NOT started with:" >&2
    echo "         --disable-radix-cache" >&2
fi

###############################################################################
# 验证 flush_cache 接口
###############################################################################

echo
echo "Checking /flush_cache endpoint..."

flush_cache

sleep 2

echo "/flush_cache check passed."

###############################################################################
# 单个 Case 测试函数
###############################################################################

run_test_case() {
    local input_len="$1"
    local output_len="$2"
    local case_number="$3"
    local total_cases="$4"

    local prefix_length
    local suffix_length
    local actual_prefix_ratio

    local output_root
    local output_name
    local kernel_warmup_dir

    ###########################################################################
    # 计算共享 Prefix 和随机 Suffix
    ###########################################################################

    prefix_length=$(
        calculate_prefix_length "${input_len}"
    )

    suffix_length=$(( \
        input_len - prefix_length \
    ))

    actual_prefix_ratio=$(
        calculate_ratio \
            "${prefix_length}" \
            "${input_len}"
    )

    ###########################################################################
    # 安全检查
    ###########################################################################

    if [[ "${suffix_length}" -le 0 ]]; then
        echo "ERROR: suffix_length <= 0." >&2
        exit 1
    fi

    if [[ $((prefix_length + suffix_length)) -ne "${input_len}" ]]; then
        echo "ERROR: prefix_length + suffix_length != input_len" >&2
        echo "       input=${input_len}" >&2
        echo "       prefix=${prefix_length}" >&2
        echo "       suffix=${suffix_length}" >&2
        exit 1
    fi

    ###########################################################################
    # 输出路径
    ###########################################################################

    output_root="./evalscope_outputs/${MODEL_NAME}_prefix65_rate_scan_in${input_len}_out${output_len}_${TIMESTAMP}"

    output_name="${MODEL_NAME}_chat_tp4_no_spec_prefix65_in${input_len}_out${output_len}_${TIMESTAMP}"

    kernel_warmup_dir="/tmp/evalscope_${MODEL_NAME}_kernel_warmup_in${input_len}_out${output_len}_${TIMESTAMP}"

    mkdir -p "${output_root}"

    ###########################################################################
    # Case 信息
    ###########################################################################

    echo
    echo "##################################################"
    echo "Starting test case ${case_number}/${total_cases}"
    echo "##################################################"
    echo "Total input       : ${input_len}"
    echo "Shared prefix     : ${prefix_length}"
    echo "Random suffix     : ${suffix_length}"
    echo "Prefix ratio      : ${actual_prefix_ratio}%"
    echo "Output length     : ${output_len}"
    echo "Total context     : $((input_len + output_len))"
    echo "Requests per rate : ${REQUEST_NUM}"
    echo "Cache page size   : ${CACHE_PAGE_SIZE}"
    echo "Dataset seed      : ${DATASET_SEED}"
    echo "Output root       : ${output_root}"
    echo "##################################################"

    ###########################################################################
    # Kernel / CUDA Graph Warmup
    #
    # 这里使用 no-prefix 完整随机输入。
    #
    # Warmup 结束后会 flush cache，
    # 所以不会污染正式 Prefix Cache 测试。
    ###########################################################################

    echo
    echo "=================================================="
    echo "Running kernel warmup"
    echo "Input / Output : ${input_len} / ${output_len}"
    echo "=================================================="

    mkdir -p "${kernel_warmup_dir}"

    CURRENT_TMP_DIR="${kernel_warmup_dir}"

    evalscope perf \
        --url "${BASE_URL}" \
        --api openai \
        --model "${MODEL_NAME}" \
        --dataset random \
        --tokenizer-path "${TOKENIZER_PATH}" \
        --parallel 1 \
        --number "${WARMUP_NUM}" \
        --rate -1 \
        --prefix-length 0 \
        --min-prompt-length "${input_len}" \
        --max-prompt-length "${input_len}" \
        --min-tokens "${output_len}" \
        --max-tokens "${output_len}" \
        --temperature 0 \
        --seed "${DATASET_SEED}" \
        --extra-args '{"ignore_eos":true,"chat_template_kwargs":{"enable_thinking":false}}' \
        --read-timeout "${READ_TIMEOUT}" \
        --outputs-dir "${kernel_warmup_dir}" \
        --name "${output_name}_kernel_warmup"

    rm -rf -- "${kernel_warmup_dir}"

    CURRENT_TMP_DIR=""

    echo
    echo "Kernel warmup completed."

    # 等待 Scheduler / Detokenizer 收尾
    sleep 5

    ###########################################################################
    # 正式 Rate Scan
    ###########################################################################

    local rate
    local parallel
    local rate_output_dir
    local prefix_warmup_dir

    for rate in "${SORTED_RATES[@]}"; do

        parallel="${RATE_PARALLEL[$rate]}"

        rate_output_dir="${output_root}/rate_${rate}"

        prefix_warmup_dir="/tmp/evalscope_${MODEL_NAME}_prefix65_prewarm_in${input_len}_out${output_len}_rate${rate}_${TIMESTAMP}"

        mkdir -p "${rate_output_dir}"

        #######################################################################
        # STEP 1
        #
        # 每个 Rate 开始前彻底清空 Prefix Cache
        #
        # 避免：
        #
        #   rate 0.3
        #       ↓
        #   cache
        #       ↓
        #   rate 0.5
        #
        # 这种跨 Rate 污染。
        #######################################################################

        flush_cache

        sleep 2

        #######################################################################
        # STEP 2
        #
        # Prefix Cache prewarm
        #
        # 使用和正式测试完全一致的：
        #
        #   prefix-length
        #   suffix length
        #   tokenizer
        #   seed
        #   chat template
        #
        # 用 1 条请求把共享 Prefix KV 写入 Radix Cache。
        #######################################################################

        echo
        echo "=================================================="
        echo "Prefix cache prewarm"
        echo "=================================================="
        echo "Rate              : ${rate}"
        echo "Total input       : ${input_len}"
        echo "Shared prefix     : ${prefix_length}"
        echo "Random suffix     : ${suffix_length}"
        echo "Prefix ratio      : ${actual_prefix_ratio}%"
        echo "Seed              : ${DATASET_SEED}"
        echo "=================================================="

        mkdir -p "${prefix_warmup_dir}"

        CURRENT_TMP_DIR="${prefix_warmup_dir}"

        evalscope perf \
            --url "${BASE_URL}" \
            --api openai \
            --model "${MODEL_NAME}" \
            --dataset random \
            --tokenizer-path "${TOKENIZER_PATH}" \
            --parallel 1 \
            --number "${PREFIX_PREWARM_NUM}" \
            --rate -1 \
            --prefix-length "${prefix_length}" \
            --min-prompt-length "${suffix_length}" \
            --max-prompt-length "${suffix_length}" \
            --min-tokens "${output_len}" \
            --max-tokens "${output_len}" \
            --temperature 0 \
            --seed "${DATASET_SEED}" \
            --extra-args '{"ignore_eos":true,"chat_template_kwargs":{"enable_thinking":false}}' \
            --read-timeout "${READ_TIMEOUT}" \
            --outputs-dir "${prefix_warmup_dir}" \
            --name "${output_name}_prefix_prewarm_rate${rate}"

        rm -rf -- "${prefix_warmup_dir}"

        CURRENT_TMP_DIR=""

        echo
        echo "Prefix cache prewarm completed."

        # 确保请求结束、KV Cache 插入完成以及 Scheduler 收尾
        sleep 3

        #######################################################################
        # STEP 3
        #
        # 正式性能测试
        #######################################################################

        echo
        echo "--------------------------------------------------"
        echo "Case              : ${case_number}/${total_cases}"
        echo "Target rate       : ${rate} req/s"
        echo "Client parallel   : ${parallel}"
        echo "Request number    : ${REQUEST_NUM}"
        echo "Total input       : ${input_len}"
        echo "Shared prefix     : ${prefix_length}"
        echo "Random suffix     : ${suffix_length}"
        echo "Prefix ratio      : ${actual_prefix_ratio}%"
        echo "Output length     : ${output_len}"
        echo "Result directory  : ${rate_output_dir}"
        echo "--------------------------------------------------"

        evalscope perf \
            --url "${BASE_URL}" \
            --api openai \
            --model "${MODEL_NAME}" \
            --dataset random \
            --tokenizer-path "${TOKENIZER_PATH}" \
            --parallel "${parallel}" \
            --rate "${rate}" \
            --number "${REQUEST_NUM}" \
            --prefix-length "${prefix_length}" \
            --min-prompt-length "${suffix_length}" \
            --max-prompt-length "${suffix_length}" \
            --min-tokens "${output_len}" \
            --max-tokens "${output_len}" \
            --temperature 0 \
            --seed "${DATASET_SEED}" \
            --extra-args '{"ignore_eos":true,"chat_template_kwargs":{"enable_thinking":false}}' \
            --read-timeout "${READ_TIMEOUT}" \
            --outputs-dir "${rate_output_dir}" \
            --name "${output_name}_rate${rate}"

        #######################################################################
        # 当前 Rate 完成
        #######################################################################

        echo
        echo "Completed:"
        echo "  input=${input_len}"
        echo "  prefix=${prefix_length}"
        echo "  suffix=${suffix_length}"
        echo "  prefix_ratio=${actual_prefix_ratio}%"
        echo "  output=${output_len}"
        echo "  rate=${rate}"
        echo "  parallel=${parallel}"

        # 减少上一 Rate 对下一 Rate 的影响
        sleep "${RATE_INTERVAL}"
    done

    ###########################################################################
    # 当前 Case 完成
    ###########################################################################

    COMPLETED_OUTPUT_ROOTS+=("${output_root}")

    echo
    echo "=================================================="
    echo "Test case ${case_number}/${total_cases} completed"
    echo "Input / Output : ${input_len} / ${output_len}"
    echo "Prefix         : ${prefix_length}"
    echo "Suffix         : ${suffix_length}"
    echo "Prefix ratio   : ${actual_prefix_ratio}%"
    echo "Results root   : ${output_root}"
    echo "=================================================="
}

###############################################################################
# 遍历测试 Case
###############################################################################

TOTAL_CASES="${#TEST_CASES[@]}"

CASE_INDEX=0

for case_spec in "${TEST_CASES[@]}"; do

    CASE_INDEX=$((CASE_INDEX + 1))

    IFS=':' read -r INPUT_LEN OUTPUT_LEN <<<"${case_spec}"

    ###########################################################################
    # Case 参数检查
    ###########################################################################

    if [[ ! "${INPUT_LEN}" =~ ^[0-9]+$ ]] ||
       [[ ! "${OUTPUT_LEN}" =~ ^[0-9]+$ ]] ||
       [[ "${INPUT_LEN}" -le 0 ]] ||
       [[ "${OUTPUT_LEN}" -le 0 ]]; then

        echo "ERROR: Invalid test case: ${case_spec}" >&2
        echo "Expected format:" >&2
        echo "  positive_integer:positive_integer" >&2

        exit 1
    fi

    ###########################################################################
    # 运行 Case
    ###########################################################################

    run_test_case \
        "${INPUT_LEN}" \
        "${OUTPUT_LEN}" \
        "${CASE_INDEX}" \
        "${TOTAL_CASES}"

    ###########################################################################
    # Case 间隔
    ###########################################################################

    if [[ "${CASE_INDEX}" -lt "${TOTAL_CASES}" ]]; then

        echo
        echo "Waiting ${CASE_INTERVAL}s before next case..."

        sleep "${CASE_INTERVAL}"
    fi
done

###############################################################################
# 所有测试完成
###############################################################################

echo
echo "##################################################"
echo "All Prefix Cache performance tests completed"
echo "##################################################"
echo "Target Prefix Cache : ${TARGET_PREFIX_PERCENT}%"
echo "Cache page size     : ${CACHE_PAGE_SIZE}"
echo "Run timestamp       : ${TIMESTAMP}"
echo
echo "Result directories:"

for output_root in "${COMPLETED_OUTPUT_ROOTS[@]}"; do
    echo "  ${output_root}"
done

echo "##################################################"
