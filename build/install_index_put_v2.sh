set -e
cd /workspace/build_out/index_put_v2
source /usr/local/Ascend/cann/set_env.sh

mkdir -p /workspace/output/log
set -o pipefail
unset ASCEND_CUSTOM_OPP_PATH

bash "./cann-ops-nn-indexput_fix_linux-$(uname -m).run" \
    2>&1 | tee /workspace/output/log/indexput_fix_install.log
