#!/usr/bin/env bash
set -e
cd "${OPS_TRANSFORMER_ROOT:-/workspace/ops-transformer}"
source /usr/local/Ascend/cann/set_env.sh
set -o pipefail

bash "build_out/cann-ops-transformer-flash_kda_linux-$(uname -m).run" \
    2>&1 | tee /workspace/output/log/flash_kda_install.log

pip_args=(--no-index --no-deps --force-reinstall)
if [[ -n "${PYTHON_INSTALL_TARGET:-}" ]]; then
    pip_args+=(--upgrade --target "$PYTHON_INSTALL_TARGET")
fi
python3 -m pip install "${pip_args[@]}" build_out/cann_ops_transformer_flash_kda-*.whl \
    2>&1 | tee -a /workspace/output/log/flash_kda_install.log
