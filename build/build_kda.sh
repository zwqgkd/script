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

mkdir -p /workspace/output/log
set -o pipefail

# 构建 Python wheel
bash build.sh --torch_extension \
    --ops=flash_kda --vendor_name=flash_kda \
    2>&1 | tee /workspace/output/log/flash_kda_wheel.log

# 构建 .run 算子包
bash build.sh --pkg --soc=ascend950 \
    --ops=flash_kda --vendor_name=flash_kda -j16 \
    2>&1 | tee /workspace/output/log/flash_kda_build.log
