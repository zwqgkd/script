#!/usr/bin/env bash
set -euo pipefail

weight_path="${WEIGHT_PATH:-}"
if [[ -z "$weight_path" || ! -d "$weight_path" ]]; then
    echo "Set WEIGHT_PATH to an existing model weight directory." >&2
    echo "Example: WEIGHT_PATH=/path/to/weights bash image/run.sh" >&2
    exit 1
fi
weight_path="$(cd -- "$weight_path" && pwd -P)"

case "$(uname -m)" in
    x86_64|amd64) image_arch=amd64 ;;
    aarch64|arm64) image_arch=arm64 ;;
    *) echo "Unsupported host architecture: $(uname -m)" >&2; exit 1 ;;
esac

image_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
image_version="${IMAGE_VERSION:-$(<"$image_dir/VERSION")}"
image_tag="${IMAGE_TAG:-sglang-glm:${image_version}-$image_arch}"
container_name="${CONTAINER_NAME:-sglang-runtime}"

docker run -d \
    --name "$container_name" \
    --shm-size=32g \
    --privileged=true \
    --net=host \
    --env ASCEND_USE_FIA=1 \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver \
    -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware \
    -v /etc/ascend_install.info:/etc/ascend_install.info \
    -v /usr/local/dcmi:/usr/local/dcmi \
    -v /var/log/npu/:/usr/slog \
    -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi \
    -v "$weight_path:/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8" \
    "$image_tag" sleep infinity

echo "Enter: docker exec -it $container_name bash"
echo "Start service inside: bash /workspace/script/run_pd.sh [prefill|decode|router]"
