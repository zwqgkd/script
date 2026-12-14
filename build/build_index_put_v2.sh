set -e
cd /workspace/ops-nn
source /usr/local/Ascend/cann/set_env.sh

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
    --cann_3rd_lib_path=scripts/tools/cann_3rd_lib_path_download \
    2>&1 | tee /workspace/output/log/indexput_fix_build.log
