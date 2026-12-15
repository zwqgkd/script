set -e
cd "${OPS_TRANSFORMER_ROOT:-/workspace/ops-transformer}"
source /usr/local/Ascend/cann/set_env.sh

mkdir -p /workspace/output/log
set -o pipefail
unset ASCEND_CUSTOM_OPP_PATH

bash "build_out/cann-ops-transformer-megamoe_linux-$(uname -m).run" \
    2>&1 | tee /workspace/output/log/megamoe_install.log

python3 -m pip install --no-index --no-deps --force-reinstall \
    torch_extension/dist/npu_ops_transformer-*.whl \
    2>&1 | tee -a /workspace/output/log/megamoe_install.log
