#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/output/mlp1/ppsspp}"
BUILD_OUTPUT_DIR="${BUILD_OUTPUT_DIR:-$ROOT_DIR/output/mlp1/build}"

. "$ROOT_DIR/mlp1-versions.env"
MLP1_BUILD_PROFILE="${MLP1_BUILD_PROFILE:-perf}"
if [ -f "$ROOT_DIR/../xylem-toolchain/flags/umrk-build-flags.env" ]; then
    . "$ROOT_DIR/../xylem-toolchain/flags/umrk-build-flags.env"
else
    UMRK_MLP1_TARGET_SOC="rk3566"
    UMRK_MLP1_TARGET_CPU="cortex-a55"
    UMRK_MLP1_PROFILE_CFLAGS="-O3 -mcpu=cortex-a55 -mtune=cortex-a55 -ffunction-sections -fdata-sections -DNDEBUG"
    UMRK_MLP1_PROFILE_CXXFLAGS="-O3 -mcpu=cortex-a55 -mtune=cortex-a55 -ffunction-sections -fdata-sections -DNDEBUG"
    UMRK_MLP1_PROFILE_LDFLAGS="-Wl,--gc-sections"
fi
PPSSPP_BINARY="${PPSSPP_BINARY:-$BUILD_OUTPUT_DIR/PPSSPPSDL_MLP1}"
PPSSPP_ASSETS_DIR="${PPSSPP_ASSETS_DIR:-$BUILD_OUTPUT_DIR/assets}"
# The sources build-mlp1.sh built from. Their licence files go in the package.
WORKDIR="${WORKDIR:-$ROOT_DIR/workdir/mlp1/build}"
PPSSPP_SOURCE_DIR="${PPSSPP_SOURCE_DIR:-$WORKDIR/src/ppsspp-$PPSSPP_VERSION}"
SDL3_SOURCE_DIR="${SDL3_SOURCE_DIR:-$WORKDIR/sdl3/SDL}"
SDL3_TTF_SOURCE_DIR="${SDL3_TTF_SOURCE_DIR:-$WORKDIR/sdl3/SDL_ttf}"
NOTICES_DIR="${NOTICES_DIR:-$ROOT_DIR/licenses/mlp1}"
SPEED_PATCH_LICENSE="${SPEED_PATCH_LICENSE:-$ROOT_DIR/patches/mlp1/LICENSE.3326_cores_builds}"

