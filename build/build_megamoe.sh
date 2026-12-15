set -e
cd /workspace/ops-transformer
source /usr/local/Ascend/cann/set_env.sh
VENV=/workspace/.venv_ops_trans_container
if [[ ! -x "$VENV/bin/python3" ]]; then
    python3 -m venv --system-site-packages "$VENV"
fi
source "$VENV/bin/activate"

export PYTHONPATH="/workspace/dsl-deps${PYTHONPATH:+:$PYTHONPATH}"
export PIP_NO_INDEX=1
export PIP_FIND_LINKS="$PWD/third_party/wheels"

third_party_dir=/workspace/ops-transformer/third_party
for required in \
    pkg/include.zip pkg/eigen-5.0.0.tar.gz \
    pkg/abseil-cpp-20230802.1.tar.gz pkg/protobuf-25.1.tar.gz \
    pkg/makeself-release-2.5.0-patch1.tar.gz \
    opbase/include/op_common/log/log.h; do
    [[ -s "$third_party_dir/$required" ]] || {
        echo "Missing mega_moe dependency: $third_party_dir/$required" >&2
        echo 'Run script/build/3rd_party_mega_moe.sh on the host first.' >&2
        exit 1
    }
done

tensor_tag="$(sed -n 's/^set(OPTENSOR_TAG_ID \([^)]*\)).*/\1/p' cmake/third_party/ops-tensor.cmake)"
[[ -n "$tensor_tag" && -s "$third_party_dir/ops-tensor-$tensor_tag/.git/HEAD" ]] || {
    echo 'Missing mega_moe ops-tensor cache; run script/build/3rd_party_mega_moe.sh on the host first.' >&2
    exit 1
}

if ! command -v gawk >/dev/null; then
    arch="$(dpkg --print-architecture)"
    for deb in "libsigsegv2_2.13-1ubuntu3_$arch.deb" "gawk_5.1.0-1ubuntu0.2_$arch.deb"; do
        [[ -s "$third_party_dir/debs/$deb" ]] || {
            echo "Missing mega_moe dependency: $third_party_dir/debs/$deb" >&2
            echo 'Run script/build/3rd_party_mega_moe.sh on the host first.' >&2
            exit 1
        }
    done
    dpkg -i "third_party/debs/libsigsegv2_2.13-1ubuntu3_$arch.deb"
    dpkg -i "third_party/debs/gawk_5.1.0-1ubuntu0.2_$arch.deb"
fi

mkdir -p /workspace/output/log
set -o pipefail

python3 -m pip install --no-index --find-links="$PIP_FIND_LINKS" build packaging setuptools wheel

# This branch packages the complete npu_ops_transformer Python adapter.
(
    cd torch_extension
    python3 -m build --wheel -n
) 2>&1 | tee /workspace/output/log/megamoe_wheel.log

# Build only the MegaMoE operator package.
bash build.sh --pkg --soc=ascend950 \
    --ops=mega_moe --vendor_name=megamoe -j16 \
    --cann_3rd_lib_path="$third_party_dir" \
    2>&1 | tee /workspace/output/log/megamoe_build.log

# Keep installable operator packages beside the script and repository directories.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ops_pkg_dir="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)/ops_pkg"
mkdir -p "$ops_pkg_dir"
shopt -s nullglob
run_packages=(build_out/cann-ops-transformer-megamoe_linux-*.run)
(( ${#run_packages[@]} > 0 )) || { echo 'Operator .run package was not generated.' >&2; exit 1; }
install -m 644 "${run_packages[@]}" "$ops_pkg_dir/"
wheel_packages=(torch_extension/dist/npu_ops_transformer-*.whl)
(( ${#wheel_packages[@]} > 0 )) || { echo 'Operator .whl package was not generated.' >&2; exit 1; }
install -m 644 "${wheel_packages[@]}" "$ops_pkg_dir/"
