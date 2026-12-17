#!/usr/bin/env bash
set -e
cd /workspace/ops-transformer
source /usr/local/Ascend/cann/set_env.sh
CACHE="$PWD/third_party"
PKG="$CACHE/pkg"

cmake_ref() {
    local value
    value="$(sed -n "s/^[[:space:]]*set($2[[:space:]]*\\([^)]*\\)).*/\\1/p" "$1" | head -n 1)"
    [[ -n "$value" ]] || { echo "Missing $2 in $1" >&2; exit 1; }
    printf '%s\n' "$value"
}

download() {
    local url="$1" dest="$2" hash="$3"
    mkdir -p "$(dirname "$dest")"
    if [[ -s "$dest" ]] && printf '%s  %s\n' "$hash" "$dest" | sha256sum -c --status; then
        return
    fi
    curl --fail --location --retry 3 --connect-timeout 30 --max-time 600 \
        --output "$dest.part" "$url"
    printf '%s  %s\n' "$hash" "$dest.part" | sha256sum -c
    mv "$dest.part" "$dest"
}

ensure_repo() {
    local name="$1" url="$2" ref="$3" path="$4"
    if ! git -C "$path" rev-parse --git-dir >/dev/null 2>&1; then
        git clone "$url" "$path"
    fi
    if ! git -C "$path" cat-file -e "$ref^{commit}" 2>/dev/null; then
        git -C "$path" fetch --depth 1 origin "$ref"
    fi
    git -C "$path" checkout --detach "$ref"
}

opbase_tag="$(cmake_ref cmake/third_party/opbase.cmake OPBASE_TAG_ID)"
tensor_tag="$(cmake_ref cmake/third_party/ops-tensor.cmake OPTENSOR_TAG_ID)"
[[ "$opbase_tag" == 457c785379dbf4f830f097bcba5be8df030e3b35 ]] || {
    echo "Unexpected opbase ref $opbase_tag; check MegaMoE dependencies" >&2
    exit 1
}

download https://gitcode.com/cann-src-third-party/json/releases/download/v3.11.3/include.zip \
    "$PKG/include.zip" a22461d13119ac5c78f205d3df1db13403e58ce1bb1794edc9313677313f4a9d
download https://gitcode.com/cann-src-third-party/makeself/releases/download/release-2.5.0-patch1.0/makeself-release-2.5.0-patch1.tar.gz \
    "$PKG/makeself-release-2.5.0-patch1.tar.gz" bfa730a5763cdb267904a130e02b2e48e464986909c0733ff1c96495f620369a
download https://gitcode.com/cann-src-third-party/eigen/releases/download/5.0.0-h0.trunk/eigen-5.0.0.tar.gz \
    "$PKG/eigen-5.0.0.tar.gz" 93f7f0462988b934e632a9fba58af55192ffceae38e8f46233f4f62cb1e79370
download https://gitcode.com/cann-src-third-party/protobuf/releases/download/v25.1/protobuf-25.1.tar.gz \
    "$PKG/protobuf-25.1.tar.gz" 9bd87b8280ef720d3240514f884e56a712f2218f0d693b48050c836028940a42
download https://gitcode.com/cann-src-third-party/abseil-cpp/releases/download/20230802.1/abseil-cpp-20230802.1.tar.gz \
    "$PKG/abseil-cpp-20230802.1.tar.gz" 987ce98f02eefbaf930d6e38ab16aa05737234d7afbab2d5c4ea7adbe50c28ed

ensure_repo opbase https://gitcode.com/cann/opbase.git "$opbase_tag" "$CACHE/opbase"
ensure_repo ops-tensor https://gitcode.com/cann/ops-tensor.git "$tensor_tag" "$CACHE/ops-tensor-$tensor_tag"
git -C "$CACHE/ops-tensor-$tensor_tag" submodule update --init --recursive

VENV=/workspace/.venv_ops_trans_container
if [[ ! -x "$VENV/bin/python3" ]]; then
    python3 -m venv --system-site-packages "$VENV"
fi
source "$VENV/bin/activate"

export PYTHONPATH="/workspace/dsl-deps${PYTHONPATH:+:$PYTHONPATH}"
unset PIP_NO_INDEX PIP_FIND_LINKS

third_party_dir=/workspace/ops-transformer/third_party
for required in \
    pkg/include.zip pkg/eigen-5.0.0.tar.gz \
    pkg/abseil-cpp-20230802.1.tar.gz pkg/protobuf-25.1.tar.gz \
    pkg/makeself-release-2.5.0-patch1.tar.gz \
    opbase/pkg_inc/op_common/log/log.h; do
    [[ -s "$third_party_dir/$required" ]] || {
        echo "Missing mega_moe dependency: $third_party_dir/$required" >&2
        echo 'Dependency download did not produce the required file.' >&2
        exit 1
    }
done

[[ -n "$tensor_tag" && -s "$third_party_dir/ops-tensor-$tensor_tag/.git/HEAD" ]] || {
    echo 'Dependency download did not produce the ops-tensor cache.' >&2
    exit 1
}

mkdir -p /workspace/output/log /workspace/build_out/megamoe
set -o pipefail

if ! command -v gawk >/dev/null; then
    apt-get update 2>&1 | tee /workspace/output/log/megamoe_system_deps.log
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        gawk 2>&1 | tee -a /workspace/output/log/megamoe_system_deps.log
fi

python3 -m pip install --index-url "${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}" \
    build packaging setuptools wheel

# This branch packages the complete npu_ops_transformer Python adapter.
(
    cd torch_extension
    python3 -m build --wheel -n
) 2>&1 | tee /workspace/output/log/megamoe_wheel.log
cp torch_extension/dist/npu_ops_transformer-*.whl /workspace/build_out/megamoe/

# Build only the MegaMoE operator package.
bash build.sh --pkg --soc=ascend950 \
    --ops=mega_moe --vendor_name=megamoe -j16 \
    --cann_3rd_lib_path="$third_party_dir" \
    2>&1 | tee /workspace/output/log/megamoe_build.log
cp "build_out/cann-ops-transformer-megamoe_linux-$(uname -m).run" /workspace/build_out/megamoe/
