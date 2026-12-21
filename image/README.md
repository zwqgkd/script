# Runtime image

The development container builds the custom operators in their source repositories. This image build installs those existing outputs and downloads the pinned DSL and Mooncake wheels during `docker build`; it does not compile operators or use `docker commit`. You do not need an `ops_pkg/`, `whl_arm/`, or `whl_x86/` directory for the image build. The base image tag provides both `amd64` and `arm64` variants.

On the host that runs Docker, arrange these paths under one directory:

```text
workspace/
  script/ or ottScript/      # this repository; the build script detects its name
  sglang/                    # complete SGLang repository
  data/                      # gsm8k/ and gpqa_diamond/
  build_out/
    index_put_v2/
      cann-ops-nn-indexput_fix_linux-<machine>.run
    kda/
      cann-ops-transformer-flash_kda_linux-<machine>.run
      cann_ops_transformer_flash_kda-*.whl
    megamoe/
      cann-ops-transformer-megamoe_linux-<machine>.run
      npu_ops_transformer-*.whl
```

`<machine>` is the output of `uname -m`. The listed packages are required for installation. Additional files and subdirectories in `build_out/` are preserved. Keep one matching wheel per operator. The builder installs the packages from the same subdirectories under `/workspace/build_out/`.

The DSL patch is included in this repository at `script/patch/cannbot-dsl-kda.patch` (or `ottScript/patch/cannbot-dsl-kda.patch`).

Then run:

```bash
cd workspace
bash script/image/build.sh          # or: bash ottScript/image/build.sh
```

The build script reads `image/VERSION` and appends the host architecture by default. Set `IMAGE_VERSION` to override the build version or `IMAGE_TAG` to specify the full image reference. Pass the resulting image reference to the standalone launcher.

```bash
export IMAGE_TAG=sglang-glm:v1.0.1-arm64
bash script/image/build.sh
WEIGHT_PATH=/path/to/weights bash script/run_image.sh
```

Set `WORKSPACE_DIR` to use another workspace. `TARGET_PLATFORM` may be set to the matching host platform; this Docker 18.09 build does not support cross-architecture builds. The script directory may be named `script` or `ottScript`. Operator `.run` files for the host architecture are required. The build host must be able to reach the Python package index; `install/install_whl.sh` defaults to the Tsinghua PyPI mirror. The build script passes proxy environment variables to `docker build` when set.

For Docker 18.09, `build.sh` stages the Dockerfile and four complete directories in a temporary build context. The final image includes the installed dependencies and operators plus `/workspace/sglang/`, `/workspace/script/`, `/workspace/build_out/` and `/workspace/data/`. Both host script directory names map to `/workspace/script/`. Hidden files, Git metadata and untracked files are included. Check these directories for credentials before sharing the image.

`install/install_whl.sh` downloads pinned wheel versions by default, including when `run_container.sh` starts the development container. Online installation uses the container Python to install `evalscope[perf]==1.15.1` for `profiling/run_benchmark.sh`. The final image checks `evalscope perf --help` during the build. No virtual environment activation is needed. Set `WHEEL_SOURCE=offline` to install only DSL and Mooncake from the local wheel directories.
The image's default command starts `pure-prefill`. To keep an already-built image running without starting the service, use `run_image.sh`. It mounts the NPU driver and model weights, then overrides the image command with `sleep infinity`. It does not mount the host workspace over `/workspace`.

```bash
WEIGHT_PATH=/path/to/weights bash script/run_image.sh sglang-glm:v1.0.0-arm64
docker exec -it sglang-glm bash
bash /workspace/script/run_pd.sh pure-prefill
```

Use `bash ottScript/run_image.sh` if this repository is named `ottScript`. You can also copy `run_image.sh` to any directory. Supply the image reference as the first argument or set `IMAGE_TAG`. The argument takes precedence. Set `CONTAINER_NAME` to change the container name.
