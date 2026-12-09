WEIGHT_PATH="${WEIGHT_PATH:-}"
WEIGHT_CONTAINER_PATH="/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8"

if [[ -z "$WEIGHT_PATH" ]]; then
    echo "Error: set WEIGHT_PATH to the host weight directory before starting." >&2
    echo "Example: WEIGHT_PATH=/path/to/weights ./run_container.sh" >&2
    exit 1
fi

if [[ ! -d "$WEIGHT_PATH" ]]; then
    echo "Error: WEIGHT_PATH is not a directory: $WEIGHT_PATH" >&2
    exit 1
fi

docker run -itd \
    --name sglang-kda-opt \
    --shm-size=32g \
    --privileged=true \
    --net=host \
    --env ASCEND_USE_FIA=1 \
    -v /usr/local/Ascend/driver:/usr/local/Ascend/driver \
    -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware \
    -v /etc/ascend_install.info:/etc/ascend_install.info \
    -v /root/host:/root/host \
    -v /usr/local/sbin:/usr/local/sbin \
    -v /usr/local/dcmi:/usr/local/dcmi \
    -v /var/log/npu/:/usr/slog \
    -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi \
    -v ~/.cache/:/root/.cache/ \
    -v /home/glm:/home/glm \
    -v "$WEIGHT_PATH:$WEIGHT_CONTAINER_PATH" \
    --entrypoint=bash \
    swr.cn-southwest-2.myhuaweicloud.com/base_image/dockerhub/lmsysorg/sglang:cann9.2.0-950-B063