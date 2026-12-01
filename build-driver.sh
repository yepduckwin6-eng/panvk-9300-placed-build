#!/usr/bin/env bash
# Build the placed-memory PanVK driver for Dimensity 9300 / Immortalis-G720.
#
# Runs on a GitHub Actions ubuntu-24.04 runner. It fetches Mesa itself, so the CI
# repository only needs this script and patches/0001-kbase-placed-mmap-mremap.patch.
#
# Env (all optional):
#   MESA_REPO   upstream fork          (default HicirTech/mesa-for-Dimensity)
#   MESA_REF    branch                 (default panvk-9300)
#   NDK         Android NDK root       (default: runner's NDK 29.0.14206865)
#   OUT         output zip             (default $GITHUB_WORKSPACE/PanVK-9300-placed.zip)
#   KRAID       0 disables Rust        (default 0)
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
MESA_REPO=${MESA_REPO:-https://github.com/HicirTech/mesa-for-Dimensity.git}
MESA_REF=${MESA_REF:-panvk-9300}
NDK=${NDK:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}/ndk/29.0.14206865}
OUT=${OUT:-${GITHUB_WORKSPACE:-$HERE}/PanVK-9300-placed.zip}
WORK=${WORK:-${RUNNER_TEMP:-/tmp}/bn-build}
KRAID=${KRAID:-0}

CLANG="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android31-clang"
if [ ! -x "$CLANG" ]; then
   echo "error: no API 31 arm64 compiler at $CLANG" >&2
   exit 1
fi

mkdir -p "$WORK"
# Always hand the full build log back to the workflow, even when a step fails.
trap 'cp -f "$WORK/build.log" "${GITHUB_WORKSPACE:-$HERE}/build.log" 2>/dev/null || true' EXIT

echo "==== versions ===="
meson --version
llvm-config --version
clang --version | head -1
"$CLANG" --version | head -1

echo "==== 1/4 clone Mesa ($MESA_REF) ===="
rm -rf "$WORK/mesa"
git clone --depth 1 --branch "$MESA_REF" "$MESA_REPO" "$WORK/mesa"
cd "$WORK/mesa"
echo "HEAD: $(git rev-parse HEAD)"

echo "==== 2/4 apply patches ===="
for p in "$HERE"/patches/*.patch; do
   echo "--- $(basename "$p")"
   git apply --verbose "$p"
done
git diff --stat

echo "==== 3/4 build (KRAID=$KRAID) ===="
chmod +x build.sh
KRAID="$KRAID" ./build.sh "$NDK" 2>&1 | tee "$WORK/build.log"

SO="$PWD/build-android/libvulkan_panfrost.so"
if [ ! -f "$SO" ]; then
   SO=$(find "$PWD" -name libvulkan_panfrost.so | head -1)
fi
if [ -z "$SO" ] || [ ! -f "$SO" ]; then
   echo "error: no libvulkan_panfrost.so produced" >&2
   tail -60 "$WORK/build.log" >&2
   exit 1
fi
echo "built: $SO ($(du -h "$SO" | cut -f1))"

echo "==== 4/4 package adrenotools zip ===="
STAGE=$(mktemp -d)
cp "$SO" "$STAGE/libvulkan_panfrost.so"
cat > "$STAGE/meta.json" <<'JSON'
{
  "schemaVersion": 1,
  "name": "PanVK 9300 kbase + placed",
  "description": "PanVK on the stock Arm kbase kernel for Immortalis-G720 (Dimensity 9300). VK_EXT_map_memory_placed is implemented by mmap() + mremap(MREMAP_FIXED) instead of MAP_FIXED, which kbase's get_unmapped_area rejects. Also raises MAX_PUSH_DESCS to 64 and clamps the meta save/restore copy, fixing a SIGSEGV in meta_gfx_end when a pipeline layout declares more than 32 push descriptors. Built from Mesa 27.0.0-devel (HicirTech panvk-9300) for Banana Native.",
  "author": "cloud-build",
  "packageVersion": 2,
  "vendor": "Mesa",
  "driverVersion": "Mesa 27.0-devel + placed-mremap + pushdesc64",
  "minApi": 31,
  "libraryName": "libvulkan_panfrost.so"
}
JSON
rm -f "$OUT"
( cd "$STAGE" && zip -q -9 "$OUT" meta.json libvulkan_panfrost.so )
rm -rf "$STAGE"
sha256sum "$OUT"
ls -lh "$OUT"
echo "==== DONE ===="
