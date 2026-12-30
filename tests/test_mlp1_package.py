#!/usr/bin/env python3
"""Tests for PPSSPP MLP1/xylem packaging and launch wrappers."""

from __future__ import annotations

import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[1]
PACKAGE_SCRIPT = REPO_ROOT / "package-mlp1.sh"
LEAF_GAMEPAD_GUID = "060088f3464c00000100000000010000"


def make_stub_binary(path: Path, *, with_wayland_wsi: bool) -> None:
    marker = "# VK_KHR_wayland_surface\n" if with_wayland_wsi else ""
    script = (
        "#!/bin/sh\n"
        f"{marker}"
        f'exec "{sys.executable}" -c \''
        "import json, os, pathlib, sys; "
        'pathlib.Path(os.environ["STUB_CAPTURE_FILE"]).write_text('
        'json.dumps({"argv": sys.argv[1:], "env": dict(os.environ)}), encoding="utf-8")'
        '\' "$@"\n'
    )
    path.write_text(script, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def make_fake_assets(assets_dir: Path) -> None:
    lang_dir = assets_dir / "lang"
    lang_dir.mkdir(parents=True, exist_ok=True)
    for stem in ("en_US", "fr_FR", "ja_JP", "ko_KR", "zh_CN"):
        (lang_dir / f"{stem}.ini").write_text("[MainMenu]\n", encoding="utf-8")


def make_fake_sources(root: Path) -> dict[str, str]:
    """Stand-ins for the licence files that package-mlp1.sh takes from the built sources."""
    dirs = {
        "PPSSPP_SOURCE_DIR": root / "ppsspp",
        "SDL3_SOURCE_DIR": root / "SDL",
        "SDL3_TTF_SOURCE_DIR": root / "SDL_ttf",
    }
    wanted = re.findall(
        r"^[^|\n]+\|\$(\w+_SOURCE_DIR)/(.+)$", PACKAGE_SCRIPT.read_text(encoding="utf-8"), re.M
    )
    for variable, relative in wanted:
        path = dirs[variable] / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"notice of {relative}\n", encoding="utf-8")
    return {name: str(path) for name, path in dirs.items()}


