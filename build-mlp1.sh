#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$ROOT_DIR/mlp1-versions.env"
WORKDIR="${WORKDIR:-$ROOT_DIR/workdir/mlp1/build}"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/output/mlp1/build}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
MLP1_BUILD_PROFILE="${MLP1_BUILD_PROFILE:-perf}"

if [ -z "${SYSROOT:-}" ] || [ -z "${CC:-}" ] || [ -z "${CXX:-}" ]; then
    echo "build-mlp1.sh must run inside the UMRK toolchain environment." >&2
    echo "Use: make build-mlp1" >&2
    exit 1
fi

CMAKE_TOOLCHAIN_FILE="${CMAKE_TOOLCHAIN_FILE:-${TOOLCHAIN_DIR:-/opt/xylem-toolchain}/Toolchain.cmake}"
PKG_CONFIG_EXECUTABLE="${PKG_CONFIG_EXECUTABLE:-$(command -v pkg-config)}"
STRIP="${STRIP:-${CROSS_COMPILE:-aarch64-buildroot-linux-gnu-}strip}"
READELF="${READELF:-${CROSS_COMPILE:-aarch64-buildroot-linux-gnu-}readelf}"

export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig"
export PKG_CONFIG_PATH="$PKG_CONFIG_LIBDIR"

if [ -f "${TOOLCHAIN_DIR:-/opt/xylem-toolchain}/umrk/mlp1-build-flags.env" ]; then
    . "${TOOLCHAIN_DIR:-/opt/xylem-toolchain}/umrk/mlp1-build-flags.env"
else
    UMRK_MLP1_PROFILE_CFLAGS="-O3 -mcpu=cortex-a55 -mtune=cortex-a55 -ffunction-sections -fdata-sections -DNDEBUG"
    UMRK_MLP1_PROFILE_CXXFLAGS="-O3 -mcpu=cortex-a55 -mtune=cortex-a55 -ffunction-sections -fdata-sections -DNDEBUG"
    UMRK_MLP1_PROFILE_LDFLAGS="-Wl,--gc-sections"
fi

SRC_DIR="$WORKDIR/src/ppsspp-$PPSSPP_VERSION"
BUILD_DIR="$WORKDIR/cmake/ppsspp-$PPSSPP_VERSION"
SDL_WORK="$WORKDIR/sdl3"
SDL_STAGE="$SDL_WORK/stage"
SOURCE_STAMP="$SRC_DIR/.umrk-source"
BUILD_STAMP_FILE="$BUILD_DIR/.umrk-build"

