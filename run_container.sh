#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
host_parent_dir="$(dirname -- "$script_dir")"

WEIGHT_PATH="${WEIGHT_PATH:-}"
WEIGHT_CONTAINER_PATH="/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8"
CONTAINER_NAME="sglang-glm-sota"

if [[ -z "$WEIGHT_PATH" ]]; then
    echo "Error: set WEIGHT_PATH to the host weight directory before starting." >&2
    echo "Example: WEIGHT_PATH=/path/to/weights ./run_container.sh" >&2
    exit 1
fi

if [[ ! -d "$WEIGHT_PATH" ]]; then
    echo "Error: WEIGHT_PATH is not a directory: $WEIGHT_PATH" >&2
    exit 1
fi

# Keep local inference traffic off the download proxy.
proxy_bypass="${no_proxy:-}${no_proxy:+${NO_PROXY:+,}}${NO_PROXY:-}"
export no_proxy="${proxy_bypass:+$proxy_bypass,}127.0.0.1,localhost,::1"
export NO_PROXY="$no_proxy"

state_dir="$(mktemp -d)"
cidfile="$state_dir/container.id"

cleanup_startup() {
    local status=$? id
    trap - EXIT
    trap '' HUP INT TERM
    if (( status != 0 )) && [[ -s "$cidfile" ]]; then
        id="$(cat "$cidfile")"
        # Never remove a pre-existing container on a name conflict.
        if [[ "$id" =~ ^[a-f0-9]{64}$ ]]; then
            echo "Startup failed, removing container $id" >&2
            docker rm -f "$id" || echo "Could not remove container $id" >&2
        fi
    fi
    rm -f "$cidfile"
    rmdir "$state_dir"
    exit "$status"
}
trap cleanup_startup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

docker run --rm -itd --cidfile "$cidfile" \
    --name "$CONTAINER_NAME" \
    --shm-size=32g \
    --privileged=true \
    --net=host \
    --env http_proxy \
    --env https_proxy \
    --env ftp_proxy \
    --env no_proxy \
    --env NO_PROXY \
    --env REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver \
    -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware \
    -v /etc/ascend_install.info:/etc/ascend_install.info \
    -v /root/host:/root/host \
    -v /usr/local/sbin:/usr/local/sbin \
    -v /usr/local/dcmi:/usr/local/dcmi \
    -v /var/log/npu/:/usr/slog \
    -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi \
    -v /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem:/etc/ssl/certs/ca-certificates.crt:ro \
    -v ~/.cache/:/root/.cache/ \
    -v /mnt/output:/mnt/output \
    -v "$WEIGHT_PATH:$WEIGHT_CONTAINER_PATH" \
    -v "$host_parent_dir:/workspace" \
    --entrypoint=bash \
    swr.cn-southwest-2.myhuaweicloud.com/base_image/dockerhub/lmsysorg/sglang:cann9.2.0-950-B063

docker exec -e http_proxy -e https_proxy -e ftp_proxy -e DATA_DIR "$(cat "$cidfile")" bash -lc \
    'PYTHON_BIN=python3 \
     DSL_TARGET=/workspace/dsl-deps \
     MOONCAKE_TARGET=/workspace/mooncake-deps \
     /workspace/script/install/install_whl.sh &&
     /workspace/script/install/install_datasets.sh'