# NAME|FILE: every notice that goes in licenses/, for all that is built into the
# program. THIRD-PARTY-NOTICES.txt has those that are only in the source code.
license_files() {
    cat <<EOF
THIRD-PARTY-NOTICES.txt|$NOTICES_DIR/THIRD-PARTY-NOTICES.txt
fonts-OFL-1.1.txt|$NOTICES_DIR/fonts-OFL-1.1.txt
3326_cores_builds-MIT.txt|$SPEED_PATCH_LICENSE
PPSSPP-GPL-2.0.txt|$PPSSPP_SOURCE_DIR/LICENSE.TXT
SDL3-Zlib.txt|$SDL3_SOURCE_DIR/LICENSE.txt
SDL3-hidapi-BSD-3-Clause.txt|$SDL3_SOURCE_DIR/src/hidapi/LICENSE-bsd.txt
SDL3-yuv2rgb-BSD-3-Clause.txt|$SDL3_SOURCE_DIR/src/video/yuv2rgb/LICENSE
SDL3_ttf-Zlib.txt|$SDL3_TTF_SOURCE_DIR/LICENSE.txt
FFmpeg-LGPL-2.1.txt|$PPSSPP_SOURCE_DIR/ext/ffmpeg/COPYING.LGPLv2.1
FFmpeg-LICENSE.txt|$PPSSPP_SOURCE_DIR/ext/ffmpeg/LICENSE.md
SPIRV-Cross-Apache-2.0.txt|$PPSSPP_SOURCE_DIR/ext/SPIRV-Cross/LICENSE
aemu_postoffice-GPL-3.0.txt|$PPSSPP_SOURCE_DIR/ext/aemu_postoffice/LICENSE
armips-MIT.txt|$PPSSPP_SOURCE_DIR/ext/armips/LICENSE.txt
armips-filesystem-MIT.txt|$PPSSPP_SOURCE_DIR/ext/armips/ext/filesystem/LICENSE
cityhash-MIT.txt|$PPSSPP_SOURCE_DIR/ext/cityhash/COPYING
cpu_features-Apache-2.0.txt|$PPSSPP_SOURCE_DIR/ext/cpu_features/LICENSE
gason-MIT.txt|$PPSSPP_SOURCE_DIR/ext/gason/LICENSE
glslang-LICENSE.txt|$PPSSPP_SOURCE_DIR/ext/glslang/LICENSE.txt
libchdr-BSD-3-Clause.txt|$PPSSPP_SOURCE_DIR/ext/libchdr/LICENSE.txt
libdeflate-MIT.txt|$PPSSPP_SOURCE_DIR/ext/libdeflate/COPYING
miniupnp-BSD-3-Clause.txt|$PPSSPP_SOURCE_DIR/ext/miniupnp/LICENSE
naett-MIT.txt|$PPSSPP_SOURCE_DIR/ext/naett-lib/LICENSE
nanosvg-Zlib.txt|$PPSSPP_SOURCE_DIR/ext/nanosvg/LICENSE.txt
portable-file-dialogs-WTFPL.txt|$PPSSPP_SOURCE_DIR/ext/portable-file-dialogs/COPYING
rapidjson-MIT.txt|$PPSSPP_SOURCE_DIR/ext/rapidjson/license.txt
rcheevos-MIT.txt|$PPSSPP_SOURCE_DIR/ext/rcheevos/LICENSE
snappy-BSD-3-Clause.txt|$PPSSPP_SOURCE_DIR/ext/snappy/COPYING
udis86-BSD-2-Clause.txt|$PPSSPP_SOURCE_DIR/ext/udis86/LICENSE
zstd-BSD-3-Clause.txt|$PPSSPP_SOURCE_DIR/ext/zstd/LICENSE
EOF
}

check_license_files() {
    local name file missing=0
    while IFS='|' read -r name file; do
        if [ ! -s "$file" ]; then
            echo "missing licence notice for $name: $file" >&2
            missing=1
        fi
    done < <(license_files)
    [ "$missing" -eq 0 ]
}

install_license_files() {
    local name file
    mkdir -p "$OUTPUT_DIR/licenses"
    while IFS='|' read -r name file; do
        cp -f "$file" "$OUTPUT_DIR/licenses/$name"
        chmod 644 "$OUTPUT_DIR/licenses/$name"
    done < <(license_files)
}

