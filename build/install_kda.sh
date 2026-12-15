#!/usr/bin/env bash
set -e
cd "${OPS_TRANSFORMER_ROOT:-/workspace/ops-transformer}"
source /usr/local/Ascend/cann/set_env.sh
set -o pipefail

bash "build_out/cann-ops-transformer-flash_kda_linux-$(uname -m).run" \
    2>&1 | tee /workspace/output/log/flash_kda_install.log

python3 -m pip install --no-index --no-deps --force-reinstall \
    build_out/cann_ops_transformer_flash_kda-*.whl \
    2>&1 | tee -a /workspace/output/log/flash_kda_install.log
