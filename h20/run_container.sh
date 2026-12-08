IMAGE='lmsysorg/sglang:v0.5.21'

docker run -itd \
  --name sglang-glm53-flash-h20 \
  --privileged=true \
  --net=host \
  --gpus all \
  --ulimit memlock=-1 \
  --ipc=host \
  --cap-add SYS_NICE \
  -v /mnt:/mnt \
  -v /data:/data \
  -v /home/:/home/ \
  -v /root/host:/root/host \
  --entrypoint=bash \
  "$IMAGE"
docker exec -it sglang-glm53-flash-h20 bash