set -e
cd "${OPS_TRANSFORMER_ROOT:-/workspace/ops-transformer}"
source /usr/local/Ascend/cann/set_env.sh
VENV=/workspace/.venv_ops_trans_container
if [[ ! -x "$VENV/bin/python3" ]]; then
    python3 -m venv --system-site-packages "$VENV"
fi
source "$VENV/bin/activate"

export PYTHONPATH="/workspace/dsl-deps${PYTHONPATH:+:$PYTHONPATH}"
export PIP_NO_INDEX=1
export PIP_FIND_LINKS="$PWD/third_party/wheels"

third_party_dir="$PWD/third_party"
for required in \
    cmake-master-066.tar.gz json-3.12.0.tar.gz \
    eigen-5.0.0.tar.gz abseil-cpp-20230802.1.tar.gz \
    protobuf-25.1.tar.gz makeself-release-2.5.0.tar.gz \
    patch/makeself-2.5.0.patch patch/backport-CVE-2025-0838.patch \
    opbase/include/op_common/log/log.h \
    ops-tensor/include/tensor_api/include/tensor_api/tensor.h \
    catlass/.git/HEAD; do
    [[ -s "$third_party_dir/$required" ]] || {
        echo "Missing flash_kda dependency: $third_party_dir/$required" >&2
        echo 'Run script/build/3rd_party_flash_kda.sh on the host first.' >&2
        exit 1
    }
done

mkdir -p /workspace/output/log
set -o pipefail

# 构建 Python wheel
bash build.sh --torch_extension \
    --ops=flash_kda --vendor_name=flash_kda \
    2>&1 | tee /workspace/output/log/flash_kda_wheel.log

# 构建 .run 算子包
bash build.sh --pkg --soc=ascend950 \
    --ops=flash_kda --vendor_name=flash_kda -j16 \
    --cann_3rd_lib_path="$third_party_dir" \
    2>&1 | tee /workspace/output/log/flash_kda_build.log

# Keep installable operator packages beside the script and repository directories.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ops_pkg_dir="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)/ops_pkg"
mkdir -p "$ops_pkg_dir"
shopt -s nullglob
run_packages=(build_out/cann-ops-transformer-flash_kda_linux-*.run)
(( ${#run_packages[@]} > 0 )) || { echo 'Operator .run package was not generated.' >&2; exit 1; }
install -m 644 "${run_packages[@]}" "$ops_pkg_dir/"
wheel_packages=(build_out/cann_ops_transformer_flash_kda-*.whl)
(( ${#wheel_packages[@]} > 0 )) || { echo 'Operator .whl package was not generated.' >&2; exit 1; }
install -m 644 "${wheel_packages[@]}" "$ops_pkg_dir/"