write_launch_script() {
    local path="$OUTPUT_DIR/launch.sh"
    cat >"$path" <<'EOF'
#!/bin/sh
set -eu
# LOG-SAFE-1. The session log lives on a FAT card and can go unwritable (a bad
# cluster chain, a full card, or the FAT32 4 GiB per-file ceiling). stdout and
# stderr here are inherited from the launcher and point at that file. Under
# set -e a failed echo would abort this script and the game would never start,
# so probe both once and fall back to /dev/null, then never let a log write
# decide whether a game launches.
leaf_log_probe() {
    # A real byte, not a zero-length write: a 0-byte write can succeed without
    # touching the device and would not detect EIO/EFBIG. The subshell ignores
    # SIGXFSZ: past a file-size rlimit the kernel raises it, and its default
    # action would kill this shell before the write could fail with EFBIG.
    ( trap '' XFSZ; printf '\n' ) 2>/dev/null
}
leaf_log_probe >/dev/null 2>&1 || true
if ! leaf_log_probe; then
    exec >/dev/null
fi
if ! leaf_log_probe >&2; then
    exec 2>/dev/null
fi

log() { ( trap '' XFSZ; printf '%s\n' "$*" ) 2>/dev/null || true; }

SELF_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

if [ -f "$SELF_DIR/../../launcher/env.sh" ]; then
    . "$SELF_DIR/../../launcher/env.sh"
elif [ -n "${UMRK_ENV_FILE:-}" ] && [ -f "$UMRK_ENV_FILE" ]; then
    . "$UMRK_ENV_FILE"
fi

if [ "$#" -lt 1 ]; then
    log "usage: launch.sh <rom-path>"
    exit 64
fi

ROM_PATH="$1"
if [ ! -f "$ROM_PATH" ]; then
    log "PPSSPP ROM does not exist: $ROM_PATH"
    exit 66
fi

PLATFORM_ROOT="${UMRK_PLATFORM_PATH:-${SYSTEM_PATH:-$SELF_DIR/../..}}"
if [ -n "${USERDATA_PATH:-}" ]; then
    STATE_ROOT="$USERDATA_PATH/ppsspp"
elif [ -n "${SDCARD_PATH:-}" ]; then
    STATE_ROOT="$SDCARD_PATH/.userdata/${PLATFORM:-mlp1}/ppsspp"
else
    STATE_ROOT="$SELF_DIR/.userdata/ppsspp"
fi
LOG_ROOT="${LOGS_PATH:-$STATE_ROOT/logs}"

mkdir -p \
    "$STATE_ROOT/home" \
    "$STATE_ROOT/config" \
    "$STATE_ROOT/config/ppsspp/PSP/SYSTEM" \
    "$STATE_ROOT/data" \
    "$STATE_ROOT/data/ppsspp" \
    "$STATE_ROOT/cache" \
    "$LOG_ROOT"

# Seed the default control mapping on first run so the Leaf Gamepad controls
# work out of the box.
CONTROLS="$STATE_ROOT/config/ppsspp/PSP/SYSTEM/controls.ini"
if [ ! -f "$CONTROLS" ] && [ -f "$SELF_DIR/defaults/controls.ini" ]; then
    cp "$SELF_DIR/defaults/controls.ini" "$CONTROLS"
fi

# PPSSPP 2 sends L2 and R2 as the trigger axes 10-4034 and 10-4036. Earlier
# builds sent codes nothing was mapped to, while the controls we shipped had
# those axes on Pause and Analog speed. Take the two entries out once, or L2
# would open the pause menu and R2 change the speed on cards that never had
# that. Everything else in the file stays, and a trigger mapped later stays too.
CONTROLS_STATE_DIR="$STATE_ROOT/.umrk-migrations"
CONTROLS_DONE="$CONTROLS_STATE_DIR/controls-triggers-v1"
if [ -f "$CONTROLS" ] && [ ! -e "$CONTROLS_DONE" ]; then
    CONTROLS_NEW="$CONTROLS.umrk-new"
    if awk '
        function without(line, code,    head, n, i, part, out, bare) {
            head = line; sub(/=.*/, "=", head)
            sub(/^[^=]*=[ \t]*/, "", line)
            n = split(line, part, ",")
            out = ""
            for (i = 1; i <= n; i++) {
                bare = part[i]
                gsub(/[ \t\r]/, "", bare)
                if (bare != code) out = out (out == "" ? "" : ",") part[i]
            }
            return head " " out
        }
        # PPSSPP puts a byte order mark before the first section.
        /^[^=]*\[[^]=]*\][ \t\r]*$/ { mapping = ($0 ~ /\[ControlMapping\]/) }
        mapping && /^Pause[ \t]*=/ { print without($0, "10-4034"); next }
        mapping && /^Analog speed[ \t]*=/ { print without($0, "10-4036"); next }
        { print }' "$CONTROLS" >"$CONTROLS_NEW" 2>/dev/null &&
       [ -s "$CONTROLS_NEW" ] && mv "$CONTROLS_NEW" "$CONTROLS"; then
        mkdir -p "$CONTROLS_STATE_DIR" 2>/dev/null || true
        : >"$CONTROLS_DONE" 2>/dev/null || true
    else
        rm -f "$CONTROLS_NEW"
    fi
fi

PPSSPP_INI="$STATE_ROOT/config/ppsspp/PSP/SYSTEM/ppsspp.ini"
PRESET="${PPSSPP_PRESET:-balanced}"
case "$PRESET" in
    balanced|performance) ;;
    *)
        log "unsupported PPSSPP_PRESET: $PRESET"
        exit 64
        ;;
