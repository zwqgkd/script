set -e
cd /workspace/ops-transformer
source /usr/local/Ascend/cann/set_env.sh
source /workspace/.venv_ops_trans/bin/activate

export PYTHONPATH="/workspace/dsl-deps${PYTHONPATH:+:$PYTHONPATH}"
export PIP_NO_INDEX=1
export PIP_FIND_LINKS="$PWD/third_party/wheels"

mkdir -p /workspace/output/log
set -o pipefail

# This branch packages the complete npu_ops_transformer Python adapter.
(
    cd torch_extension
    python3 -m build --wheel -n
) 2>&1 | tee /workspace/output/log/megamoe_wheel.log

# Build only the MegaMoE operator package.
bash build.sh --pkg --soc=ascend950 \
    --ops=mega_moe --vendor_name=megamoe -j16 \
    2>&1 | tee /workspace/output/log/megamoe_build.log
