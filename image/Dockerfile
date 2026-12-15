# syntax=docker/dockerfile:1.7

FROM swr.cn-southwest-2.myhuaweicloud.com/base_image/dockerhub/lmsysorg/sglang:cann9.2.0-950-B063

ARG SCRIPT_ROOT=script
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# BuildKit mounts the installers and their inputs for these RUN steps. They are
# available during the build but are not copied into the runtime image.
RUN --mount=type=bind,source=.,target=/workspace/build-inputs,readonly \
    WHEEL_SOURCE=online \
    DSL_TARGET=/workspace/dsl-deps \
    MOONCAKE_TARGET=/workspace/mooncake-deps \
    bash "/workspace/build-inputs/${SCRIPT_ROOT}/install_whl.sh" && \
    OPS_NN_ROOT=/workspace/build-inputs/ops-nn \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_index_put_v2.sh" && \
    OPS_TRANSFORMER_ROOT=/workspace/build-inputs/ops-transformer \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_kda.sh" && \
    OPS_TRANSFORMER_ROOT=/workspace/build-inputs/ops-transformer \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_megamoe.sh"

COPY sglang/python/ /workspace/sglang/python/
COPY ${SCRIPT_ROOT}/run_pd.sh ${SCRIPT_ROOT}/env.sh /workspace/script/

WORKDIR /workspace/script
CMD ["bash", "run_pd.sh", "pure-prefill"]
