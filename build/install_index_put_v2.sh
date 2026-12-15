set -e
cd "${OPS_NN_ROOT:-/workspace/ops-nn}"
source /usr/local/Ascend/cann/set_env.sh

mkdir -p /workspace/output/log
set -o pipefail
unset ASCEND_CUSTOM_OPP_PATH

bash "build_out/cann-ops-nn-indexput_fix_linux-$(uname -m).run" \
    2>&1 | tee /workspace/output/log/indexput_fix_install.log
