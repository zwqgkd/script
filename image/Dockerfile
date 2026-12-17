FROM swr.cn-southwest-2.myhuaweicloud.com/base_image/dockerhub/lmsysorg/sglang:cann9.2.0-950-B063 AS builder

ARG SCRIPT_ROOT=script
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

COPY ${SCRIPT_ROOT}/install_whl.sh /workspace/build-inputs/${SCRIPT_ROOT}/install_whl.sh
COPY ${SCRIPT_ROOT}/patch/cannbot-dsl-kda.patch /workspace/build-inputs/${SCRIPT_ROOT}/patch/cannbot-dsl-kda.patch
COPY ${SCRIPT_ROOT}/build/install_index_put_v2.sh ${SCRIPT_ROOT}/build/install_kda.sh ${SCRIPT_ROOT}/build/install_megamoe.sh /workspace/build-inputs/${SCRIPT_ROOT}/build/
COPY build_out/index_put_v2/ /workspace/build_out/index_put_v2/
COPY build_out/kda/ /workspace/build_out/kda/
COPY build_out/megamoe/ /workspace/build_out/megamoe/

RUN WHEEL_SOURCE=online \
    DSL_TARGET=/workspace/dsl-deps \
    MOONCAKE_TARGET=/workspace/mooncake-deps \
    bash "/workspace/build-inputs/${SCRIPT_ROOT}/install_whl.sh" && \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_index_put_v2.sh" && \
    PYTHON_INSTALL_TARGET=/workspace/runtime-python \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_kda.sh" && \
    PYTHON_INSTALL_TARGET=/workspace/runtime-python \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_megamoe.sh"

FROM swr.cn-southwest-2.myhuaweicloud.com/base_image/dockerhub/lmsysorg/sglang:cann9.2.0-950-B063

ARG SCRIPT_ROOT=script
COPY --from=builder /workspace/dsl-deps/ /workspace/dsl-deps/
COPY --from=builder /workspace/mooncake-deps/ /workspace/mooncake-deps/
COPY --from=builder /usr/local/Ascend/cann-9.2.0/opp/vendors/config.ini /usr/local/Ascend/cann-9.2.0/opp/vendors/config.ini
COPY --from=builder /usr/local/Ascend/cann-9.2.0/opp/vendors/indexput_fix_nn/ /usr/local/Ascend/cann-9.2.0/opp/vendors/indexput_fix_nn/
COPY --from=builder /usr/local/Ascend/cann-9.2.0/opp/vendors/flash_kda_transformer/ /usr/local/Ascend/cann-9.2.0/opp/vendors/flash_kda_transformer/
COPY --from=builder /usr/local/Ascend/cann-9.2.0/opp/vendors/megamoe_transformer/ /usr/local/Ascend/cann-9.2.0/opp/vendors/megamoe_transformer/
COPY --from=builder /workspace/runtime-python/ /usr/local/python3.12.15/lib/python3.12/site-packages/
COPY sglang/python/ /workspace/sglang/python/
COPY ${SCRIPT_ROOT}/run_pd.sh ${SCRIPT_ROOT}/env.sh /workspace/script/

WORKDIR /workspace/script