esac
if [ ! -f "$PPSSPP_INI" ] && [ -f "$SELF_DIR/defaults/ppsspp-$PRESET.ini" ]; then
    cp "$SELF_DIR/defaults/ppsspp-$PRESET.ini" "$PPSSPP_INI"
fi

# Follow Leaf's UI language. PPSSPP ships the translations in bin/assets/lang
# already, so selecting one is all that is needed -- but the value of this key
# is the ini FILENAME STEM in that directory, not a locale code, which is why
# "zh_CN" appears nowhere in the binary. An absent UMRK_LANGUAGE /
# JAWAKA_LANGUAGE means PPSSPP was started outside Jawaka, so leave the config
# alone entirely. JAWAKA_LANGUAGE is kept as a fallback for older Leaf setups.
#
# The shipped defaults carry only [CPU] and [Graphics], so on a first run the
# section has to be created rather than edited.
#
# Nothing here may abort the launch: a language preference is not worth failing
# a game over, so every step is guarded and the original file survives intact.
LEAF_LANGUAGE="${UMRK_LANGUAGE:-${JAWAKA_LANGUAGE:-}}"
if [ -n "$LEAF_LANGUAGE" ] && [ -f "$PPSSPP_INI" ]; then
    PPSSPP_LANG="en_US"
    if [ -f "$SELF_DIR/bin/assets/lang/$LEAF_LANGUAGE.ini" ]; then
        PPSSPP_LANG="$LEAF_LANGUAGE"
    fi

    # Keep the .umrk-migrations/language-last-written path so existing Leaf
    # beta cards keep their language-ownership marker.
    LANG_STATE_DIR="$STATE_ROOT/.umrk-migrations"
    LANG_OWNED="$LANG_STATE_DIR/language-last-written"
    LANG_PREVIOUS=""
    LANG_CLAIMED=0
    if [ -f "$LANG_OWNED" ]; then
        LANG_PREVIOUS="$(cat "$LANG_OWNED" 2>/dev/null || true)"
        LANG_CLAIMED=1
    fi

    LANG_CURRENT="$(awk '
        /^\[/ { general = ($0 ~ /^\[General\][ \t\r]*$/); next }
        general && /^[ \t]*Language[ \t]*=/ {
            sub(/^[ \t]*Language[ \t]*=[ \t]*/, "")
            sub(/[ \t\r]+$/, "")
            print
            exit
        }' "$PPSSPP_INI" 2>/dev/null || true)"

    # Write only while the key still holds what we last wrote. Once the value
    # differs, the user picked a language inside PPSSPP itself and owns it from
    # then on.
    #
    # A populated key is NOT evidence of user intent: PPSSPP rewrites the whole
    # config on exit and always emits Language, defaulted from the locale. So
    # until the marker exists we have never managed this key and claim it,
    # rather than mistaking PPSSPP's own default for somebody's choice -- that
    # mistake locks the key out permanently, because the default is written on
    # the very first run.
    if [ "$LANG_CLAIMED" = 0 ] || [ -z "$LANG_CURRENT" ] ||
       [ "$LANG_CURRENT" = "$LANG_PREVIOUS" ]; then
        if [ "$LANG_CURRENT" != "$PPSSPP_LANG" ]; then
            PPSSPP_INI_NEW="$PPSSPP_INI.umrk-new"
            if awk -v want="$PPSSPP_LANG" '
                BEGIN { general = 0; done = 0 }
                /^\[/ {
                    general = ($0 ~ /^\[General\][ \t\r]*$/)
                    print
                    if (general && !done) { print "Language = " want; done = 1 }
                    next
                }
                general && /^[ \t]*Language[ \t]*=/ { next }
                { print }
                END {
                    if (!done) { print ""; print "[General]"; print "Language = " want }
                }' "$PPSSPP_INI" >"$PPSSPP_INI_NEW" 2>/dev/null &&
               [ -s "$PPSSPP_INI_NEW" ] &&
               grep -q "^Language = $PPSSPP_LANG\$" "$PPSSPP_INI_NEW"; then
                mv "$PPSSPP_INI_NEW" "$PPSSPP_INI"
            else
                rm -f "$PPSSPP_INI_NEW"
            fi
        fi
        mkdir -p "$LANG_STATE_DIR" 2>/dev/null || true
        printf '%s\n' "$PPSSPP_LANG" >"$LANG_OWNED" 2>/dev/null || true
    fi
fi

# This build links SDL3_ttf but has no fontconfig, so PPSSPP has no way of its
# own to find a font covering CJK and draws those glyphs as squares -- including
# the endonyms in its own language list. Hand it the Droid Sans Fallback the
# release already ships for Han and kana, and Leaf's own Hangul face for Korean
# (colon-separated, most preferred first; a missing file is skipped).
#
# Droid Sans Fallback carries three stray Hangul syllables, one of them the
# everyday 가, and PPSSPP takes each glyph from the first font that has it. So
# a Korean UI lists the Hangul face first, or every 가 would come from a
# different font than the syllables around it. Elsewhere Droid stays first, so
# Chinese and Japanese keep its punctuation and the Hangul face only fills in
# Korean game titles.
if [ -z "${PPSSPP_FALLBACK_FONTS:-}" ]; then
    PPSSPP_CJK_FONT="$PLATFORM_ROOT/assets/pkg/chinese-fallback-font.ttf"
    PPSSPP_HANGUL_FONT="${CAT_FONTS_DIR:-$PLATFORM_ROOT/launcher/res}/fonts/LeafHanSansKR/LeafHanSansKR-Regular.otf"
    case "$LEAF_LANGUAGE" in
        ko|ko_*) PPSSPP_FALLBACK_FONTS="$PPSSPP_HANGUL_FONT:$PPSSPP_CJK_FONT" ;;
        *)       PPSSPP_FALLBACK_FONTS="$PPSSPP_CJK_FONT:$PPSSPP_HANGUL_FONT" ;;
    esac
    export PPSSPP_FALLBACK_FONTS
