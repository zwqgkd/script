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
    -v /home/glm-kda:/home/glm \
    -v /mnt:/mnt \
    --entrypoint=bash \
    swr.cn-southwest-2.myhuaweicloud.com/base_image/dockerhub/lmsysorg/sglang:cann9.2.0-950-B063