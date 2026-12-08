# 先运行 Benchmark，再按时间采集 Profile

两个脚本独立运行。先让 EvalScope 完成初始化并持续发请求，再触发 profiler，避开客户端加载依赖、tokenizer 和生成数据时的空闲采集。`start_profile.sh` 等待指定时长后调用 `/stop_profile`。

在仓库根目录打开两个终端：

```bash
# 终端 1：默认单并发，1000 个请求，65% 共享 Prefix，输出 10 tokens。
bash eval/step_profile/benchmark.sh

# 终端 2：等终端 1 已经开始实际推理、负载稳定后，采集 5 秒。
PROFILE_SECONDS=5 bash eval/step_profile/start_profile.sh
```

`benchmark.sh` 前台运行，不控制 profiler，也不清缓存。前 5 条请求预热后继续发正式请求；默认输入总长 26500，按 page size 128 对齐的 Prefix 为 17280、Suffix 为 9220。共享 Prefix 随流量预热，真实缓存复用需检查服务端 `cached_tokens`。`REQUEST_NUM`、`PARALLEL`、`RATE`、`TOTAL_INPUT_LEN`、`OUTPUT_LEN`、`TARGET_PREFIX_PERCENT` 等参数可通过环境变量覆盖，`--help` 显示默认值。`RATE` 默认 `-1`（不限速），例如 `RATE=2.5 bash eval/step_profile/benchmark.sh` 表示目标到达速率 2.5 req/s；实际完成速率仍受 `PARALLEL` 和服务端处理速度限制。

纯 P 示例（已启动 `bash run_pd.sh pure-prefill`）：

```bash
# 终端 1：纯 P 固定输出 1 token，保持请求数量足够大。
PROFILE_MODE=prefill bash eval/step_profile/benchmark.sh

# 终端 2：连接同一服务；自动在名称后添加 _mtp 或 _no_mtp。
PROFILE_NAME=pure_prefill PROFILE_SECONDS=5 bash eval/step_profile/start_profile.sh
```

纯 D 示例（已启动 `bash run_pd.sh pure-decode`，decode + fake）：

```bash
# 终端 1：fake bootstrap 注入请求，跳过真实 Prefill，默认输出 10 tokens。
PROFILE_MODE=decode SERVER_BASE=http://127.0.0.1:30002 \
bash eval/step_profile/benchmark.sh

# 终端 2：连接同一 Decode Worker。
PROFILE_NAME=pure_decode SERVER_BASE=http://127.0.0.1:30002 PROFILE_SECONDS=5 \
bash eval/step_profile/start_profile.sh
```

fake D 中的 65% 表示共享前缀输入结构，不代表真实缓存命中，Decode 上下文仍为完整输入长度。普通单服务和纯 P 做共享 Prefix 测试时，服务需要启用 Radix Cache。

真实 PD 分离时，benchmark 访问 Router，profiler 访问要分析的 Worker：

```bash
# 终端 1：持续向 Router 发请求；tokenizer 路径按 PD Worker 的权重目录调整。
PROFILE_MODE=single SERVER_BASE=http://127.0.0.1:8000 \
TOKENIZER_PATH=/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8 \
bash eval/step_profile/benchmark.sh

# 终端 2：采 Prefill Worker；采 Decode 时把地址改为 :30002、名称改为 pd_decode。
PROFILE_NAME=pd_prefill SERVER_BASE=http://127.0.0.1:30000 PROFILE_SECONDS=5 \
bash eval/step_profile/start_profile.sh
```

`start_profile.sh` 不区分 P、D 或单服务，只向 `SERVER_BASE` 指定的 Worker 发管理请求。采两侧时，分别对 Prefill 和 Decode Worker 执行一次。

`start_profile.sh` 先查询目标 Worker 的 `/server_info`，核对服务配置并读取实际 MTP 状态；随后调用 `/start_profile`，等待 `PROFILE_SECONDS` 秒（默认 2 秒），再调用 `/stop_profile`。请求体不设置 `num_steps`。脚本中断或采集中报错时也会尝试停止 profiler。时间窗口内会采集该 Worker 上的所有活动；纯 P 请使用 `PROFILE_MODE=prefill` 的 benchmark，确保输出 1 token，并避免其他客户端同时向该 Worker 发 Decode 请求。固定时间窗口不能保证恰好覆盖一条请求的完整 Prefill：若采集开始时请求已经在运行，或窗口结束时请求尚未完成，trace 可能只含部分过程。

trace 默认由服务端写入 `/mnt/glm/output/step_profile/` 下的独立目录，可用 `PROFILE_ROOT` 指定服务端可写的绝对路径；客户端无需访问该目录。默认名称取服务端模型名和服务模式（`single`、`pd_prefill`、`pure_decode` 或 `pd_decode`）；普通单服务无法仅凭服务配置区分纯 P 与其他流量，纯 P 请设 `PROFILE_NAME=pure_prefill`。脚本根据服务端实际配置自动附加 `_mtp`、`_no_mtp`、`_mtp_unknown` 或其他推测算法标记，再附加采集秒数、时间和进程号。`PROFILE_NAME` 只指定场景名，无需手工写 MTP 后缀。`/stop_profile` 返回后仍应以服务端日志和输出文件确认 trace 已导出。`START_TIMEOUT` 和 `STOP_TIMEOUT` 均默认 1800 秒。
