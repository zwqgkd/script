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

if ! command -v gawk >/dev/null; then
    arch="$(dpkg --print-architecture)"
    dpkg -i "third_party/debs/libsigsegv2_2.13-1ubuntu3_$arch.deb"
    dpkg -i "third_party/debs/gawk_5.1.0-1ubuntu0.2_$arch.deb"
fi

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
