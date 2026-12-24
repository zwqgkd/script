#!/usr/bin/env bash
set -eo pipefail

cd /workspace/build_out/megakda
source /usr/local/Ascend/cann/set_env.sh
unset ASCEND_CUSTOM_OPP_PATH

log_dir=/workspace/output/log
run_pkg="./cann-ops-transformer-mega_recurrent_kda_linux-$(uname -m).run"
wheel=./cann_ops_transformer_mega_recurrent_kda-1.0.0-py3-none-any.whl
commit_wheel=./cann_ops_transformer_commit_recurrent_kda-1.0.0-py3-none-any.whl
for package in "$run_pkg" "$wheel"; do
    if [[ ! -s "$package" ]]; then
        echo "Missing $PWD/${package#./}; run build_megakda.sh first." >&2
        exit 1
    fi
done

wheels=("$wheel")
if [[ -f "$commit_wheel" ]]; then
    wheels+=("$commit_wheel")
fi

pip_args=(--no-index --no-deps --force-reinstall)
if [[ -n "${PYTHON_INSTALL_TARGET:-}" ]]; then
    pip_args+=(--upgrade --target "$PYTHON_INSTALL_TARGET")
fi

mkdir -p "$log_dir"
bash "$run_pkg" 2>&1 | tee "$log_dir/megakda_install.log"
python3 -m pip install "${pip_args[@]}" "${wheels[@]}" \
    2>&1 | tee -a "$log_dir/megakda_install.log"
