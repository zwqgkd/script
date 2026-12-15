set -e
cd /workspace/ops-nn
source /usr/local/Ascend/cann/set_env.sh

third_party_dir=/workspace/ops-nn/scripts/tools/cann_3rd_lib_path_download
for required in \
    json-3.12.0.tar.gz abseil-cpp-20230802.1.tar.gz \
    patch/backport-CVE-2025-0838.patch eigen-5.0.0.tar.gz \
    googletest-1.14.0.tar.gz protobuf-25.1.tar.gz \
    makeself-release-2.5.0.tar.gz patch/makeself-2.5.0.patch \
    cann-cmake/third_party/makeself-fetch.cmake \
    opbase/include/op_common/log/log.h \
    ops-tensor/include/tensor_api/include/tensor_api/tensor.h; do
    [[ -s "$third_party_dir/$required" ]] || {
        echo "Missing offline dependency: $third_party_dir/$required" >&2
        echo 'Run script/build/3rd_party_index_put_v2.sh on the host first.' >&2
        exit 1
    }
done

if [[ ! -x /workspace/.venv_ops_nn_container/bin/python3 ]]; then
    python3 -m venv --system-site-packages /workspace/.venv_ops_nn_container
fi
source /workspace/.venv_ops_nn_container/bin/activate

export PIP_NO_INDEX=1
export PIP_FIND_LINKS="$PWD/third_party/wheels"

mkdir -p /workspace/output/log
set -o pipefail

if ! command -v dos2unix >/dev/null || ! command -v pigz >/dev/null; then
    source /etc/os-release
    [[ "$ID" == ubuntu && "$VERSION_ID" == 22.04 ]] || {
        echo 'Install dos2unix and pigz for your container OS before building.' >&2
        exit 1
    }
    arch="$(dpkg --print-architecture)"
    dpkg -i "third_party/debs/dos2unix_7.4.2-2_$arch.deb" \
        "third_party/debs/pigz_2.6-1_$arch.deb" \
        2>&1 | tee /workspace/output/log/indexput_fix_system_deps.log
fi

python3 -m pip install --no-index --find-links="$PIP_FIND_LINKS" \
    -r requirements.txt 'scipy==1.14.1' build packaging \
    2>&1 | tee /workspace/output/log/indexput_fix_python_deps.log

# 构建 .run 算子包
bash build.sh --pkg --soc=ascend950 \
    --ops=index_put_v2 --vendor_name=indexput_fix -j16 \
    --cann_3rd_lib_path="$third_party_dir" \
    2>&1 | tee /workspace/output/log/indexput_fix_build.log

# Keep installable operator packages beside the script and repository directories.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ops_pkg_dir="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)/ops_pkg"
mkdir -p "$ops_pkg_dir"
shopt -s nullglob
run_packages=(build_out/cann-ops-nn-indexput_fix_linux-*.run)
(( ${#run_packages[@]} > 0 )) || { echo 'Operator .run package was not generated.' >&2; exit 1; }
install -m 644 "${run_packages[@]}" "$ops_pkg_dir/"
