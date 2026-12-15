#!/usr/bin/env bash
set -euo pipefail

image_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
workspace_dir="${WORKSPACE_DIR:-$(cd -- "$image_dir/../.." && pwd -P)}"
script_root="${SCRIPT_ROOT:-$(basename -- "$(dirname -- "$image_dir")")}"
target_platform="${TARGET_PLATFORM:-}"

case "$script_root" in
    script|ottScript) ;;
    *) printf 'SCRIPT_ROOT must be script or ottScript: %s\n' "$script_root" >&2; exit 1 ;;
esac

if [[ -z "$target_platform" ]]; then
    case "$(uname -m)" in
        x86_64) target_platform=linux/amd64 ;;
        aarch64|arm64) target_platform=linux/arm64 ;;
        *) printf 'Unsupported host architecture: %s\n' "$(uname -m)" >&2; exit 1 ;;
    esac
fi

case "$target_platform" in
    linux/amd64)
        pkg_arch=x86_64
        wheel_dir=whl_x86
        mooncake_version=0.3.11
        image_arch=amd64
        ;;
    linux/arm64)
        pkg_arch=aarch64
        wheel_dir=whl_arm
        mooncake_version=0.3.13
        image_arch=arm64
        ;;
    *) printf 'Unsupported TARGET_PLATFORM: %s\n' "$target_platform" >&2; exit 1 ;;
esac

image_tag="${IMAGE_TAG:-sglang-kda-runtime:$image_arch}"

for path in \
    "$script_root/run_pd.sh" \
    "$script_root/env.sh" \
    "$script_root/install_whl.sh" \
    "$script_root/build/install_index_put_v2.sh" \
    "$script_root/build/install_kda.sh" \
    "$script_root/build/install_megamoe.sh" \
    sglang/python \
    ops-nn/build_out \
    ops-transformer-kda/build_out \
    ops-transformer/build_out \
    ops-transformer/torch_extension/dist \
    "$wheel_dir" \
    cannbot-dsl-kda.patch \
    "ops-nn/build_out/cann-ops-nn-indexput_fix_linux-$pkg_arch.run" \
    "ops-transformer-kda/build_out/cann-ops-transformer-flash_kda_linux-$pkg_arch.run" \
    "ops-transformer/build_out/cann-ops-transformer-megamoe_linux-$pkg_arch.run"; do
    if [[ ! -e "$workspace_dir/$path" ]]; then
        printf 'Missing build input: %s\n' "$workspace_dir/$path" >&2
        exit 1
    fi
done

require_one_wheel() {
    local pattern="$1"
    local -a matches=()
    shopt -s nullglob
    matches=("$workspace_dir"/$pattern)
    shopt -u nullglob
    if (( ${#matches[@]} != 1 )); then
        printf 'Expected one wheel matching %s/%s, found %d\n' \
            "$workspace_dir" "$pattern" "${#matches[@]}" >&2
        exit 1
    fi
}

require_one_wheel 'ops-transformer-kda/build_out/cann_ops_transformer_flash_kda-*.whl'
require_one_wheel 'ops-transformer/torch_extension/dist/npu_ops_transformer-*.whl'
require_one_wheel "$wheel_dir/cannbot_dsl-0.8.5-*.whl"
require_one_wheel "$wheel_dir/mooncake_transfer_engine_non_cuda-$mooncake_version-*.whl"

printf 'Building %s for %s from %s\n' "$image_tag" "$target_platform" "$workspace_dir"
DOCKER_BUILDKIT=1 docker build --progress=plain \
    --platform "$target_platform" \
    --build-arg "SCRIPT_ROOT=$script_root" \
    --file "$image_dir/Dockerfile" \
    --tag "$image_tag" \
    "$workspace_dir"
