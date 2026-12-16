# Step Profile

两个脚本独立运行：先用 `benchmark.sh` 持续发请求，再在另一个终端运行 `start_profile.sh` 采集 Worker。脚本不区分运行模式；通过 `SERVER_BASE` 指定目标地址，通过 `OUTPUT_LEN` 和 `EXTRA_ARGS` 设置请求。

纯 Prefill（`bash run_pd.sh pure-prefill`）：

```bash
# 终端 1：默认连接 :30000，每次输出 1 token
bash eval/step_profile/benchmark.sh

# 终端 2：等请求开始后采集 1 秒
PROFILE_SECONDS=1 bash eval/step_profile/start_profile.sh
```

纯 Decode（`bash run_pd.sh pure-decode`）需要 fake bootstrap 字段：

```bash
SERVER_BASE=http://127.0.0.1:30002 OUTPUT_LEN=10 \
EXTRA_ARGS='{"bootstrap_host":"2.2.2.2","bootstrap_room":0,"ignore_eos":true}' \
bash eval/step_profile/benchmark.sh

SERVER_BASE=http://127.0.0.1:30002 PROFILE_SECONDS=0.5 \
bash eval/step_profile/start_profile.sh
```

真实 PD 分离时，请求发给 Router，采集连接要分析的 Worker：

```bash
SERVER_BASE=http://127.0.0.1:8003 OUTPUT_LEN=10 \
bash eval/step_profile/benchmark.sh

# Prefill Worker；采 Decode 时改为 :30002
SERVER_BASE=http://127.0.0.1:30000 PROFILE_SECONDS=1 \
bash eval/step_profile/start_profile.sh
```

Benchmark 默认发送 1000 个单并发请求，另有 5 个预热请求。默认输入总长 26500 tokens，65% 作为按 128 tokens 对齐的共享 Prefix；`RATE=-1` 表示不限速。可通过 `REQUEST_NUM`、`PARALLEL`、`RATE`、`TOTAL_INPUT_LEN`、`OUTPUT_LEN`、`TARGET_PREFIX_PERCENT` 调整负载。纯 Decode 的共享 Prefix 不代表真实缓存命中。

采集默认持续 2 秒。`start_profile.sh` 从 Worker 的 `/server_info` 读取模型名和 MTP 配置，调用 `/start_profile`，等待 `PROFILE_SECONDS`，再调用 `/stop_profile`。trace 默认写入 Worker 的 `/mnt/output/step_profile/`，可用 `PROFILE_ROOT` 指定其他绝对路径。`PROFILE_NAME` 可设置目录名前缀；脚本会自动附加 MTP 标记、采集秒数和时间。两个脚本都支持 `--help` 查看全部设置。
