MY_SGLANG_PATH="${MY_SGLANG_PATH:-/workspace/sglang/python}"
MY_MOONCAKE_PATH="${MY_MOONCAKE_PATH:-/workspace/mooncake-deps}"
MY_DSL_PATH="${MY_DSL_PATH:-/workspace/dsl-deps}"

export TORCH_NPU_DEVICE_CAPABILITY=0.0
unset ASCEND_CUSTOM_OPP_PATH
source /usr/local/Ascend/cann/set_env.sh
# flash kda
export ASCEND_CUSTOM_OPP_PATH="$ASCEND_OPP_PATH/vendors/flash_kda_transformer${ASCEND_CUSTOM_OPP_PATH:+:$ASCEND_CUSTOM_OPP_PATH}"
export LD_LIBRARY_PATH="$ASCEND_OPP_PATH/vendors/flash_kda_transformer/op_api/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# mega_moe
export ASCEND_CUSTOM_OPP_PATH="$ASCEND_OPP_PATH/vendors/megamoe_transformer${ASCEND_CUSTOM_OPP_PATH:+:$ASCEND_CUSTOM_OPP_PATH}"
export LD_LIBRARY_PATH="$ASCEND_OPP_PATH/vendors/megamoe_transformer/op_api/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# index_put_v2
if [ -d "$ASCEND_OPP_PATH/vendors/indexput_fix_nn" ]; then
    export ASCEND_CUSTOM_OPP_PATH="$ASCEND_OPP_PATH/vendors/indexput_fix_nn${ASCEND_CUSTOM_OPP_PATH:+:$ASCEND_CUSTOM_OPP_PATH}"
    export LD_LIBRARY_PATH="$ASCEND_OPP_PATH/vendors/indexput_fix_nn/op_api/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

export TASK_QUEUE_ENABLE=0 HCCL_BUFFSIZE=1024
export PYTHONPATH="$MY_SGLANG_PATH:$MY_MOONCAKE_PATH:$MY_DSL_PATH${PYTHONPATH:+:$PYTHONPATH}"
export MAX_JOBS=16
export TORCHDYNAMO_DISABLE=1

unset SGLANG_IS_IN_CI
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY ASCEND_LAUNCH_BLOCKING
export no_proxy=127.0.0.1,localhost
export NO_PROXY=$no_proxy
export HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1

# export CANNBOTDSL_NATIVE_BINARY_MODE=off
