# Runtime image

The development container builds the custom operators in their source repositories. This image build installs those existing outputs and downloads the pinned DSL and Mooncake wheels during `docker build`; it does not compile operators or use `docker commit`. You do not need an `ops_pkg/`, `whl_arm/`, or `whl_x86/` directory for the image build. The base image tag provides both `amd64` and `arm64` variants.

On the host that runs Docker, arrange these paths under one directory:

```text
workspace/
  script/ or ottScript/      # this repository; the build script detects its name
  sglang/python/             # the tested SGLang source
  ops-nn/build_out/          # index_put_v2 .run package
  ops-transformer-kda/build_out/  # Flash KDA .run and .whl
  ops-transformer/build_out/      # MegaMoE .run package
  ops-transformer/torch_extension/dist/  # MegaMoE .whl
```

The DSL patch is included in this repository at `script/patch/cannbot-dsl-kda.patch` (or `ottScript/patch/cannbot-dsl-kda.patch`).

Then run:

```bash
cd workspace
bash script/image/build.sh          # or: bash ottScript/image/build.sh
```

The build script uses the host architecture by default and tags the result `sglang-kda-runtime:amd64` or `sglang-kda-runtime:arm64`. Set `TARGET_PLATFORM=linux/amd64` or `TARGET_PLATFORM=linux/arm64` to choose explicitly; the tag follows the target architecture. Cross-architecture builds require a Docker builder that can run that architecture. Set `IMAGE_TAG` to choose another tag, or `WORKSPACE_DIR` to use another workspace. The script directory may be named `script` or `ottScript`. Operator `.run` files for the target architecture are required. The build host must be able to reach the Python package index; `install_whl.sh` defaults to the Tsinghua PyPI mirror and accepts `PIP_INDEX_URL` when run directly.

The Dockerfile mounts the filtered build context once in a single `RUN`, then runs `install_whl.sh` and the existing `build/install_*.sh` scripts in order. `install_whl.sh` now downloads pinned wheel versions by default, including when `run_container.sh` starts the development container. Set `WHEEL_SOURCE=offline` when calling it directly to use the old wheel directories. The operator installer scripts accept optional repository root variables for this build and keep their original paths as defaults. The final image contains the installed operators, `sglang/python`, `/workspace/dsl-deps`, `/workspace/mooncake-deps`, and only `run_pd.sh` and `env.sh` under `/workspace/script`.

The default command starts `pure-prefill`. Run the image with the same NPU driver and device mounts used by the development container, and mount model weights at `/mnt/weight/GLM-5.3-Flash-w8a8-mxfp8`. Do not mount the host workspace over `/workspace` when using this image.