class Mlp1PackageTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.build_dir = self.root / "build"
        self.build_dir.mkdir()
        self.binary = self.build_dir / "PPSSPPSDL_MLP1"
        make_stub_binary(self.binary, with_wayland_wsi=True)
        self.assets_dir = self.build_dir / "assets"
        make_fake_assets(self.assets_dir)
        self.sources = make_fake_sources(self.root / "sources")
        self.pkg_dir = self.root / "ppsspp"
        self.rom = self.root / "game.chd"
        self.rom.write_bytes(b"fake-chd")

        res = self.run_package(self.binary, self.pkg_dir)
        self.assertEqual(res.returncode, 0, res.stderr)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def run_package(
        self, binary: Path, out_dir: Path, extra_env: dict[str, str] | None = None
    ) -> subprocess.CompletedProcess[str]:
        env = {
            "PATH": os.environ["PATH"],
            "BUILD_OUTPUT_DIR": str(self.build_dir),
            "PPSSPP_BINARY": str(binary),
            "PPSSPP_ASSETS_DIR": str(self.assets_dir),
            "OUTPUT_DIR": str(out_dir),
            **self.sources,
            **(extra_env or {}),
        }
        return subprocess.run(
            ["bash", str(PACKAGE_SCRIPT)],
            cwd=REPO_ROOT,
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )

    def run_launch(
        self,
        userdata: Path,
        *,
        script_name: str = "launch.sh",
        extra_env: dict[str, str] | None = None,
    ) -> tuple[subprocess.CompletedProcess[str], dict | None]:
        capture = self.root / "capture.json"
        if capture.exists():
            capture.unlink()
        platform_root = self.root / "platform"
        platform_root.mkdir(exist_ok=True)
        env = {
            "PATH": os.environ["PATH"],
            "USERDATA_PATH": str(userdata),
            "UMRK_PLATFORM_PATH": str(platform_root),
            "STUB_CAPTURE_FILE": str(capture),
        }
        if extra_env:
            env.update(extra_env)
        res = subprocess.run(
            ["sh", str(self.pkg_dir / script_name), str(self.rom)],
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )
        data = json.loads(capture.read_text(encoding="utf-8")) if capture.exists() else None
        return res, data

    def test_rejects_binary_without_wayland_wsi(self) -> None:
        bad_bin = self.root / "PPSSPPSDL_NO_WSI"
        make_stub_binary(bad_bin, with_wayland_wsi=False)
        res = self.run_package(bad_bin, self.root / "bad-pkg")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("VK_KHR_wayland_surface", res.stderr)

    def test_package_carries_the_notices(self) -> None:
        licenses = self.pkg_dir / "licenses"
        speed_patches = (licenses / "3326_cores_builds-MIT.txt").read_text(encoding="utf-8")
        self.assertIn("Copyright (c) 2026 lcdyk0517", speed_patches)
        self.assertIn("Permission is hereby granted, free of charge", speed_patches)
        for name, source in (
            ("PPSSPP-GPL-2.0.txt", "LICENSE.TXT"),
            ("SDL3-Zlib.txt", "LICENSE.txt"),
            ("SDL3_ttf-Zlib.txt", "LICENSE.txt"),
            ("FFmpeg-LGPL-2.1.txt", "ext/ffmpeg/COPYING.LGPLv2.1"),
        ):
            self.assertEqual(
                (licenses / name).read_text(encoding="utf-8"), f"notice of {source}\n"
            )
        # The files that our own notices refer to are in the package.
        notices = (licenses / "THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8")
        named = set(re.findall(r"[\w-]+-(?:GPL|LGPL|Apache)-[\d.]+\.txt", notices))
        self.assertTrue(named)
        for name in named:
            self.assertTrue((licenses / name).is_file(), name)

    def test_refuses_to_package_without_a_notice(self) -> None:
        sources = [path for path in (self.root / "sources").rglob("*") if path.is_file()]
        self.assertGreater(len(sources), 20)
        for path in sources:
            text = path.read_text(encoding="utf-8")
            path.unlink()
            res = self.run_package(self.binary, self.root / "no-notice")
            self.assertNotEqual(res.returncode, 0, path)
            self.assertIn("missing licence notice", res.stderr)
            self.assertIn(str(path), res.stderr)
            self.assertFalse((self.root / "no-notice").exists())
            path.write_text(text, encoding="utf-8")
        for variable in ("NOTICES_DIR", "SPEED_PATCH_LICENSE"):
            res = self.run_package(
                self.binary, self.root / "no-notice", {variable: str(self.root / "none")}
            )
            self.assertNotEqual(res.returncode, 0, variable)
            self.assertIn("missing licence notice", res.stderr)

    def test_manifest_and_package_layout(self) -> None:
        manifest = json.loads((self.pkg_dir / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["graphics_backends"], ["vulkan-wayland", "gles"])
        self.assertEqual(manifest["default_graphics_backend"], "vulkan-wayland")
        self.assertEqual(manifest["vulkan_runtime"], "system")
        self.assertEqual(manifest["ppsspp_version"], "v2.0.2")
        self.assertRegex(manifest["ppsspp_commit"], r"^[0-9a-f]{40}$")
        self.assertEqual(manifest["rotation_modes"], ["compositor"])
        self.assertEqual(manifest["direct_drm_required_for"], [])
        self.assertEqual(manifest["default_sdl_video_driver"], "wayland")
        self.assertEqual(manifest["fallback_sdl_video_driver"], "wayland")

        self.assertFalse((self.pkg_dir / "lib").exists())

        controls = (self.pkg_dir / "defaults/controls.ini").read_text(encoding="utf-8")
        self.assertIn("Square = 1-29,10-188,11-188,12-188,13-188", controls)
        self.assertIn("Triangle = 1-47,10-191,11-191,12-191,13-191", controls)
        self.assertIn("An.Up = 1-37,10-4003,11-4003,12-4003,13-4003", controls)
        # L2 and R2, which PPSSPP 2 sends as trigger axes, start out unmapped.
        self.assertNotIn("10-4034", controls)
        self.assertNotIn("10-4036", controls)

        for preset in ("balanced", "performance"):
            ini = (self.pkg_dir / f"defaults/ppsspp-{preset}.ini").read_text(encoding="utf-8")
            self.assertIn("SASMixingThread = True", ini)
            self.assertIn("GraphicsBackend = 3 (VULKAN)", ini)

        for name in ("launch.sh", "launch-gles.sh"):
            text = (self.pkg_dir / name).read_text(encoding="utf-8")
            self.assertNotIn("@PPSSPP_VERSION@", text)
            self.assertNotIn("DISPLAY_ROTATION", text)
            for forbidden in (
                "kmsdrm",
                "JAWAKA_DIRECT_DRM",
                "PPSSPP_ALLOW_NO_DIRECT_DRM",
                "rk3566-g52-g29p1",
                "VK_LAYER_window_system_integration",
                "rga-shim",
                "leaf-drm-rotate",
                "Loong Gamepad",
                "OLD_STATE_ROOT",
                "platform-state-to-userdata-v1",
                "controls-square-triangle-v1",
                "controls-analog-up-v1",
                "controls-multipad-v1",
            ):
                self.assertNotIn(forbidden, text, f"{forbidden} still present in {name}")

    def test_fresh_card_launch_defaults(self) -> None:
        userdata = self.root / "fresh-userdata"
        res, data = self.run_launch(
            userdata,
            extra_env={
                "UMRK_LANGUAGE": "fr_FR",
                "JAWAKA_INPUT_VIRTUAL_EVENT": "/dev/input/virtual-leaf",
            },
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        assert data is not None
        self.assertEqual(data["argv"], ["--fullscreen", "--graphics=vulkan", str(self.rom)])
        env = data["env"]
        self.assertEqual(env["SDL_VIDEO_DRIVER"], "wayland")
        self.assertNotIn("VK_ICD_FILENAMES", env)
        self.assertEqual(env["SDL_JOYSTICK_DEVICE"], "/dev/input/virtual-leaf")
        self.assertIn(f"{LEAF_GAMEPAD_GUID},Leaf Gamepad,", env["SDL_GAMECONTROLLERCONFIG"])

        state_root = userdata / "ppsspp"
        sys_dir = state_root / "config/ppsspp/PSP/SYSTEM"
        self.assertTrue((sys_dir / "controls.ini").is_file())
        ini = (sys_dir / "ppsspp.ini").read_text(encoding="utf-8")
        self.assertIn("Language = fr_FR", ini)
        self.assertEqual(
            (state_root / ".umrk-migrations/language-last-written").read_text(encoding="utf-8").strip(),
            "fr_FR",
        )
        for removed_stamp in (
            "platform-state-to-userdata-v1",
            "controls-square-triangle-v1",
            "controls-analog-up-v1",
            "controls-multipad-v1",
        ):
            self.assertFalse((state_root / ".umrk-migrations" / removed_stamp).exists())

        fonts = env["PPSSPP_FALLBACK_FONTS"].split(":")
        self.assertTrue(fonts[0].endswith("chinese-fallback-font.ttf"))
        self.assertTrue(fonts[1].endswith("LeafHanSansKR-Regular.otf"))

    def test_inherited_joystick_roster_wins(self) -> None:
        userdata = self.root / "roster-userdata"
        res, data = self.run_launch(
            userdata,
            extra_env={
                "SDL_JOYSTICK_DEVICE": "/dev/input/pad-a:/dev/input/pad-b",
                "JAWAKA_INPUT_VIRTUAL_EVENT": "/dev/input/virtual-leaf",
            },
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        assert data is not None
        self.assertEqual(data["env"]["SDL_JOYSTICK_DEVICE"], "/dev/input/pad-a:/dev/input/pad-b")

    def test_existing_ppsspp_ini_backend_override_without_mutation(self) -> None:
        userdata = self.root / "beta-backend"
        sys_dir = userdata / "ppsspp/config/ppsspp/PSP/SYSTEM"
        sys_dir.mkdir(parents=True)
        ini_path = sys_dir / "ppsspp.ini"
        original = "[Graphics]\nGraphicsBackend = 0 (OPENGL)\n"
        ini_path.write_text(original, encoding="utf-8")

        res, data = self.run_launch(userdata)
        self.assertEqual(res.returncode, 0, res.stderr)
        assert data is not None
        self.assertEqual(data["argv"], ["--fullscreen", "--graphics=vulkan", str(self.rom)])
        self.assertEqual(ini_path.read_text(encoding="utf-8"), original)

        res_gles, data_gles = self.run_launch(userdata, script_name="launch-gles.sh")
        self.assertEqual(res_gles.returncode, 0, res_gles.stderr)
        assert data_gles is not None
        self.assertEqual(data_gles["argv"], ["--fullscreen", "--graphics=gles", str(self.rom)])
        self.assertEqual(data_gles["env"]["SDL_VIDEO_DRIVER"], "wayland")
        self.assertEqual(ini_path.read_text(encoding="utf-8"), original)

    def test_existing_beta_language_marker_and_user_ownership(self) -> None:
        userdata = self.root / "beta-lang"
        state_root = userdata / "ppsspp"
        sys_dir = state_root / "config/ppsspp/PSP/SYSTEM"
        sys_dir.mkdir(parents=True)
        ini_path = sys_dir / "ppsspp.ini"
        ini_path.write_text("[General]\nLanguage = en_US\n", encoding="utf-8")
        mig_dir = state_root / ".umrk-migrations"
        mig_dir.mkdir(parents=True)
        marker = mig_dir / "language-last-written"
        marker.write_text("en_US\n", encoding="utf-8")

        # Still owned by Leaf -> updates when Leaf language changes.
        res, _ = self.run_launch(userdata, extra_env={"UMRK_LANGUAGE": "ja_JP"})
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Language = ja_JP", ini_path.read_text(encoding="utf-8"))
        self.assertEqual(marker.read_text(encoding="utf-8").strip(), "ja_JP")

        # User edits Language inside PPSSPP -> Leaf stops overriding it.
        ini_path.write_text("[General]\nLanguage = fr_FR\n", encoding="utf-8")
        res, _ = self.run_launch(userdata, extra_env={"UMRK_LANGUAGE": "zh_CN"})
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("Language = fr_FR", ini_path.read_text(encoding="utf-8"))
        self.assertEqual(marker.read_text(encoding="utf-8").strip(), "ja_JP")

    def test_existing_controls_ini_preserved(self) -> None:
        userdata = self.root / "beta-controls"
        sys_dir = userdata / "ppsspp/config/ppsspp/PSP/SYSTEM"
        sys_dir.mkdir(parents=True)
        controls = sys_dir / "controls.ini"
        custom = "[ControlMapping]\nCross = 10-190\n"
        controls.write_text(custom, encoding="utf-8")

        res, _ = self.run_launch(userdata)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(controls.read_text(encoding="utf-8"), custom)

    def test_old_trigger_mappings_removed_once(self) -> None:
        userdata = self.root / "trigger-controls"
        sys_dir = userdata / "ppsspp/config/ppsspp/PSP/SYSTEM"
        sys_dir.mkdir(parents=True)
        controls = sys_dir / "controls.ini"
        # PPSSPP saves the file with a byte order mark.
        controls.write_text(
            "\ufeff[ControlMapping]\n"
            "Cross = 10-190\n"
            "Pause = 1-111,10-109,10-104,10-4034\n"
            "Fast-forward = 1-61,10-4034\n"
            "Analog speed = 10-4036\n",
            encoding="utf-8",
        )
        res, _ = self.run_launch(userdata)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(
            controls.read_text(encoding="utf-8"),
            "\ufeff[ControlMapping]\n"
            "Cross = 10-190\n"
            "Pause = 1-111,10-109,10-104\n"
            "Fast-forward = 1-61,10-4034\n"
            "Analog speed = \n",
        )
        self.assertFalse(controls.with_name("controls.ini.umrk-new").exists())

        # Mapped again by the user: ours no longer.
        again = "[ControlMapping]\nPause = 10-4034\nAnalog speed = 10-4036\n"
        controls.write_text(again, encoding="utf-8")
        res, _ = self.run_launch(userdata)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(controls.read_text(encoding="utf-8"), again)

    def test_trigger_cleanup_leaves_other_codes_and_sections(self) -> None:
        # 10-4008 is how earlier builds saved L2. PPSSPP 2 turns it into 10-4034
        # itself, so a trigger the user mapped keeps working.
        userdata = self.root / "trigger-other"
        sys_dir = userdata / "ppsspp/config/ppsspp/PSP/SYSTEM"
        sys_dir.mkdir(parents=True)
        controls = sys_dir / "controls.ini"
        custom = (
            "[ControlMapping]\r\n"
            "Pause = 10-40341,11-4034,10-109:10-4034,10-4008\r\n"
            "Analog speed = 10-4034\r\n"
            "[Other]\r\n"
            "Pause = 10-4034\r\n"
        )
        controls.write_bytes(custom.encode())
        res, _ = self.run_launch(userdata)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(controls.read_bytes(), custom.encode())

    def test_stale_icd_env_cleared(self) -> None:
        userdata = self.root / "beta-env"
        res, data = self.run_launch(
            userdata,
            extra_env={
                "VK_ICD_FILENAMES": "/old/rk_vk_g29.json",
            },
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        assert data is not None
        self.assertNotIn("VK_ICD_FILENAMES", data["env"])

    def test_jawaka_language_fallback_and_umrk_precedence(self) -> None:
        userdata = self.root / "beta-jawaka-lang"
        res, data = self.run_launch(userdata, extra_env={"JAWAKA_LANGUAGE": "ko_KR"})
        self.assertEqual(res.returncode, 0, res.stderr)
        assert data is not None
        fonts = data["env"]["PPSSPP_FALLBACK_FONTS"].split(":")
        self.assertTrue(fonts[0].endswith("LeafHanSansKR-Regular.otf"))
        ini_path = userdata / "ppsspp/config/ppsspp/PSP/SYSTEM/ppsspp.ini"
        self.assertIn("Language = ko_KR", ini_path.read_text(encoding="utf-8"))

        # UMRK_LANGUAGE takes precedence over JAWAKA_LANGUAGE when both exist.
        res, data = self.run_launch(
            userdata,
            extra_env={"UMRK_LANGUAGE": "ja_JP", "JAWAKA_LANGUAGE": "ko_KR"},
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        assert data is not None
        fonts = data["env"]["PPSSPP_FALLBACK_FONTS"].split(":")
        self.assertTrue(fonts[0].endswith("chinese-fallback-font.ttf"))
        self.assertIn("Language = ja_JP", ini_path.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