fi

export HOME="$STATE_ROOT/home"
export XDG_CONFIG_HOME="$STATE_ROOT/config"
export XDG_DATA_HOME="$STATE_ROOT/data"
export XDG_CACHE_HOME="$STATE_ROOT/cache"
# SDL3 reads SDL_VIDEO_DRIVER; env.sh sets the SDL2 name for the other apps.
export SDL_VIDEO_DRIVER="${PPSSPP_SDL_VIDEODRIVER:-wayland}"

# A Jawaka launch already exports the full controller roster in player order
# (wireless pads first, calibrated virtual Leaf Gamepad last) and hands the
# child a private /dev/input holding exactly those devices, so the inherited
# value is authoritative -- overwriting it here would throw away every paired
# controller and leave only the built-in pad. Fall back to the calibrated
# virtual event only when PPSSPP was started outside Jawaka and no ordered
# list exists, which keeps direct invocation working.
if [ -z "${SDL_JOYSTICK_DEVICE:-}" ] && [ -n "${JAWAKA_INPUT_VIRTUAL_EVENT:-}" ]; then
    export SDL_JOYSTICK_DEVICE="$JAWAKA_INPUT_VIRTUAL_EVENT"
fi

# Seed SDL's GameController mapping for xylem's virtual Leaf Gamepad so D-pad
# (hat 0), L2/R2 (buttons 6/7), and Nintendo-position face buttons (a:b1,b:b0)
# match defaults/controls.ini instead of hitting SDLJoystick's PS3 fallback.
LEAF_GAMEPAD_CFG="060088f3464c00000100000000010000,Leaf Gamepad,a:b1,b:b0,x:b3,y:b2,leftshoulder:b4,rightshoulder:b5,lefttrigger:b6,righttrigger:b7,back:b8,start:b9,guide:b10,leftstick:b11,dpup:h0.1,dpright:h0.2,dpdown:h0.4,dpleft:h0.8,leftx:a0,lefty:a1,platform:Linux,"
case "${SDL_GAMECONTROLLERCONFIG:-}" in
    *060088f3464c00000100000000010000*) ;;
    "") export SDL_GAMECONTROLLERCONFIG="$LEAF_GAMEPAD_CFG" ;;
    *) export SDL_GAMECONTROLLERCONFIG="${SDL_GAMECONTROLLERCONFIG}
