"""Choose window positioning before Qt opens a display connection."""

import subprocess
import sys

ANCHOR = "notchhub-anchor@notchhub.local"


def _anchor_active(env):
    # GNOME may not have discovered the system extension until the next login.
    # An accepted enable request alone does not mean the extension is running.
    try:
        for action in ("enable", "info"):
            result = subprocess.run(
                ["gnome-extensions", action, ANCHOR],
                env={**env, "LC_ALL": "C"}, stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL, timeout=3, check=True,
            )
    except (OSError, subprocess.SubprocessError):
        return False
    # GNOME 45 called the running state ENABLED, 46+ calls it ACTIVE.
    return any(line.strip() in (b"State: ACTIVE", b"State: ENABLED")
               for line in result.stdout.splitlines())


def qt_arguments(argv, env):
    """Preserve explicit backends, including offscreen tests and -platform xcb."""
    explicit = None
    for i, arg in enumerate(argv[:-1]):
        if arg in ("-platform", "--platform"):
            explicit = argv[i + 1]
    backend = explicit or env.get("QT_QPA_PLATFORM")
    # Up through 1.0.11 the launcher exported this default, inherited by the
    # new process when the user clicks Restart after the package is upgraded.
    automatic = not backend or (not explicit and backend == "wayland;xcb")
    if not automatic and not backend.startswith("wayland"):
        return argv

    wayland = env.get("WAYLAND_DISPLAY") or env.get("XDG_SESSION_TYPE") == "wayland"
    desktop = (env.get("XDG_CURRENT_DESKTOP") or env.get("XDG_SESSION_DESKTOP") or "").lower().split(":")
    if wayland and ("gnome" in desktop or "ubuntu" in desktop):
        if automatic and env.get("DISPLAY"):
            # XWayland with BypassWindowManagerHint lets the notch overlay the GNOME
            # top bar at y=0 without being clamped to the work area below the panel.
            return [*argv, "-platform", "xcb;wayland"]
        if not _anchor_active(env):
            print("[NotchHub] GNOME anchor unavailable. Sign out and back in to "
                  "activate top-center positioning.", file=sys.stderr)
    if not automatic:
        return argv
    return [*argv, "-platform", "wayland;xcb" if wayland else "xcb;wayland"]
