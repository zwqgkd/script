# Runtime image

The development container builds the custom operators in their source repositories. This image build installs those existing outputs and downloads the pinned DSL and Mooncake wheels during `docker build`; it does not compile operators or use `docker commit`. You do not need an `ops_pkg/`, `whl_arm/`, or `whl_x86/` directory for the image build. The base image tag provides both `amd64` and `arm64` variants.

On the host that runs Docker, arrange these paths under one directory:

```text
workspace/
  script/ or ottScript/      # this repository; the build script detects its name
  sglang/python/             # the tested SGLang source
  ops-nn/build_out/          # index_put_v2 .run package
  ops-transformer/build_out/      # Flash KDA and MegaMoE .run packages; Flash KDA .whl
  ops-transformer/torch_extension/dist/  # MegaMoE .whl
```

The DSL patch is included in this repository at `script/patch/cannbot-dsl-kda.patch` (or `ottScript/patch/cannbot-dsl-kda.patch`).

Then run:

```bash
cd workspace
bash script/image/build.sh          # or: bash ottScript/image/build.sh
```

The build script uses the host architecture and tags the result `sglang-kda-runtime:amd64` or `sglang-kda-runtime:arm64`. Set `IMAGE_TAG` to choose another tag or `WORKSPACE_DIR` to use another workspace. `TARGET_PLATFORM` may be set to the matching host platform; this Docker 18.09 build does not support cross-architecture builds. The script directory may be named `script` or `ottScript`. Operator `.run` files for the host architecture are required. The build host must be able to reach the Python package index; `install_whl.sh` defaults to the Tsinghua PyPI mirror. The build script passes proxy environment variables to `docker build` when set.

For Docker 18.09, `build.sh` creates a temporary build context containing only the Dockerfile, selected scripts, patch, SGLang Python source, and operator build outputs. The Dockerfile uses ordinary `COPY` and a builder stage to install the dependencies and operators. The final stage copies their installed results, `sglang/python`, and only `run_pd.sh` and `env.sh` under `/workspace/script`. `install_whl.sh` downloads pinned wheel versions by default, including when `run_container.sh` starts the development container. Set `WHEEL_SOURCE=offline` when calling it directly to use the old wheel directories. The operator installer scripts accept optional repository root variables for this build and keep their original paths as defaults.

The image's default command starts `pure-prefill`. To keep an already-built image running without starting the service, use `run.sh`. It mounts the NPU driver and model weights, then overrides the image command with `sleep infinity`. It does not mount the host workspace over `/workspace`.

```bash
WEIGHT_PATH=/path/to/weights bash script/image/run.sh
docker exec -it sglang-runtime bash
bash /workspace/script/run_pd.sh pure-prefill
```

Use `bash ottScript/image/run.sh` if this repository is named `ottScript`. The default image tag follows the host architecture; set `IMAGE_TAG` if you built it under another name. Set `CONTAINER_NAME` to change the container name.