${LEAF_GAMEPAD_CFG}" ;;
esac

BACKEND="${PPSSPP_BACKEND:-vulkan}"
case "$BACKEND" in
    vulkan|vulkan-wayland)
        # Wayland client: the compositor handles screen orientation, and xylem
        # provides the Vulkan loader, driver and Wayland WSI layer.
        BACKEND=vulkan
        ;;
    gles)
        ;;
    *)
        log "unsupported PPSSPP_BACKEND: $BACKEND"
        exit 64
        ;;
esac

# Clear any inherited custom ICD path so the system Vulkan loader is used.
unset VK_ICD_FILENAMES
[ -n "${LD_LIBRARY_PATH:-}" ] || unset LD_LIBRARY_PATH

# LOG-SAFE-1. The PPSSPP log lives on the same FAT card as the session log, so
# this redirect gets the same treatment: prove the file can take a real byte,
# then either log there or log nowhere, but never fail the launch on it.
if leaf_log_probe >>"$LOG_ROOT/ppsspp.log"; then
    exec >>"$LOG_ROOT/ppsspp.log" 2>&1
else
    exec >/dev/null 2>&1
fi
{
    printf '%s\n' "=== UMRK PPSSPP launch ==="
    printf 'version=%s backend=%s preset=%s\n' \
        "@PPSSPP_VERSION@" "$BACKEND" "$PRESET"
    printf 'state=%s\n' "$STATE_ROOT"
    printf 'input=%s\n' "${SDL_JOYSTICK_DEVICE:-direct}"
} || true

# --graphics overrides any GraphicsBackend saved in an existing ppsspp.ini
# without mutating user settings (needed by older cards and GLES launches).
exec "$SELF_DIR/bin/PPSSPPSDL" --fullscreen "--graphics=$BACKEND" "$ROM_PATH"
EOF
    sed "s/@PPSSPP_VERSION@/$PPSSPP_VERSION/" "$path" >"$path.new"
    mv "$path.new" "$path"
    chmod 755 "$path"

    cat >"$OUTPUT_DIR/launch-gles.sh" <<'EOF'
#!/bin/sh
set -eu
# LOG-SAFE-1. The session log lives on a FAT card and can go unwritable (a bad
# cluster chain, a full card, or the FAT32 4 GiB per-file ceiling). stdout and
# stderr here are inherited from the launcher and point at that file. Under
# set -e a failed echo would abort this script and the game would never start,
# so probe both once and fall back to /dev/null, then never let a log write
# decide whether a game launches.
leaf_log_probe() {
    # A real byte, not a zero-length write: a 0-byte write can succeed without
    # touching the device and would not detect EIO/EFBIG. The subshell ignores
    # SIGXFSZ: past a file-size rlimit the kernel raises it, and its default
    # action would kill this shell before the write could fail with EFBIG.
    ( trap '' XFSZ; printf '\n' ) 2>/dev/null
}
leaf_log_probe >/dev/null 2>&1 || true
if ! leaf_log_probe; then
    exec >/dev/null
fi
if ! leaf_log_probe >&2; then
    exec 2>/dev/null
fi

log() { ( trap '' XFSZ; printf '%s\n' "$*" ) 2>/dev/null || true; }
SELF_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
export PPSSPP_BACKEND=gles
export PPSSPP_SDL_VIDEODRIVER="${PPSSPP_GLES_SDL_VIDEODRIVER:-wayland}"
exec "$SELF_DIR/launch.sh" "$@"
EOF
    chmod 755 "$OUTPUT_DIR/launch-gles.sh"
}

