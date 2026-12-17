#!/usr/bin/env bash
set -e
cd /workspace/ops-nn
source /usr/local/Ascend/cann/set_env.sh

third_party_dir=/workspace/ops-nn/scripts/tools/cann_3rd_lib_path_download
mkdir -p "$third_party_dir"

cmake_ref() {
    local value
    value="$(sed -n "s/^[[:space:]]*set($2[[:space:]]*\\([^)]*\\)).*/\\1/p" "$1" | head -n 1)"
    value="${value#\"}"
    value="${value%\"}"
    [[ -n "$value" ]] || { echo "Missing $2 in $1" >&2; exit 1; }
    printf '%s\n' "$value"
}

ensure_repo() {
    local name="$1" url="$2" ref="$3" path="$third_party_dir/$1"
    if [[ ! -d "$path/.git" ]]; then
        git clone "$url" "$path"
    fi
    if ! git -C "$path" cat-file -e "$ref^{commit}" 2>/dev/null; then
        git -C "$path" fetch --depth 1 origin "$ref"
    fi
    git -C "$path" checkout --detach "$ref"
}

download_artifact() {
    local url="$1" relative_path="$2" hash="$3" dest="$third_party_dir/$2"
    mkdir -p "$(dirname "$dest")"
    if [[ -f "$dest" ]] && printf '%s  %s\n' "$hash" "$dest" | sha256sum -c --status; then
        return
    fi
    curl --fail --location --retry 3 --connect-timeout 30 --max-time 180 \
        --output "$dest.part" "$url"
    printf '%s  %s\n' "$hash" "$dest.part" | sha256sum -c
    mv "$dest.part" "$dest"
}

cmake_tag="$(cmake_ref cmake/third_party/fetch_cann_cmake.cmake CANN_CMAKE_TAG)"
opbase_tag="$(cmake_ref cmake/third_party/opbase.cmake OPBASE_TAG_ID)"
ops_tensor_tag="$(cmake_ref cmake/third_party/ops-tensor.cmake OPTENSOR_TAG_ID)"
[[ "$cmake_tag" == master-066 ]] || {
    echo "Update third-party artifact versions for cann-cmake $cmake_tag" >&2
    exit 1
}

ensure_repo cann-cmake https://gitcode.com/cann/cmake.git "$cmake_tag"
ensure_repo opbase https://gitcode.com/cann/opbase.git "$opbase_tag"
ensure_repo ops-tensor https://gitcode.com/cann/ops-tensor.git "$ops_tensor_tag"
git -C "$third_party_dir/ops-tensor" submodule update --init --recursive

obs=https://cann-3rd.obs.cn-north-4.myhuaweicloud.com
download_artifact "$obs/json/json-3.12.0.tar.gz" json-3.12.0.tar.gz \
    4b92eb0c06d10683f7447ce9406cb97cd4b453be18d7279320f7b2f025c10187
download_artifact "$obs/abseil-cpp/abseil-cpp-20230802.1.tar.gz" abseil-cpp-20230802.1.tar.gz \
    987ce98f02eefbaf930d6e38ab16aa05737234d7afbab2d5c4ea7adbe50c28ed
download_artifact https://gitcode.com/cann-src-third-party/abseil-cpp/releases/download/20230802.1-h0/backport-CVE-2025-0838.patch \
    patch/backport-CVE-2025-0838.patch a4e4ef6fc4f4c1ed871a3472c5e650068aaadaad2adfef2c8ccb00918bb36d8c
download_artifact "$obs/eigen/eigen-5.0.0.tar.gz" eigen-5.0.0.tar.gz \
    93f7f0462988b934e632a9fba58af55192ffceae38e8f46233f4f62cb1e79370
download_artifact "$obs/googletest/googletest-1.14.0.tar.gz" googletest-1.14.0.tar.gz \
    8ad598c73ad796e0d8280b082cebd82a630d73e73cd3c70057938a6501bba5d7
download_artifact "$obs/protobuf/protobuf-25.1.tar.gz" protobuf-25.1.tar.gz \
    9bd87b8280ef720d3240514f884e56a712f2218f0d693b48050c836028940a42
download_artifact "$obs/makeself/makeself-release-2.5.0.tar.gz" makeself-release-2.5.0.tar.gz \
    705d0376db9109a8ef1d4f3876c9997ee6bed454a23619e1dbc03d25033e46ea
download_artifact "$obs/makeself/fix/makeself-2.5.0.patch" patch/makeself-2.5.0.patch \
    0ecac3fe200221353322626900d5257a59d98347f83653b98456e08475994486

for required in \
    json-3.12.0.tar.gz abseil-cpp-20230802.1.tar.gz \
    patch/backport-CVE-2025-0838.patch eigen-5.0.0.tar.gz \
    googletest-1.14.0.tar.gz protobuf-25.1.tar.gz \
    makeself-release-2.5.0.tar.gz patch/makeself-2.5.0.patch \
    cann-cmake/third_party/makeself-fetch.cmake \
    opbase/include/op_common/log/log.h \
    ops-tensor/include/tensor_api/include/tensor_api/tensor.h; do
    [[ -s "$third_party_dir/$required" ]] || {
        echo "Missing dependency: $third_party_dir/$required" >&2
        echo 'Dependency download did not produce the required file.' >&2
        exit 1
    }
done

if [[ ! -x /workspace/.venv_ops_nn_container/bin/python3 ]]; then
    python3 -m venv --system-site-packages /workspace/.venv_ops_nn_container
fi
source /workspace/.venv_ops_nn_container/bin/activate

unset PIP_NO_INDEX PIP_FIND_LINKS

mkdir -p /workspace/output/log /workspace/build_out/index_put_v2
set -o pipefail

if ! command -v dos2unix >/dev/null || ! command -v pigz >/dev/null; then
    apt-get update 2>&1 | tee /workspace/output/log/indexput_fix_system_deps.log
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        dos2unix pigz 2>&1 | tee -a /workspace/output/log/indexput_fix_system_deps.log
fi

python3 -m pip install --index-url "${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}" \
    -r requirements.txt 'scipy==1.14.1' build packaging \
    2>&1 | tee /workspace/output/log/indexput_fix_python_deps.log

# 构建 .run 算子包
bash build.sh --pkg --soc=ascend950 \
    --ops=index_put_v2 --vendor_name=indexput_fix -j16 \
    --cann_3rd_lib_path="$third_party_dir" \
    2>&1 | tee /workspace/output/log/indexput_fix_build.log
cp "build_out/cann-ops-nn-indexput_fix_linux-$(uname -m).run" /workspace/build_out/index_put_v2/
