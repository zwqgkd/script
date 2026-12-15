FROM swr.cn-southwest-2.myhuaweicloud.com/base_image/dockerhub/lmsysorg/sglang:cann9.2.0-950-B063 AS builder

ARG SCRIPT_ROOT=script
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

COPY ${SCRIPT_ROOT}/install_whl.sh /workspace/build-inputs/${SCRIPT_ROOT}/install_whl.sh
COPY ${SCRIPT_ROOT}/patch/cannbot-dsl-kda.patch /workspace/build-inputs/${SCRIPT_ROOT}/patch/cannbot-dsl-kda.patch
COPY ${SCRIPT_ROOT}/build/install_index_put_v2.sh ${SCRIPT_ROOT}/build/install_kda.sh ${SCRIPT_ROOT}/build/install_megamoe.sh /workspace/build-inputs/${SCRIPT_ROOT}/build/
COPY ops-nn/build_out/cann-ops-nn-indexput_fix_linux-*.run /workspace/build-inputs/ops-nn/build_out/
COPY ops-transformer-kda/build_out/cann-ops-transformer-flash_kda_linux-*.run ops-transformer-kda/build_out/cann_ops_transformer_flash_kda-*.whl /workspace/build-inputs/ops-transformer-kda/build_out/
COPY ops-transformer/build_out/cann-ops-transformer-megamoe_linux-*.run /workspace/build-inputs/ops-transformer/build_out/
COPY ops-transformer/torch_extension/dist/npu_ops_transformer-*.whl /workspace/build-inputs/ops-transformer/torch_extension/dist/

RUN WHEEL_SOURCE=online \
    DSL_TARGET=/workspace/dsl-deps \
    MOONCAKE_TARGET=/workspace/mooncake-deps \
    bash "/workspace/build-inputs/${SCRIPT_ROOT}/install_whl.sh" && \
    OPS_NN_ROOT=/workspace/build-inputs/ops-nn \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_index_put_v2.sh" && \
    OPS_TRANSFORMER_ROOT=/workspace/build-inputs/ops-transformer-kda \
    PYTHON_INSTALL_TARGET=/workspace/runtime-python \
    bash -e "/workspace/build-inputs/${SCRIPT_ROOT}/build/install_kda.sh" && \
    OPS_TRANSFORMER_ROOT=/workspace/build-inputs/ops-transformer \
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
CMD ["bash", "run_pd.sh", "pure-prefill"]
