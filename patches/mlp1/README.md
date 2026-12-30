# MLP1 patches

`build-mlp1.sh` applies these to PPSSPP v2.0.2, in order. `mlp1-versions.env` has the exact commits. The MLP1 build doesn't use `patches/common/`, `patches/flip/` or `patches/a30/`: those are for the PPSSPP 1.20 builds of the other devices.

| Patch | What it does |
|-------|--------------|
| `0001-rk3326-speed.patch` | Speed work for slow ARM handhelds, see below |
| `0002-rk3326-ffmpeg-neon.patch` | FFmpeg's own 64-bit NEON code, for videos and ATRAC3+ sound |
| `0003-launcher-signals.patch` | `SIGUSR2` opens the pause menu, `SIGUSR1` saves to the current slot and quits. The Guide button does nothing, because Leaf handles Menu |
| `0004-hide-cursor.patch` | Never shows a mouse cursor |
| `0005-fallback-fonts.patch` | Takes fonts for Chinese, Japanese and Korean from `PPSSPP_FALLBACK_FONTS`, a colon-separated list |
| `0006-compact-pause-menu.patch` | Fits the save state list on a small screen |

## Where the speed patches come from

`0001` and `0002` are from [lcdyk0517/3326_cores_builds](https://github.com/lcdyk0517/3326_cores_builds) at `ae26d538529b1e0d765ba1c01dd7dd8f44532b71`, files `patch/ppsspp.patch` and `patch/ppsspp-ffmpeg-neon.patch`, mostly the work of jokubasver. That repository releases its patches under the MIT License (`LICENSE.3326_cores_builds`). The package carries that notice as `licenses/3326_cores_builds-MIT.txt`. What they change stays under the license of PPSSPP (GPL 2.0 or later), and FFmpeg's files under FFmpeg's (LGPL 2.1 or later).

What `0001` brings:

- The PSP's display lists run on their own thread, with Vulkan only (`GeThread` in the `[Graphics]` section of `ppsspp.ini`, on by default).
- Sound is mixed on a thread by default.
- Games that wait by reading the clock wait for less time.
- Less work per draw call and per block of translated code.
- A 30 fps limit for games that try for 60 and can't hold it, listed under `[LimitFlipsTo30]` in `assets/compat.ini`. It applies while PPSSPP's 30 fps limit is on Auto.
- 1x rendering resolution as the default.

Left out, because it is for other systems: the KMSDRM rotation (`VulkanContext`, `SDLMain`, `SDLUtil`, `GPU_Vulkan`), firmware paths under `/roms`, the shortened controller database, the switches for a Clang profile, and unoptimized code for GCC 8's sake.

Also left out: a change to `MediaEngine` that always has FFmpeg probe a video's streams. With it, a save state made during a video hangs when you load it.

`0002` is complete.

## Dropped with PPSSPP 2.0

- `command-line-backend`: PPSSPP keeps an explicit `--graphics` over the saved setting now, without saving it.
- `debugger-savestate`: the debugger has `game.state.save` and `game.state.load`.
- `display-rotation` and `wayland-gles-sdl-swap`: only needed for KMSDRM and the FBDEV build. Leaf runs PPSSPP as a Wayland client, and SDL swaps its own window.

## Moving to a newer PPSSPP

Change the commits in `mlp1-versions.env`, get the matching `patch/ppsspp.patch`, and leave out the same parts. Then test God of War or another game that needs the speed, the Menu button, quitting to Leaf, and Leaf in Chinese.

Also look in `ext/` for libraries that are new, gone or updated, and in `assets/` for new fonts. `license_files` in `package-mlp1.sh` lists the licence files that go in the package. Packaging fails when one of them is missing, but it can't notice a new library, so add that library's file to the list. When a library has its notice only in its source code, copy the notice into `licenses/mlp1/THIRD-PARTY-NOTICES.txt`.