# Check out COMMIT of URL into DIR, which holds nothing but that checkout.
fetch_commit() {
    local url="$1" commit="$2" dir="$3"
    if [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" != "$commit" ]; then
        rm -rf "$dir"
        mkdir -p "$dir"
        git -C "$dir" init -q
        git -C "$dir" fetch -q --depth 1 "$url" "$commit"
        git -C "$dir" checkout -q FETCH_HEAD
    fi
}

echo "=== Building PPSSPP $PPSSPP_VERSION for UMRK MLP1 ==="

# --- PPSSPP source, with patches/mlp1 applied in order -----------------------
PATCH_ID="$(cat "$ROOT_DIR"/patches/mlp1/*.patch | sha256sum | cut -d' ' -f1)"
if [ "$(cat "$SOURCE_STAMP" 2>/dev/null || true)" != "$PPSSPP_COMMIT $PATCH_ID" ]; then
    echo "=== Preparing the PPSSPP source ==="
    rm -rf "$SRC_DIR" "$BUILD_DIR"
    fetch_commit https://github.com/hrydgard/ppsspp.git "$PPSSPP_COMMIT" "$SRC_DIR"
    # PPSSPP takes the version it shows from git describe.
    git -C "$SRC_DIR" -c user.name=build -c user.email=build@localhost \
        tag -f -a -m "$PPSSPP_VERSION" "$PPSSPP_VERSION" HEAD
    git -C "$SRC_DIR" submodule update -q --init --recursive --depth 1
    for patch in "$ROOT_DIR"/patches/mlp1/*.patch; do
        git -C "$SRC_DIR" apply --whitespace=nowarn "$patch"
        echo "Applied: ${patch#"$ROOT_DIR"/}"
    done
    printf '%s\n' "$PPSSPP_COMMIT $PATCH_ID" >"$SOURCE_STAMP"
fi

# --- SDL3 and SDL3_ttf, static: xylem ships SDL 2 only -----------------------
SDL_STAMP="${TOOLCHAIN_IMAGE_ID:-} $SDL3_COMMIT $SDL3_TTF_COMMIT $UMRK_MLP1_PROFILE_CFLAGS"
if [ "$(cat "$SDL_WORK/.stamp" 2>/dev/null || true)" != "$SDL_STAMP" ]; then
    echo "=== Building SDL3 and SDL3_ttf ==="
    rm -rf "$SDL_STAGE" "$SDL_WORK/build-sdl" "$SDL_WORK/build-ttf" "$BUILD_DIR"
    fetch_commit https://github.com/libsdl-org/SDL.git "$SDL3_COMMIT" "$SDL_WORK/SDL"
    fetch_commit https://github.com/libsdl-org/SDL_ttf.git "$SDL3_TTF_COMMIT" "$SDL_WORK/SDL_ttf"
    sdl_args=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$CMAKE_TOOLCHAIN_FILE"
        -DCMAKE_C_FLAGS="$UMRK_MLP1_PROFILE_CFLAGS" -DCMAKE_INSTALL_PREFIX="$SDL_STAGE"
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON)
    cmake -S "$SDL_WORK/SDL" -B "$SDL_WORK/build-sdl" "${sdl_args[@]}" \
        -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
        -DSDL_WAYLAND=ON -DSDL_X11=OFF -DSDL_KMSDRM=OFF -DSDL_UNIX_CONSOLE_BUILD=OFF \
        -DSDL_PULSEAUDIO=ON -DSDL_ALSA=ON -DSDL_PIPEWIRE=OFF -DSDL_JACK=OFF
    make -C "$SDL_WORK/build-sdl" -j"$BUILD_JOBS" install
    cmake -S "$SDL_WORK/SDL_ttf" -B "$SDL_WORK/build-ttf" "${sdl_args[@]}" \
        -DSDL3_DIR="$SDL_STAGE/lib/cmake/SDL3" -DBUILD_SHARED_LIBS=OFF \
        -DSDLTTF_VENDORED=OFF -DSDLTTF_HARFBUZZ=ON -DSDLTTF_PLUTOSVG=OFF -DSDLTTF_SAMPLES=OFF
    make -C "$SDL_WORK/build-ttf" -j"$BUILD_JOBS" install
    printf '%s\n' "$SDL_STAMP" >"$SDL_WORK/.stamp"
fi

# --- PPSSPP -------------------------------------------------------------------
# CMake keeps the options it was first given, and its makefiles hold paths into
# the image, so other options or another image configure from a clean directory.
cmake_args=(
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_TOOLCHAIN_FILE="$CMAKE_TOOLCHAIN_FILE"
    -DPKG_CONFIG_EXECUTABLE="$PKG_CONFIG_EXECUTABLE"
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    -DCMAKE_C_FLAGS="$UMRK_MLP1_PROFILE_CFLAGS -fomit-frame-pointer -Wno-error"
    -DCMAKE_CXX_FLAGS="$UMRK_MLP1_PROFILE_CXXFLAGS -fomit-frame-pointer -Wno-error"
    -DCMAKE_EXE_LINKER_FLAGS="$UMRK_MLP1_PROFILE_LDFLAGS -static-libstdc++ -static-libgcc"
    -DSDL3_DIR="$SDL_STAGE/lib/cmake/SDL3"
    -DSDL3_ttf_DIR="$SDL_STAGE/lib/cmake/SDL3_ttf"
    -DUSING_GLES2=ON
    # SDL makes the GLES context and swaps its Wayland window.
    -DUSING_EGL=OFF
    -DVULKAN=ON
    -DUSE_WAYLAND_WSI=ON
    -DUSE_VULKAN_DISPLAY_KHR=OFF
    -DUSING_X11_VULKAN=OFF
    -DBUILD_SHARED_LIBS=OFF
    -DUSE_SYSTEM_LIBPNG=OFF
    -DUSE_SYSTEM_FFMPEG=OFF
    -DUSE_DISCORD=OFF
    -DUSE_MINIUPNPC=OFF
    -DHEADLESS=OFF
    -DUNITTEST="${PPSSPP_UNITTEST:-OFF}"
    -DCMAKE_DISABLE_FIND_PACKAGE_Fontconfig=ON
    -DCMAKE_DISABLE_FIND_PACKAGE_X11=ON
)
BUILD_STAMP="${TOOLCHAIN_IMAGE_ID:-} ${cmake_args[*]}"
if [ "${FORCE_CONFIGURE:-0}" = "1" ] ||
        [ "$(cat "$BUILD_STAMP_FILE" 2>/dev/null || true)" != "$BUILD_STAMP" ]; then
    rm -rf "$BUILD_DIR"
    cmake -S "$SRC_DIR" -B "$BUILD_DIR" "${cmake_args[@]}"
    printf '%s\n' "$BUILD_STAMP" >"$BUILD_STAMP_FILE"
fi

make -C "$BUILD_DIR" -j"$BUILD_JOBS" PPSSPPSDL
if [ "${PPSSPP_UNITTEST:-OFF}" = ON ]; then
    make -C "$BUILD_DIR" -j"$BUILD_JOBS" PPSSPPUnitTest
fi

rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

cp -f "$BUILD_DIR/PPSSPPSDL" "$OUTPUT_DIR/PPSSPPSDL_MLP1"
"$STRIP" -s "$OUTPUT_DIR/PPSSPPSDL_MLP1"
cp -R "$SRC_DIR/assets" "$OUTPUT_DIR/assets"
find "$OUTPUT_DIR/assets" -name .git -prune -exec rm -rf {} +

"$READELF" -d "$OUTPUT_DIR/PPSSPPSDL_MLP1" >"$OUTPUT_DIR/PPSSPPSDL_MLP1.readelf.txt"

echo "=== Build complete: $OUTPUT_DIR/PPSSPPSDL_MLP1 ==="
