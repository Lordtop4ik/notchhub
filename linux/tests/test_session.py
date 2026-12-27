"""Regression cases for first launch and the restart from a legacy package."""

import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from notchhub.session import ANCHOR, qt_arguments


class SessionTests(unittest.TestCase):
    env = {"XDG_CURRENT_DESKTOP": "ubuntu:GNOME", "WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"}
    argv = ["notchhub", "--debug"]

    @patch("notchhub.session.subprocess.run")
    def test_prefers_xwayland_when_display_present_for_top_bar_overlay(self, run):
        args = qt_arguments(self.argv, self.env)
        self.assertEqual(args, [*self.argv, "-platform", "xcb;wayland"])
        run.assert_not_called()

    @patch("notchhub.session.subprocess.run")
    def test_new_install_and_upgrade_from_legacy_launcher(self, run):
        for error in (FileNotFoundError(), subprocess.CalledProcessError(2, "enable"),
                      subprocess.TimeoutExpired("info", 1)):
            run.side_effect = error
            for backend in ("", "wayland;xcb"):
                env = dict(self.env, QT_QPA_PLATFORM=backend)
                self.assertEqual(qt_arguments(self.argv, env)[-1], "xcb;wayland")

    @patch("notchhub.session.subprocess.run")
    def test_never_force_xcb_without_xwayland(self, run):
        run.side_effect = FileNotFoundError()
        env = dict(self.env, DISPLAY="")
        with patch("sys.stderr"):
            self.assertEqual(qt_arguments(self.argv, env)[-1], "wayland;xcb")
            self.assertEqual(qt_arguments(self.argv, dict(self.env, QT_QPA_PLATFORM="wayland")), self.argv)

    @patch("notchhub.session.subprocess.run")
    def test_respect_manual_xcb_and_other_sessions(self, run):
        args = [*self.argv, "-platform", "xcb"]
        self.assertEqual(qt_arguments(args, self.env), args)
        self.assertEqual(qt_arguments(self.argv, dict(self.env, QT_QPA_PLATFORM="offscreen")), self.argv)
        self.assertEqual(qt_arguments(self.argv, {"DISPLAY": ":0"})[-1], "xcb;wayland")
        kde = dict(self.env, XDG_CURRENT_DESKTOP="KDE")
        self.assertEqual(qt_arguments(self.argv, kde)[-1], "wayland;xcb")
        run.assert_not_called()

    @patch("notchhub.session.subprocess.run")
    def test_last_platform_flag_and_session_desktop_fallback(self, run):
        override = [*self.argv, "-platform", "wayland", "-platform", "xcb"]
        self.assertEqual(qt_arguments(override, dict(self.env, QT_QPA_PLATFORM="wayland")), override)
        run.assert_not_called()

        run.side_effect = subprocess.CalledProcessError(2, "enable")
        session_only = {"XDG_SESSION_DESKTOP": "ubuntu", "WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"}
        self.assertEqual(qt_arguments(self.argv, session_only)[-1], "xcb;wayland")
