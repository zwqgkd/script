# 算子构建与安装

先用 `run_container.sh` 启动开发容器。宿主机设置的 `http_proxy`、`https_proxy` 和 `ftp_proxy` 会传入容器。每个算子只需在容器内执行两步：`build_*.sh` 下载依赖并编译，`install_*.sh` 安装生成的包。

```bash
# index_put_v2
bash /workspace/script/build/build_index_put_v2.sh
bash /workspace/script/build/install_index_put_v2.sh

# Flash KDA：构建时可指定源码仓
OPS_TRANSFORMER_ROOT=/workspace/ops-transformer-kda bash /workspace/script/build/build_kda.sh
bash /workspace/script/build/install_kda.sh

# MegaMoE
bash /workspace/script/build/build_megamoe.sh
bash /workspace/script/build/install_megamoe.sh
```

各 `build_*.sh` 自行下载 CANN 构建需要的源码包和固定版本仓库，缓存到算子仓；Python 包和系统包直接在线安装。下次构建会复用已下载的源码包。新启动的开发容器会继承代理；对已运行的旧容器执行构建命令时，可用 `docker exec -e http_proxy -e https_proxy -e ftp_proxy ...` 传入代理。

构建脚本将安装包复制到各自的算子目录，安装脚本从对应目录读取。构建和安装日志保存在 `/workspace/output/log/`。

| 算子 | 目录 | 安装包 |
| --- | --- | --- |
| IndexPutV2 | `/workspace/build_out/index_put_v2/` | .run |
| Flash KDA | `/workspace/build_out/kda/` | .run 和 .whl |
| MegaMoE | `/workspace/build_out/megamoe/` | .run 和 .whl |
