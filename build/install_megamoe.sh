set -e
cd /workspace/build_out/megamoe
source /usr/local/Ascend/cann/set_env.sh

mkdir -p /workspace/output/log
set -o pipefail
unset ASCEND_CUSTOM_OPP_PATH

shopt -s nullglob
wheels=(./npu_ops_transformer-*.whl)
shopt -u nullglob
if (( ${#wheels[@]} != 1 )); then
    echo "Expected exactly one wheel in $PWD; found ${#wheels[@]}" >&2
    exit 1
fi

bash "./cann-ops-transformer-megamoe_linux-$(uname -m).run" \
    2>&1 | tee /workspace/output/log/megamoe_install.log

pip_args=(--no-index --no-deps --force-reinstall)
if [[ -n "${PYTHON_INSTALL_TARGET:-}" ]]; then
    pip_args+=(--upgrade --target "$PYTHON_INSTALL_TARGET")
fi
python3 -m pip install "${pip_args[@]}" "${wheels[0]}" \
    2>&1 | tee -a /workspace/output/log/megamoe_install.log
