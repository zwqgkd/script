#!/usr/bin/env bash
set -euo pipefail

image_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
workspace_dir="${WORKSPACE_DIR:-$(cd -- "$image_dir/../.." && pwd -P)}"
script_root="$(basename -- "$(dirname -- "$image_dir")")"
case "$(uname -m)" in
    x86_64|amd64) image_arch=amd64 ;;
    aarch64|arm64) image_arch=arm64 ;;
    *) echo "Unsupported host architecture: $(uname -m)" >&2; exit 1 ;;
esac

if [[ -n "${TARGET_PLATFORM:-}" && "$TARGET_PLATFORM" != "linux/$image_arch" ]]; then
    echo "This Docker builder can only build linux/$image_arch on this host" >&2
    exit 1
fi

context_dir="$(mktemp -d)"
trap 'rm -rf -- "$context_dir"' EXIT

mkdir -p "$context_dir/$script_root/build" "$context_dir/$script_root/patch" \
    "$context_dir/sglang"
cp "$image_dir/Dockerfile" "$context_dir/Dockerfile"
cp "$workspace_dir/$script_root/"{install_whl.sh,run_pd.sh,env.sh} "$context_dir/$script_root/"
cp "$workspace_dir/$script_root/patch/cannbot-dsl-kda.patch" "$context_dir/$script_root/patch/"
cp "$workspace_dir/$script_root/build/"{install_index_put_v2.sh,install_kda.sh,install_megamoe.sh} "$context_dir/$script_root/build/"
cp -R "$workspace_dir/sglang/python" "$context_dir/sglang/"
artifact_dir="$workspace_dir/build_out"
machine="$(uname -m)"
for op in index_put_v2 kda megamoe; do
    mkdir -p "$context_dir/build_out/$op"
done
cp "$artifact_dir/index_put_v2/cann-ops-nn-indexput_fix_linux-$machine.run" \
    "$context_dir/build_out/index_put_v2/"
cp "$artifact_dir/kda/cann-ops-transformer-flash_kda_linux-$machine.run" \
    "$artifact_dir/kda/"cann_ops_transformer_flash_kda-*.whl "$context_dir/build_out/kda/"
cp "$artifact_dir/megamoe/cann-ops-transformer-megamoe_linux-$machine.run" \
    "$artifact_dir/megamoe/"npu_ops_transformer-*.whl "$context_dir/build_out/megamoe/"

image_version="${IMAGE_VERSION:-$(<"$image_dir/VERSION")}"
image_tag="${IMAGE_TAG:-sglang-glm:${image_version}-$image_arch}"
build_args=(--tag "$image_tag" --build-arg "SCRIPT_ROOT=$script_root")
for proxy_name in http_proxy https_proxy ftp_proxy HTTP_PROXY HTTPS_PROXY FTP_PROXY no_proxy NO_PROXY; do
    if [[ -n "${!proxy_name:-}" ]]; then
        build_args+=(--build-arg "$proxy_name=${!proxy_name}")
    fi
done

DOCKER_BUILDKIT=0 docker build "${build_args[@]}" "$context_dir"
