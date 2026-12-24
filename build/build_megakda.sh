#!/usr/bin/env bash
set -e

cd "${OPS_TRANSFORMER_ROOT:-/workspace/ops-transformer}"
source /usr/local/Ascend/cann/set_env.sh

VENV=/workspace/.venv_megakda
if [[ ! -x "$VENV/bin/python3" ]]; then
    python3 -m venv --system-site-packages "$VENV"
fi
source "$VENV/bin/activate"

out=/workspace/build_out/megakda
mkdir -p "$out"

bash build.sh --torch_extension --experimental \
    --ops=mega_recurrent_kda --vendor_name=mega_recurrent_kda
cp build_out/cann_ops_transformer_mega_recurrent_kda-1.0.0-py3-none-any.whl "$out/"

# CANN CMake 优先使用 third_party 下的本地源码包。
download_archive() (
    local archive="third_party/$1" sha256="$2" url="$3" tmp
    if [[ ! -f "$archive" ]] ||
        ! printf '%s  %s\n' "$sha256" "$archive" | sha256sum --check --status; then
        mkdir -p third_party
        tmp=$(mktemp "${archive}.XXXXXX")
        trap 'rm -f -- "$tmp"' EXIT
        curl -fsSL --connect-timeout 10 --max-time 120 -o "$tmp" "$url"
        printf '%s  %s\n' "$sha256" "$tmp" | sha256sum --check
        mv -f -- "$tmp" "$archive"
    fi
)
download_archive json-3.12.0.tar.gz \
    4b92eb0c06d10683f7447ce9406cb97cd4b453be18d7279320f7b2f025c10187 \
    https://cann-3rd.obs.cn-north-4.myhuaweicloud.com/json/json-3.12.0.tar.gz
download_archive abseil-cpp-20230802.1.tar.gz \
    987ce98f02eefbaf930d6e38ab16aa05737234d7afbab2d5c4ea7adbe50c28ed \
    https://cann-3rd.obs.cn-north-4.myhuaweicloud.com/abseil-cpp/abseil-cpp-20230802.1.tar.gz

bash build.sh --pkg --experimental --soc=ascend950 \
    --ops=mega_recurrent_kda --vendor_name=mega_recurrent_kda -j8
cp "build_out/cann-ops-transformer-mega_recurrent_kda_linux-$(uname -m).run" "$out/"

if [[ -d experimental/attention/commit_recurrent_kda ]]; then
    bash build.sh --torch_extension --experimental \
        --ops=commit_recurrent_kda --vendor_name=commit_recurrent_kda
    cp build_out/cann_ops_transformer_commit_recurrent_kda-1.0.0-py3-none-any.whl "$out/"
fi
