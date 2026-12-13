#!/usr/bin/env python3
"""Use SDL GL window swap on Wayland instead of FBDEV EGL.

When PPSSPP is built with -DUSING_EGL=ON -DUSING_FBDEV=ON, SDL_CreateWindow
and SDL_GL_CreateContext already bind the Wayland wl_egl_window surface.
Calling EGL_Open/EGL_Init unconditionally under USING_FBDEV passes a null
native window, opens an orphan EGL surface, and swaps that instead of the
Wayland surface, leaving GLES output black under Wayland.
"""

from pathlib import Path
import sys


TARGET = Path("SDL/SDLGLGraphicsContext.cpp")

OLD = """#ifdef USING_EGL
\tif (EGL_Open(window) != 0) {
\t\tfprintf(stderr, "EGL_Open() failed\\n");
\t} else if (EGL_Init(window) != 0) {
\t\tfprintf(stderr, "EGL_Init() failed\\n");
\t} else {
\t\tuseEGLSwap = true;
\t}
#endif"""

NEW = """#ifdef USING_EGL
\t// On Wayland, SDL already creates and binds the EGL context/surface for
\t// the wl_egl_window.  EGL_Open() under USING_FBDEV passes a null native
\t// window and swaps an orphan surface, leaving the Wayland window black.
\tconst char *videoDriver = SDL_GetCurrentVideoDriver();
\tif (!videoDriver || strcmp(videoDriver, "wayland") != 0) {
\t\tif (EGL_Open(window) != 0) {
\t\t\tfprintf(stderr, "EGL_Open() failed\\n");
\t\t} else if (EGL_Init(window) != 0) {
\t\t\tfprintf(stderr, "EGL_Init() failed\\n");
\t\t} else {
\t\t\tuseEGLSwap = true;
\t\t}
\t}
#endif"""


content = TARGET.read_text()
if OLD not in content:
    print("ERROR: SDLGLGraphicsContext EGL_Open anchor missing", file=sys.stderr)
    raise SystemExit(1)

TARGET.write_text(content.replace(OLD, NEW, 1))
print(f"Patched {TARGET}: skip FBDEV EGL swap on Wayland")