write_manifest() {
    cat >"$OUTPUT_DIR/manifest.json" <<EOF
{
  "id": "ppsspp",
  "name": "PPSSPP",
  "platform": "mlp1",
  "kind": "standalone-emulator",
  "source_repo": "hrydgard/ppsspp",
  "ppsspp_version": "$PPSSPP_VERSION",
  "ppsspp_commit": "$PPSSPP_COMMIT",
  "sdl": "SDL3 and SDL3_ttf, linked in",
  "toolchain": "UMRK xylem-toolchain",
  "target_soc": "$UMRK_MLP1_TARGET_SOC",
  "target_cpu": "$UMRK_MLP1_TARGET_CPU",
  "build_profile": "$MLP1_BUILD_PROFILE",
  "cflags": "$UMRK_MLP1_PROFILE_CFLAGS",
  "cxxflags": "$UMRK_MLP1_PROFILE_CXXFLAGS",
  "ldflags": "$UMRK_MLP1_PROFILE_LDFLAGS",
  "patch_set": "mlp1",
  "graphics_backends": ["vulkan-wayland", "gles"],
  "default_graphics_backend": "vulkan-wayland",
  "vulkan_runtime": "system",
  "rotation_modes": ["compositor"],
  "direct_drm_required_for": [],
  "default_sdl_video_driver": "wayland",
  "fallback_sdl_video_driver": "wayland",
  "entrypoint": "launch.sh",
  "fallback_entrypoint": "launch-gles.sh",
  "binary": "bin/PPSSPPSDL",
  "exceptions": []
}
EOF
}

main() {
    if [ ! -x "$PPSSPP_BINARY" ]; then
        echo "missing PPSSPP binary: $PPSSPP_BINARY" >&2
        echo "run: make build-mlp1" >&2
        exit 1
    fi
    if ! grep -aq 'VK_KHR_wayland_surface' "$PPSSPP_BINARY"; then
        echo "$PPSSPP_BINARY was built without Wayland WSI (VK_KHR_wayland_surface)" >&2
        exit 1
    fi
    if [ ! -d "$PPSSPP_ASSETS_DIR" ]; then
        echo "missing PPSSPP assets: $PPSSPP_ASSETS_DIR" >&2
        echo "run: make build-mlp1" >&2
        exit 1
    fi
    check_license_files || exit 1

    rm -rf "$OUTPUT_DIR"
    mkdir -p "$OUTPUT_DIR/bin"

    cp -f "$PPSSPP_BINARY" "$OUTPUT_DIR/bin/PPSSPPSDL"
    chmod 755 "$OUTPUT_DIR/bin/PPSSPPSDL"
    cp -R "$PPSSPP_ASSETS_DIR" "$OUTPUT_DIR/bin/assets"

    # Default control mapping seeded on first run (Leaf Gamepad).
    if [ -f "$ROOT_DIR/config/controls.ini" ]; then
        mkdir -p "$OUTPUT_DIR/defaults"
        cp -f "$ROOT_DIR/config/controls.ini" "$OUTPUT_DIR/defaults/controls.ini"
    fi
    for preset in balanced performance; do
        if [ -f "$ROOT_DIR/config/ppsspp-$preset.ini" ]; then
            mkdir -p "$OUTPUT_DIR/defaults"
            cp -f "$ROOT_DIR/config/ppsspp-$preset.ini" \
                "$OUTPUT_DIR/defaults/ppsspp-$preset.ini"
        fi
    done

    write_launch_script
    write_manifest
    install_license_files

    cat >"$OUTPUT_DIR/README.txt" <<EOF
PPSSPP standalone payload for UMRK MLP1.

Launch through Jawaka with a PSP .chd, .iso, .cso, or .pbp file.
The binary is built from PPSSPP source with the UMRK xylem toolchain.
The default launch wrapper runs Vulkan as a Wayland client on the system
graphics stack with compositor-managed orientation. launch-gles.sh is a Wayland
GLES recovery path. PPSSPP state is durable under USERDATA_PATH.
PPSSPP_PRESET=balanced (default) or performance selects first-run defaults;
existing user remaps are preserved.

Source: https://github.com/Utility-Muffin-Research-Kitchen/PPSSPP-spruce builds
this from the PPSSPP commit in manifest.json, with the patches in patches/mlp1.
licenses/ has the licences of PPSSPP, the speed patches, the fonts and the
libraries in the program. Start with THIRD-PARTY-NOTICES.txt.
EOF

    find "$OUTPUT_DIR" -maxdepth 3 -type f | sort
}

main "$@"
