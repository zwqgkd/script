#!/usr/bin/env bash
set -e
cd "${OPS_TRANSFORMER_ROOT:-/workspace/ops-transformer}"
source /usr/local/Ascend/cann/set_env.sh
third_party_dir="$PWD/third_party"
upstream="$PWD/scripts/download_3rd_party.sh"
[[ -f "$upstream" ]] || { echo "Missing $upstream; check out the KDA branch first." >&2; exit 1; }
bash "$upstream" --cann_3rd_lib_path="$third_party_dir"

VENV=/workspace/.venv_ops_trans_container
if [[ ! -x "$VENV/bin/python3" ]]; then
    python3 -m venv --system-site-packages "$VENV"
fi
source "$VENV/bin/activate"

export PYTHONPATH="/workspace/dsl-deps${PYTHONPATH:+:$PYTHONPATH}"
unset PIP_NO_INDEX PIP_FIND_LINKS

python3 -m pip install --index-url "${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}" \
    'setuptools>=40.8.0' wheel build packaging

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
        echo 'Dependency download did not produce the required file.' >&2
        exit 1
    }
done

mkdir -p /workspace/output/log /workspace/build_out/kda
set -o pipefail

# 构建 Python wheel
bash build.sh --torch_extension \
    --ops=flash_kda --vendor_name=flash_kda \
    2>&1 | tee /workspace/output/log/flash_kda_wheel.log
cp build_out/cann_ops_transformer_flash_kda-*.whl /workspace/build_out/kda/

# 构建 .run 算子包
bash build.sh --pkg --soc=ascend950 \
    --ops=flash_kda --vendor_name=flash_kda -j16 \
    --cann_3rd_lib_path="$third_party_dir" \
    2>&1 | tee /workspace/output/log/flash_kda_build.log
cp "build_out/cann-ops-transformer-flash_kda_linux-$(uname -m).run" /workspace/build_out/kda/
