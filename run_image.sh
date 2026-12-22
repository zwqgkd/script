#!/usr/bin/env bash
set -euo pipefail

image_tag="${1:-${IMAGE_TAG:-}}"
if [[ $# -gt 1 || -z "$image_tag" || "$image_tag" == -* ]]; then
    echo "Usage: WEIGHT_PATH=/path/to/weights bash run_image.sh IMAGE[:TAG]" >&2
    echo "You can also set IMAGE_TAG instead of passing an argument." >&2
    exit 2
fi

weight_path="${WEIGHT_PATH:-}"
if [[ -z "$weight_path" || ! -d "$weight_path" ]]; then
    echo "Set WEIGHT_PATH to an existing model weight directory." >&2
    echo "Example: WEIGHT_PATH=/path/to/weights bash run_image.sh sglang-glm:v1.0.0-arm64" >&2
    exit 1
fi
weight_path="$(cd -- "$weight_path" && pwd -P)"

container_name="${CONTAINER_NAME:-sglang-glm}"

output_dir="${OUTPUT_DIR:-/mnt/output}"
mkdir -p -- "$output_dir"
output_dir="$(cd -- "$output_dir" && pwd -P)"

proxy_args=()
for proxy_var in http_proxy https_proxy all_proxy no_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY; do
    if [[ -v $proxy_var ]]; then
        proxy_args+=(--env "$proxy_var")
    fi
done

proxy_ca_cert="${PROXY_CA_CERT:-}"
ca_args=()
startup=(sleep infinity)
if [[ -n "$proxy_ca_cert" ]]; then
    if [[ ! -f "$proxy_ca_cert" || ! -r "$proxy_ca_cert" ]]; then
        echo "PROXY_CA_CERT must point to a readable PEM certificate file." >&2
        exit 1
    fi
    proxy_ca_cert="$(realpath -- "$proxy_ca_cert")"
    ca_args=(-v "$proxy_ca_cert:/usr/local/share/ca-certificates/sglang-proxy-ca.crt:ro")
    startup=(bash -ec 'update-ca-certificates && exec sleep infinity')
fi

docker run -d \
    --name "$container_name" \
    --shm-size=32g \
    --privileged=true \
    --net=host \
    "${proxy_args[@]}" \
    "${ca_args[@]}" \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver \
    -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware \
    -v /etc/ascend_install.info:/etc/ascend_install.info \
    -v /usr/local/dcmi:/usr/local/dcmi \
    -v /var/log/npu/:/usr/slog \
    -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi \
    -v "$output_dir:/mnt/output" \
    -v "$weight_path:/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8" \
    "$image_tag" "${startup[@]}"

echo "Enter: docker exec -it $container_name bash"
echo "Start service inside: bash /workspace/script/run_pd.sh [prefill|decode|mixed|pure-prefill|pure-decode|router]"
