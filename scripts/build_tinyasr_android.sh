#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <Android NDK directory> <project root>" >&2
  exit 2
fi

ndk_dir="$1"
project_root="$2"
host_tag="linux-x86_64"
toolchain="$ndk_dir/toolchains/llvm/prebuilt/$host_tag/bin"
manifest="$project_root/native/tinyasr/Cargo.toml"
output="$project_root/android/app/src/main/jniLibs"
target_dir="${CARGO_TARGET_DIR:-$project_root/native/tinyasr/target}"
api_level="${ANDROID_PLATFORM_LEVEL:-24}"

if [[ ! -e "$toolchain/clang" ]]; then
  echo "Android NDK clang was not found under: $ndk_dir" >&2
  exit 1
fi

targets=(
  "aarch64-linux-android:arm64-v8a:aarch64-linux-android"
  "armv7-linux-androideabi:armeabi-v7a:armv7a-linux-androideabi"
  "i686-linux-android:x86:i686-linux-android"
  "x86_64-linux-android:x86_64:x86_64-linux-android"
)

for entry in "${targets[@]}"; do
  IFS=: read -r rust_target android_abi linker_prefix <<<"$entry"
  linker="$toolchain/${linker_prefix}${api_level}-clang"
  if [[ ! -e "$linker" ]]; then
    echo "Android linker was not found: $linker" >&2
    exit 1
  fi
  target_env="${rust_target//-/_}"
  target_env="${target_env^^}"
  env_name="CARGO_TARGET_${target_env}_LINKER"
  export "$env_name=$linker"
  if [[ "$rust_target" == "armv7-linux-androideabi" ]]; then
    export CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_RUSTFLAGS="-C target-cpu=cortex-a7"
  fi
  cargo build --manifest-path "$manifest" --release --target "$rust_target"
  mkdir -p "$output/$android_abi"
  cp "$target_dir/$rust_target/release/libconversation_capture_tinyasr.so" \
    "$output/$android_abi/libconversation_capture_tinyasr.so"
done
